-- Additive migration for user activity tracking and tool usage analytics
CREATE TABLE IF NOT EXISTS "tool_usage_sessions" (
    "id" TEXT NOT NULL,
    "user_id" TEXT NOT NULL,
    "tool_id" TEXT NOT NULL,
    "tool_name" TEXT NOT NULL,
    "session_id" TEXT NOT NULL,
    "started_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "ended_at" TIMESTAMP(3),
    "last_heartbeat_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "duration_seconds" INTEGER NOT NULL DEFAULT 0,
    "active_seconds" INTEGER NOT NULL DEFAULT 0,
    "status" TEXT NOT NULL DEFAULT 'ACTIVE',
    "operation_result" TEXT,
    "metadata" JSONB,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "tool_usage_sessions_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX IF NOT EXISTS "tool_usage_sessions_session_id_key" ON "tool_usage_sessions"("session_id");
CREATE INDEX IF NOT EXISTS "tool_usage_sessions_user_id_idx" ON "tool_usage_sessions"("user_id");
CREATE INDEX IF NOT EXISTS "tool_usage_sessions_tool_name_idx" ON "tool_usage_sessions"("tool_name");
CREATE INDEX IF NOT EXISTS "tool_usage_sessions_tool_id_idx" ON "tool_usage_sessions"("tool_id");
CREATE INDEX IF NOT EXISTS "tool_usage_sessions_status_idx" ON "tool_usage_sessions"("status");
CREATE INDEX IF NOT EXISTS "tool_usage_sessions_started_at_idx" ON "tool_usage_sessions"("started_at");
CREATE INDEX IF NOT EXISTS "tool_usage_sessions_user_id_started_at_idx" ON "tool_usage_sessions"("user_id", "started_at");

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'tool_usage_sessions_user_id_fkey'
    ) THEN
        ALTER TABLE "tool_usage_sessions"
            ADD CONSTRAINT "tool_usage_sessions_user_id_fkey"
            FOREIGN KEY ("user_id") REFERENCES "users"("id")
            ON DELETE CASCADE ON UPDATE CASCADE;
    END IF;
END $$;
