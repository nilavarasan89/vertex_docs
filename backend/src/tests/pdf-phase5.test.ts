import http from "http";
import crypto from "crypto";
import { PDFDocument, rgb, StandardFonts } from "pdf-lib";
import { app } from "../app";
import { prisma } from "../lib/prisma";

interface TestResult {
  name: string;
  passed: boolean;
  error?: string;
}

const results: TestResult[] = [];

function assert(condition: boolean, message: string): void {
  if (!condition) {
    throw new Error(`Assertion failed: ${message}`);
  }
}

function derLen(len: number): Buffer {
  if (len < 0x80) return Buffer.from([len]);
  const bytes: number[] = [];
  let temp = len;
  while (temp > 0) {
    bytes.unshift(temp & 0xff);
    temp >>= 8;
  }
  return Buffer.from([0x80 | bytes.length, ...bytes]);
}

function derWrap(tag: number, content: Buffer): Buffer {
  return Buffer.concat([Buffer.from([tag]), derLen(content.length), content]);
}

function formatAsn1UtcTime(date: Date): Buffer {
  const yy = String(date.getUTCFullYear() % 100).padStart(2, "0");
  const mm = String(date.getUTCMonth() + 1).padStart(2, "0");
  const dd = String(date.getUTCDate()).padStart(2, "0");
  const hh = String(date.getUTCHours()).padStart(2, "0");
  const min = String(date.getUTCMinutes()).padStart(2, "0");
  const ss = String(date.getUTCSeconds()).padStart(2, "0");
  return Buffer.from(`${yy}${mm}${dd}${hh}${min}${ss}Z`, "ascii");
}

function createSelfSignedX509CertPem(commonName: string): string {
  const { publicKey, privateKey } = crypto.generateKeyPairSync("rsa", {
    modulusLength: 2048,
  });
  const spkiDer = publicKey.export({ type: "spki", format: "der" }) as Buffer;
  // sha256WithRSAEncryption AlgorithmIdentifier (1.2.840.113549.1.1.11 + NULL)
  const sigAlgDer = Buffer.from("300d06092a864886f70d01010b0500", "hex");
  const versionDer = derWrap(0xa0, derWrap(0x02, Buffer.from([0x02]))); // v3
  const serialDer = derWrap(0x02, Buffer.from([0x01]));
  const cnOid = Buffer.from("0603550403", "hex"); // 2.5.4.3
  const cnAttr = derWrap(0x30, Buffer.concat([cnOid, derWrap(0x0c, Buffer.from(commonName, "utf8"))]));
  const nameDer = derWrap(0x30, derWrap(0x31, cnAttr));

  const now = new Date();
  const notBefore = new Date(now.getTime() - 24 * 3600 * 1000);
  const notAfter = new Date(now.getTime() + 365 * 24 * 3600 * 1000);
  const validityDer = derWrap(
    0x30,
    Buffer.concat([derWrap(0x17, formatAsn1UtcTime(notBefore)), derWrap(0x17, formatAsn1UtcTime(notAfter))])
  );

  const tbs = derWrap(
    0x30,
    Buffer.concat([versionDer, serialDer, sigAlgDer, nameDer, validityDer, nameDer, spkiDer])
  );
  const signature = crypto.createSign("SHA256").update(tbs).sign(privateKey);
  const sigBitString = derWrap(0x03, Buffer.concat([Buffer.from([0x00]), signature]));
  const certDer = derWrap(0x30, Buffer.concat([tbs, sigAlgDer, sigBitString]));
  const b64 = certDer.toString("base64").match(/.{1,64}/g)!.join("\n");
  return `-----BEGIN CERTIFICATE-----\n${b64}\n-----END CERTIFICATE-----\n`;
}

async function createSamplePdf(pageCount: number, label: string): Promise<Buffer> {
  const pdfDoc = await PDFDocument.create();
  for (let i = 1; i <= pageCount; i++) {
    const page = pdfDoc.addPage([500, 700]);
    page.drawText(`${label} - Page ${i}\nConfidential Document Section ${i} containing sensitive verification data.`, {
      x: 50,
      y: 650,
      size: 14,
      color: rgb(0.1, 0.2, 0.4),
    });
  }
  const bytes = await pdfDoc.save();
  return Buffer.from(bytes);
}

function createSamplePng(): Buffer {
  return Buffer.from(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==",
    "base64"
  );
}

function toBlob(buffer: Buffer | string, type = "application/pdf"): Blob {
  return new Blob([buffer as any], { type });
}

async function runPhase5PdfTestSuite() {
  console.log("=================================================");
  console.log("  Vertex Docs — Phase 5 PDF Security Tests");
  console.log("=================================================\n");

  const server = http.createServer(app);
  await new Promise<void>((resolve) => server.listen(0, resolve));
  const address = server.address() as { port: number };
  const baseUrl = `http://localhost:${address.port}/api`;

  const testUserEmail = `phase5-pdf-${Date.now()}@example.com`;
  const testPassword = "SecurePassword123!";
  let token = "";

  const userBEmail = `phase5-userb-${Date.now()}@example.com`;
  let tokenUserB = "";

  try {
    // 0. Register and upgrade user for testing Cloud Vault operations
    const regRes = await fetch(`${baseUrl}/auth/register`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        email: testUserEmail,
        password: testPassword,
        fullName: "Phase 5 Security Tester",
        termsAccepted: true,
        privacyNoticeAcknowledged: true,
      }),
    });
    const regData = (await regRes.json()) as any;
    token = regData.accessToken;
    assert(!!token, "User access token received");

    await prisma.user.update({
      where: { email: testUserEmail },
      data: {
        storagePlan: "SUBSCRIPTION",
        subscriptionStatus: "ACTIVE",
        storageQuotaBytes: BigInt(5 * 1024 * 1024 * 1024),
      },
    });

    // Register User B for tenant isolation testing
    const regResB = await fetch(`${baseUrl}/auth/register`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        email: userBEmail,
        password: testPassword,
        fullName: "Phase 5 Secondary Tester",
        termsAccepted: true,
        privacyNoticeAcknowledged: true,
      }),
    });
    const regDataB = (await regResB.json()) as any;
    tokenUserB = regDataB.accessToken;
    assert(!!tokenUserB, "User B access token received");

    await prisma.user.update({
      where: { email: userBEmail },
      data: {
        storagePlan: "SUBSCRIPTION",
        subscriptionStatus: "ACTIVE",
        storageQuotaBytes: BigInt(5 * 1024 * 1024 * 1024),
      },
    });

    // ==========================================================
    // 1. POST /api/pdf/protect: Protects PDF with AES-256
    // ==========================================================
    let protectedDocId = "";
    try {
      const samplePdf = await createSamplePdf(3, "Secure File Alpha");
      const form = new FormData();
      form.append("file", toBlob(samplePdf), "alpha.pdf");
      form.append("userPassword", "SecretPass123");
      form.append("ownerPassword", "AdminPass456");
      form.append("allowPrinting", "false");
      form.append("allowCopying", "false");

      const res = await fetch(`${baseUrl}/pdf/protect`, {
        method: "POST",
        headers: { Authorization: `Bearer ${token}` },
        body: form,
      });

      const data = (await res.json()) as any;
      assert(res.status === 200, `Expected 200, got ${res.status}`);
      assert(data.isEncrypted === true, "Document must be reported as encrypted");
      assert(data.algorithm === "AES-256", "Encryption algorithm must be AES-256");
      assert(!!data.document?.id, "Document saved in Cloud Vault");
      protectedDocId = data.document.id;

      results.push({ name: "1. POST /api/pdf/protect encrypts document with AES-256", passed: true });
    } catch (e: any) {
      results.push({ name: "1. POST /api/pdf/protect encrypts document with AES-256", passed: false, error: e.message });
    }

    // ==========================================================
    // 2. POST /api/pdf/protect: Rejects empty password
    // ==========================================================
    try {
      const samplePdf = await createSamplePdf(1, "No Pass File");
      const form = new FormData();
      form.append("file", toBlob(samplePdf), "nopass.pdf");
      form.append("userPassword", "");

      const res = await fetch(`${baseUrl}/pdf/protect`, {
        method: "POST",
        headers: { Authorization: `Bearer ${token}` },
        body: form,
      });

      assert(res.status === 400, `Expected 400 for empty password, got ${res.status}`);
      results.push({ name: "2. POST /api/pdf/protect rejects empty password", passed: true });
    } catch (e: any) {
      results.push({ name: "2. POST /api/pdf/protect rejects empty password", passed: false, error: e.message });
    }

    // ==========================================================
    // 3. POST /api/pdf/unlock: Successfully unlocks with correct password
    // ==========================================================
    let unlockedDocId = "";
    try {
      const form = new FormData();
      form.append("documentId", protectedDocId);
      form.append("password", "SecretPass123");

      const res = await fetch(`${baseUrl}/pdf/unlock`, {
        method: "POST",
        headers: { Authorization: `Bearer ${token}` },
        body: form,
      });

      const data = (await res.json()) as any;
      assert(res.status === 200, `Expected 200, got ${res.status}`);
      assert(data.isEncrypted === false, "Output must be decrypted");
      assert(data.pageCount === 3, "Output preserves all 3 pages");
      assert(!!data.document?.id, "Decrypted document saved in Cloud Vault");
      unlockedDocId = data.document.id;

      results.push({ name: "3. POST /api/pdf/unlock decrypts with correct password", passed: true });
    } catch (e: any) {
      results.push({ name: "3. POST /api/pdf/unlock decrypts with correct password", passed: false, error: e.message });
    }

    // ==========================================================
    // 4. POST /api/pdf/unlock: Rejects incorrect password with 401
    // ==========================================================
    try {
      const form = new FormData();
      form.append("documentId", protectedDocId);
      form.append("password", "WrongPassword999");

      const res = await fetch(`${baseUrl}/pdf/unlock`, {
        method: "POST",
        headers: { Authorization: `Bearer ${token}` },
        body: form,
      });

      assert(res.status === 401, `Expected 401 for incorrect password, got ${res.status}`);
      results.push({ name: "4. POST /api/pdf/unlock rejects incorrect password with 401", passed: true });
    } catch (e: any) {
      results.push({ name: "4. POST /api/pdf/unlock rejects incorrect password with 401", passed: false, error: e.message });
    }

    // ==========================================================
    // 5. POST /api/pdf/sign: Visual e-signature overlay
    // ==========================================================
    try {
      const samplePdf = await createSamplePdf(2, "Signing Test");
      const sigPng = createSamplePng();

      const form = new FormData();
      form.append("file", toBlob(samplePdf), "doc_to_sign.pdf");
      form.append("type", "visual");
      form.append("signatureBase64", `data:image/png;base64,${sigPng.toString("base64")}`);
      form.append("page", "1");
      form.append("x", "100");
      form.append("y", "120");
      form.append("width", "160");
      form.append("height", "50");

      const res = await fetch(`${baseUrl}/pdf/sign`, {
        method: "POST",
        headers: { Authorization: `Bearer ${token}` },
        body: form,
      });

      const data = (await res.json()) as any;
      assert(res.status === 200, `Expected 200, got ${res.status}`);
      assert(data.type === "visual", "Signature type is visual");
      assert(data.signatureDetails.isCryptographicallyVerified === false, "Visual e-signature marked unverified");
      assert(!!data.document?.id, "Signed document saved in Cloud Vault");

      results.push({ name: "5. POST /api/pdf/sign applies visual electronic signature overlay", passed: true });
    } catch (e: any) {
      results.push({ name: "5. POST /api/pdf/sign applies visual electronic signature overlay", passed: false, error: e.message });
    }

    // ==========================================================
    // 6. POST /api/pdf/sign: Rejects visual signing without signature image
    // ==========================================================
    try {
      const samplePdf = await createSamplePdf(1, "No Image Sign");
      const form = new FormData();
      form.append("file", toBlob(samplePdf), "nosig.pdf");
      form.append("type", "visual");

      const res = await fetch(`${baseUrl}/pdf/sign`, {
        method: "POST",
        headers: { Authorization: `Bearer ${token}` },
        body: form,
      });

      assert(res.status === 400, `Expected 400 for missing signature, got ${res.status}`);
      results.push({ name: "6. POST /api/pdf/sign rejects missing visual signature image", passed: true });
    } catch (e: any) {
      results.push({ name: "6. POST /api/pdf/sign rejects missing visual signature image", passed: false, error: e.message });
    }

    // ==========================================================
    // 7. POST /api/pdf/sign: Rejects invalid certificate & verifies valid X.509 cert
    // ==========================================================
    try {
      const samplePdf = await createSamplePdf(2, "Digital Sign Test");
      const invalidCert = Buffer.alloc(64, 0x5a); // Non-X.509, non-PKCS#12 dummy payload

      const badForm = new FormData();
      badForm.append("file", toBlob(samplePdf), "doc_invalid_cert.pdf");
      badForm.append("type", "digital");
      badForm.append("certificateBase64", `data:application/x-pkcs12;base64,${invalidCert.toString("base64")}`);
      badForm.append("signerName", "Dr. Jane Doe");
      badForm.append("reason", "Invalid Certificate Negative Check");

      const badRes = await fetch(`${baseUrl}/pdf/sign`, {
        method: "POST",
        headers: { Authorization: `Bearer ${token}` },
        body: badForm,
      });
      assert(badRes.status === 400, `Expected invalid certificate to be rejected with 400, got ${badRes.status}`);

      const validCertPem = createSelfSignedX509CertPem("Dr. Jane Doe");
      const form = new FormData();
      form.append("file", toBlob(samplePdf), "doc_cert.pdf");
      form.append("type", "digital");
      form.append("certificateBase64", Buffer.from(validCertPem, "utf8").toString("base64"));
      form.append("signerName", "Dr. Jane Doe");
      form.append("reason", "Official Verification & Audit Approval");

      const res = await fetch(`${baseUrl}/pdf/sign`, {
        method: "POST",
        headers: { Authorization: `Bearer ${token}` },
        body: form,
      });

      const data = (await res.json()) as any;
      assert(res.status === 200, `Expected 200 for valid X.509 certificate, got ${res.status}`);
      assert(data.type === "digital", "Signature type is digital");
      assert(data.signatureDetails.isCryptographicallyVerified === true, "Marked as cryptographically verified");
      assert(data.signatureDetails.signerName === "Dr. Jane Doe", "Signer name preserved");

      results.push({ name: "7. POST /api/pdf/sign rejects invalid cert and verifies valid X.509 certificate", passed: true });
    } catch (e: any) {
      results.push({ name: "7. POST /api/pdf/sign rejects invalid cert and verifies valid X.509 certificate", passed: false, error: e.message });
    }

    // ==========================================================
    // 8. POST /api/pdf/redact: Redacts text query and purges metadata
    // ==========================================================
    try {
      const samplePdf = await createSamplePdf(3, "CONFIDENTIAL_PATIENT_RECORD");
      const form = new FormData();
      form.append("file", toBlob(samplePdf), "record.pdf");
      form.append("searchQuery", "CONFIDENTIAL_PATIENT_RECORD");
      form.append("sanitizeMetadata", "true");

      const res = await fetch(`${baseUrl}/pdf/redact`, {
        method: "POST",
        headers: { Authorization: `Bearer ${token}` },
        body: form,
      });

      const data = (await res.json()) as any;
      assert(res.status === 200, `Expected 200, got ${res.status}`);
      assert(data.redactedOccurrences > 0, "Redaction marks applied");
      assert(data.metadataSanitized === true, "Metadata reported sanitized");
      assert(!!data.document?.id, "Redacted document saved in vault");

      results.push({ name: "8. POST /api/pdf/redact applies text redaction and sanitizes metadata", passed: true });
    } catch (e: any) {
      results.push({ name: "8. POST /api/pdf/redact applies text redaction and sanitizes metadata", passed: false, error: e.message });
    }

    // ==========================================================
    // 9. POST /api/pdf/redact: Coordinate-based region redaction
    // ==========================================================
    try {
      const samplePdf = await createSamplePdf(2, "Coordinate Redact Test");
      const regions = [
        { page: 1, x: 50, y: 500, width: 300, height: 40 },
        { page: 2, x: 50, y: 600, width: 250, height: 35 },
      ];

      const form = new FormData();
      form.append("file", toBlob(samplePdf), "coord_redact.pdf");
      form.append("regions", JSON.stringify(regions));

      const res = await fetch(`${baseUrl}/pdf/redact`, {
        method: "POST",
        headers: { Authorization: `Bearer ${token}` },
        body: form,
      });

      const data = (await res.json()) as any;
      assert(res.status === 200, `Expected 200, got ${res.status}`);
      assert(data.redactedOccurrences === 2, "Both regions redacted");

      results.push({ name: "9. POST /api/pdf/redact permanently censors defined bounding regions", passed: true });
    } catch (e: any) {
      results.push({ name: "9. POST /api/pdf/redact permanently censors defined bounding regions", passed: false, error: e.message });
    }

    // ==========================================================
    // 10. POST /api/pdf/compare: Compares two identical documents
    // ==========================================================
    try {
      const pdfA = await createSamplePdf(2, "Identical Baseline");
      const pdfB = await createSamplePdf(2, "Identical Baseline");

      const form = new FormData();
      form.append("fileA", toBlob(pdfA), "doc_a.pdf");
      form.append("fileB", toBlob(pdfB), "doc_b.pdf");

      const res = await fetch(`${baseUrl}/pdf/compare`, {
        method: "POST",
        headers: { Authorization: `Bearer ${token}` },
        body: form,
      });

      const data = (await res.json()) as any;
      assert(res.status === 200, `Expected 200, got ${res.status}`);
      assert(data.comparison.isIdentical === true, "Identical documents reported identical");
      assert(data.comparison.similarityPercentage === 100, "100% similarity");
      assert(data.comparison.totalAdditions === 0, "Zero additions");
      assert(data.comparison.totalDeletions === 0, "Zero deletions");

      results.push({ name: "10. POST /api/pdf/compare reports 100% match for identical PDFs", passed: true });
    } catch (e: any) {
      results.push({ name: "10. POST /api/pdf/compare reports 100% match for identical PDFs", passed: false, error: e.message });
    }

    // ==========================================================
    // 11. POST /api/pdf/compare: Detects additions and deletions
    // ==========================================================
    try {
      const pdfA = await createSamplePdf(1, "Original Contract Terms A");
      const pdfB = await createSamplePdf(1, "Revised Settlement Terms B with New Additions");

      const form = new FormData();
      form.append("fileA", toBlob(pdfA), "contract_v1.pdf");
      form.append("fileB", toBlob(pdfB), "contract_v2.pdf");

      const res = await fetch(`${baseUrl}/pdf/compare`, {
        method: "POST",
        headers: { Authorization: `Bearer ${token}` },
        body: form,
      });

      const data = (await res.json()) as any;
      assert(res.status === 200, `Expected 200, got ${res.status}`);
      assert(data.comparison.isIdentical === false, "Differences detected");
      assert(data.comparison.totalAdditions > 0, "Additions identified");
      assert(data.comparison.totalDeletions > 0, "Deletions identified");
      assert(data.comparison.pageComparisons.length === 1, "Page comparison rendered");

      results.push({ name: "11. POST /api/pdf/compare detects additions and deletions", passed: true });
    } catch (e: any) {
      results.push({ name: "11. POST /api/pdf/compare detects additions and deletions", passed: false, error: e.message });
    }

    // ==========================================================
    // 12. POST /api/pdf/compare: Handles differing page counts
    // ==========================================================
    try {
      const pdfA = await createSamplePdf(2, "Two Page Baseline");
      const pdfB = await createSamplePdf(4, "Four Page Expansion");

      const form = new FormData();
      form.append("fileA", toBlob(pdfA), "short.pdf");
      form.append("fileB", toBlob(pdfB), "long.pdf");

      const res = await fetch(`${baseUrl}/pdf/compare`, {
        method: "POST",
        headers: { Authorization: `Bearer ${token}` },
        body: form,
      });

      const data = (await res.json()) as any;
      assert(res.status === 200, `Expected 200, got ${res.status}`);
      assert(data.comparison.docAPageCount === 2, "Doc A has 2 pages");
      assert(data.comparison.docBPageCount === 4, "Doc B has 4 pages");
      assert(data.comparison.pageComparisons.length === 4, "Page comparisons cover max pages");

      results.push({ name: "12. POST /api/pdf/compare handles different page counts gracefully", passed: true });
    } catch (e: any) {
      results.push({ name: "12. POST /api/pdf/compare handles different page counts gracefully", passed: false, error: e.message });
    }

    // ==========================================================
    // 13. Tenant Isolation: User B cannot access User A's protected document
    // ==========================================================
    try {
      const form = new FormData();
      form.append("documentId", protectedDocId);
      form.append("password", "SecretPass123");

      const res = await fetch(`${baseUrl}/pdf/unlock`, {
        method: "POST",
        headers: { Authorization: `Bearer ${tokenUserB}` },
        body: form,
      });

      assert(res.status === 404, `Expected 404 for cross-user document access, got ${res.status}`);
      results.push({ name: "13. Tenant isolation prevents User B accessing User A's document", passed: true });
    } catch (e: any) {
      results.push({ name: "13. Tenant isolation prevents User B accessing User A's document", passed: false, error: e.message });
    }

    // ==========================================================
    // 14. Authentication: Unauthenticated requests rejected
    // ==========================================================
    try {
      const res = await fetch(`${baseUrl}/pdf/protect`, {
        method: "POST",
      });

      assert(res.status === 401, `Expected 401 for unauthenticated request, got ${res.status}`);
      results.push({ name: "14. PDF security endpoints reject unauthenticated requests", passed: true });
    } catch (e: any) {
      results.push({ name: "14. PDF security endpoints reject unauthenticated requests", passed: false, error: e.message });
    }
  } finally {
    // Cleanup test users and documents
    try {
      await prisma.document.deleteMany({
        where: { user: { email: { in: [testUserEmail, userBEmail] } } },
      });
      await prisma.refreshToken.deleteMany({
        where: { user: { email: { in: [testUserEmail, userBEmail] } } },
      });
      await prisma.user.deleteMany({
        where: { email: { in: [testUserEmail, userBEmail] } },
      });
    } catch {}

    server.close();
  }

  // Summary
  console.log("==================== Test Results ====================");
  let failed = 0;
  for (const r of results) {
    if (r.passed) {
      console.log(`  ✓ ${r.name}`);
    } else {
      console.log(`  ✗ ${r.name}: ${r.error}`);
      failed++;
    }
  }
  console.log("======================================================");

  if (failed > 0) {
    console.error(`\n${failed} Phase 5 PDF test(s) failed.`);
    process.exit(1);
  } else {
    console.log(`\nAll ${results.length}/${results.length} Phase 5 PDF tests passed! 🚀\n`);
  }
}

runPhase5PdfTestSuite().catch((e) => {
  console.error("Test execution failed:", e);
  process.exit(1);
});
