import crypto from "crypto";
import { PaymentService } from "../modules/payments/payment.service";
import { SubscriptionService } from "../services/subscription.service";
import { razorpayConfig } from "../config/razorpay";
import { env } from "../config/environment";
import { prisma } from "../lib/prisma";

function assert(condition: boolean, message: string): void {
  if (!condition) {
    throw new Error(`Assertion failed: ${message}`);
  }
}

async function runPaymentSecurityTests() {
  console.log("=================================================");
  console.log("  Vertex Docs — Payment Security Regression Tests");
  console.log("=================================================\n");

  const origNodeEnv = process.env.NODE_ENV;
  const origBypass = process.env.ALLOW_TEST_PAYMENT_BYPASS;
  const origEnvKeyId = process.env.RAZORPAY_KEY_ID;
  const origEnvKeySecret = process.env.RAZORPAY_KEY_SECRET;
  const origEnvWebhookSecret = process.env.RAZORPAY_WEBHOOK_SECRET;
  const origKeyId = env.RAZORPAY_KEY_ID;
  const origKeySecret = env.RAZORPAY_KEY_SECRET;
  const origWebhookSecret = env.RAZORPAY_WEBHOOK_SECRET;

  const origPayment = { ...prisma.payment };
  const origUser = { ...prisma.user };
  const origSubTx = { ...prisma.subscriptionTransaction };
  const origDocCount = prisma.document.count;
  const origTx = (prisma as any).$transaction;

  const users = new Map<string, any>();
  const payments = new Map<string, any>();

  const testUserId = "user_pay_sec_1";
  const orderId = "order_pay_sec_1";
  const paymentId = "pay_test_sec_1";
  const testSecret = "rzp_test_hmac_secret_1234567890";
  const testWebhookSecret = "rzp_test_webhook_secret_123456";

  users.set(testUserId, {
    id: testUserId,
    email: "paysec@example.com",
    isActive: true,
    storagePlan: "FREE",
    subscriptionStatus: "FREE",
    storageQuotaBytes: BigInt(104857600),
    storageUsedBytes: BigInt(0),
    subscriptionStartDate: null,
    subscriptionEndDate: null,
    subscriptionExpiresAt: null,
    paymentProvider: null,
    paymentReference: null,
  });

  payments.set(orderId, {
    id: "pay_row_1",
    userId: testUserId,
    orderId,
    paymentId: null,
    amount: 4900,
    currency: "INR",
    status: "PENDING",
    planId: "PRO_MONTHLY",
    planName: "Pro Monthly",
    billingCycle: "MONTHLY",
    receipt: "rcpt_1",
    signature: null,
    paymentMethod: null,
    errorMessage: null,
    createdAt: new Date(),
    updatedAt: new Date(),
  });

  (prisma.user as any).findUnique = async ({ where: { id } }: any) => {
    const u = users.get(id);
    return u ? { ...u } : null;
  };
  (prisma.user as any).update = async ({ where: { id }, data }: any) => {
    const cur = users.get(id);
    const next = { ...cur, ...data };
    users.set(id, next);
    return { ...next };
  };
  (prisma.payment as any).findUnique = async ({ where: { orderId: oid } }: any) => {
    const p = payments.get(oid);
    return p ? { ...p } : null;
  };
  (prisma.payment as any).findFirst = async ({ where: { paymentId: pid } }: any) => {
    for (const p of payments.values()) {
      if (p.paymentId === pid) return { ...p };
    }
    return null;
  };
  (prisma.payment as any).update = async ({ where: { id, orderId: oid }, data }: any) => {
    const key =
      oid || Array.from(payments.values()).find((p) => p.id === id)?.orderId;
    const cur = payments.get(key);
    const next = { ...cur, ...data };
    payments.set(key, next);
    return { ...next };
  };
  (prisma.payment as any).updateMany = async ({ where, data }: any) => {
    let count = 0;
    for (const [k, p] of payments.entries()) {
      if (where?.orderId && p.orderId !== where.orderId) continue;
      if (where?.status?.not && p.status === where.status.not) continue;
      if (typeof where?.status === "string" && p.status !== where.status) continue;
      payments.set(k, { ...p, ...data });
      count++;
    }
    return { count };
  };
  (prisma.subscriptionTransaction as any).updateMany = async () => ({ count: 1 });
  (prisma.document as any).count = async () => 0;
  (prisma as any).$transaction = async (ops: Promise<any>[]) => Promise.all(ops);

  let passed = 0;

  try {
    process.env.RAZORPAY_KEY_ID = "rzp_test_key";
    process.env.RAZORPAY_KEY_SECRET = testSecret;
    process.env.RAZORPAY_WEBHOOK_SECRET = testWebhookSecret;
    (env as any).RAZORPAY_KEY_ID = "rzp_test_key";
    (env as any).RAZORPAY_KEY_SECRET = testSecret;
    (env as any).RAZORPAY_WEBHOOK_SECRET = testWebhookSecret;
    process.env.NODE_ENV = "test";
    process.env.ALLOW_TEST_PAYMENT_BYPASS = "false";

    // 1. Invalid payment HMAC signature rejected with 400 and marks FAILED
    {
      let rejected = false;
      try {
        await PaymentService.verifyPayment(testUserId, {
          orderId,
          paymentId,
          signature: "bad_signature_hex",
        });
      } catch (e: any) {
        rejected = e?.statusCode === 400;
      }
      assert(rejected, "Invalid HMAC payment signature must fail with 400");
      assert(payments.get(orderId)!.status === "FAILED", "Payment status must become FAILED");
      passed++;
      console.log("  [PASS] 1. Invalid payment signature rejected (400) and marked FAILED");
    }

    // 2. Valid HMAC payment signature activates PRO_MONTHLY subscription atomically
    {
      payments.get(orderId)!.status = "PENDING";
      const validSig = crypto
        .createHmac("sha256", testSecret)
        .update(`${orderId}|${paymentId}`)
        .digest("hex");

      const res = await PaymentService.verifyPayment(testUserId, {
        orderId,
        paymentId,
        signature: validSig,
      });
      assert(res.success && res.payment.status === "CAPTURED", "Payment must be CAPTURED");
      assert(res.subscription?.status === "ACTIVE", "Subscription must activate");
      assert(res.subscription?.storageQuotaBytes === 5368709120, "Quota must upgrade to 5GB");
      passed++;
      console.log("  [PASS] 2. Valid payment HMAC signature captures payment and activates subscription");
    }

    // 3. Subscription expiry evaluation blocks access once past expiry timestamp
    {
      const user = users.get(testUserId)!;
      const expiredAt = new Date(Date.now() - 60_000);
      user.subscriptionEndDate = expiredAt;
      user.subscriptionExpiresAt = expiredAt;

      const sub = await SubscriptionService.getUserSubscription(testUserId);
      assert(sub.isExpired === true, "Expired subscription must report isExpired=true");
      assert(sub.subscriptionStatus === "EXPIRED", "Active expired subscription transitions to EXPIRED");
      assert(sub.hasCloudAccess === false, "Expired subscription must revoke cloud access");
      passed++;
      console.log("  [PASS] 3. Subscription activation & expiry transition enforced");
    }

    // 4. Webhook signature validation & duplicate payment.captured webhook idempotency
    {
      const orderWh = "order_wh_sec_1";
      const payWh = "pay_wh_sec_1";
      payments.set(orderWh, {
        id: "pay_row_wh",
        userId: testUserId,
        orderId: orderWh,
        paymentId: null,
        amount: 49900,
        currency: "INR",
        status: "PENDING",
        planId: "PRO_YEARLY",
        planName: "Pro Yearly",
        billingCycle: "YEARLY",
        receipt: "rcpt_wh",
        createdAt: new Date(),
        updatedAt: new Date(),
      });

      const payloadStr = JSON.stringify({
        event: "payment.captured",
        payload: {
          payment: {
            entity: {
              id: payWh,
              order_id: orderWh,
              amount: 49900,
              currency: "INR",
              method: "upi",
            },
          },
        },
      });

      // Invalid webhook signature rejected
      let rejectedBadWh = false;
      try {
        await PaymentService.handleWebhook(payloadStr, "forged_webhook_sig");
      } catch (e: any) {
        rejectedBadWh = e?.statusCode === 400;
      }
      assert(rejectedBadWh, "Invalid webhook signature must fail with 400");

      const validWhSig = crypto
        .createHmac("sha256", testWebhookSecret)
        .update(Buffer.from(payloadStr, "utf8"))
        .digest("hex");

      const firstWh = await PaymentService.handleWebhook(payloadStr, validWhSig);
      assert(firstWh.status === "ok" && !firstWh.duplicate, "First webhook must activate order");
      assert(payments.get(orderWh)!.status === "CAPTURED", "Order must become CAPTURED");
      assert(users.get(testUserId)!.storagePlan === "PRO_YEARLY", "User plan must upgrade to PRO_YEARLY");

      const dupWh = await PaymentService.handleWebhook(payloadStr, validWhSig);
      assert(dupWh.duplicate === true, "Duplicate webhook must return duplicate=true idempotently");
      passed++;
      console.log("  [PASS] 4. Webhook HMAC validation & duplicate payment.captured idempotency verified");
    }

    // 5. Failed and refunded webhook payments
    {
      const failOrder = "order_fail_sec_1";
      payments.set(failOrder, {
        id: "pay_row_fail",
        userId: testUserId,
        orderId: failOrder,
        paymentId: null,
        amount: 4900,
        currency: "INR",
        status: "PENDING",
        planId: "PRO_MONTHLY",
        createdAt: new Date(),
        updatedAt: new Date(),
      });

      const failPayload = JSON.stringify({
        event: "payment.failed",
        payload: {
          payment: {
            entity: {
              id: "pay_failed_1",
              order_id: failOrder,
              error_description: "Insufficient funds",
            },
          },
        },
      });
      const failSig = crypto
        .createHmac("sha256", testWebhookSecret)
        .update(Buffer.from(failPayload, "utf8"))
        .digest("hex");
      await PaymentService.handleWebhook(failPayload, failSig);
      assert(payments.get(failOrder)!.status === "FAILED", "Failed payment webhook must mark status FAILED");

      // Refund payment.captured orderWh
      const refundPayload = JSON.stringify({
        event: "payment.refunded",
        payload: {
          payment: {
            entity: {
              id: "pay_wh_sec_1",
              order_id: "order_wh_sec_1",
            },
          },
        },
      });
      const refundSig = crypto
        .createHmac("sha256", testWebhookSecret)
        .update(Buffer.from(refundPayload, "utf8"))
        .digest("hex");
      const firstRefund = await PaymentService.handleWebhook(refundPayload, refundSig);
      assert(!firstRefund.duplicate, "First refund webhook must process");
      assert(payments.get("order_wh_sec_1")!.status === "REFUNDED", "Refunded order must mark REFUNDED");
      assert(users.get(testUserId)!.subscriptionStatus === "FREE", "Refund must revoke paid subscription");

      const dupRefund = await PaymentService.handleWebhook(refundPayload, refundSig);
      assert(dupRefund.duplicate === true, "Duplicate refund webhook must be idempotent");
      passed++;
      console.log("  [PASS] 5. Failed & refunded payment webhooks revoke plan and stay idempotent");
    }

    // 6. Production rejects sandbox verification bypass and missing Razorpay secrets
    {
      payments.get(orderId)!.status = "PENDING";
      process.env.NODE_ENV = "production";
      process.env.ALLOW_TEST_PAYMENT_BYPASS = "true";

      let rejectedSandbox = false;
      try {
        await PaymentService.verifyPayment(testUserId, {
          orderId,
          paymentId,
          signature: "any",
          sandboxVerification: true,
        });
      } catch (e: any) {
        rejectedSandbox = e?.statusCode === 403;
      }
      assert(rejectedSandbox, "Production must reject sandboxVerification=true with 403");

      process.env.RAZORPAY_KEY_ID = "";
      process.env.RAZORPAY_KEY_SECRET = "";
      (env as any).RAZORPAY_KEY_ID = "";
      (env as any).RAZORPAY_KEY_SECRET = "";
      assert(!razorpayConfig.isConfigured, "razorpayConfig must report unconfigured");
      let rejectedUnconfiguredProd = false;
      try {
        await PaymentService.verifyPayment(testUserId, {
          orderId,
          paymentId,
          signature: "any",
        });
      } catch (e: any) {
        rejectedUnconfiguredProd = e?.statusCode === 500;
      }
      assert(
        rejectedUnconfiguredProd,
        "Production must fail closed (500) when Razorpay secret is unconfigured even if ALLOW_TEST_PAYMENT_BYPASS=true"
      );
      passed++;
      console.log("  [PASS] 6. Production strictly rejects sandbox bypass and unconfigured payment secrets\n");
    }

    console.log(`All ${passed} payment security regression tests passed!\n`);
  } finally {
    process.env.NODE_ENV = origNodeEnv;
    process.env.ALLOW_TEST_PAYMENT_BYPASS = origBypass;
    if (origEnvKeyId === undefined) delete process.env.RAZORPAY_KEY_ID;
    else process.env.RAZORPAY_KEY_ID = origEnvKeyId;
    if (origEnvKeySecret === undefined) delete process.env.RAZORPAY_KEY_SECRET;
    else process.env.RAZORPAY_KEY_SECRET = origEnvKeySecret;
    if (origEnvWebhookSecret === undefined) delete process.env.RAZORPAY_WEBHOOK_SECRET;
    else process.env.RAZORPAY_WEBHOOK_SECRET = origEnvWebhookSecret;
    (env as any).RAZORPAY_KEY_ID = origKeyId;
    (env as any).RAZORPAY_KEY_SECRET = origKeySecret;
    (env as any).RAZORPAY_WEBHOOK_SECRET = origWebhookSecret;
    Object.assign(prisma.payment, origPayment);
    Object.assign(prisma.user, origUser);
    Object.assign(prisma.subscriptionTransaction, origSubTx);
    (prisma.document as any).count = origDocCount;
    (prisma as any).$transaction = origTx;
  }
}

runPaymentSecurityTests().catch((err) => {
  console.error("[FAIL]", err);
  process.exit(1);
});
