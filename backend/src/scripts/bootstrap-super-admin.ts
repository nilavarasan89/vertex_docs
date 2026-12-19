
import { prisma } from "../lib/prisma";
import { hashPassword } from "../utils/password";
import { AdminAuditService } from "../services/admin-audit.service";

function parseArg(flag: string): string | undefined {
  const idx = process.argv.indexOf(flag);

  if (idx !== -1 && idx + 1 < process.argv.length) {
    return process.argv[idx + 1];
  }

  return undefined;
}

/**
 * Secure server-side Super Admin bootstrap procedure.
 *
 * Usage:
 *   npm run bootstrap:super-admin -- --email admin@example.com
 *   npm run bootstrap:super-admin -- --email admin@example.com --id <account-uuid>
 *
 * Or via environment variables:
 *   BOOTSTRAP_ADMIN_EMAIL=admin@example.com npm run bootstrap:super-admin
 *
 * Security rules:
 * - Never hardcodes any password or secret.
 * - Rejects ambiguous case-insensitive email matches unless --id verifies the exact account.
 * - Promotes an existing registered user without changing their password.
 * - Never automatically renames an existing account.
 * - Only creates a new account if BOOTSTRAP_ADMIN_PASSWORD
 *   (minimum 8 characters) is explicitly provided.
 */
export interface BootstrapSuperAdminDeps {
  db?: Pick<typeof prisma, "user">;
  auditLog?: typeof AdminAuditService.log;
  hash?: typeof hashPassword;
}

export async function bootstrapSuperAdmin(
  options: {
    rawEmail?: string;
    targetId?: string;
    bootstrapPassword?: string;
    fullName?: string;
  },
  deps: BootstrapSuperAdminDeps = {}
): Promise<{ mode: "PROMOTE_EXISTING" | "CREATE_INITIAL"; id: string; email: string }> {
  const db = deps.db ?? prisma;
  const logAudit = deps.auditLog ?? AdminAuditService.log.bind(AdminAuditService);
  const hash = deps.hash ?? hashPassword;

  const email = (options.rawEmail || "").trim().toLowerCase();
  const targetId = (options.targetId || "").trim() || undefined;

  if (!email || !email.includes("@")) {
    throw new Error(
      "Usage: npm run bootstrap:super-admin -- --email <registered-email> [--id <user-id>]"
    );
  }

  let existing: {
    id: string;
    email: string;
    role: string;
    isActive: boolean;
    passwordHash: string | null;
  } | null = null;

  if (targetId) {
    const byId = await db.user.findUnique({
      where: { id: targetId },
      select: {
        id: true,
        email: true,
        role: true,
        isActive: true,
        passwordHash: true,
      },
    });
    if (!byId) {
      throw new Error(`[Bootstrap] No account found for --id '${targetId}'.`);
    }
    if (byId.email.trim().toLowerCase() !== email) {
      throw new Error(
        `[Bootstrap] Account --id '${targetId}' does not match email '${email}'. No account was modified.`
      );
    }
    existing = byId;
  } else {
    // Find ALL case-insensitive matches.
    // findFirst() must not be used because it can silently select
    // one account when multiple accounts match.
    const matchingUsers = await db.user.findMany({
      where: {
        email: {
          equals: email,
          mode: "insensitive",
        },
      },
      select: {
        id: true,
        email: true,
        role: true,
        isActive: true,
        passwordHash: true,
      },
    });

    // Reject ambiguous matches before modifying any account.
    if (matchingUsers.length > 1) {
      const candidateIds = matchingUsers.map((u) => u.id).join(", ");
      throw new Error(
        `[Bootstrap] Multiple accounts match '${email}' ` +
          `(case-insensitive, ids: ${candidateIds}). No account was modified. ` +
          "Resolve the duplicate accounts or re-run with --id <verified-account-id>."
      );
    }

    existing = matchingUsers[0] ?? null;
  }

  // --------------------------------------------------
  // CASE 1: Promote an existing registered user
  // --------------------------------------------------

  if (existing) {
    const previousRole = existing.role;
    const bootstrapPassword = options.bootstrapPassword || "";

    const updateData: {
      role: string;
      isActive: boolean;
      passwordHash?: string;
    } = {
      role: "SUPER_ADMIN",
      isActive: true,
    };

    // Only assign a password when the account has no password hash.
    if (!existing.passwordHash) {
      if (bootstrapPassword.length < 8) {
        throw new Error(
          `[Bootstrap] Account '${existing.email}' has no password hash ` +
            "(e.g. Google-only registration).\n" +
            "Set BOOTSTRAP_ADMIN_PASSWORD (minimum 8 characters) " +
            "when promoting this account."
        );
      }

      updateData.passwordHash = await hash(bootstrapPassword);
    }

    // Promote the account using its immutable database ID.
    await db.user.update({
      where: {
        id: existing.id,
      },
      data: updateData,
    });

    // Record the administrative action.
    await logAudit({
      actorId: existing.id,
      actorEmail: existing.email,
      actorRole: "SUPER_ADMIN",
      action: "SUPER_ADMIN_BOOTSTRAPPED",
      targetType: "USER",
      targetId: existing.id,
      result: "SUCCESS",
      metadata: {
        previousRole,
        newRole: "SUPER_ADMIN",
        mode: "PROMOTE_EXISTING",
      },
    });

    console.log(
      `[Bootstrap] Promoted existing user ${existing.email} ` +
        `(${existing.id}) from ${previousRole} to SUPER_ADMIN.`
    );

    return { mode: "PROMOTE_EXISTING", id: existing.id, email: existing.email };
  }

  // --------------------------------------------------
  // CASE 2: Create a new Super Administrator account
  // --------------------------------------------------

  const initialPassword = options.bootstrapPassword || "";

  if (initialPassword.length < 8) {
    throw new Error(
      `[Bootstrap] User '${email}' does not exist yet.\n` +
        "Register the account through the standard JM Vertex Docs " +
        "sign-up flow first, then retry, or provide " +
        "BOOTSTRAP_ADMIN_PASSWORD (minimum 8 characters) " +
        "for initial creation."
    );
  }

  const passwordHash = await hash(initialPassword);
  const fullName = options.fullName || "Super Administrator";
  const now = new Date();

  const created = await db.user.create({
    data: {
      email,
      passwordHash,
      fullName,
      role: "SUPER_ADMIN",
      isActive: true,
      termsAcceptedAt: now,
      termsVersion: "1.0.0",
      privacyNoticeAckAt: now,
      privacyPolicyVersion: "1.0.0",
    },
    select: {
      id: true,
      email: true,
      role: true,
    },
  });

  // Record the initial administrator creation.
  await logAudit({
    actorId: created.id,
    actorEmail: created.email,
    actorRole: "SUPER_ADMIN",
    action: "SUPER_ADMIN_BOOTSTRAPPED",
    targetType: "USER",
    targetId: created.id,
    result: "SUCCESS",
    metadata: {
      newRole: "SUPER_ADMIN",
      mode: "CREATE_INITIAL",
    },
  });

  console.log(
    `[Bootstrap] Created initial SUPER_ADMIN account for ` +
      `${created.email} (${created.id}).`
  );

  return { mode: "CREATE_INITIAL", id: created.id, email: created.email };
}

async function main(): Promise<void> {
  await bootstrapSuperAdmin({
    rawEmail: parseArg("--email") || process.env.BOOTSTRAP_ADMIN_EMAIL || "",
    targetId: parseArg("--id") || process.env.BOOTSTRAP_ADMIN_ID || "",
    bootstrapPassword: process.env.BOOTSTRAP_ADMIN_PASSWORD || "",
    fullName:
      parseArg("--name") ||
      process.env.BOOTSTRAP_ADMIN_NAME ||
      "Super Administrator",
  });
}

// --------------------------------------------------
// Application entry point and database cleanup
// --------------------------------------------------

if (require.main === module) {
  main()
    .catch((err) => {
      console.error("[Bootstrap] Error:", err?.message || err);
      process.exitCode = 1;
    })
    .finally(async () => {
      await prisma.$disconnect();
    });
}
