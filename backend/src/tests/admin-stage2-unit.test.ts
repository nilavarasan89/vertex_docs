import {
  ALL_ADMIN_PERMISSIONS,
  ASSIGNABLE_ROLES,
  ROLE_PERMISSION_MATRIX,
  normalizeAdminRole,
  resolveEffectivePermissions,
  validateRestrictedPermissions,
} from "../config/admin-rbac";
import { SseTicketRecord, SseTicketService, SseTicketStore } from "../services/sse-ticket.service";
import { requireAdmin, requirePermission, requireRole, requireSuperAdmin } from "../middlewares/role.middleware";
import { AdminDomainEvent, adminEventsBus } from "../services/admin-events.service";
import { AdminService } from "../services/admin.service";
import { AdminAuditService } from "../services/admin-audit.service";
import { prisma } from "../lib/prisma";
import { bootstrapSuperAdmin } from "../scripts/bootstrap-super-admin";
import { PdfSecurityService } from "../services/pdf-security.service";
import { PDFDocument } from "pdf-lib";

class MockSharedSseTicketStore implements SseTicketStore {
  public readonly rows = new Map<string, { record: SseTicketRecord; expiresAtMs: number }>();

  async purgeExpired(): Promise<void> {
    const now = Date.now();
    for (const [hash, entry] of this.rows.entries()) {
      if (now >= entry.expiresAtMs) this.rows.delete(hash);
    }
  }

  async insertTicket(
    _id: string,
    ticketHash: string,
    record: SseTicketRecord,
    ttlSeconds: number
  ): Promise<void> {
    this.rows.set(ticketHash, {
      record,
      expiresAtMs: Date.now() + ttlSeconds * 1000,
    });
  }

  async consumeByHash(ticketHash: string): Promise<SseTicketRecord | null> {
    const entry = this.rows.get(ticketHash);
    this.rows.delete(ticketHash);
    if (!entry || Date.now() >= entry.expiresAtMs) return null;
    return entry.record;
  }
}

function assert(condition: boolean, message: string): void {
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

async function runUnitTests() {
  console.log("=========================================================");
  console.log("  JM Vertex Docs — Stage 2 Admin RBAC & SSE Unit Tests");
  console.log("=========================================================\n");

  let passed = 0;
  const check = async (name: string, fn: () => Promise<void> | void) => {
    await fn();
    passed++;
    console.log(`  [PASS] ${name}`);
  };

  await check("1. SUPER_ADMIN retains all permissions and cannot be restricted", () => {
    const perms = resolveEffectivePermissions("SUPER_ADMIN", true, ["DASHBOARD_VIEW"]);
    assert(
      perms.length === ALL_ADMIN_PERMISSIONS.length,
      "SUPER_ADMIN must always retain full permissions"
    );
  });

  await check("2. Custom permissions restrict role baseline and reject exceeding permissions", () => {
    const invalidCheck = validateRestrictedPermissions("SUPPORT_ADMIN", ["PAYMENTS_REFUND"]);
    assert(!invalidCheck.valid, "SUPPORT_ADMIN cannot receive PAYMENTS_REFUND");
    assert(
      invalidCheck.exceedingPermissions.includes("PAYMENTS_REFUND"),
      "Exceeding permission must be reported"
    );

    const unknownCheck = validateRestrictedPermissions("OPERATIONS_ADMIN", ["FAKE_PERM"]);
    assert(!unknownCheck.valid, "Unknown permission must be rejected");
    assert(unknownCheck.invalidPermissions.includes("FAKE_PERM"), "Invalid permission must be reported");

    const validRestricted = resolveEffectivePermissions("OPERATIONS_ADMIN", true, [
      "DASHBOARD_VIEW",
      "USERS_VIEW",
      "PAYMENTS_REFUND", // even if stored in DB, intersection drops exceeding perms
    ]);
    assert(validRestricted.length === 2, "Effective permissions must intersect with role baseline");
    assert(validRestricted.includes("DASHBOARD_VIEW"), "Should include DASHBOARD_VIEW");
    assert(validRestricted.includes("USERS_VIEW"), "Should include USERS_VIEW");
    assert(!validRestricted.includes("PAYMENTS_REFUND" as any), "Must never exceed role baseline");
  });

  await check("3. Middleware blocks normal USER and restricted admins from SUPER_ADMIN routes", () => {
    const normalReq: any = {
      user: { id: "u1", email: "user@test.com", role: "USER", effectivePermissions: [] },
      originalUrl: "/api/admin/admins",
      method: "POST",
      get: () => "test-agent",
    };
    const r1 = mockRes();
    let nextCalled = false;
    requireAdmin(normalReq, r1.res, () => {
      nextCalled = true;
    });
    assert(!nextCalled && r1.state.statusCode === 403, "Normal USER must get 403 on requireAdmin");

    const opsReq: any = {
      user: {
        id: "a1",
        email: "ops@test.com",
        role: "OPERATIONS_ADMIN",
        effectivePermissions: [...ROLE_PERMISSION_MATRIX.OPERATIONS_ADMIN],
      },
      originalUrl: "/api/admin/admins",
      method: "POST",
      get: () => "test-agent",
    };
    const r2 = mockRes();
    nextCalled = false;
    requireSuperAdmin(opsReq, r2.res, () => {
      nextCalled = true;
    });
    assert(!nextCalled && r2.state.statusCode === 403, "OPERATIONS_ADMIN must get 403 on requireSuperAdmin");

    const restrictedOpsReq: any = {
      user: {
        id: "a2",
        email: "ops2@test.com",
        role: "OPERATIONS_ADMIN",
        effectivePermissions: ["DASHBOARD_VIEW", "USERS_VIEW"],
      },
      originalUrl: "/api/admin/users/123/status",
      method: "PATCH",
      get: () => "test-agent",
    };
    const r3 = mockRes();
    nextCalled = false;
    requirePermission("USERS_MANAGE")(restrictedOpsReq, r3.res, () => {
      nextCalled = true;
    });
    assert(!nextCalled && r3.state.statusCode === 403, "Restricted admin must get 403 for ungranted permission");
  });

  const sharedStore = new MockSharedSseTicketStore();
  SseTicketService.setStoreForTesting(sharedStore);

  await check("4. SSE ticket stores SHA-256 hash only, is single-use, and rejects replay", async () => {
    const issued = await SseTicketService.issueTicket({
      userId: "sa1",
      email: "sa@test.com",
      role: "SUPER_ADMIN",
      effectivePermissions: [...ALL_ADMIN_PERMISSIONS],
    });
    assert(issued.ticket.length === 64, "Ticket must be 32-byte hex");
    assert(!sharedStore.rows.has(issued.ticket), "Plaintext ticket must NEVER be stored");
    assert(
      sharedStore.rows.has(SseTicketService.hashTicket(issued.ticket)),
      "SHA-256 hash must be stored"
    );

    // Cross-instance simulation: consume from shared store
    const first = await SseTicketService.consumeTicket(issued.ticket);
    assert(first !== null && first.userId === "sa1", "First consume must succeed");

    const replay = await SseTicketService.consumeTicket(issued.ticket);
    assert(replay === null, "Replay of consumed SSE ticket must be rejected");
  });

  await check("5. Expired SSE ticket is rejected and purged", async () => {
    const issued = await SseTicketService.issueTicket(
      {
        userId: "sa1",
        email: "sa@test.com",
        role: "SUPER_ADMIN",
        effectivePermissions: [...ALL_ADMIN_PERMISSIONS],
      },
      1000
    );
    await new Promise((r) => setTimeout(r, 1050));
    const expired = await SseTicketService.consumeTicket(issued.ticket);
    assert(expired === null, "Expired SSE ticket must be rejected");
  });

  await check("6. Concurrent SSE ticket consumption allows only one winner", async () => {
    const issued = await SseTicketService.issueTicket({
      userId: "sa1",
      email: "sa@test.com",
      role: "SUPER_ADMIN",
      effectivePermissions: [...ALL_ADMIN_PERMISSIONS],
    });
    const results = await Promise.all([
      SseTicketService.consumeTicket(issued.ticket),
      SseTicketService.consumeTicket(issued.ticket),
      SseTicketService.consumeTicket(issued.ticket),
    ]);
    const winners = results.filter((r) => r !== null);
    assert(winners.length === 1, `Exactly 1 concurrent consumer must succeed, got ${winners.length}`);
  });

  await check("7. Database failure handling does not leak ticket data", async () => {
    SseTicketService.setStoreForTesting({
      async purgeExpired() {},
      async insertTicket() {
        throw new Error("DB connection lost");
      },
      async consumeByHash() {
        throw new Error("DB connection lost");
      },
    });

    let threwSafe = false;
    try {
      await SseTicketService.issueTicket({
        userId: "sa1",
        email: "sa@test.com",
        role: "SUPER_ADMIN",
        effectivePermissions: [...ALL_ADMIN_PERMISSIONS],
      });
    } catch (err: any) {
      threwSafe = err?.statusCode === 503 && !String(err?.message).includes("DB connection lost");
    }
    assert(threwSafe, "issueTicket DB failure must throw sanitized 503 AppError");

    const consumed = await SseTicketService.consumeTicket("a".repeat(64));
    assert(consumed === null, "consumeTicket DB failure must return null safely");

    SseTicketService.resetStoreForTesting();
  });

  await check("8. AdminEventsBus supports process-local default and external multi-instance pub/sub adapter", async () => {
    adminEventsBus.setExternalAdapter(null);
    assert(
      adminEventsBus.getBrokerMode() === "process-local-event-emitter+db-snapshot-poll",
      "Default broker mode mismatch"
    );

    const published: AdminDomainEvent[] = [];
    const received: AdminDomainEvent[] = [];
    const listener = (ev: AdminDomainEvent) => received.push(ev);
    adminEventsBus.on("domain-event", listener);
    adminEventsBus.setExternalAdapter({
      mode: "redis-pubsub",
      publish(event) {
        published.push(event);
      },
    });

    assert(adminEventsBus.getBrokerMode() === "redis-pubsub", "Custom broker mode must be reported");
    adminEventsBus.emitDomainEvent("USER_LOGIN");
    adminEventsBus.receiveExternalEvent({
      type: "PRESENCE_CHANGED",
      timestamp: new Date().toISOString(),
    });

    assert(published.length === 1 && published[0].type === "USER_LOGIN", "External adapter must publish local events");
    assert(
      received.some((e) => e.type === "USER_LOGIN") &&
        received.some((e) => e.type === "PRESENCE_CHANGED"),
      "Local and external events must both reach SSE subscribers"
    );

    adminEventsBus.off("domain-event", listener);
    adminEventsBus.setExternalAdapter(null);
  });

  await check("9. requireRole enforces USER vs ADMIN vs SUPER_ADMIN and ASSIGNABLE_ROLES supports ADMIN", () => {
    assert(ASSIGNABLE_ROLES.includes("ADMIN"), "ASSIGNABLE_ROLES must allow ADMIN");
    assert(normalizeAdminRole("ADMIN") === "OPERATIONS_ADMIN", "ADMIN normalizes to OPERATIONS_ADMIN");
    assert(
      resolveEffectivePermissions("ADMIN", false, []).length ===
        ROLE_PERMISSION_MATRIX.OPERATIONS_ADMIN.length,
      "ADMIN resolves standard admin permissions"
    );

    const userReq: any = {
      user: { id: "u1", email: "user@test.com", role: "USER", effectivePermissions: [] },
      originalUrl: "/api/admin/analytics",
      method: "GET",
      get: () => "test-agent",
    };
    const rUser = mockRes();
    let userNext = false;
    requireRole("ADMIN", "SUPER_ADMIN")(userReq, rUser.res, () => {
      userNext = true;
    });
    assert(!userNext && rUser.state.statusCode === 403, "USER must get 403 on requireRole(ADMIN, SUPER_ADMIN)");

    const adminReq: any = {
      user: { id: "a1", email: "admin@test.com", role: "ADMIN", effectivePermissions: [] },
      originalUrl: "/api/admin/users/123/role",
      method: "PATCH",
      get: () => "test-agent",
    };
    const rAdminOnSuper = mockRes();
    let adminSuperNext = false;
    requireRole("SUPER_ADMIN")(adminReq, rAdminOnSuper.res, () => {
      adminSuperNext = true;
    });
    assert(!adminSuperNext && rAdminOnSuper.state.statusCode === 403, "ADMIN must get 403 on SUPER_ADMIN route");

    const rAdminAllowed = mockRes();
    let adminAllowedNext = false;
    requireRole("ADMIN", "SUPER_ADMIN")(adminReq, rAdminAllowed.res, () => {
      adminAllowedNext = true;
    });
    assert(adminAllowedNext, "ADMIN must pass requireRole(ADMIN, SUPER_ADMIN)");
  });

  await check("10. AdminService enforces commit-time actor & last-active SUPER_ADMIN concurrency guard", async () => {
    const origTransaction = (prisma as any).$transaction;
    const origAuditLog = AdminAuditService.log;

    const users = new Map<string, any>([
      [
        "sa_a",
        { id: "sa_a", email: "sa_a@test.com", fullName: "SA A", role: "SUPER_ADMIN", isActive: true, useCustomPermissions: false, customPermissions: [] },
      ],
      [
        "sa_b",
        { id: "sa_b", email: "sa_b@test.com", fullName: "SA B", role: "SUPER_ADMIN", isActive: true, useCustomPermissions: false, customPermissions: [] },
      ],
    ]);

    let txChain = Promise.resolve();
    (prisma as any).$transaction = (fn: (tx: any) => Promise<any>) => {
      const run = txChain.then(async () => {
        const tx = {
          user: {
            findUnique: async ({ where: { id } }: any) => {
              const u = users.get(id);
              return u ? { ...u } : null;
            },
            count: async ({ where }: any) => {
              let c = 0;
              for (const u of users.values()) {
                if (where?.id?.not && u.id === where.id.not) continue;
                if (where?.isActive !== undefined && u.isActive !== where.isActive) continue;
                if (where?.role?.in && !where.role.in.includes(u.role)) continue;
                c++;
              }
              return c;
            },
            update: async ({ where: { id }, data }: any) => {
              const cur = users.get(id);
              const next = { ...cur, ...data };
              users.set(id, next);
              return { ...next };
            },
          },
          refreshToken: {
            updateMany: async () => ({ count: 0 }),
          },
        };
        return await fn(tx);
      });
      txChain = run.catch(() => {});
      return run;
    };
    (AdminAuditService as any).log = async () => {};

    try {
      const actorA = { id: "sa_a", email: "sa_a@test.com", role: "SUPER_ADMIN" };
      const actorB = { id: "sa_b", email: "sa_b@test.com", role: "SUPER_ADMIN" };

      const results = await Promise.allSettled([
        AdminService.updateAdminDetails(actorA, "sa_b", { isActive: false }),
        AdminService.updateAdminDetails(actorB, "sa_a", { isActive: false }),
      ]);

      const fulfilled = results.filter((r) => r.status === "fulfilled");
      const rejected = results.filter((r) => r.status === "rejected");
      assert(fulfilled.length === 1, `Exactly one concurrent deactivation must succeed (got ${fulfilled.length})`);
      assert(rejected.length === 1, `Second concurrent deactivation must fail (got ${rejected.length})`);

      const activeSuperCount = Array.from(users.values()).filter(
        (u) => u.role === "SUPER_ADMIN" && u.isActive
      ).length;
      assert(activeSuperCount === 1, `At least 1 active SUPER_ADMIN must remain (got ${activeSuperCount})`);

      // Attempting to suspend remaining active SUPER_ADMIN via updateUserStatus must also fail
      users.set("sa_c", { id: "sa_c", email: "sa_c@test.com", fullName: "SA C", role: "SUPER_ADMIN", isActive: true });
      users.get("sa_b")!.isActive = false;
      // Now sa_a and sa_c are active; deactivate sa_c first, then sa_c shouldn't be sole remaining etc.
      await AdminService.updateUserStatus({ id: "sa_a", email: "sa_a@test.com", role: "SUPER_ADMIN" }, "sa_c", {
        isActive: false,
      });
      let threwLast = false;
      try {
        await AdminService.updateUserStatus(
          { id: "sa_c", email: "sa_c@test.com", role: "SUPER_ADMIN" },
          "sa_a",
          { isActive: false }
        );
      } catch {
        threwLast = true;
      }
      assert(threwLast, "Inactive or concurrent actor must not deactivate the last active SUPER_ADMIN");
    } finally {
      (prisma as any).$transaction = origTransaction;
      (AdminAuditService as any).log = origAuditLog;
    }
  });

  await check("11. bootstrapSuperAdmin rejects ambiguous case-insensitive emails and supports --id", async () => {
    let updatedId: string | null = null;
    const rows = [
      { id: "uid_1", email: "Lead@Example.com", role: "USER", isActive: true, passwordHash: "hash1" },
      { id: "uid_2", email: "LEAD@example.com", role: "USER", isActive: true, passwordHash: "hash2" },
    ];
    const mockDb: any = {
      user: {
        findMany: async () => rows,
        findUnique: async ({ where: { id } }: any) => rows.find((r) => r.id === id) || null,
        update: async ({ where: { id }, data }: any) => {
          assert(!("email" in data), "Bootstrap must never silently rename existing account email");
          updatedId = id;
          return { id, ...data };
        },
        create: async () => {
          throw new Error("Should not create when rows exist");
        },
      },
    };

    let rejectedAmbiguous = false;
    try {
      await bootstrapSuperAdmin(
        { rawEmail: "lead@example.com" },
        { db: mockDb, auditLog: async () => {} }
      );
    } catch (err: any) {
      rejectedAmbiguous = String(err.message).includes("Multiple accounts match");
    }
    assert(rejectedAmbiguous, "Ambiguous case-insensitive matches must be rejected without mutating DB");
    assert(updatedId === null, "No DB update may run on ambiguous match");

    const res = await bootstrapSuperAdmin(
      { rawEmail: "lead@example.com", targetId: "uid_2" },
      { db: mockDb, auditLog: async () => {} }
    );
    assert(res.mode === "PROMOTE_EXISTING" && updatedId === "uid_2", "Verified --id must promote exact account");
  });

  await check("12. PdfSecurityService rejects invalid certificate buffers and validates PKCS#12 DER framing", async () => {
    const dummyInvalid = Buffer.alloc(64, 0x5a);
    assert(!PdfSecurityService.isValidPkcs12Der(dummyInvalid), "64-byte dummy payload must be rejected");

    const pdfDoc = await PDFDocument.create();
    pdfDoc.addPage([400, 400]);
    const pdfBytes = Buffer.from(await pdfDoc.save());

    let rejectedDummy = false;
    try {
      await PdfSecurityService.signPdf(pdfBytes, {
        type: "digital",
        certificateBuffer: dummyInvalid,
        signerName: "Test User",
      });
    } catch (err: any) {
      rejectedDummy = err?.statusCode === 400;
    }
    assert(rejectedDummy, "signPdf must reject invalid certificate payloads with 400 BadRequest");

    // Minimal valid ASN.1 DER PFX v3 wrapper containing PKCS#7 Data OID (1.2.840.113549.1.7.1)
    const pkcs7Oid = Buffer.from("06092a864886f70d010701", "hex");
    const authSafeBody = Buffer.concat([pkcs7Oid, Buffer.alloc(52, 0x00)]);
    const authSafeSeq = Buffer.concat([Buffer.from([0x30, authSafeBody.length]), authSafeBody]);
    const pfxVersion = Buffer.from("020103", "hex");
    const pfxBody = Buffer.concat([pfxVersion, authSafeSeq]);
    const validPfxHeader = Buffer.concat([Buffer.from([0x30, pfxBody.length]), pfxBody]);
    assert(PdfSecurityService.isValidPkcs12Der(validPfxHeader), "Valid DER PFX v3 container must pass");
  });

  console.log(`\nAll ${passed} Stage 2 unit tests passed!\n`);
}

runUnitTests().catch((err) => {
  console.error("\n[FAIL]", err);
  process.exit(1);
});
