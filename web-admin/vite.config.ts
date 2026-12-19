import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";

const PROD_API_ORIGIN = "https://vertex-docs-mobile-app-development.onrender.com";

export default defineConfig(({ command, mode }) => {
  const isLocalDev = command === "serve" && mode === "development";
  const proxyTarget =
    (globalThis as any).process?.env?.VITE_PROXY_TARGET ||
    (isLocalDev ? PROD_API_ORIGIN : "http://localhost:5000");

  // In local Vite development mode only, route client requests via same-origin `/api`
  // unless VITE_API_BASE_URL is explicitly configured.
  // Production builds (`vite build`) and staging mode remain completely unaffected.
  if (isLocalDev && !(globalThis as any).process.env.VITE_API_BASE_URL) {
    (globalThis as any).process.env.VITE_API_BASE_URL = "/api";
  }

  return {
    plugins: [react()],
    server: {
      port: 5173,
      proxy: {
        "/api": {
          target: proxyTarget,
          changeOrigin: true,
          secure: proxyTarget.startsWith("https://"),
        },
      },
    },
    test: {
      environment: "jsdom",
      globals: true,
      setupFiles: "./src/test/setup.ts",
    },
  };
});
