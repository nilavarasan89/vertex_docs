import { Router, Request, Response } from "express";
import {
  classifyDatabaseError,
  DatabaseErrorCategory,
  executeWithRetry,
  getDatabaseConnectionState,
  prisma,
  scheduleBackgroundReconnect,
} from "../lib/prisma";
import { S3Service } from "../services/s3.service";

export const healthRouter = Router();

export interface HealthProbeResult {
  dbStatus: "connected" | "disconnected";
  dbLatencyMs: number;
  hasCoreTables: boolean;
  totalPublicTables: number;
  migrationsApplied: number | null;
  migrationState: "verified" | "unmigrated" | "unknown";
  errorCategory: DatabaseErrorCategory | null;
}

/**
 * Probes database connectivity and schema/migration readiness without modifying the database.
 * Distinguishes unreachable database errors (migrationsApplied = null, migrationState = "unknown")
 * from connected-but-unmigrated states (migrationsApplied = number, migrationState = "unmigrated").
 */
export async function probeDatabaseHealth(): Promise<HealthProbeResult> {
  const startDb = Date.now();

  try {
    return await executeWithRetry(
      async () => {
        await prisma.$queryRaw`SELECT 1`;
        const dbLatencyMs = Date.now() - startDb;

        const tableRows = await prisma.$queryRaw<Array<{ table_name: string }>>`
          SELECT table_name 
          FROM information_schema.tables 
          WHERE table_schema = 'public'
        `;
        const totalPublicTables = tableRows.length;
        const foundSet = new Set(tableRows.map((r) => r.table_name));
        const hasCoreTables =
          foundSet.has("users") && foundSet.has("documents") && foundSet.has("refresh_tokens");

        let migrationsApplied = 0;
        if (foundSet.has("_prisma_migrations")) {
          const migrationRows = await prisma.$queryRaw<Array<{ migration_name: string }>>`
            SELECT migration_name 
            FROM "_prisma_migrations" 
            WHERE finished_at IS NOT NULL
          `;
          migrationsApplied = migrationRows.length;
        }

        return {
          dbStatus: "connected" as const,
          dbLatencyMs,
          hasCoreTables,
          totalPublicTables,
          migrationsApplied,
          migrationState: hasCoreTables ? ("verified" as const) : ("unmigrated" as const),
          errorCategory: null,
        };
      },
      { maxAttempts: 2, baseDelayMs: 300, maxDelayMs: 1000 }
    );
  } catch (error: unknown) {
    const errorCategory = classifyDatabaseError(error);
    const msg = error instanceof Error ? error.message.split("\n")[0] : String(error);
    console.error(`[Health Check] Database probe failed (${errorCategory}):`, msg);

    if (errorCategory === "connectivity") {
      scheduleBackgroundReconnect();
    }

    return {
      dbStatus: "disconnected",
      dbLatencyMs: -1,
      hasCoreTables: false,
      totalPublicTables: 0,
      migrationsApplied: null,
      migrationState: "unknown",
      errorCategory,
    };
  }
}

/**
 * 1. GET /api/health
 * Public health endpoint reporting high-level operational status and safe telemetry.
 * Safe fields only: connection status, migration readiness, applied migration count (null when unreachable).
 * Does NOT expose database hostname, database name, table names, or internal infrastructure details.
 */
healthRouter.get("/", async (_req: Request, res: Response) => {
  const probe = await probeDatabaseHealth();
  const connState = getDatabaseConnectionState();

  if (probe.dbStatus !== "connected" || !probe.hasCoreTables) {
    console.warn(
      `[Health Check] Server-side telemetry: dbStatus=${probe.dbStatus}, errorCategory=${probe.errorCategory}, latencyMs=${probe.dbLatencyMs}, coreTablesReady=${probe.hasCoreTables}, totalTables=${probe.totalPublicTables}, migrationsApplied=${probe.migrationsApplied}, consecutiveFailures=${connState.consecutiveFailures}`
    );
  }

  const isHealthy = probe.dbStatus === "connected" && probe.hasCoreTables;
  const status = isHealthy
    ? "healthy"
    : probe.dbStatus === "connected"
    ? "unmigrated"
    : "degraded";

  const statusReason = isHealthy
    ? "ok"
    : probe.dbStatus === "connected"
    ? "schema_unmigrated"
    : probe.errorCategory === "auth"
    ? "database_auth_error"
    : "database_unreachable";

  res.status(isHealthy ? 200 : 503).json({
    status,
    statusReason,
    service: "vertex-docs-backend",
    version: "1.0.0",
    timestamp: new Date().toISOString(),
    uptimeSeconds: Math.floor(process.uptime()),
    database: probe.dbStatus,
    databaseReady: probe.hasCoreTables,
    migrationState: probe.migrationState,
    migrationsApplied: probe.migrationsApplied,
    reconnecting: connState.isReconnecting,
    cloudStorage: S3Service.getStatus(),
  });
});

/**
 * 2. GET /api/health/live
 * Shallow liveness probe for container orchestrators.
 */
healthRouter.get("/live", (_req: Request, res: Response) => {
  res.status(200).json({ status: "alive", timestamp: new Date().toISOString() });
});

/**
 * 3. GET /api/health/ready
 * Deep readiness probe confirming database connectivity and required tables exist.
 * Returns HTTP 200 if connected and all required tables exist.
 * Returns HTTP 503 if database is disconnected or required tables are missing.
 */
healthRouter.get("/ready", async (_req: Request, res: Response) => {
  const probe = await probeDatabaseHealth();

  if (probe.dbStatus === "disconnected") {
    return res.status(503).json({
      status: "unready",
      statusReason: probe.errorCategory === "auth" ? "database_auth_error" : "database_unreachable",
      database: "disconnected",
      ready: false,
      migrationState: "unknown",
      timestamp: new Date().toISOString(),
    });
  }

  if (!probe.hasCoreTables) {
    console.warn("[Health Check] /ready failed: Required core tables are missing.");
    return res.status(503).json({
      status: "unready",
      statusReason: "schema_unmigrated",
      database: "connected",
      ready: false,
      migrationState: "unmigrated",
      timestamp: new Date().toISOString(),
    });
  }

  return res.status(200).json({
    status: "ready",
    statusReason: "ok",
    database: "connected",
    ready: true,
    migrationState: "verified",
    timestamp: new Date().toISOString(),
  });
});
