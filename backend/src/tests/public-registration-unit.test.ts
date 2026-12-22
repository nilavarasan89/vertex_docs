import assert from "node:assert/strict";
import { env } from "../config/environment";
import { registerSchema } from "../schemas/auth.schema";
import { AuthService } from "../services/auth.service";
import { PresenceService } from "../services/presence.service";
import { prisma } from "../lib/prisma";

async function run() {
  // 1. Default ALLOW_PUBLIC_REGISTRATION is true
  if (!process.env.ALLOW_PUBLIC_REGISTRATION) {
    assert.equal(env.ALLOW_PUBLIC_REGISTRATION, true);
  }

  // 2. registerSchema strips elevated role/permission fields
  const parsed = registerSchema.parse({
    email: "  NewPublicUser@Example.com ",
    password: "StrongPassword123!",
    fullName: "Public User",
    termsAccepted: true,
    privacyNoticeAcknowledged: true,
    role: "SUPER_ADMIN",
    useCustomPermissions: true,
    customPermissions: ["ALL"],
  }) as Record<string, unknown>;
  assert.equal(parsed.email, "newpublicuser@example.com");
  assert.equal("role" in parsed, false, "role must be stripped by Zod");
  assert.equal("useCustomPermissions" in parsed, false, "custom permission flags must be stripped");

  // 3. Public registration works in production mode without legal/staging approval flags
  const origNodeEnv = env.NODE_ENV;
  const origLegal = env.LEGAL_DOCUMENTS_APPROVED;
  const origPublic = env.ALLOW_PUBLIC_REGISTRATION;
  const origStaging = env.ALLOW_STAGING_REGISTRATION;
  const origAllowlist = env.STAGING_ALLOWED_EMAILS;

  const origFindUnique = prisma.user.findUnique;
  const origUserCreate = prisma.user.create;
  const origConsentCreateMany = prisma.consentAuditLog.createMany;
  const origRefreshCreate = prisma.refreshToken.create;
  const origHeartbeat = PresenceService.recordHeartbeat;

  try {
    (env as any).NODE_ENV = "production";
    (env as any).LEGAL_DOCUMENTS_APPROVED = false;
    (env as any).ALLOW_PUBLIC_REGISTRATION = true;
    (env as any).ALLOW_STAGING_REGISTRATION = false;
    (env as any).STAGING_ALLOWED_EMAILS = "";

    let createdUserData: any = null;
    (prisma.user as any).findUnique = async () => null;
    (prisma.user as any).create = async ({ data }: any) => {
      createdUserData = data;
      return {
        id: "user-public-1",
        email: data.email,
        fullName: data.fullName,
        role: "USER",
        storagePlan: "FREE",
        subscriptionStatus: "FREE",
        subscriptionExpiresAt: null,
        termsAcceptedAt: data.termsAcceptedAt,
        termsVersion: data.termsVersion,
        privacyNoticeAckAt: data.privacyNoticeAckAt,
        privacyPolicyVersion: data.privacyPolicyVersion,
        cloudAiConsent: data.cloudAiConsent,
        marketingOptIn: data.marketingOptIn,
        createdAt: new Date(),
      };
    };
    (prisma.consentAuditLog as any).createMany = async () => ({ count: 2 });
    (prisma.refreshToken as any).create = async () => ({ id: "rt-1" });
    PresenceService.recordHeartbeat = async () => ({ status: "ONLINE", lastSeenAt: new Date() } as any);

    const res = await AuthService.register({
      email: "publicuser@example.com",
      password: "Password123!",
      fullName: "Public User",
      termsAccepted: true,
      privacyNoticeAcknowledged: true,
      termsVersion: "1.0.0-draft",
      privacyPolicyVersion: "1.0.0-draft",
      cloudAiConsent: false,
      marketingOptIn: false,
    });

    assert.equal(res.user.role, "USER");
    assert.ok(res.accessToken && res.refreshToken, "Expected JWT tokens on public signup");
    assert.equal(createdUserData.role, undefined, "User creation relies on DB USER default");

    // 4. Explicit opt-out via ALLOW_PUBLIC_REGISTRATION=false disables signup with 503
    (env as any).ALLOW_PUBLIC_REGISTRATION = false;
    await assert.rejects(
      () =>
        AuthService.register({
          email: "blocked@example.com",
          password: "Password123!",
          termsAccepted: true,
          privacyNoticeAcknowledged: true,
          termsVersion: "1.0.0-draft",
          privacyPolicyVersion: "1.0.0-draft",
          cloudAiConsent: false,
          marketingOptIn: false,
        }),
      (err: any) => err?.statusCode === 503 && err?.errorType === "ServiceUnavailable"
    );
  } finally {
    (env as any).NODE_ENV = origNodeEnv;
    (env as any).LEGAL_DOCUMENTS_APPROVED = origLegal;
    (env as any).ALLOW_PUBLIC_REGISTRATION = origPublic;
    (env as any).ALLOW_STAGING_REGISTRATION = origStaging;
    (env as any).STAGING_ALLOWED_EMAILS = origAllowlist;
    (prisma.user as any).findUnique = origFindUnique;
    (prisma.user as any).create = origUserCreate;
    (prisma.consentAuditLog as any).createMany = origConsentCreateMany;
    (prisma.refreshToken as any).create = origRefreshCreate;
    PresenceService.recordHeartbeat = origHeartbeat;
  }

  console.log("ALL PUBLIC REGISTRATION UNIT TESTS PASSED (4/4)");
}

run().catch((err) => {
  console.error("Public registration test failed:", err);
  process.exit(1);
});
