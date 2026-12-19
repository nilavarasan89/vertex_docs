import { randomUUID } from "crypto";
import { prisma } from "../lib/prisma";
import { AppError } from "../errors/app-error";
import { adminEventsBus } from "./admin-events.service";

export type ToolSessionStatus =
  | "STARTED"
  | "ACTIVE"
  | "COMPLETED"
  | "FAILED"
  | "CANCELLED"
  | "INTERRUPTED";

const OPEN_SESSION_STATUSES: string[] = ["ACTIVE", "STARTED"];

export const MAX_HEARTBEAT_CREDIT_SECONDS = 120;
export const MAX_END_TAIL_CREDIT_SECONDS = 300;
export const STALE_SESSION_TIMEOUT_MS = 10 * 60 * 1000; // 10 minutes

const CANONICAL_TOOL_MAP: Record<string, { toolId: string; toolName: string }> = {
  "pdf-to-word": { toolId: "pdf-to-word", toolName: "PDF to Word" },
  "pdf_to_word": { toolId: "pdf-to-word", toolName: "PDF to Word" },
  "word-to-pdf": { toolId: "word-to-pdf", toolName: "Word to PDF" },
  "word_to_pdf": { toolId: "word-to-pdf", toolName: "Word to PDF" },
  "pdf-to-excel": { toolId: "pdf-to-excel", toolName: "PDF to Excel" },
  "pdf_to_excel": { toolId: "pdf-to-excel", toolName: "PDF to Excel" },
  "excel-to-pdf": { toolId: "excel-to-pdf", toolName: "Excel to PDF" },
  "pdf-to-ppt": { toolId: "pdf-to-ppt", toolName: "PDF to PPT" },
  "pdf-to-powerpoint": { toolId: "pdf-to-ppt", toolName: "PDF to PPT" },
  "powerpoint-to-pdf": { toolId: "ppt-to-pdf", toolName: "PPT to PDF" },
  "merge-pdf": { toolId: "merge-pdf", toolName: "PDF Merge" },
  "pdf-merge": { toolId: "merge-pdf", toolName: "PDF Merge" },
  "pdf_merge": { toolId: "merge-pdf", toolName: "PDF Merge" },
  "split-pdf": { toolId: "split-pdf", toolName: "PDF Split" },
  "pdf-split": { toolId: "split-pdf", toolName: "PDF Split" },
  "pdf_split": { toolId: "split-pdf", toolName: "PDF Split" },
  "compress-pdf": { toolId: "compress-pdf", toolName: "PDF Compress" },
  "pdf-compress": { toolId: "compress-pdf", toolName: "PDF Compress" },
  "pdf_compress": { toolId: "compress-pdf", toolName: "PDF Compress" },
  "unlock-pdf": { toolId: "unlock-pdf", toolName: "PDF Unlock" },
  "pdf-unlock": { toolId: "unlock-pdf", toolName: "PDF Unlock" },
  "protect-pdf": { toolId: "protect-pdf", toolName: "PDF Protect" },
  "jpg-to-pdf": { toolId: "image-to-pdf", toolName: "Image to PDF" },
  "image-to-pdf": { toolId: "image-to-pdf", toolName: "Image to PDF" },
  "scan-to-pdf": { toolId: "scan-to-pdf", toolName: "Scan to PDF" },
  "pdf-to-jpg": { toolId: "pdf-to-image", toolName: "PDF to Image" },
  "pdf-to-png": { toolId: "pdf-to-image", toolName: "PDF to Image" },
  "pdf-to-image": { toolId: "pdf-to-image", toolName: "PDF to Image" },
  "ai-tools": { toolId: "ai-tools", toolName: "AI Tools" },
  "ai-chat": { toolId: "ai-tools", toolName: "AI Tools" },
  "ai-summarize": { toolId: "ai-tools", toolName: "AI Tools" },
  "ai-translate": { toolId: "ai-tools", toolName: "AI Tools" },
  "ai-markdown": { toolId: "ai-tools", toolName: "AI Tools" },
  "ai-questions": { toolId: "ai-tools", toolName: "AI Tools" },
  "ocr-pdf": { toolId: "ocr-pdf", toolName: "OCR PDF" },
};

export function normalizeToolDescriptor(
  rawToolId?: string | null,
  rawToolName?: string | null
): { toolId: string; toolName: string } {
  const idKey = (rawToolId || "")
    .trim()
    .toLowerCase()
    .replace(/\s+/g, "-");
  if (idKey && CANONICAL_TOOL_MAP[idKey]) {
    return CANONICAL_TOOL_MAP[idKey];
  }

  const nameKey = (rawToolName || "")
    .trim()
    .toLowerCase()
    .replace(/\s+/g, "-");
  if (nameKey && CANONICAL_TOOL_MAP[nameKey]) {
    return CANONICAL_TOOL_MAP[nameKey];
  }

  const cleanName = (rawToolName || rawToolId || "Other Tool")
    .trim()
    .slice(0, 80);
  const cleanId = (idKey || cleanName.toLowerCase().replace(/[^a-z0-9]+/g, "-"))
    .replace(/^-+|-+$/g, "")
    .slice(0, 64) || "other-tool";

  return {
    toolId: cleanId,
    toolName: cleanName || "Other Tool",
  };
}

/**
 * Strips potentially sensitive fields so analytics never store document content or filenames.
 */
export function sanitizeActivityMetadata(
  input?: Record<string, unknown> | null
): Record<string, unknown> | undefined {
  if (!input || typeof input !== "object") return undefined;
  const safe: Record<string, unknown> = {};
  const allowedKeys = [
    "mode",
    "source",
    "executionMode",
    "fileCount",
    "pageCount",
    "errorCode",
    "processingDurationSeconds",
  ];
  for (const key of allowedKeys) {
    if (key in input && input[key] !== undefined && input[key] !== null) {
      const val = input[key];
      if (typeof val === "string") {
        safe[key] = val.slice(0, 64);
      } else if (typeof val === "number" || typeof val === "boolean") {
        safe[key] = val;
      }
    }
  }
  return Object.keys(safe).length > 0 ? safe : undefined;
}

export class ToolActivityService {
  private static lastStaleSweepAtMs = 0;
  private static staleSweepPromise: Promise<number> | null = null;
  private static readonly STALE_SWEEP_COOLDOWN_MS = 60 * 1000;

  /**
   * Closes abandoned ACTIVE/STARTED tool sessions whose heartbeat expired
   * without counting post-idle time. Throttled across requests to protect the DB pool.
   */
  public static async closeStaleSessions(now = new Date()): Promise<number> {
    const nowMs = now.getTime();
    if (nowMs - this.lastStaleSweepAtMs < this.STALE_SWEEP_COOLDOWN_MS) {
      return 0;
    }
    if (this.staleSweepPromise) {
      return this.staleSweepPromise;
    }

    this.staleSweepPromise = (async () => {
      try {
        this.lastStaleSweepAtMs = Date.now();
        const cutoff = new Date(nowMs - STALE_SESSION_TIMEOUT_MS);
        const stale = await prisma.toolUsageSession.findMany({
          where: {
            status: { in: OPEN_SESSION_STATUSES },
            lastHeartbeatAt: { lt: cutoff },
          },
          select: {
            id: true,
            startedAt: true,
            lastHeartbeatAt: true,
            activeSeconds: true,
          },
          take: 200,
        });

        if (stale.length === 0) return 0;

        for (const s of stale) {
          const wallCap = Math.max(
            0,
            Math.floor((s.lastHeartbeatAt.getTime() - s.startedAt.getTime()) / 1000)
          );
          const finalDuration =
            s.activeSeconds > 0 ? Math.min(wallCap, s.activeSeconds) : Math.min(wallCap, 1);

          await prisma.toolUsageSession.updateMany({
            where: { id: s.id, status: { in: OPEN_SESSION_STATUSES } },
            data: {
              status: "INTERRUPTED",
              operationResult: "INTERRUPTED",
              endedAt: s.lastHeartbeatAt,
              durationSeconds: finalDuration,
              activeSeconds: finalDuration,
            },
          });
        }
        return stale.length;
      } catch {
        return 0;
      } finally {
        this.staleSweepPromise = null;
      }
    })();

    return this.staleSweepPromise;
  }

  public static async startSession(
    userId: string,
    input: {
      toolId?: string;
      toolName: string;
      sessionId?: string;
      status?: "ACTIVE" | "STARTED";
      metadata?: Record<string, unknown>;
    }
  ) {
    const now = new Date();
    const descriptor = normalizeToolDescriptor(input.toolId, input.toolName);
    const sessionId = (input.sessionId || "").trim() || randomUUID();
    const safeMeta = sanitizeActivityMetadata(input.metadata);
    const initialStatus = input.status === "STARTED" ? "STARTED" : "ACTIVE";

    const existing = await prisma.toolUsageSession.findUnique({
      where: { sessionId },
    });

    if (existing) {
      if (existing.userId !== userId) {
        throw new AppError(409, "Conflict", "Session identifier belongs to another user");
      }
      return { session: existing, deduplicated: true };
    }

    const session = await prisma.toolUsageSession.create({
      data: {
        userId,
        toolId: descriptor.toolId,
        toolName: descriptor.toolName,
        sessionId,
        startedAt: now,
        lastHeartbeatAt: now,
        durationSeconds: 0,
        activeSeconds: 0,
        status: initialStatus,
        ...(safeMeta ? { metadata: safeMeta as any } : {}),
      },
    });

    adminEventsBus.emitDomainEvent("DOCUMENT_CHANGED");
    return { session, deduplicated: false };
  }

  public static async heartbeatSession(
    userId: string,
    sessionId: string,
    input: { active?: boolean }
  ) {
    const session = await prisma.toolUsageSession.findUnique({
      where: { sessionId },
    });

    if (!session) {
      throw new AppError(404, "NotFound", "Tool usage session not found");
    }
    if (session.userId !== userId) {
      throw new AppError(403, "Forbidden", "Cannot update another user's tool session");
    }
    if (!OPEN_SESSION_STATUSES.includes(session.status)) {
      return { session, ignored: true };
    }

    const now = new Date();
    const deltaSeconds = Math.max(
      0,
      Math.floor((now.getTime() - session.lastHeartbeatAt.getTime()) / 1000)
    );
    const creditedSeconds =
      input.active === false ? 0 : Math.min(deltaSeconds, MAX_HEARTBEAT_CREDIT_SECONDS);
    const wallSeconds = Math.max(
      0,
      Math.floor((now.getTime() - session.startedAt.getTime()) / 1000)
    );
    const nextActive = Math.min(wallSeconds, session.activeSeconds + creditedSeconds);

    const updated = await prisma.toolUsageSession.update({
      where: { id: session.id },
      data: {
        lastHeartbeatAt: now,
        activeSeconds: nextActive,
        durationSeconds: nextActive,
      },
    });

    return { session: updated, ignored: false };
  }

  public static async endSession(
    userId: string,
    sessionId: string,
    input: {
      status?: "COMPLETED" | "FAILED" | "CANCELLED" | "INTERRUPTED";
      operationResult?: string;
      metadata?: Record<string, unknown>;
    }
  ) {
    const session = await prisma.toolUsageSession.findUnique({
      where: { sessionId },
    });

    if (!session) {
      throw new AppError(404, "NotFound", "Tool usage session not found");
    }
    if (session.userId !== userId) {
      throw new AppError(403, "Forbidden", "Cannot end another user's tool session");
    }

    // Idempotent guard: already closed sessions are never double-counted
    if (!OPEN_SESSION_STATUSES.includes(session.status)) {
      return { session, deduplicated: true };
    }

    const now = new Date();
    const tailDelta = Math.max(
      0,
      Math.floor((now.getTime() - session.lastHeartbeatAt.getTime()) / 1000)
    );
    const tailCredited = Math.min(tailDelta, MAX_END_TAIL_CREDIT_SECONDS);
    const wallSeconds = Math.max(
      0,
      Math.floor((now.getTime() - session.startedAt.getTime()) / 1000)
    );
    const finalActive = Math.min(wallSeconds, session.activeSeconds + tailCredited);
    const finalStatus = input.status || "COMPLETED";
    const defaultResult =
      finalStatus === "COMPLETED" ? "SUCCESS" : finalStatus;
    const mergedMeta = sanitizeActivityMetadata({
      ...(typeof session.metadata === "object" && session.metadata
        ? (session.metadata as Record<string, unknown>)
        : {}),
      ...(input.metadata || {}),
    });

    const updated = await prisma.toolUsageSession.update({
      where: { id: session.id },
      data: {
        endedAt: now,
        lastHeartbeatAt: now,
        activeSeconds: finalActive,
        durationSeconds: finalActive,
        status: finalStatus,
        operationResult: (input.operationResult || defaultResult).slice(0, 40),
        ...(mergedMeta ? { metadata: mergedMeta as any } : {}),
      },
    });

    adminEventsBus.emitDomainEvent("DOCUMENT_CHANGED");
    return { session: updated, deduplicated: false };
  }
}
