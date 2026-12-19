import { prisma } from "../lib/prisma";
import { AppError } from "../errors/app-error";
import { ToolActivityService } from "./tool-activity.service";

export type DatePreset =
  | "today"
  | "yesterday"
  | "7d"
  | "30d"
  | "3m"
  | "6m"
  | "custom";

export interface AnalyticsDateRange {
  preset: DatePreset;
  start: Date;
  end: Date;
  prevStart: Date;
  prevEnd: Date;
}

export interface SessionRecordForAggregation {
  userId: string;
  toolId: string;
  toolName: string;
  durationSeconds: number;
  status: string;
  startedAt: Date;
}

export function parseAnalyticsDateRange(params: {
  preset?: string;
  startDate?: string;
  endDate?: string;
  now?: Date;
}): AnalyticsDateRange {
  const now = params.now ? new Date(params.now) : new Date();
  const rawPreset = (params.preset || "30d").trim().toLowerCase();

  let start: Date;
  let end: Date = new Date(now);
  let preset: DatePreset = "30d";

  if (rawPreset === "today") {
    preset = "today";
    start = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate(), 0, 0, 0, 0));
  } else if (rawPreset === "yesterday") {
    preset = "yesterday";
    const todayStart = new Date(
      Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate(), 0, 0, 0, 0)
    );
    start = new Date(todayStart.getTime() - 24 * 60 * 60 * 1000);
    end = new Date(todayStart.getTime() - 1);
  } else if (rawPreset === "7d") {
    preset = "7d";
    start = new Date(end.getTime() - 7 * 24 * 60 * 60 * 1000);
  } else if (rawPreset === "3m" || rawPreset === "90d") {
    preset = "3m";
    start = new Date(end.getTime() - 90 * 24 * 60 * 60 * 1000);
  } else if (rawPreset === "6m" || rawPreset === "180d") {
    preset = "6m";
    start = new Date(end.getTime() - 180 * 24 * 60 * 60 * 1000);
  } else if (rawPreset === "custom" && params.startDate && params.endDate) {
    preset = "custom";
    const parsedStart = new Date(params.startDate);
    const parsedEnd = new Date(params.endDate);
    if (Number.isNaN(parsedStart.getTime()) || Number.isNaN(parsedEnd.getTime())) {
      throw new AppError(400, "BadRequest", "Invalid custom startDate or endDate");
    }
    if (parsedStart > parsedEnd) {
      throw new AppError(400, "BadRequest", "startDate must be before or equal to endDate");
    }
    start = parsedStart;
    end = parsedEnd;
    // If date-only YYYY-MM-DD was supplied for endDate, include full UTC day
    if (/^\d{4}-\d{2}-\d{2}$/.test(params.endDate.trim())) {
      end = new Date(Date.UTC(end.getUTCFullYear(), end.getUTCMonth(), end.getUTCDate(), 23, 59, 59, 999));
    }
  } else {
    preset = "30d";
    start = new Date(end.getTime() - 30 * 24 * 60 * 60 * 1000);
  }

  const spanMs = Math.max(60 * 1000, end.getTime() - start.getTime());
  const prevEnd = new Date(start.getTime() - 1);
  const prevStart = new Date(prevEnd.getTime() - spanMs);

  return { preset, start, end, prevStart, prevEnd };
}

export function aggregateToolMetrics(
  currentSessions: SessionRecordForAggregation[],
  previousSessions: SessionRecordForAggregation[] = []
) {
  const prevCounts = new Map<string, number>();
  for (const s of previousSessions) {
    prevCounts.set(s.toolName, (prevCounts.get(s.toolName) || 0) + 1);
  }

  const map = new Map<
    string,
    {
      toolId: string;
      toolName: string;
      usageCount: number;
      completedCount: number;
      failedCount: number;
      totalDurationSeconds: number;
      userIds: Set<string>;
      lastUsedAt: Date;
    }
  >();

  let totalSessions = 0;
  let totalDurationSeconds = 0;

  for (const s of currentSessions) {
    totalSessions += 1;
    const dur = Math.max(0, s.durationSeconds || 0);
    totalDurationSeconds += dur;

    const existing = map.get(s.toolName) || {
      toolId: s.toolId,
      toolName: s.toolName,
      usageCount: 0,
      completedCount: 0,
      failedCount: 0,
      totalDurationSeconds: 0,
      userIds: new Set<string>(),
      lastUsedAt: s.startedAt,
    };
    existing.usageCount += 1;
    existing.totalDurationSeconds += dur;
    if (s.userId) existing.userIds.add(s.userId);
    if (s.startedAt > existing.lastUsedAt) existing.lastUsedAt = s.startedAt;
    if (s.status === "COMPLETED") existing.completedCount += 1;
    else if (s.status === "FAILED") existing.failedCount += 1;
    map.set(s.toolName, existing);
  }

  const items = Array.from(map.values())
    .sort((a, b) =>
      b.usageCount !== a.usageCount
        ? b.usageCount - a.usageCount
        : b.totalDurationSeconds - a.totalDurationSeconds
    )
    .map((item) => {
      const sharePercent =
        totalSessions > 0 ? Math.round((item.usageCount / totalSessions) * 1000) / 10 : 0;
      const previousCount = prevCounts.get(item.toolName) || 0;
      const changePercent =
        previousCount > 0
          ? Math.round(((item.usageCount - previousCount) / previousCount) * 1000) / 10
          : null;
      const avgDurationSeconds =
        item.usageCount > 0 ? Math.round(item.totalDurationSeconds / item.usageCount) : 0;

      return {
        toolId: item.toolId,
        toolName: item.toolName,
        usageCount: item.usageCount,
        uniqueUsersCount: item.userIds.size,
        completedCount: item.completedCount,
        failedCount: item.failedCount,
        totalDurationSeconds: item.totalDurationSeconds,
        lastUsedAt: item.lastUsedAt.toISOString(),
        sharePercent,
        previousCount,
        changePercent,
        avgDurationSeconds,
      };
    });

  return {
    totalSessions,
    totalDurationSeconds,
    items,
  };
}

export function buildTimeSeriesBuckets(sessions: SessionRecordForAggregation[]) {
  const dailyMap = new Map<string, { date: string; sessions: number; durationSeconds: number }>();
  const monthlyMap = new Map<string, { month: string; sessions: number; durationSeconds: number }>();

  for (const s of sessions) {
    const iso = s.startedAt.toISOString();
    const dayKey = iso.slice(0, 10);
    const monthKey = iso.slice(0, 7);
    const dur = Math.max(0, s.durationSeconds || 0);

    const d = dailyMap.get(dayKey) || { date: dayKey, sessions: 0, durationSeconds: 0 };
    d.sessions += 1;
    d.durationSeconds += dur;
    dailyMap.set(dayKey, d);

    const m = monthlyMap.get(monthKey) || { month: monthKey, sessions: 0, durationSeconds: 0 };
    m.sessions += 1;
    m.durationSeconds += dur;
    monthlyMap.set(monthKey, m);
  }

  return {
    dailyTrends: Array.from(dailyMap.values()).sort((a, b) => a.date.localeCompare(b.date)),
    monthlyTrends: Array.from(monthlyMap.values()).sort((a, b) => a.month.localeCompare(b.month)),
  };
}

function isMissingToolUsageTableError(err: unknown): boolean {
  const msg = String((err as any)?.message || "");
  const code = String((err as any)?.code || "");
  return (
    code === "P2021" ||
    msg.includes("tool_usage_sessions") && msg.includes("does not exist")
  );
}

export class ToolAnalyticsService {
  private static async safeSessionQuery<T>(fn: () => Promise<T>, fallback: T): Promise<T> {
    try {
      return await fn();
    } catch (err) {
      if (isMissingToolUsageTableError(err)) {
        return fallback;
      }
      throw err;
    }
  }

  private static async fetchSessionsInRange(start: Date, end: Date) {
    return this.safeSessionQuery(
      () =>
        prisma.toolUsageSession.findMany({
          where: {
            startedAt: { gte: start, lte: end },
          },
          select: {
            userId: true,
            toolId: true,
            toolName: true,
            durationSeconds: true,
            status: true,
            startedAt: true,
          },
        }),
      []
    );
  }

  private static async getEarliestSessionDate(): Promise<Date | null> {
    const earliest = await this.safeSessionQuery(
      () =>
        prisma.toolUsageSession.findFirst({
          orderBy: { startedAt: "asc" },
          select: { startedAt: true },
        }),
      null
    );
    return earliest?.startedAt ?? null;
  }

  public static async getOverview(params: {
    preset?: string;
    startDate?: string;
    endDate?: string;
  }) {
    await ToolActivityService.closeStaleSessions();
    const range = parseAnalyticsDateRange(params);

    const totalRegisteredUsers = await prisma.user.count();
    const totalActiveUsers = await prisma.user.count({ where: { isActive: true } });
    const totalDocumentsInVault = await prisma.document.count();
    const docOpsCompleted = await prisma.documentOperationLog.count({
      where: {
        status: "SUCCESS",
        createdAt: { gte: range.start, lte: range.end },
      },
    });
    const earliestAt = await this.getEarliestSessionDate();
    const currentSessions = await this.fetchSessionsInRange(range.start, range.end);

    const agg = aggregateToolMetrics(currentSessions);
    const topTool = agg.items[0] || null;
    const completedToolSessions = currentSessions.filter((s) => s.status === "COMPLETED").length;

    return {
      range: {
        preset: range.preset,
        start: range.start.toISOString(),
        end: range.end.toISOString(),
      },
      trackingStartedAt: earliestAt?.toISOString() ?? null,
      kpis: {
        totalRegisteredUsers,
        totalActiveUsers,
        totalToolSessions: agg.totalSessions,
        totalTimeSpentSeconds: agg.totalDurationSeconds,
        totalSuccessfulOperations: Math.max(docOpsCompleted, completedToolSessions),
        mostUsedTool: topTool
          ? {
              toolId: topTool.toolId,
              toolName: topTool.toolName,
              usageCount: topTool.usageCount,
              uniqueUsersCount: topTool.uniqueUsersCount,
              sharePercent: topTool.sharePercent,
              totalDurationSeconds: topTool.totalDurationSeconds,
              lastUsedAt: topTool.lastUsedAt,
            }
          : null,
        totalDocumentsProcessed: Math.max(docOpsCompleted, completedToolSessions),
        totalDocumentsInVault,
      },
    };
  }

  public static async getToolUsage(params: {
    preset?: string;
    startDate?: string;
    endDate?: string;
  }) {
    await ToolActivityService.closeStaleSessions();
    const range = parseAnalyticsDateRange(params);

    const allSessions = await this.fetchSessionsInRange(range.prevStart, range.end);
    const earliestAt = await this.getEarliestSessionDate();
    const currentSessions = allSessions.filter((s) => s.startedAt >= range.start);
    const previousSessions = allSessions.filter((s) => s.startedAt < range.start);

    const agg = aggregateToolMetrics(currentSessions, previousSessions);

    return {
      range: {
        preset: range.preset,
        start: range.start.toISOString(),
        end: range.end.toISOString(),
      },
      trackingStartedAt: earliestAt?.toISOString() ?? null,
      totalSessions: agg.totalSessions,
      previousTotalSessions: previousSessions.length,
      tools: agg.items,
    };
  }

  public static async getTimeSpent(params: {
    preset?: string;
    startDate?: string;
    endDate?: string;
  }) {
    await ToolActivityService.closeStaleSessions();
    const range = parseAnalyticsDateRange(params);
    const currentSessions = await this.fetchSessionsInRange(range.start, range.end);

    const agg = aggregateToolMetrics(currentSessions);
    const trends = buildTimeSeriesBuckets(currentSessions);

    const toolsByTime = [...agg.items].sort(
      (a, b) => b.totalDurationSeconds - a.totalDurationSeconds
    );

    return {
      range: {
        preset: range.preset,
        start: range.start.toISOString(),
        end: range.end.toISOString(),
      },
      totalTimeSpentSeconds: agg.totalDurationSeconds,
      totalSessions: agg.totalSessions,
      tools: toolsByTime,
      dailyTrends: trends.dailyTrends,
      monthlyTrends: trends.monthlyTrends,
    };
  }

  public static async getMostUsedTools(params: {
    preset?: string;
    startDate?: string;
    endDate?: string;
  }) {
    await ToolActivityService.closeStaleSessions();
    const range = parseAnalyticsDateRange(params);
    const allSessions = await this.fetchSessionsInRange(range.prevStart, range.end);
    const currentSessions = allSessions.filter((s) => s.startedAt >= range.start);
    const previousSessions = allSessions.filter((s) => s.startedAt < range.start);

    const agg = aggregateToolMetrics(currentSessions, previousSessions);
    const tools = agg.items;

    return {
      range: {
        preset: range.preset,
        start: range.start.toISOString(),
        end: range.end.toISOString(),
      },
      totalSessions: agg.totalSessions,
      totalTimeSpentSeconds: agg.totalDurationSeconds,
      mostUsed: tools[0] || null,
      secondMostUsed: tools[1] || null,
      thirdMostUsed: tools[2] || null,
      leastUsed: tools.length > 0 ? tools[tools.length - 1] : null,
      top5Tools: tools.slice(0, 5),
      tools,
    };
  }

  public static async getBundle(params: {
    preset?: string;
    startDate?: string;
    endDate?: string;
    includeUsers?: boolean;
    search?: string;
    role?: string;
    tool?: string;
    sortBy?: string;
    sortOrder?: string;
    page?: number;
    limit?: number;
  }) {
    await ToolActivityService.closeStaleSessions();
    const range = parseAnalyticsDateRange(params);

    const totalRegisteredUsers = await prisma.user.count();
    const totalActiveUsers = await prisma.user.count({ where: { isActive: true } });
    const totalDocumentsInVault = await prisma.document.count();
    const docOpsCompleted = await prisma.documentOperationLog.count({
      where: {
        status: "SUCCESS",
        createdAt: { gte: range.start, lte: range.end },
      },
    });
    const earliestAt = await this.getEarliestSessionDate();
    const allSessions = await this.fetchSessionsInRange(range.prevStart, range.end);

    const currentSessions = allSessions.filter((s) => s.startedAt >= range.start);
    const previousSessions = allSessions.filter((s) => s.startedAt < range.start);

    const agg = aggregateToolMetrics(currentSessions, previousSessions);
    const trends = buildTimeSeriesBuckets(currentSessions);
    const tools = agg.items;
    const toolsByTime = [...tools].sort(
      (a, b) => b.totalDurationSeconds - a.totalDurationSeconds
    );
    const topTool = tools[0] || null;
    const completedToolSessions = currentSessions.filter((s) => s.status === "COMPLETED").length;

    const rangeDto = {
      preset: range.preset,
      start: range.start.toISOString(),
      end: range.end.toISOString(),
    };
    const trackingStartedAt = earliestAt?.toISOString() ?? null;

    const overview = {
      range: rangeDto,
      trackingStartedAt,
      kpis: {
        totalRegisteredUsers,
        totalActiveUsers,
        totalToolSessions: agg.totalSessions,
        totalTimeSpentSeconds: agg.totalDurationSeconds,
        totalSuccessfulOperations: Math.max(docOpsCompleted, completedToolSessions),
        mostUsedTool: topTool
          ? {
              toolId: topTool.toolId,
              toolName: topTool.toolName,
              usageCount: topTool.usageCount,
              uniqueUsersCount: topTool.uniqueUsersCount,
              sharePercent: topTool.sharePercent,
              totalDurationSeconds: topTool.totalDurationSeconds,
              lastUsedAt: topTool.lastUsedAt,
            }
          : null,
        totalDocumentsProcessed: Math.max(docOpsCompleted, completedToolSessions),
        totalDocumentsInVault,
      },
    };

    const distribution = {
      range: rangeDto,
      trackingStartedAt,
      totalSessions: agg.totalSessions,
      previousTotalSessions: previousSessions.length,
      tools,
    };

    const timeSpent = {
      range: rangeDto,
      totalTimeSpentSeconds: agg.totalDurationSeconds,
      totalSessions: agg.totalSessions,
      tools: toolsByTime,
      dailyTrends: trends.dailyTrends,
      monthlyTrends: trends.monthlyTrends,
    };

    const mostUsed = {
      range: rangeDto,
      totalSessions: agg.totalSessions,
      totalTimeSpentSeconds: agg.totalDurationSeconds,
      mostUsed: tools[0] || null,
      secondMostUsed: tools[1] || null,
      thirdMostUsed: tools[2] || null,
      leastUsed: tools.length > 0 ? tools[tools.length - 1] : null,
      top5Tools: tools.slice(0, 5),
      tools,
    };

    const usersPage =
      params.includeUsers === false
        ? {
            range: rangeDto,
            availableTools: tools.map((t) => t.toolName),
            items: [],
            pagination: { page: 1, limit: 15, total: 0, totalPages: 1 },
          }
        : await this.getUsersActivity(params);

    return { overview, distribution, timeSpent, mostUsed, usersPage };
  }

  public static async getUsersActivity(params: {
    preset?: string;
    startDate?: string;
    endDate?: string;
    search?: string;
    role?: string;
    tool?: string;
    sortBy?: string;
    sortOrder?: string;
    page?: number;
    limit?: number;
  }) {
    await ToolActivityService.closeStaleSessions();
    const range = parseAnalyticsDateRange(params);
    const page = Math.max(1, params.page || 1);
    const limit = Math.min(100, Math.max(1, params.limit || 20));

    const userWhere: any = {};
    if (params.search && params.search.trim()) {
      const q = params.search.trim();
      userWhere.OR = [
        { fullName: { contains: q, mode: "insensitive" } },
        { email: { contains: q, mode: "insensitive" } },
      ];
    }
    if (params.role && params.role !== "ALL") {
      const roleUpper = params.role.trim().toUpperCase();
      if (roleUpper === "ADMIN") {
        userWhere.role = {
          in: ["ADMIN", "OPERATIONS_ADMIN", "TEAM_ADMIN", "FINANCE_ADMIN", "SUPPORT_ADMIN"],
        };
      } else if (roleUpper === "SUPER_ADMIN") {
        userWhere.role = { in: ["SUPER_ADMIN", "MAIN_ADMIN"] };
      } else {
        userWhere.role = roleUpper;
      }
    }

    const sessionWhere: any = {
      startedAt: { gte: range.start, lte: range.end },
    };
    if (params.tool && params.tool !== "ALL") {
      sessionWhere.toolName = params.tool;
    }

    const users = await prisma.user.findMany({
      where: userWhere,
      select: {
        id: true,
        fullName: true,
        email: true,
        role: true,
        isActive: true,
        lastLoginAt: true,
        createdAt: true,
      },
    });
    const groupedByUserTool = await this.safeSessionQuery(
      () =>
        prisma.toolUsageSession.groupBy({
          by: ["userId", "toolName"],
          where: sessionWhere,
          _count: { _all: true },
          _sum: { durationSeconds: true },
          _max: { startedAt: true },
        }),
      [] as Array<{
        userId: string;
        toolName: string;
        _count: { _all: number };
        _sum: { durationSeconds: number | null };
        _max: { startedAt: Date | null };
      }>
    );
    const availableToolsRaw = await this.safeSessionQuery(
      () =>
        prisma.toolUsageSession.findMany({
          distinct: ["toolName"],
          select: { toolName: true },
          orderBy: { toolName: "asc" },
        }),
      [] as Array<{ toolName: string }>
    );

    const userStatsMap = new Map<
      string,
      {
        totalSessions: number;
        totalTimeSpentSeconds: number;
        lastActiveAt: Date | null;
        topToolName: string | null;
        topToolCount: number;
      }
    >();

    for (const row of groupedByUserTool) {
      const count = row._count._all;
      const secs = row._sum.durationSeconds || 0;
      const maxStarted = row._max.startedAt || null;

      const cur = userStatsMap.get(row.userId) || {
        totalSessions: 0,
        totalTimeSpentSeconds: 0,
        lastActiveAt: null,
        topToolName: null,
        topToolCount: 0,
      };
      cur.totalSessions += count;
      cur.totalTimeSpentSeconds += secs;
      if (maxStarted && (!cur.lastActiveAt || maxStarted > cur.lastActiveAt)) {
        cur.lastActiveAt = maxStarted;
      }
      if (count > cur.topToolCount) {
        cur.topToolCount = count;
        cur.topToolName = row.toolName;
      }
      userStatsMap.set(row.userId, cur);
    }

    let rows = users.map((u) => {
      const stat = userStatsMap.get(u.id);
      return {
        userId: u.id,
        fullName: u.fullName,
        email: u.email,
        role: u.role,
        isActive: u.isActive,
        mostUsedTool: stat?.topToolName ?? null,
        totalSessions: stat?.totalSessions ?? 0,
        totalTimeSpentSeconds: stat?.totalTimeSpentSeconds ?? 0,
        lastActiveAt: (stat?.lastActiveAt ?? u.lastLoginAt)?.toISOString() ?? null,
        createdAt: u.createdAt.toISOString(),
      };
    });

    if (params.tool && params.tool !== "ALL") {
      rows = rows.filter((r) => r.totalSessions > 0);
    }

    const sortBy = params.sortBy || "usage";
    const asc = params.sortOrder?.toLowerCase() === "asc";
    rows.sort((a, b) => {
      let diff = 0;
      if (sortBy === "timeSpent") {
        diff = a.totalTimeSpentSeconds - b.totalTimeSpentSeconds;
      } else if (sortBy === "lastActive") {
        const ta = a.lastActiveAt ? Date.parse(a.lastActiveAt) : 0;
        const tb = b.lastActiveAt ? Date.parse(b.lastActiveAt) : 0;
        diff = ta - tb;
      } else {
        diff = a.totalSessions - b.totalSessions;
      }
      if (diff === 0) {
        diff = a.totalTimeSpentSeconds - b.totalTimeSpentSeconds;
      }
      return asc ? diff : -diff;
    });

    const total = rows.length;
    const startIdx = (page - 1) * limit;
    const pagedItems = rows.slice(startIdx, startIdx + limit);

    return {
      range: {
        preset: range.preset,
        start: range.start.toISOString(),
        end: range.end.toISOString(),
      },
      availableTools: availableToolsRaw.map((t) => t.toolName),
      items: pagedItems,
      pagination: {
        page,
        limit,
        total,
        totalPages: Math.max(1, Math.ceil(total / limit)),
      },
    };
  }

  public static async getUserActivityDetail(
    userId: string,
    params: {
      preset?: string;
      startDate?: string;
      endDate?: string;
      page?: number;
      limit?: number;
    }
  ) {
    await ToolActivityService.closeStaleSessions();
    const range = parseAnalyticsDateRange(params);
    const page = Math.max(1, params.page || 1);
    const limit = Math.min(100, Math.max(1, params.limit || 50));

    const user = await prisma.user.findUnique({
      where: { id: userId },
      select: {
        id: true,
        fullName: true,
        email: true,
        role: true,
        isActive: true,
        lastLoginAt: true,
        createdAt: true,
      },
    });
    if (!user) {
      throw new AppError(404, "NotFound", "User not found");
    }

    const sessions = await this.safeSessionQuery(
      () =>
        prisma.toolUsageSession.findMany({
          where: {
            userId,
            startedAt: { gte: range.start, lte: range.end },
          },
          orderBy: { startedAt: "desc" },
        }),
      []
    );

    const byTool = new Map<
      string,
      {
        toolId: string;
        toolName: string;
        sessions: number;
        totalTimeSpentSeconds: number;
        lastUsedAt: Date;
        completedCount: number;
        failedCount: number;
      }
    >();

    let totalTimeSpentSeconds = 0;
    let lastActiveAt: Date | null = user.lastLoginAt;

    for (const s of sessions) {
      const dur = Math.max(0, s.durationSeconds || 0);
      totalTimeSpentSeconds += dur;
      if (!lastActiveAt || s.startedAt > lastActiveAt) {
        lastActiveAt = s.startedAt;
      }

      const existing = byTool.get(s.toolName) || {
        toolId: s.toolId,
        toolName: s.toolName,
        sessions: 0,
        totalTimeSpentSeconds: 0,
        lastUsedAt: s.startedAt,
        completedCount: 0,
        failedCount: 0,
      };
      existing.sessions += 1;
      existing.totalTimeSpentSeconds += dur;
      if (s.startedAt > existing.lastUsedAt) existing.lastUsedAt = s.startedAt;
      if (s.status === "COMPLETED") existing.completedCount += 1;
      else if (s.status === "FAILED") existing.failedCount += 1;
      byTool.set(s.toolName, existing);
    }

    const toolBreakdown = Array.from(byTool.values())
      .sort((a, b) =>
        b.sessions !== a.sessions
          ? b.sessions - a.sessions
          : b.totalTimeSpentSeconds - a.totalTimeSpentSeconds
      )
      .map((t) => ({
        toolId: t.toolId,
        toolName: t.toolName,
        sessions: t.sessions,
        totalTimeSpentSeconds: t.totalTimeSpentSeconds,
        avgDurationSeconds: t.sessions > 0 ? Math.round(t.totalTimeSpentSeconds / t.sessions) : 0,
        lastUsedAt: t.lastUsedAt.toISOString(),
        completedCount: t.completedCount,
        failedCount: t.failedCount,
      }));

    const startIdx = (page - 1) * limit;
    const recentActivity = sessions.slice(startIdx, startIdx + limit).map((s) => ({
      id: s.id,
      sessionId: s.sessionId,
      toolId: s.toolId,
      toolName: s.toolName,
      startedAt: s.startedAt.toISOString(),
      endedAt: s.endedAt?.toISOString() ?? null,
      durationSeconds: s.durationSeconds,
      status: s.status,
      operationResult: s.operationResult,
    }));

    return {
      range: {
        preset: range.preset,
        start: range.start.toISOString(),
        end: range.end.toISOString(),
      },
      user: {
        id: user.id,
        fullName: user.fullName,
        email: user.email,
        role: user.role,
        isActive: user.isActive,
        registrationDate: user.createdAt.toISOString(),
      },
      summary: {
        totalToolsUsed: toolBreakdown.length,
        totalSessions: sessions.length,
        totalTimeSpentSeconds,
        mostUsedTool: toolBreakdown[0]?.toolName ?? null,
        lastActiveAt: lastActiveAt?.toISOString() ?? null,
      },
      toolBreakdown,
      recentActivity,
      pagination: {
        page,
        limit,
        total: sessions.length,
        totalPages: Math.max(1, Math.ceil(sessions.length / limit)),
      },
    };
  }
}
