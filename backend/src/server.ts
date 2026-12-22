import { app } from "./app";
import { env } from "./config/environment";
import { connectWithRetry, disconnectPrisma } from "./lib/prisma";
import { startServer } from "./startup";

async function main(): Promise<void> {
  const connected = await connectWithRetry({
    maxAttempts: 3,
    baseDelayMs: 500,
    maxDelayMs: 3000,
  });

  if (!connected) {
    throw new Error("Database unreachable during startup connection check.");
  }

  startServer({
    app,
    port: env.PORT,
    nodeEnv: env.NODE_ENV,
    prismaClient: { $disconnect: disconnectPrisma },
  });
}

main().catch(async (error: any) => {
  console.error(
    "[Vertex Docs Backend] Fatal startup error during database migration. Refusing to accept traffic.",
    error?.message || error
  );
  await disconnectPrisma().catch(() => {});
  process.exit(1);
});
