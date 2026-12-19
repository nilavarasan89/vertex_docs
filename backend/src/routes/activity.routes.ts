import { Router, Request, Response, NextFunction } from "express";
import { z } from "zod";
import { authenticateToken } from "../middlewares/auth.middleware";
import { validateBody } from "../middlewares/validate.middleware";
import { ToolActivityService } from "../services/tool-activity.service";

export const activityRouter = Router();

activityRouter.use(authenticateToken);

const startSessionSchema = z.object({
  toolId: z.string().trim().min(1).max(64).optional(),
  toolName: z.string().trim().min(1).max(80),
  sessionId: z.string().trim().min(8).max(120).optional(),
  status: z.enum(["ACTIVE", "STARTED"]).optional(),
  metadata: z.record(z.string(), z.unknown()).optional(),
});

const heartbeatSessionSchema = z.object({
  active: z.boolean().optional(),
});

const endSessionSchema = z.object({
  status: z.enum(["COMPLETED", "FAILED", "CANCELLED", "INTERRUPTED"]).optional(),
  operationResult: z.string().trim().min(1).max(40).optional(),
  metadata: z.record(z.string(), z.unknown()).optional(),
});

const handleStartSession = async (
  req: Request,
  res: Response,
  next: NextFunction
) => {
  try {
    const result = await ToolActivityService.startSession(req.user!.id, req.body);
    res.status(result.deduplicated ? 200 : 201).json({ data: result });
  } catch (err) {
    next(err);
  }
};

const handleHeartbeatSession = async (
  req: Request,
  res: Response,
  next: NextFunction
) => {
  try {
    const sessionId = Array.isArray(req.params.sessionId)
      ? req.params.sessionId[0]
      : req.params.sessionId;
    const result = await ToolActivityService.heartbeatSession(
      req.user!.id,
      sessionId,
      req.body
    );
    res.json({ data: result });
  } catch (err) {
    next(err);
  }
};

const handleEndSession = async (
  req: Request,
  res: Response,
  next: NextFunction
) => {
  try {
    const sessionId = Array.isArray(req.params.sessionId)
      ? req.params.sessionId[0]
      : req.params.sessionId;
    const result = await ToolActivityService.endSession(
      req.user!.id,
      sessionId,
      req.body
    );
    res.json({ data: result });
  } catch (err) {
    next(err);
  }
};

activityRouter.post(
  "/session/start",
  validateBody(startSessionSchema),
  handleStartSession
);
activityRouter.post(
  "/sessions/start",
  validateBody(startSessionSchema),
  handleStartSession
);

activityRouter.patch(
  "/session/:sessionId/heartbeat",
  validateBody(heartbeatSessionSchema),
  handleHeartbeatSession
);
activityRouter.patch(
  "/sessions/:sessionId/heartbeat",
  validateBody(heartbeatSessionSchema),
  handleHeartbeatSession
);

activityRouter.patch(
  "/session/:sessionId/end",
  validateBody(endSessionSchema),
  handleEndSession
);
activityRouter.patch(
  "/sessions/:sessionId/end",
  validateBody(endSessionSchema),
  handleEndSession
);
