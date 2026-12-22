import { buildCorsOptions } from "../app";

function assert(condition: boolean, message: string): void {
  if (!condition) {
    throw new Error(`Assertion failed: ${message}`);
  }
}

function evalOrigin(opts: ReturnType<typeof buildCorsOptions>, origin: string | undefined): Promise<boolean> {
  return new Promise((resolve, reject) => {
    const fn = opts.origin as (
      origin: string | undefined,
      cb: (err: Error | null, allow?: boolean) => void
    ) => void;
    fn(origin, (err, allow) => {
      if (err) reject(err);
      else resolve(Boolean(allow));
    });
  });
}

async function runCorsTests() {
  console.log("=================================================");
  console.log("  Vertex Docs — Production CORS Unit Tests");
  console.log("=================================================\n");

  // 1. Production rejects wildcard '*' or empty CORS_ORIGIN
  let rejectedWildcard = false;
  try {
    buildCorsOptions("*", "production");
  } catch {
    rejectedWildcard = true;
  }
  assert(rejectedWildcard, "Production must reject wildcard CORS_ORIGIN='*'");

  let rejectedEmpty = false;
  try {
    buildCorsOptions("   ", "production");
  } catch {
    rejectedEmpty = true;
  }
  assert(rejectedEmpty, "Production must reject empty CORS_ORIGIN");
  console.log("  [PASS] 1. Production fails closed on wildcard or empty CORS_ORIGIN");

  // 2. Wildcard in development must NEVER enable credentials
  const devCors = buildCorsOptions("*", "development");
  assert(devCors.credentials === false, "Wildcard origin must disable credentials");
  assert(await evalOrigin(devCors, "http://localhost:5173"), "Dev wildcard allows localhost");
  console.log("  [PASS] 2. Non-production wildcard keeps credentials=false");

  // 3. Production explicit origins allow trusted admin, allow native mobile (no Origin), reject rogue origin
  const prodCors = buildCorsOptions(
    "https://jm-vertex-docs-admin.onrender.com, https://vertexdocs.com",
    "production"
  );
  assert(prodCors.credentials === true, "Explicit production origins enable credentials");
  assert(
    await evalOrigin(prodCors, "https://jm-vertex-docs-admin.onrender.com"),
    "Trusted admin origin must be allowed"
  );
  assert(
    await evalOrigin(prodCors, undefined),
    "Native mobile / origin-less clients must be allowed"
  );
  assert(
    !(await evalOrigin(prodCors, "https://evil.example.com")),
    "Untrusted browser origin must be rejected"
  );
  console.log("  [PASS] 3. Production CORS allows explicit trusted & mobile clients, blocks untrusted origins\n");
}

runCorsTests().catch((err) => {
  console.error("[FAIL]", err);
  process.exit(1);
});
