import dotenv from "dotenv";
import path from "path";
import { z } from "zod";

// Ensure .env is loaded from the project root
dotenv.config({ path: path.resolve(__dirname, "../../.env") });

const isProduction = (process.env.NODE_ENV || "development").toLowerCase() === "production";

const envSchema = z.object({
  NODE_ENV: z.enum(["development", "production", "test"]).default("development"),
  PORT: z.coerce.number().default(5000),
  DATABASE_URL: z.string().min(1, "DATABASE_URL is required"),
  DIRECT_URL: z.string().optional().default(""),
  JWT_ACCESS_SECRET: z
    .string()
    .min(32, "JWT_ACCESS_SECRET is required and must be at least 32 characters long"),
  JWT_REFRESH_SECRET: z
    .string()
    .min(32, "JWT_REFRESH_SECRET is required and must be at least 32 characters long"),
  JWT_ACCESS_EXPIRATION: z.string().default("15m"),
  JWT_REFRESH_EXPIRATION: z.string().default("7d"),
  STORAGE_LOCAL_PATH: z.string().default("./uploads"),
  STORAGE_DRIVER: z
    .enum(["local", "s3"])
    .default(
      process.env.STORAGE_DRIVER === "local" || process.env.STORAGE_DRIVER === "s3"
        ? (process.env.STORAGE_DRIVER as "local" | "s3")
        : process.env.AWS_S3_BUCKET && process.env.AWS_ACCESS_KEY_ID
          ? "s3"
          : "local"
    ),
  MAX_FILE_SIZE_BYTES: z.coerce.number().default(26214400),
  CORS_ORIGIN: z.string().default("*"),
  // AWS S3 ap-south-1 (Mumbai) Configuration
  AWS_REGION: z.string().default("ap-south-1"),
  AWS_S3_BUCKET: z.string().optional(),
  AWS_ACCESS_KEY_ID: z.string().optional(),
  AWS_SECRET_ACCESS_KEY: z.string().optional(),
  // Internal AI Microservice Integration
  AI_SERVICE_URL: z.string().default("http://127.0.0.1:8000"),
  INTERNAL_SERVICE_SECRET: z
    .string()
    .min(32, "INTERNAL_SERVICE_SECRET is required and must be at least 32 characters long"),
  // Configurable AI Provider Credentials
  OPENAI_API_KEY: z.string().optional().default(""),
  GEMINI_API_KEY: z.string().optional().default(""),
  GEMINI_MODEL: z.preprocess(
    (val) => (typeof val === "string" && val.trim() === "" ? undefined : val),
    z.string().trim().default("gemini-3.5-flash-lite")
  ),
  GEMINI_TIMEOUT_MS: z.preprocess(
    (val) => (val === "" || val === undefined || val === null ? undefined : val),
    z.coerce.number().int().positive().default(30000)
  ),
  AI_PROVIDER: z.string().optional().default("auto"), // "openai" | "gemini" | "ollama" | "microservice" | "auto"
  OLLAMA_BASE_URL: z.string().optional().default("http://127.0.0.1:11434"),
  OLLAMA_API_KEY: z.string().optional().default(""),
  OLLAMA_MODEL: z.string().optional().default("qwen3:1.7b"),
  OLLAMA_TIMEOUT_MS: z.coerce.number().optional().default(60000),
  OLLAMA_TUNNEL_ENABLED: z
    .preprocess((val) => val === "true" || val === true, z.boolean())
    .default(false),
  OLLAMA_TUNNEL_ACCESS_MODE: z
    .enum(["allowlist", "authenticated"])
    .default("allowlist"),
  OLLAMA_TUNNEL_ALLOWED_EMAILS: z.string().optional().default(""),
  // Razorpay Payment Gateway Configuration
  RAZORPAY_KEY_ID: z.string().optional().default(""),
  RAZORPAY_KEY_SECRET: z.string().optional().default(""),
  RAZORPAY_WEBHOOK_SECRET: z.string().optional().default(""),
  // SMTP Email Delivery Configuration
  SMTP_HOST: z.string().optional().default(""),
  SMTP_PORT: z.coerce.number().optional().default(587),
  SMTP_USER: z.string().optional().default(""),
  SMTP_PASS: z.string().optional().default(""),
  SMTP_SECURE: z.string().optional().default("false"),
  SMTP_FROM: z.string().optional().default("noreply@vertexdocs.com"),
  // Resend Transactional Email & OTP Security
  RESEND_API_KEY: z.string().optional().default(""),
  EMAIL_FROM: z.string().optional().default("JM Vertex Docs <onboarding@resend.dev>"),
  OTP_HMAC_SECRET: z.string().optional().default(""),
  API_BASE_URL: z.string().optional().default("https://api.vertexdocs.com"),
  // Public registration toggle (open by default without admin approval; set to "false" to pause)
  ALLOW_PUBLIC_REGISTRATION: z
    .preprocess((val) => {
      if (val === undefined || val === null || val === "") return true;
      if (typeof val === "boolean") return val;
      return String(val).trim().toLowerCase() !== "false";
    }, z.boolean())
    .default(true),
  // Legal Document Safety Gate
  LEGAL_DOCUMENTS_APPROVED: z
    .preprocess((val) => val === "true" || val === true, z.boolean())
    .default(false),
  // Staging-only registration flag (must remain false in production)
  ALLOW_STAGING_REGISTRATION: z
    .preprocess((val) => val === "true" || val === true, z.boolean())
    .default(false),
  // Optional comma-separated allowlist of approved tester emails or @domains for staging
  STAGING_ALLOWED_EMAILS: z.string().optional().default(""),
  // Google OAuth 2.0 / OpenID Connect
  GOOGLE_WEB_CLIENT_ID: z.string().optional().default(""),
  // Supabase Authentication
  SUPABASE_URL: z.string().url().optional().or(z.literal("")).default(""),
  SUPABASE_PUBLISHABLE_KEY: z.string().optional().default(""),
  SUPABASE_SECRET_KEY: z.string().optional().default(""),
  // Collabora CODE & WOPI Office Integration
  COLLABORA_CODE_URL: z.string().optional().default(""),
  WOPI_BACKEND_URL: z.string().optional().default(""),
}).superRefine((data, ctx) => {
  if (data.NODE_ENV === "production") {
    const otpSecret = (data.OTP_HMAC_SECRET || "").trim();
    if (otpSecret.length < 32) {
      ctx.addIssue({
        code: z.ZodIssueCode.custom,
        path: ["OTP_HMAC_SECRET"],
        message: "OTP_HMAC_SECRET is required in production and must be at least 32 characters long",
      });
    }

    const rawCors = (data.CORS_ORIGIN || "").trim();
    const origins = rawCors
      .split(",")
      .map((o) => o.trim())
      .filter(Boolean);
    if (origins.length === 0 || origins.includes("*")) {
      ctx.addIssue({
        code: z.ZodIssueCode.custom,
        path: ["CORS_ORIGIN"],
        message:
          "CORS_ORIGIN must specify explicit trusted origin URL(s) in production (wildcard '*' is not allowed)",
      });
    } else {
      for (const origin of origins) {
        try {
          const parsed = new URL(origin);
          if (parsed.protocol !== "http:" && parsed.protocol !== "https:") {
            throw new Error("Invalid protocol");
          }
        } catch {
          ctx.addIssue({
            code: z.ZodIssueCode.custom,
            path: ["CORS_ORIGIN"],
            message: `Invalid CORS_ORIGIN entry in production: ${origin}`,
          });
        }
      }
    }
  }
});

const parsedEnv = envSchema.safeParse(process.env);

if (!parsedEnv.success) {
  console.error("Invalid environment configuration:");
  parsedEnv.error.issues.forEach((issue) => {
    console.error(` - ${issue.path.join(".")}: ${issue.message}`);
  });
  process.exit(1);
}

export const env = parsedEnv.data;
