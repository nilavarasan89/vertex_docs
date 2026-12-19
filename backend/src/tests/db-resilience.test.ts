import assert from "assert";
import http from "http";
import express from "express";
import {
  classifyDatabaseError,
  connectWithRetry,
  executeWithRetry,
  getDatabaseConnectionState,
  isTransientDatabaseError,
  prisma,
  stopBackgroundReconnect,
} from "../lib/prisma";
import { healthRouter } from "../routes/health.routes";

async function runTests() {
  console.log("=== Database Resilience & Health Check Tests ===");

  // 1. Error classification tests
  assert.strictEqual(classifyDatabaseError({ code: "P1001", message: "Can't reach database server" }), "connectivity");
  assert.strictEqual(classifyDatabaseError({ code: "P1017", message: "Server has closed the connection" }), "connectivity");
  assert.strictEqual(classifyDatabaseError(new Error("getaddrinfo ENOTFOUND ep-example.neon.tech")), "connectivity");
  assert.strictEqual(classifyDatabaseError(new Error("DNS operation refused: RCODE_REFUSED")), "connectivity");
  assert.strictEqual(classifyDatabaseError({ code: "P1000", message: "Authentication failed" }), "auth");
  assert.strictEqual(classifyDatabaseError({ code: "P2021", message: "Table does not exist" }), "schema");
  assert.strictEqual(isTransientDatabaseError({ code: "P1001" }), true);
  assert.strictEqual(isTransientDatabaseError({ code: "P1000" }), false);
  console.log("[PASS] Error classification distinguishes connectivity, auth, and schema errors.");

  // 2. Temporary connection loss & automatic recovery via executeWithRetry
  const origConnect = prisma.$connect.bind(prisma);
  const origDisconnect = prisma.$disconnect.bind(prisma);
  const origQueryRaw = prisma.$queryRaw.bind(prisma);

  try {
    let attempts = 0;
    (prisma as any).$connect = async () => {};
    (prisma as any).$disconnect = async () => {};

    const recovered = await executeWithRetry(
      async () => {
        attempts += 1;
        if (attempts < 3) {
          const err: any = new Error("Can't reach database server at host:5432");
          err.code = "P1001";
          throw err;
        }
        return "ok";
      },
      { maxAttempts: 4, baseDelayMs: 100, maxDelayMs: 200 }
    );
    assert.strictEqual(recovered, "ok");
    assert.strictEqual(attempts, 3);
    assert.strictEqual(getDatabaseConnectionState().connected, true);
    assert.strictEqual(getDatabaseConnectionState().consecutiveFailures, 0);
    console.log("[PASS] executeWithRetry recovered automatically after 2 transient failures.");

    // 3. Non-transient auth error should NOT retry
    let authAttempts = 0;
    let authThrew = false;
    try {
      await executeWithRetry(
        async () => {
          authAttempts += 1;
          const err: any = new Error("password authentication failed");
          err.code = "P1000";
          throw err;
        },
        { maxAttempts: 4, baseDelayMs: 100, maxDelayMs: 200 }
      );
    } catch {
      authThrew = true;
    }
    assert.strictEqual(authThrew, true);
    assert.strictEqual(authAttempts, 1);
    console.log("[PASS] executeWithRetry does not retry non-transient auth errors.");

    // 4. connectWithRetry single-flight deduplication
    let connectCalls = 0;
    (prisma as any).$connect = async () => {
      connectCalls += 1;
    };
    (prisma as any).$queryRaw = async () => [{ "?column?": 1 }];
    const [r1, r2, r3] = await Promise.all([
      connectWithRetry({ maxAttempts: 2, baseDelayMs: 100, maxDelayMs: 200 }),
      connectWithRetry({ maxAttempts: 2, baseDelayMs: 100, maxDelayMs: 200 }),
      connectWithRetry({ maxAttempts: 2, baseDelayMs: 100, maxDelayMs: 200 }),
    ]);
    assert.strictEqual(r1 && r2 && r3, true);
    assert.strictEqual(connectCalls, 1);
    console.log("[PASS] connectWithRetry deduplicates concurrent connection attempts.");

    // 5. Health endpoint HTTP tests (disconnected, unmigrated, healthy)
    const testApp = express();
    testApp.use("/api/health", healthRouter);
    const server = await new Promise<http.Server>((resolve) => {
      const s = testApp.listen(0, "127.0.0.1", () => resolve(s));
    });
    const addr = server.address() as { port: number };
    const baseUrl = `http://127.0.0.1:${addr.port}`;

    try {
      // 5a. Disconnected state -> 503, migrationsApplied === null (never 0)
      (prisma as any).$queryRaw = async () => {
        const err: any = new Error("Can't reach database server at host:5432");
        err.code = "P1001";
        throw err;
      };
      const resDisconn = await fetch(`${baseUrl}/api/health`);
      const bodyDisconn: any = await resDisconn.json();
      assert.strictEqual(resDisconn.status, 503);
      assert.strictEqual(bodyDisconn.status, "degraded");
      assert.strictEqual(bodyDisconn.statusReason, "database_unreachable");
      assert.strictEqual(bodyDisconn.database, "disconnected");
      assert.strictEqual(bodyDisconn.databaseReady, false);
      assert.strictEqual(bodyDisconn.migrationState, "unknown");
      assert.strictEqual(bodyDisconn.migrationsApplied, null);
      stopBackgroundReconnect();
      console.log("[PASS] /api/health reports migrationsApplied=null and database_unreachable when DB is down.");

      // 5b. Connected but unmigrated -> 503, status="unmigrated", migrationsApplied=0
      let callIdx = 0;
      (prisma as any).$queryRaw = async () => {
        callIdx += 1;
        if (callIdx === 1) return [{ "?column?": 1 }];
        return []; // no tables
      };
      const resUnmig = await fetch(`${baseUrl}/api/health`);
      const bodyUnmig: any = await resUnmig.json();
      assert.strictEqual(resUnmig.status, 503);
      assert.strictEqual(bodyUnmig.status, "unmigrated");
      assert.strictEqual(bodyUnmig.statusReason, "schema_unmigrated");
      assert.strictEqual(bodyUnmig.database, "connected");
      assert.strictEqual(bodyUnmig.databaseReady, false);
      assert.strictEqual(bodyUnmig.migrationState, "unmigrated");
      assert.strictEqual(bodyUnmig.migrationsApplied, 0);
      console.log("[PASS] /api/health distinguishes connected-unmigrated state from connectivity failure.");

      // 5c. Connected & 17 migrations applied -> 200, status="healthy", migrationsApplied=17
      let okIdx = 0;
      (prisma as any).$queryRaw = async () => {
        okIdx += 1;
        if (okIdx === 1) return [{ "?column?": 1 }];
        if (okIdx === 2) {
          return [
            { table_name: "users" },
            { table_name: "documents" },
            { table_name: "refresh_tokens" },
            { table_name: "_prisma_migrations" },
          ];
        }
        return Array.from({ length: 17 }, (_, i) => ({ migration_name: `m_${i + 1}` }));
      };
      const resHealthy = await fetch(`${baseUrl}/api/health`);
      const bodyHealthy: any = await resHealthy.json();
      assert.strictEqual(resHealthy.status, 200);
      assert.strictEqual(bodyHealthy.status, "healthy");
      assert.strictEqual(bodyHealthy.statusReason, "ok");
      assert.strictEqual(bodyHealthy.database, "connected");
      assert.strictEqual(bodyHealthy.databaseReady, true);
      assert.strictEqual(bodyHealthy.migrationState, "verified");
      assert.strictEqual(bodyHealthy.migrationsApplied, 17);
      console.log("[PASS] /api/health returns 200 healthy with 17 migrations when connected and ready.");
    } finally {
      stopBackgroundReconnect();
      await new Promise<void>((resolve) => server.close(() => resolve()));
    }
  } finally {
    stopBackgroundReconnect();
    (prisma as any).$connect = origConnect;
    (prisma as any).$disconnect = origDisconnect;
    (prisma as any).$queryRaw = origQueryRaw;
  }

  console.log("=== All Database Resilience & Health Check Tests Passed ===");
}

runTests().catch((err) => {
  console.error("Test failed:", err);
  process.exit(1);
});
