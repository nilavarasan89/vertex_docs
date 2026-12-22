import dns from "dns";
import net from "net";
import path from "path";
import tls from "tls";
import dotenv from "dotenv";
import { PrismaClient } from "@prisma/client";

// Ensure .env is loaded even if prisma.ts is imported before config/environment.ts
dotenv.config({ path: path.resolve(__dirname, "../../.env") });

declare global {
  // eslint-disable-next-line no-var
  var __prisma: PrismaClient | undefined;
}

const DEFAULT_CONNECTION_LIMIT = 3;
const DEFAULT_POOL_TIMEOUT_SECONDS = 20;

/**
 * Ensures runtime PostgreSQL URLs enforce a bounded connection pool,
 * enable `pgbouncer=true` for Neon (-pooler.) and Supabase/PgBouncer (:6543)
 * transaction poolers, and set safe connect/pool timeouts.
 */
export function buildPooledDatasourceUrl(rawUrl?: string): string | undefined {
  if (!rawUrl || !rawUrl.trim()) {
    return undefined;
  }

  try {
    const parsed = new URL(rawUrl);
    if (!parsed.protocol.startsWith("postgres")) {
      return rawUrl;
    }

    if (!parsed.searchParams.has("connection_limit")) {
      const requested = Number.parseInt(
        process.env.PRISMA_CONNECTION_LIMIT || String(DEFAULT_CONNECTION_LIMIT),
        10
      );
      const safeLimit = Number.isFinite(requested)
        ? Math.min(Math.max(requested, 1), 5)
        : DEFAULT_CONNECTION_LIMIT;
      parsed.searchParams.set("connection_limit", String(safeLimit));
    }
    if (!parsed.searchParams.has("pool_timeout")) {
      parsed.searchParams.set("pool_timeout", String(DEFAULT_POOL_TIMEOUT_SECONDS));
    }
    if (!parsed.searchParams.has("connect_timeout")) {
      parsed.searchParams.set("connect_timeout", "15");
    }
    if (
      (parsed.port === "6543" || parsed.hostname.includes("-pooler.")) &&
      !parsed.searchParams.has("pgbouncer")
    ) {
      parsed.searchParams.set("pgbouncer", "true");
    }

    return parsed.toString();
  } catch {
    return rawUrl;
  }
}

export const buildBoundedDatasourceUrl = buildPooledDatasourceUrl;

const normalizedDbUrl = buildPooledDatasourceUrl(process.env.DATABASE_URL);

function createPrismaClient(dbUrl?: string): PrismaClient {
  return new PrismaClient({
    ...(dbUrl ? { datasources: { db: { url: dbUrl } } } : {}),
    log:
      process.env.NODE_ENV === "development"
        ? ["query", "error", "warn"]
        : ["error"],
  });
}

let activePrisma: PrismaClient = global.__prisma || createPrismaClient(normalizedDbUrl);

if (process.env.NODE_ENV !== "production") {
  global.__prisma = activePrisma;
}

export const prisma: PrismaClient = new Proxy({} as PrismaClient, {
  get(_target, prop) {
    const value = Reflect.get(activePrisma, prop, activePrisma);
    return typeof value === "function" ? value.bind(activePrisma) : value;
  },
  set(_target, prop, value) {
    return Reflect.set(activePrisma, prop, value, activePrisma);
  },
  has(_target, prop) {
    return Reflect.has(activePrisma, prop);
  },
  ownKeys() {
    return Reflect.ownKeys(activePrisma);
  },
  getOwnPropertyDescriptor(_target, prop) {
    return Reflect.getOwnPropertyDescriptor(activePrisma, prop);
  },
});

export type DatabaseErrorCategory = "connectivity" | "auth" | "schema" | "unknown";

export interface DatabaseConnectionState {
  connected: boolean;
  isReconnecting: boolean;
  lastConnectedAt: string | null;
  lastFailureAt: string | null;
  lastErrorCategory: DatabaseErrorCategory | null;
  consecutiveFailures: number;
}

export interface RetryOptions {
  maxAttempts?: number;
  baseDelayMs?: number;
  maxDelayMs?: number;
}

const TRANSIENT_PRISMA_CODES = new Set(["P1001", "P1002", "P1008", "P1017", "P2024"]);
const AUTH_PRISMA_CODES = new Set(["P1000", "P1010"]);
const SCHEMA_PRISMA_CODES = new Set(["P2021", "P2022"]);

const TRANSIENT_MESSAGE_PATTERNS = [
  "can't reach database server",
  "connection timed out",
  "connection terminated unexpectedly",
  "server has closed the connection",
  "socket closed",
  "econnreset",
  "econnrefused",
  "enotfound",
  "etimedout",
  "ehostunreach",
  "eai_again",
  "rcode_refused",
  "dns operation refused",
  "terminating connection due to administrator command",
  "the database system is starting up",
  "timed out fetching a new connection from the connection pool",
];

const state: DatabaseConnectionState = {
  connected: false,
  isReconnecting: false,
  lastConnectedAt: null,
  lastFailureAt: null,
  lastErrorCategory: null,
  consecutiveFailures: 0,
};

let inFlightConnect: Promise<boolean> | null = null;
let backgroundReconnectTimer: NodeJS.Timeout | null = null;
let isShuttingDown = false;
let dnsRelayServer: net.Server | null = null;
let dnsRelayPromise: Promise<boolean> | null = null;
let lastIpRefreshAt = 0;
let ipRefreshInFlight: Promise<void> | null = null;
const dnsRelaySockets = new Set<net.Socket>();
const retiredPrismaClients: PrismaClient[] = [];

const PG_SSL_REQUEST = Buffer.from([0x00, 0x00, 0x00, 0x08, 0x04, 0xd2, 0x16, 0x2f]);
const RELAY_HANDSHAKE_TIMEOUT_MS = 10_000;
const IP_REFRESH_COOLDOWN_MS = 10_000;

function checkOsDns(hostname: string): Promise<boolean> {
  return new Promise((resolve) => {
    const timer = setTimeout(() => resolve(false), 3000);
    dns.lookup(hostname, (err) => {
      clearTimeout(timer);
      resolve(!err);
    });
  });
}

function resolveWithPublicDns(hostname: string): Promise<string[]> {
  return new Promise((resolve, reject) => {
    const resolver = new dns.Resolver({ timeout: 2500, tries: 1 });
    resolver.setServers(["8.8.8.8", "1.1.1.1", "9.9.9.9"]);
    resolver.resolve4(hostname, (err, addresses) => {
      if (!err && addresses && addresses.length > 0) {
        return resolve(addresses);
      }
      reject(err || new Error(`No A records found for ${hostname}`));
    });
  });
}

/**
 * When the local OS/router DNS refuses queries for the database host (e.g. RCODE_REFUSED),
 * starts a local loopback TLS-SNI relay resolved via public DNS (8.8.8.8 / 1.1.1.1)
 * and points Prisma at the loopback relay while preserving full TLS verification to Neon.
 */
async function ensureDnsFallbackRelayIfNeeded(): Promise<boolean> {
  if (dnsRelayServer || isShuttingDown) return Boolean(dnsRelayServer);
  if (!normalizedDbUrl) return false;

  if (dnsRelayPromise) return dnsRelayPromise;

  dnsRelayPromise = (async () => {
    let parsed: URL;
    try {
      parsed = new URL(normalizedDbUrl);
    } catch {
      return false;
    }

    const targetHost = parsed.hostname;
    if (!targetHost || targetHost === "localhost" || targetHost === "127.0.0.1" || targetHost === "::1") {
      return false;
    }

    const osDnsOk = await checkOsDns(targetHost);
    if (osDnsOk) {
      return false;
    }

    let resolvedIps: string[];
    try {
      resolvedIps = await resolveWithPublicDns(targetHost);
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      console.warn(`[Prisma] Public DNS fallback resolution failed for ${targetHost}: ${msg}`);
      return false;
    }

    const targetPort = Number(parsed.port || "5432");
    let ipIndex = 0;

    const server = net.createServer((clientSocket) => {
      clientSocket.pause();
      dnsRelaySockets.add(clientSocket);

      const ip = resolvedIps[ipIndex % resolvedIps.length];
      ipIndex += 1;

      const rawSocket = net.connect({ host: ip, port: targetPort });
      dnsRelaySockets.add(rawSocket);
      rawSocket.setTimeout(10000);

      let tlsSocket: tls.TLSSocket | null = null;
      let handshakeTimer: NodeJS.Timeout | null = null;

      const clearHandshakeTimer = () => {
        if (handshakeTimer) {
          clearTimeout(handshakeTimer);
          handshakeTimer = null;
        }
      };

      const cleanup = () => {
        clearHandshakeTimer();
        dnsRelaySockets.delete(clientSocket);
        dnsRelaySockets.delete(rawSocket);
        if (tlsSocket) dnsRelaySockets.delete(tlsSocket);
        if (!clientSocket.destroyed) clientSocket.destroy();
        if (!rawSocket.destroyed) rawSocket.destroy();
        if (tlsSocket && !tlsSocket.destroyed) tlsSocket.destroy();
      };

      rawSocket.on("timeout", cleanup);
      rawSocket.on("error", (err) => {
        console.warn(`[Prisma Relay] Upstream TCP error (${ip}:${targetPort}): ${err.message}`);
        // Refresh IPs in background with deduplication and cooldown
        const now = Date.now();
        if (!ipRefreshInFlight && now - lastIpRefreshAt > IP_REFRESH_COOLDOWN_MS) {
          lastIpRefreshAt = now;
          ipRefreshInFlight = resolveWithPublicDns(targetHost)
            .then((fresh) => {
              if (fresh.length > 0) resolvedIps = fresh;
            })
            .catch(() => {})
            .finally(() => {
              ipRefreshInFlight = null;
            });
        }
        cleanup();
      });
      clientSocket.on("error", cleanup);
      clientSocket.on("close", cleanup);

      rawSocket.once("connect", () => {
        rawSocket.setTimeout(0);
        handshakeTimer = setTimeout(() => {
          console.warn(`[Prisma Relay] SSL/TLS handshake timed out for ${targetHost}`);
          cleanup();
        }, RELAY_HANDSHAKE_TIMEOUT_MS);
        handshakeTimer.unref();
        rawSocket.write(PG_SSL_REQUEST);
      });

      rawSocket.once("data", (chunk) => {
        if (chunk.length === 0 || chunk[0] !== 0x53) {
          console.warn("[Prisma Relay] Upstream PostgreSQL server rejected SSLRequest.");
          cleanup();
          return;
        }

        tlsSocket = tls.connect(
          {
            socket: rawSocket,
            servername: targetHost,
            rejectUnauthorized: true,
          },
          () => {
            clearHandshakeTimer();
            clientSocket.pipe(tlsSocket!);
            tlsSocket!.pipe(clientSocket);
            clientSocket.resume();
          }
        );

        dnsRelaySockets.add(tlsSocket);
        tlsSocket.on("error", (err) => {
          console.warn(`[Prisma Relay] Upstream TLS error: ${err.message}`);
          cleanup();
        });
        tlsSocket.on("close", cleanup);
      });
    });

    const relayPort = await new Promise<number>((resolve, reject) => {
      server.once("error", reject);
      server.listen(0, "127.0.0.1", () => {
        const addr = server.address();
        if (addr && typeof addr === "object") {
          resolve(addr.port);
        } else {
          reject(new Error("Failed to bind local DNS fallback relay"));
        }
      });
    });

    dnsRelayServer = server;

    const relayUrl = new URL(normalizedDbUrl);
    relayUrl.hostname = "127.0.0.1";
    relayUrl.port = String(relayPort);
    // Loopback hop is local; upstream Neon leg enforces full TLS + SNI verification
    relayUrl.searchParams.set("sslmode", "disable");
    relayUrl.searchParams.delete("channel_binding");

    const relayUrlStr = relayUrl.toString();
    process.env.DATABASE_URL = relayUrlStr;

    const previousPrisma = activePrisma;
    activePrisma = createPrismaClient(relayUrlStr);
    if (process.env.NODE_ENV !== "production") {
      global.__prisma = activePrisma;
    }
    // Defer disconnecting the previous client so any in-flight queries finish cleanly
    retiredPrismaClients.push(previousPrisma);
    const retireTimer = setTimeout(() => {
      const idx = retiredPrismaClients.indexOf(previousPrisma);
      if (idx !== -1) retiredPrismaClients.splice(idx, 1);
      previousPrisma.$disconnect().catch(() => {});
    }, 30_000);
    retireTimer.unref();

    console.warn(
      `[Prisma] OS DNS failed for ${targetHost}; activated local TLS-SNI relay on 127.0.0.1:${relayPort} -> ${resolvedIps[0]}:${targetPort}.`
    );
    return true;
  })()
    .catch((err) => {
      console.warn("[Prisma] Failed to initialize DNS fallback relay:", err);
      return false;
    })
    .finally(() => {
      dnsRelayPromise = null;
    });

  return dnsRelayPromise;
}

function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function computeBackoffMs(attempt: number, baseDelayMs: number, maxDelayMs: number): number {
  const exp = Math.min(maxDelayMs, baseDelayMs * Math.pow(2, attempt - 1));
  const jitter = Math.floor(Math.random() * Math.min(250, exp * 0.2));
  return Math.min(maxDelayMs, exp + jitter);
}

export function classifyDatabaseError(error: unknown): DatabaseErrorCategory {
  if (!error || typeof error !== "object") return "unknown";
  const err = error as { code?: string; message?: string };
  const code = typeof err.code === "string" ? err.code : "";
  const msg = typeof err.message === "string" ? err.message.toLowerCase() : "";

  if (TRANSIENT_PRISMA_CODES.has(code)) return "connectivity";
  if (AUTH_PRISMA_CODES.has(code)) return "auth";
  if (SCHEMA_PRISMA_CODES.has(code)) return "schema";

  if (TRANSIENT_MESSAGE_PATTERNS.some((pattern) => msg.includes(pattern))) {
    return "connectivity";
  }
  if (msg.includes("authentication failed") || msg.includes("password authentication")) {
    return "auth";
  }
  if (msg.includes("does not exist") && (msg.includes("relation") || msg.includes("table") || msg.includes("column"))) {
    return "schema";
  }
  return "unknown";
}

export function isTransientDatabaseError(error: unknown): boolean {
  return classifyDatabaseError(error) === "connectivity";
}

export function markDatabaseConnected(): void {
  state.connected = true;
  state.isReconnecting = false;
  state.lastConnectedAt = new Date().toISOString();
  state.lastErrorCategory = null;
  state.consecutiveFailures = 0;
  stopBackgroundReconnect();
}

export function markDatabaseDisconnected(error: unknown): DatabaseErrorCategory {
  const category = classifyDatabaseError(error);
  state.connected = false;
  state.lastFailureAt = new Date().toISOString();
  state.lastErrorCategory = category;
  state.consecutiveFailures += 1;
  return category;
}

export function getDatabaseConnectionState(): DatabaseConnectionState {
  return { ...state };
}

/**
 * Establishes and verifies a database connection using bounded exponential backoff.
 * Concurrent callers share the same in-flight connection attempt to prevent connection leaks.
 */
export async function connectWithRetry(options: RetryOptions = {}): Promise<boolean> {
  if (isShuttingDown) return false;
  if (inFlightConnect) return inFlightConnect;

  const maxAttempts = Math.max(1, options.maxAttempts ?? 4);
  const baseDelayMs = Math.max(100, options.baseDelayMs ?? 500);
  const maxDelayMs = Math.max(baseDelayMs, options.maxDelayMs ?? 8000);

  inFlightConnect = (async () => {
    for (let attempt = 1; attempt <= maxAttempts; attempt++) {
      if (isShuttingDown) return false;
      try {
        await prisma.$connect();
        await prisma.$queryRaw`SELECT 1`;
        markDatabaseConnected();
        return true;
      } catch (error: unknown) {
        const category = markDatabaseDisconnected(error);
        const msg = error instanceof Error ? error.message.split("\n")[0] : String(error);
        console.warn(
          `[Prisma] Connection attempt ${attempt}/${maxAttempts} failed (${category}): ${msg}`
        );

        if (category !== "connectivity" || attempt === maxAttempts || isShuttingDown) {
          return false;
        }

        await ensureDnsFallbackRelayIfNeeded();
        await prisma.$disconnect().catch(() => {});
        const delayMs = computeBackoffMs(attempt, baseDelayMs, maxDelayMs);
        await sleep(delayMs);
      }
    }
    return false;
  })().finally(() => {
    inFlightConnect = null;
  });

  return inFlightConnect;
}

/**
 * Executes an idempotent database operation with bounded retry on transient connectivity failures
 * (such as Neon cold starts or brief network drops).
 */
export async function executeWithRetry<T>(
  operation: () => Promise<T>,
  options: RetryOptions = {}
): Promise<T> {
  const maxAttempts = Math.max(1, options.maxAttempts ?? 3);
  const baseDelayMs = Math.max(100, options.baseDelayMs ?? 400);
  const maxDelayMs = Math.max(baseDelayMs, options.maxDelayMs ?? 4000);

  let lastError: unknown;

  for (let attempt = 1; attempt <= maxAttempts; attempt++) {
    try {
      const result = await operation();
      markDatabaseConnected();
      return result;
    } catch (error: unknown) {
      lastError = error;
      const category = markDatabaseDisconnected(error);

      if (category !== "connectivity" || attempt === maxAttempts || isShuttingDown) {
        throw error;
      }

      const delayMs = computeBackoffMs(attempt, baseDelayMs, maxDelayMs);
      await ensureDnsFallbackRelayIfNeeded();
      await sleep(delayMs);
      await prisma.$connect().catch(() => {});
    }
  }

  throw lastError;
}

/**
 * Schedules a single-flight bounded background reconnection loop when connectivity is lost.
 * Automatically stops once connected or after maxAttempts.
 */
export function scheduleBackgroundReconnect(
  maxAttempts = 8,
  baseDelayMs = 2000,
  maxDelayMs = 30000
): void {
  if (isShuttingDown || state.isReconnecting || backgroundReconnectTimer) {
    return;
  }

  state.isReconnecting = true;
  let attempt = 0;

  const scheduleNext = () => {
    if (isShuttingDown || attempt >= maxAttempts) {
      state.isReconnecting = false;
      backgroundReconnectTimer = null;
      return;
    }

    attempt += 1;
    const delayMs = computeBackoffMs(attempt, baseDelayMs, maxDelayMs);

    backgroundReconnectTimer = setTimeout(async () => {
      backgroundReconnectTimer = null;
      if (isShuttingDown) {
        state.isReconnecting = false;
        return;
      }

      const ok = await connectWithRetry({ maxAttempts: 1 });
      if (ok) {
        console.log(`[Prisma] Background database reconnection succeeded on attempt ${attempt}.`);
        return;
      }

      scheduleNext();
    }, delayMs);

    backgroundReconnectTimer.unref();
  };

  scheduleNext();
}

export function stopBackgroundReconnect(): void {
  if (backgroundReconnectTimer) {
    clearTimeout(backgroundReconnectTimer);
    backgroundReconnectTimer = null;
  }
  state.isReconnecting = false;
}

export async function disconnectPrisma(): Promise<void> {
  isShuttingDown = true;
  stopBackgroundReconnect();
  const retired = retiredPrismaClients.splice(0, retiredPrismaClients.length);
  await Promise.allSettled([
    activePrisma.$disconnect(),
    ...retired.map((client) => client.$disconnect()),
  ]);
  for (const sock of dnsRelaySockets) {
    if (!sock.destroyed) sock.destroy();
  }
  dnsRelaySockets.clear();
  if (dnsRelayServer) {
    const srv = dnsRelayServer;
    dnsRelayServer = null;
    await new Promise<void>((resolve) => srv.close(() => resolve()));
  }
}
