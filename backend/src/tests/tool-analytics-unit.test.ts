import {
  ALL_ADMIN_PERMISSIONS,
  resolveEffectivePermissions,
} from "../config/admin-rbac";
import { requirePermission, requireRole } from "../middlewares/role.middleware";
import { buildPooledDatasourceUrl, prisma } from "../lib/prisma";
import {
  normalizeToolDescriptor,
  sanitizeActivityMetadata,
  ToolActivityService,
} from "../services/tool-activity.service";
import {
  aggregateToolMetrics,
  buildTimeSeriesBuckets,
  parseAnalyticsDateRange,
} from "../services/tool-analytics.service";

function assert(condition: unknown, message: string): void {
  if (!condition) {
    throw new Error(`Assertion failed: ${message}`);
  }
}

function mockRes() {
  const state: { statusCode: number; body: any } = { statusCode: 200, body: null };
  const res: any = {
    status(code: number) {
      state.statusCode = code;
      return res;
    },
    json(payload: any) {
      state.body = payload;
      return res;
    },
  };
  return { res, state };
}

async function runTests() {
  console.log("=========================================================");
  console.log("  JM Vertex Docs — Tool Activity & Analytics Unit Tests");
  console.log("=========================================================\n");

  let passed = 0;
  const check = async (name: string, fn: () => Promise<void> | void) => {
    await fn();
    passed++;
    console.log(`  [PASS] ${name}`);
  };

  await check("1. normalizeToolDescriptor canonicalizes known tool IDs and names", () => {
    const a = normalizeToolDescriptor("pdf_compress", "compress pdf");
    assert(a.toolId === "compress-pdf" && a.toolName === "PDF Compress", "Expected canonical PDF Compress");

    const b = normalizeToolDescriptor("ai-summarize", "AI PDF Summary");
    assert(b.toolId === "ai-tools" && b.toolName === "AI Tools", "Expected canonical AI Tools");

    const c = normalizeToolDescriptor("custom-ocr-flow", "Custom OCR Flow");
    assert(c.toolId === "custom-ocr-flow" && c.toolName === "Custom OCR Flow", "Expected fallback normalization");
  });

  await check("2. sanitizeActivityMetadata strips document content and filenames", () => {
    const safe = sanitizeActivityMetadata({
      mode: "editable",
      fileCount: 3,
      processingDurationSeconds: 14,
      documentText: "CONFIDENTIAL CONTRACT TEXT",
      fileName: "secret_tax_return.pdf",
      password: "do_not_store",
    });
    assert(safe !== undefined, "Expected non-empty safe metadata");
    assert(safe!.mode === "editable", "mode should be retained");
    assert(safe!.fileCount === 3, "fileCount should be retained");
    assert(safe!.processingDurationSeconds === 14, "processingDurationSeconds should be retained");
    assert(!("documentText" in safe!), "documentText must be stripped");
    assert(!("fileName" in safe!), "fileName must be stripped");
    assert(!("password" in safe!), "password must be stripped");
  });

  await check("3. parseAnalyticsDateRange handles all presets and custom inclusive UTC ranges", () => {
    const fixedNow = new Date("2026-12-14T15:30:00.000Z");

    const today = parseAnalyticsDateRange({ preset: "today", now: fixedNow });
    assert(today.preset === "today", "today preset");
    assert(today.start.toISOString() === "2026-12-14T00:00:00.000Z", "today UTC start");

    const yesterday = parseAnalyticsDateRange({ preset: "yesterday", now: fixedNow });
    assert(yesterday.start.toISOString() === "2026-12-13T00:00:00.000Z", "yesterday start");
    assert(yesterday.end.toISOString() === "2026-12-13T23:59:59.999Z", "yesterday end");

    const custom = parseAnalyticsDateRange({
      preset: "custom",
      startDate: "2026-12-01",
      endDate: "2026-12-10",
    });
    assert(custom.preset === "custom", "custom preset");
    assert(custom.end.toISOString() === "2026-12-10T23:59:59.999Z", "inclusive custom end day");

    let threwReversed = false;
    try {
      parseAnalyticsDateRange({
        preset: "custom",
        startDate: "2026-12-12",
        endDate: "2026-12-01",
      });
    } catch {
      threwReversed = true;
    }
    assert(threwReversed, "Reversed custom range must throw AppError");
  });

  await check("4. aggregateToolMetrics computes totals, shares, ranks, and period comparison", () => {
    const t0 = new Date("2026-12-10T10:00:00Z");
    const current = [
      { userId: "u1", toolId: "compress-pdf", toolName: "PDF Compress", durationSeconds: 120, status: "COMPLETED", startedAt: t0 },
      { userId: "u1", toolId: "compress-pdf", toolName: "PDF Compress", durationSeconds: 60, status: "COMPLETED", startedAt: t0 },
      { userId: "u2", toolId: "compress-pdf", toolName: "PDF Compress", durationSeconds: 90, status: "FAILED", startedAt: t0 },
      { userId: "u2", toolId: "merge-pdf", toolName: "PDF Merge", durationSeconds: 30, status: "COMPLETED", startedAt: t0 },
    ];
    const previous = [
      { userId: "u1", toolId: "compress-pdf", toolName: "PDF Compress", durationSeconds: 50, status: "COMPLETED", startedAt: t0 },
      { userId: "u2", toolId: "compress-pdf", toolName: "PDF Compress", durationSeconds: 50, status: "COMPLETED", startedAt: t0 },
    ];

    const agg = aggregateToolMetrics(current, previous);
    assert(agg.totalSessions === 4, `Expected 4 sessions, got ${agg.totalSessions}`);
    assert(agg.totalDurationSeconds === 300, `Expected 300s duration, got ${agg.totalDurationSeconds}`);
    assert(agg.items[0].toolName === "PDF Compress", "Most used must be PDF Compress");
    assert(agg.items[0].uniqueUsersCount === 2, `Expected 2 unique users for PDF Compress, got ${agg.items[0].uniqueUsersCount}`);
    assert(typeof agg.items[0].lastUsedAt === "string" && agg.items[0].lastUsedAt.length > 0, "Expected lastUsedAt ISO string");
    assert(agg.items[0].sharePercent === 75, `Expected 75%, got ${agg.items[0].sharePercent}`);
    assert(agg.items[0].avgDurationSeconds === 90, "Expected 90s avg duration");
    assert(agg.items[0].changePercent === 50, `Expected +50% vs prev, got ${agg.items[0].changePercent}`);
    assert(agg.items[1].toolName === "PDF Merge", "2nd tool must be PDF Merge");
    assert(agg.items[1].uniqueUsersCount === 1, "Expected 1 unique user for PDF Merge");
    assert(agg.items[1].changePercent === null, "No prior baseline -> null changePercent");

    const emptyAgg = aggregateToolMetrics([], []);
    assert(emptyAgg.totalSessions === 0 && emptyAgg.items.length === 0, "Empty period returns zero counts");
  });

  await check("5. buildTimeSeriesBuckets builds daily & monthly chronological series", () => {
    const res = buildTimeSeriesBuckets([
      { userId: "u1", toolId: "a", toolName: "A", durationSeconds: 45, status: "COMPLETED", startedAt: new Date("2026-12-02T08:00:00Z") },
      { userId: "u2", toolId: "a", toolName: "A", durationSeconds: 15, status: "COMPLETED", startedAt: new Date("2026-12-02T09:00:00Z") },
      { userId: "u1", toolId: "b", toolName: "B", durationSeconds: 30, status: "COMPLETED", startedAt: new Date("2026-11-28T08:00:00Z") },
    ]);
    assert(res.dailyTrends.length === 2, "Expected 2 daily buckets");
    assert(res.dailyTrends[0].date === "2026-11-28" && res.dailyTrends[1].date === "2026-12-02", "Chronological order");
    assert(res.dailyTrends[1].sessions === 2 && res.dailyTrends[1].durationSeconds === 60, "Aggregated daily totals");
    assert(res.monthlyTrends.length === 2, "Expected 2 monthly buckets (2026-11, 2026-12)");
  });

  await check("6. ToolActivityService enforces deduplication, ownership, and idle-time exclusion", async () => {
    const originalDelegate = (prisma as any).toolUsageSession;
    const rows = new Map<string, any>();
    let idSeq = 1;

    (prisma as any).toolUsageSession = {
      findUnique: async ({ where }: any) => rows.get(where.sessionId) ?? null,
      create: async ({ data }: any) => {
        const rec = { id: `row_${idSeq++}`, ...data };
        rows.set(data.sessionId, rec);
        return rec;
      },
      update: async ({ where, data }: any) => {
        for (const [k, v] of rows.entries()) {
          if (v.id === where.id) {
            const updated = { ...v, ...data };
            rows.set(k, updated);
            return updated;
          }
        }
        return null;
      },
      findMany: async () => Array.from(rows.values()).filter((r) => r.status === "ACTIVE"),
      updateMany: async ({ where, data }: any) => {
        let count = 0;
        for (const [k, v] of rows.entries()) {
          if (v.id === where.id && v.status === where.status) {
            rows.set(k, { ...v, ...data });
            count++;
          }
        }
        return { count };
      },
    };

    try {
      const s1 = await ToolActivityService.startSession("user_a", {
        sessionId: "sess_1",
        toolId: "merge-pdf",
        toolName: "PDF Merge",
      });
      assert(!s1.deduplicated, "First start creates session");

      const dup = await ToolActivityService.startSession("user_a", {
        sessionId: "sess_1",
        toolId: "merge-pdf",
        toolName: "PDF Merge",
      });
      assert(dup.deduplicated, "Repeated start must deduplicate");

      let crossUserBlocked = false;
      try {
        await ToolActivityService.startSession("user_b", {
          sessionId: "sess_1",
          toolId: "merge-pdf",
          toolName: "PDF Merge",
        });
      } catch (e: any) {
        crossUserBlocked = e?.statusCode === 409;
      }
      assert(crossUserBlocked, "Different user reusing same sessionId must be rejected");

      // Simulate time passed during background idle (active: false)
      const stored = rows.get("sess_1");
      stored.startedAt = new Date(Date.now() - 40_000);
      stored.lastHeartbeatAt = new Date(Date.now() - 35_000);

      const idleHb = await ToolActivityService.heartbeatSession("user_a", "sess_1", { active: false });
      assert(idleHb.session.durationSeconds === 0, "Idle heartbeat must credit 0 active seconds");

      // Simulate active work delta then end
      idleHb.session.lastHeartbeatAt = new Date(Date.now() - 12_000);
      const ended = await ToolActivityService.endSession("user_a", "sess_1", { status: "COMPLETED" });
      assert(!ended.deduplicated, "First end completes session");
      assert(ended.session.durationSeconds >= 10 && ended.session.durationSeconds <= 15, "Only active delta counted");
      assert(ended.session.status === "COMPLETED", "Status set to COMPLETED");

      const secondEnd = await ToolActivityService.endSession("user_a", "sess_1", { status: "FAILED" });
      assert(secondEnd.deduplicated && secondEnd.session.status === "COMPLETED", "Second end must be idempotent");
    } finally {
      (prisma as any).toolUsageSession = originalDelegate;
    }
  });

  await check("7. RBAC protects admin analytics routes from USER and restricted admins", () => {
    const roleMw = requireRole("ADMIN", "SUPER_ADMIN");
    const permUsers = requirePermission("USERS_VIEW");
    const permDash = requirePermission("DASHBOARD_VIEW");

    // USER rejected with 403
    const userRes = mockRes();
    let userAllowed = false;
    roleMw(
      {
        user: { id: "u1", email: "user@test.com", role: "USER", effectivePermissions: [] },
        originalUrl: "/api/admin/analytics/overview",
        method: "GET",
        get: () => "test-agent",
      } as any,
      userRes.res,
      () => {
        userAllowed = true;
      }
    );
    assert(!userAllowed && userRes.state.statusCode === 403, "USER denied on /analytics/*");

    // FINANCE_ADMIN has DASHBOARD_VIEW but NOT USERS_VIEW
    const finDashPerms = resolveEffectivePermissions("FINANCE_ADMIN", false, []);
    let finDashAllowed = false;
    permDash(
      {
        user: {
          id: "f1",
          email: "fin@test.com",
          role: "FINANCE_ADMIN",
          effectivePermissions: finDashPerms,
        },
        originalUrl: "/api/admin/analytics/overview",
        method: "GET",
        get: () => "test-agent",
      } as any,
      mockRes().res,
      (err: any) => {
        if (!err) finDashAllowed = true;
      }
    );
    assert(finDashAllowed, "FINANCE_ADMIN allowed on DASHBOARD_VIEW");

    let finUsersAllowed = false;
    const finUsersRes = mockRes();
    permUsers(
      {
        user: {
          id: "f1",
          email: "fin@test.com",
          role: "FINANCE_ADMIN",
          effectivePermissions: finDashPerms,
        },
        originalUrl: "/api/admin/analytics/users",
        method: "GET",
        get: () => "test-agent",
      } as any,
      finUsersRes.res,
      () => {
        finUsersAllowed = true;
      }
    );
    assert(!finUsersAllowed && finUsersRes.state.statusCode === 403, "FINANCE_ADMIN denied on USERS_VIEW");

    // SUPER_ADMIN allowed everywhere
    let saAllowed = false;
    permUsers(
      {
        user: {
          id: "sa1",
          email: "sa@test.com",
          role: "SUPER_ADMIN",
          effectivePermissions: [...ALL_ADMIN_PERMISSIONS],
        },
        originalUrl: "/api/admin/analytics/users/u1",
        method: "GET",
        get: () => "test-agent",
      } as any,
      mockRes().res,
      (err: any) => {
        if (!err) saAllowed = true;
      }
    );
    assert(saAllowed, "SUPER_ADMIN allowed on /analytics/users/:userId");
  });

  await check("8. Two-account end-to-end simulation: USER runs tools, SUPER_ADMIN reviews metrics", async () => {
    const originalDelegate = (prisma as any).toolUsageSession;
    const rows = new Map<string, any>();
    let seq = 1;

    (prisma as any).toolUsageSession = {
      findUnique: async ({ where }: any) => rows.get(where.sessionId) ?? null,
      create: async ({ data }: any) => {
        const rec = { id: `e2e_${seq++}`, ...data };
        rows.set(data.sessionId, rec);
        return rec;
      },
      update: async ({ where, data }: any) => {
        for (const [k, v] of rows.entries()) {
          if (v.id === where.id) {
            const updated = { ...v, ...data };
            rows.set(k, updated);
            return updated;
          }
        }
        return null;
      },
      findMany: async () => [],
      updateMany: async () => ({ count: 0 }),
    };

    try {
      const operations = [
        { user: "normal_user_1", toolId: "compress-pdf", toolName: "PDF Compress", secs: 45 },
        { user: "normal_user_1", toolId: "merge-pdf", toolName: "PDF Merge", secs: 30 },
        { user: "normal_user_1", toolId: "ai-summarize", toolName: "AI Tools", secs: 25 },
        { user: "normal_user_1", toolId: "pdf-to-word", toolName: "PDF to Word", secs: 60 },
        { user: "super_admin_1", toolId: "compress-pdf", toolName: "PDF Compress", secs: 20 },
      ];

      for (let i = 0; i < operations.length; i++) {
        const op = operations[i];
        const sid = `e2e_sess_${i}`;
        const started = await ToolActivityService.startSession(op.user, {
          sessionId: sid,
          toolId: op.toolId,
          toolName: op.toolName,
          status: "STARTED",
        });
        assert(started.session.status === "STARTED", "STARTED status preserved");
        started.session.lastHeartbeatAt = new Date(Date.now() - op.secs * 1000);
        started.session.startedAt = new Date(Date.now() - op.secs * 1000);
        await ToolActivityService.endSession(op.user, sid, {
          status: "COMPLETED",
          metadata: { processingDurationSeconds: op.secs },
        });
      }

      const agg = aggregateToolMetrics(
        Array.from(rows.values()).map((r) => ({
          userId: r.userId,
          toolId: r.toolId,
          toolName: r.toolName,
          durationSeconds: r.durationSeconds,
          status: r.status,
          startedAt: r.startedAt,
        }))
      );
      assert(agg.totalSessions === 5, `Expected 5 recorded sessions, got ${agg.totalSessions}`);
      assert(agg.items[0].toolName === "PDF Compress" && agg.items[0].uniqueUsersCount === 2, "Top tool PDF Compress by 2 users");
      assert(agg.items.slice(0, 5).length === 4, "4 distinct tools ranked cleanly");
    } finally {
      (prisma as any).toolUsageSession = originalDelegate;
    }
  });

  await check("9. buildPooledDatasourceUrl bounds connection_limit for Supabase pool_size=15", () => {
    const pooled = buildPooledDatasourceUrl("postgresql://user:pass@host.pooler.supabase.com:5432/postgres");
    assert(pooled !== undefined, "Pooled URL generated");
    assert(pooled!.includes("connection_limit=3"), `Expected connection_limit=3 in ${pooled}`);
    assert(pooled!.includes("pool_timeout=20"), `Expected pool_timeout=20 in ${pooled}`);

    const explicit = buildPooledDatasourceUrl("postgresql://user:pass@host:5432/db?connection_limit=4&pool_timeout=10");
    assert(explicit!.includes("connection_limit=4"), "Respect explicit connection_limit");
  });

  console.log(`\nSUMMARY: ${passed} passed, 0 failed\n`);
}

runTests().catch((err) => {
  console.error("Test suite failed:", err);
  process.exit(1);
});
