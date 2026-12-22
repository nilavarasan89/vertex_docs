import crypto from "crypto";
import { Request } from "express";
import { prisma } from "../lib/prisma";
import { AppError } from "../errors/app-error";
import { verifyAccessToken } from "../utils/token";
import { resolveEffectivePermissions } from "../config/admin-rbac";

export type DownloadResourceType = "DOCUMENT" | "OFFICE_SESSION";

export interface DownloadTicketRecord {
  userId: string;
  resourceType: DownloadResourceType;
  resourceId: string;
}

export interface DownloadTicketStore {
  purgeExpired(): Promise<void>;
  insertTicket(
    id: string,
    ticketHash: string,
    record: DownloadTicketRecord,
    ttlSeconds: number
  ): Promise<void>;
  consumeByHash(
    ticketHash: string,
    resourceType: DownloadResourceType,
    resourceId: string
  ): Promise<DownloadTicketRecord | null>;
}

/**
 * Shared PostgreSQL-backed single-use download ticket store using DB NOW()
 * and atomic DELETE ... RETURNING bound strictly to (ticketHash, resourceType, resourceId).
 */
class PostgresDownloadTicketStore implements DownloadTicketStore {
  public async purgeExpired(): Promise<void> {
    await prisma.$executeRaw`
      DELETE FROM "download_tickets"
      WHERE "expires_at" <= NOW()
    `;
  }

  public async insertTicket(
    id: string,
    ticketHash: string,
    record: DownloadTicketRecord,
    ttlSeconds: number
  ): Promise<void> {
    await prisma.$executeRaw`
      INSERT INTO "download_tickets" (
        "id",
        "ticket_hash",
        "user_id",
        "resource_type",
        "resource_id",
        "expires_at",
        "created_at"
      )
      VALUES (
        ${id},
        ${ticketHash},
        ${record.userId},
        ${record.resourceType},
        ${record.resourceId},
        NOW() + make_interval(secs => ${ttlSeconds}),
        NOW()
      )
    `;
  }

  public async consumeByHash(
    ticketHash: string,
    resourceType: DownloadResourceType,
    resourceId: string
  ): Promise<DownloadTicketRecord | null> {
    const rows = await prisma.$queryRaw<
      Array<{
        userId: string;
        resourceType: DownloadResourceType;
        resourceId: string;
      }>
    >`
      DELETE FROM "download_tickets"
      WHERE "ticket_hash" = ${ticketHash}
        AND "resource_type" = ${resourceType}
        AND "resource_id" = ${resourceId}
        AND "expires_at" > NOW()
      RETURNING
        "user_id" AS "userId",
        "resource_type" AS "resourceType",
        "resource_id" AS "resourceId"
    `;

    if (!rows || rows.length === 0) {
      return null;
    }
    return rows[0];
  }
}

/**
 * Manages short-lived, single-use download tickets bound to a specific user and resource.
 * Replaces long-lived JWT tokens in URL query parameters (`?token=`).
 */
export class DownloadTicketService {
  private static readonly DEFAULT_TTL_MS = 30_000;
  private static store: DownloadTicketStore = new PostgresDownloadTicketStore();

  public static setStoreForTesting(customStore: DownloadTicketStore): void {
    DownloadTicketService.store = customStore;
  }

  public static resetStoreForTesting(): void {
    DownloadTicketService.store = new PostgresDownloadTicketStore();
  }

  public static hashTicket(rawTicket: string): string {
    return crypto.createHash("sha256").update(rawTicket).digest("hex");
  }

  public static async issueTicket(
    params: DownloadTicketRecord,
    ttlMs = DownloadTicketService.DEFAULT_TTL_MS
  ): Promise<{ ticket: string; expiresInSeconds: number }> {
    const safeTtlMs = Math.max(5_000, Math.min(ttlMs, 120_000));
    const expiresInSeconds = Math.ceil(safeTtlMs / 1000);
    const ticket = crypto.randomBytes(32).toString("hex");
    const ticketHash = DownloadTicketService.hashTicket(ticket);
    const id = crypto.randomUUID();

    await DownloadTicketService.store.purgeExpired().catch(() => {});
    await DownloadTicketService.store.insertTicket(id, ticketHash, params, expiresInSeconds);

    return {
      ticket,
      expiresInSeconds,
    };
  }

  public static async consumeTicket(
    rawTicket: string,
    resourceType: DownloadResourceType,
    resourceId: string
  ): Promise<DownloadTicketRecord | null> {
    if (!rawTicket || typeof rawTicket !== "string" || !/^[0-9a-f]{64}$/i.test(rawTicket.trim())) {
      return null;
    }
    const ticketHash = DownloadTicketService.hashTicket(rawTicket.trim());
    try {
      return await DownloadTicketService.store.consumeByHash(
        ticketHash,
        resourceType,
        resourceId
      );
    } catch {
      // Fail closed on store failure so replay or forged access cannot bypass checks
      return null;
    }
  }
}

/**
 * Authenticates download requests via either:
 * 1) Standard `Authorization: Bearer <jwt>` header, OR
 * 2) Single-use `?ticket=<64-hex>` bound to `(resourceType, resourceId)`
 *
 * Explicitly rejects legacy `?token=<jwt>` URL query strings.
 */
export async function authenticateDownloadRequest(
  req: Request,
  resourceType: DownloadResourceType,
  resourceId: string
): Promise<{
  id: string;
  email: string;
  role: string;
  effectivePermissions: string[];
}> {
  if (typeof req.query.token === "string" && req.query.token.trim().length > 0) {
    throw new AppError(
      401,
      "Unauthorized",
      "Query-string JWT tokens are not permitted. Use Authorization Bearer header or a single-use download ticket."
    );
  }

  const authHeader = req.headers.authorization;
  let userId: string | null = null;

  if (authHeader && authHeader.startsWith("Bearer ")) {
    const token = authHeader.substring(7).trim();
    if (!token) {
      throw new AppError(401, "Unauthorized", "Authentication token required");
    }
    try {
      const payload = verifyAccessToken(token);
      userId = payload.sub;
    } catch {
      throw new AppError(401, "Unauthorized", "Invalid or expired access token");
    }
  } else if (typeof req.query.ticket === "string" && req.query.ticket.trim().length > 0) {
    const record = await DownloadTicketService.consumeTicket(
      req.query.ticket,
      resourceType,
      resourceId
    );
    if (!record) {
      throw new AppError(
        401,
        "Unauthorized",
        "Invalid, expired, already-used, or mismatched download ticket"
      );
    }
    userId = record.userId;
  }

  if (!userId) {
    throw new AppError(401, "Unauthorized", "Authentication token or download ticket required");
  }

  const user = await prisma.user.findUnique({
    where: { id: userId },
    select: {
      id: true,
      email: true,
      role: true,
      isActive: true,
      useCustomPermissions: true,
      customPermissions: true,
    },
  });

  if (!user || !user.isActive) {
    throw new AppError(401, "Unauthorized", "User account is invalid or deactivated");
  }

  const resolvedUser = {
    id: user.id,
    email: user.email,
    role: user.role,
    effectivePermissions: [
      ...resolveEffectivePermissions(
        user.role,
        user.useCustomPermissions,
        user.customPermissions
      ),
    ],
  };

  req.user = resolvedUser;
  return resolvedUser;
}
