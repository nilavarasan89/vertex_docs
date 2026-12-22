-- CreateTable
CREATE TABLE IF NOT EXISTS "download_tickets" (
    "id" TEXT NOT NULL,
    "ticket_hash" TEXT NOT NULL,
    "user_id" TEXT NOT NULL,
    "resource_type" TEXT NOT NULL,
    "resource_id" TEXT NOT NULL,
    "expires_at" TIMESTAMP(3) NOT NULL,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "download_tickets_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX IF NOT EXISTS "download_tickets_ticket_hash_key" ON "download_tickets"("ticket_hash");

-- CreateIndex
CREATE INDEX IF NOT EXISTS "download_tickets_expires_at_idx" ON "download_tickets"("expires_at");

-- CreateIndex
CREATE INDEX IF NOT EXISTS "download_tickets_user_id_resource_type_resource_id_idx" ON "download_tickets"("user_id", "resource_type", "resource_id");

-- AddForeignKey
ALTER TABLE "download_tickets"
    ADD CONSTRAINT "download_tickets_user_id_fkey"
    FOREIGN KEY ("user_id") REFERENCES "users"("id")
    ON DELETE CASCADE ON UPDATE CASCADE;
