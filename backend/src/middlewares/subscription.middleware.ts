import { Request, Response, NextFunction } from "express";
import { prisma } from "../lib/prisma";
import { AppError } from "../errors/app-error";

export const SUBSCRIPTION_REQUIRED_MESSAGE =
  "Cloud Vault is available with a subscription. Upgrade your plan to access cloud storage.";
export const SUBSCRIPTION_EXPIRED_MESSAGE =
  "Your subscription has expired. Upgrade your plan to access cloud storage.";

export interface CloudAccessEvaluationInput {
  storagePlan?: string | null;
  subscriptionStatus?: string | null;
  subscriptionExpiresAt?: Date | null;
  subscriptionEndDate?: Date | null;
}

export function evaluateCloudAccess(
  user: CloudAccessEvaluationInput,
  now: Date = new Date()
): { isFree: boolean; isExpired: boolean; hasCloudAccess: boolean } {
  const plan = (user.storagePlan || "FREE").toUpperCase();
  const status = (user.subscriptionStatus || "FREE").toUpperCase();
  const isFree = plan === "FREE" || status === "FREE" || status === "INACTIVE";

  if (isFree) {
    return { isFree: true, isExpired: false, hasCloudAccess: false };
  }

  const effectiveExpiry = user.subscriptionExpiresAt ?? user.subscriptionEndDate ?? null;
  const hasPastExpiry = effectiveExpiry !== null && effectiveExpiry < now;
  const isExpired =
    status === "EXPIRED" ||
    hasPastExpiry ||
    (status === "CANCELLED" && (effectiveExpiry === null || hasPastExpiry));

  return {
    isFree: false,
    isExpired,
    hasCloudAccess: !isExpired && (status === "ACTIVE" || status === "CANCELLED"),
  };
}

export async function checkCloudAccessForUser(
  userId: string,
  method: string = "POST"
): Promise<{
  allowed: boolean;
  statusCode?: number;
  code?: string;
  message?: string;
  subscriptionExpired?: boolean;
}> {
  const user = await prisma.user.findUnique({
    where: { id: userId },
    select: {
      storagePlan: true,
      subscriptionStatus: true,
      subscriptionExpiresAt: true,
      subscriptionEndDate: true,
      isActive: true,
    },
  });

  if (!user || !user.isActive) {
    return {
      allowed: false,
      statusCode: 401,
      code: "Unauthorized",
      message: "User account is invalid or deactivated",
    };
  }

  const access = evaluateCloudAccess(user);

  if (access.isFree) {
    return {
      allowed: false,
      statusCode: 403,
      code: "SUBSCRIPTION_REQUIRED",
      message: SUBSCRIPTION_REQUIRED_MESSAGE,
    };
  }

  if (access.isExpired) {
    if (method !== "GET") {
      return {
        allowed: false,
        statusCode: 403,
        code: "SUBSCRIPTION_EXPIRED",
        message: SUBSCRIPTION_EXPIRED_MESSAGE,
      };
    }
    return { allowed: true, subscriptionExpired: true };
  }

  if (!access.hasCloudAccess) {
    return {
      allowed: false,
      statusCode: 403,
      code: "SUBSCRIPTION_REQUIRED",
      message: SUBSCRIPTION_REQUIRED_MESSAGE,
    };
  }

  return { allowed: true };
}

export async function assertCloudAccess(
  userId: string,
  method: string = "POST"
): Promise<void> {
  const check = await checkCloudAccessForUser(userId, method);
  if (!check.allowed) {
    throw new AppError(
      check.statusCode || 403,
      check.code || "SUBSCRIPTION_REQUIRED",
      check.message || SUBSCRIPTION_REQUIRED_MESSAGE
    );
  }
}

/**
 * Middleware that strictly verifies the authenticated user has an active subscription
 * for cloud operations. Rejects FREE members with HTTP 403.
 */
export async function requireCloudAccess(
  req: Request,
  res: Response,
  next: NextFunction
): Promise<void> {
  const userId = req.user?.id;
  if (!userId) {
    res.status(401).json({
      error: "Unauthorized",
      message: "Authentication required",
    });
    return;
  }

  try {
    const check = await checkCloudAccessForUser(userId, req.method);
    if (!check.allowed) {
      res.status(check.statusCode || 403).json({
        error: check.statusCode === 401 ? "Unauthorized" : "Forbidden",
        code: check.code,
        message: check.message,
      });
      return;
    }

    if (check.subscriptionExpired) {
      res.locals.subscriptionExpired = true;
    }

    next();
  } catch (err) {
    next(err);
  }
}
