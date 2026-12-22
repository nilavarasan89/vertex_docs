import http from "http";
import crypto from "crypto";
import { app } from "../app";
import {
  DownloadResourceType,
  DownloadTicketRecord,
  DownloadTicketService,
  DownloadTicketStore,
} from "../services/download-ticket.service";
import { prisma } from "../lib/prisma";
import { signAccessToken } from "../utils/token";
import { AppError } from "../errors/app-error";
import { DocumentService } from "../services/document.service";
import { S3Service } from "../services/s3.service";

class MockDownloadTicketStore implements DownloadTicketStore {
  public readonly rows = new Map<
    string,
    { record: DownloadTicketRecord; expiresAtMs: number }
  >();

  async purgeExpired(): Promise<void> {
    const now = Date.now();
    for (const [hash, entry] of this.rows.entries()) {
      if (now >= entry.expiresAtMs) this.rows.delete(hash);
    }
  }

  async insertTicket(
    _id: string,
    ticketHash: string,
    record: DownloadTicketRecord,
    ttlSeconds: number
  ): Promise<void> {
    this.rows.set(ticketHash, {
      record,
      expiresAtMs: Date.now() + ttlSeconds * 1000,
    });
  }

  async consumeByHash(
    ticketHash: string,
    resourceType: DownloadResourceType,
    resourceId: string
  ): Promise<DownloadTicketRecord | null> {
    const entry = this.rows.get(ticketHash);
    if (!entry) return null;
    if (Date.now() >= entry.expiresAtMs) {
      this.rows.delete(ticketHash);
      return null;
    }
    if (
      entry.record.resourceType !== resourceType ||
      entry.record.resourceId !== resourceId
    ) {
      return null;
    }
    this.rows.delete(ticketHash);
    return entry.record;
  }
}

function assert(condition: boolean, message: string): void {
  if (!condition) {
    throw new Error(`Assertion failed: ${message}`);
  }
}

async function runDownloadTicketTests() {
  console.log("=================================================");
  console.log("  Vertex Docs — Single-Use Download Ticket Tests");
  console.log("=================================================\n");

  const store = new MockDownloadTicketStore();
  DownloadTicketService.setStoreForTesting(store);

  const origFindUnique = prisma.user.findUnique;
  const origGetDocForDownload = DocumentService.getDocumentForDownload;
  const origGetDocById = DocumentService.getDocumentById;
  const origShouldUseS3 = S3Service.shouldUseS3;

  const ownerId = "11111111-1111-4111-8111-111111111111";
  const otherUserId = "22222222-2222-4222-8222-222222222222";
  const docId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  const otherDocId = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";

  let passed = 0;

  try {
    // Test 1: SHA-256 hash-only storage, single-use consumption, replay & cross-resource rejection
    {
      const issued = await DownloadTicketService.issueTicket({
        userId: ownerId,
        resourceType: "DOCUMENT",
        resourceId: docId,
      });
      assert(issued.ticket.length === 64, "Ticket must be 64 hex chars");
      assert(!store.rows.has(issued.ticket), "Raw ticket must never be stored in DB");
      const expectedHash = crypto.createHash("sha256").update(issued.ticket).digest("hex");
      assert(store.rows.has(expectedHash), "Only SHA-256 hash must be stored");

      const wrongResource = await DownloadTicketService.consumeTicket(
        issued.ticket,
        "DOCUMENT",
        otherDocId
      );
      assert(wrongResource === null, "Ticket bound to docId must fail for otherDocId");

      const wrongType = await DownloadTicketService.consumeTicket(
        issued.ticket,
        "OFFICE_SESSION",
        docId
      );
      assert(wrongType === null, "Ticket bound to DOCUMENT must fail for OFFICE_SESSION");

      const valid = await DownloadTicketService.consumeTicket(
        issued.ticket,
        "DOCUMENT",
        docId
      );
      assert(valid !== null && valid.userId === ownerId, "Valid ticket must consume once");

      const replay = await DownloadTicketService.consumeTicket(
        issued.ticket,
        "DOCUMENT",
        docId
      );
      assert(replay === null, "Single-use ticket replay must fail");
      passed++;
      console.log("  [PASS] 1. SHA-256 hash storage, resource binding, and single-use replay rejection");
    }

    // Test 2: Expired ticket rejected
    {
      const issued = await DownloadTicketService.issueTicket(
        { userId: ownerId, resourceType: "DOCUMENT", resourceId: docId },
        5000
      );
      const hash = DownloadTicketService.hashTicket(issued.ticket);
      const entry = store.rows.get(hash)!;
      entry.expiresAtMs = Date.now() - 1000;

      const consumed = await DownloadTicketService.consumeTicket(
        issued.ticket,
        "DOCUMENT",
        docId
      );
      assert(consumed === null, "Expired ticket must be rejected");
      passed++;
      console.log("  [PASS] 2. Expired download ticket is rejected");
    }

    // Test 3: End-to-end HTTP download route rejects ?token= JWT, honors single-use ?ticket= and Bearer
    {
      const samplePdfBuffer = Buffer.from("%PDF-1.4\n%Test\n", "utf8");
      const tmpPath = require("path").join(require("os").tmpdir(), `vdocs_ticket_${Date.now()}.pdf`);
      require("fs").writeFileSync(tmpPath, samplePdfBuffer);

      (prisma.user as any).findUnique = async ({ where: { id } }: any) => {
        if (id === ownerId || id === otherUserId) {
          return {
            id,
            email: id === ownerId ? "owner@example.com" : "other@example.com",
            role: "USER",
            isActive: true,
            storagePlan: "PRO_MONTHLY",
            subscriptionStatus: "ACTIVE",
            subscriptionExpiresAt: new Date(Date.now() + 86400_000),
            subscriptionEndDate: new Date(Date.now() + 86400_000),
            useCustomPermissions: false,
            customPermissions: [],
          };
        }
        return null;
      };

      (DocumentService as any).getDocumentById = async (requestedDocId: string, uid: string) => {
        if (requestedDocId === docId && uid === ownerId) {
          return { id: docId, userId: ownerId, originalName: "sample.pdf" };
        }
        throw new AppError(403, "Forbidden", "Forbidden");
      };

      (DocumentService as any).getDocumentForDownload = async (requestedDocId: string, uid: string) => {
        if (requestedDocId !== docId || uid !== ownerId) {
          throw new AppError(403, "Forbidden", "Forbidden");
        }
        return {
          document: {
            id: docId,
            originalName: "sample.pdf",
            mimeType: "application/pdf",
            fileSizeBytes: BigInt(samplePdfBuffer.length),
          },
          isS3: false,
          absoluteFilePath: tmpPath,
        };
      };
      (S3Service as any).shouldUseS3 = () => false;

      const server = http.createServer(app);
      await new Promise<void>((resolve) => server.listen(0, resolve));
      const { port } = server.address() as { port: number };
      const baseUrl = `http://localhost:${port}/api`;

      try {
        const ownerJwt = signAccessToken({
          id: ownerId,
          email: "owner@example.com",
          role: "USER",
        });
        const otherJwt = signAccessToken({
          id: otherUserId,
          email: "other@example.com",
          role: "USER",
        });

        // 3a: Reject ?token= JWT on download endpoint and on normal authenticated endpoints
        const queryJwtDownload = await fetch(
          `${baseUrl}/documents/${docId}/download?token=${encodeURIComponent(ownerJwt)}`
        );
        assert(queryJwtDownload.status === 401, `Expected 401 for ?token= download, got ${queryJwtDownload.status}`);

        const queryJwtList = await fetch(
          `${baseUrl}/documents?token=${encodeURIComponent(ownerJwt)}`
        );
        assert(queryJwtList.status === 401, `Expected 401 for ?token= on /documents, got ${queryJwtList.status}`);

        // 3b: Non-owner cannot mint download ticket
        const badMint = await fetch(`${baseUrl}/documents/${docId}/download-ticket`, {
          method: "POST",
          headers: { Authorization: `Bearer ${otherJwt}` },
        });
        assert(badMint.status === 403, `Expected 403 for cross-user mint, got ${badMint.status}`);

        // 3c: Owner mints single-use ticket -> works once -> replay rejected -> cross-doc rejected
        const mintRes = await fetch(`${baseUrl}/documents/${docId}/download-ticket`, {
          method: "POST",
          headers: { Authorization: `Bearer ${ownerJwt}` },
        });
        assert(mintRes.status === 201, `Expected 201 minting ticket, got ${mintRes.status}`);
        const minted = (await mintRes.json()) as any;
        assert(typeof minted.ticket === "string" && minted.ticket.length === 64, "Missing raw ticket");
        assert(minted.downloadUrl.includes(`?ticket=${minted.ticket}`), "downloadUrl must contain ?ticket=");

        const wrongDocRes = await fetch(
          `${baseUrl}/documents/${otherDocId}/download?ticket=${encodeURIComponent(minted.ticket)}`
        );
        assert(wrongDocRes.status === 401, `Expected 401 for mismatched docId, got ${wrongDocRes.status}`);

        const okRes = await fetch(
          `${baseUrl}/documents/${docId}/download?ticket=${encodeURIComponent(minted.ticket)}`
        );
        assert(okRes.status === 200, `Expected 200 for valid single-use ticket, got ${okRes.status}`);
        const bytes = Buffer.from(await okRes.arrayBuffer());
        assert(bytes.toString("utf8").startsWith("%PDF-1.4"), "Downloaded bytes must match PDF");

        const replayRes = await fetch(
          `${baseUrl}/documents/${docId}/download?ticket=${encodeURIComponent(minted.ticket)}`
        );
        assert(replayRes.status === 401, `Expected 401 on ticket replay, got ${replayRes.status}`);

        // 3d: Standard Authorization Bearer download still works
        const bearerRes = await fetch(`${baseUrl}/documents/${docId}/download`, {
          headers: { Authorization: `Bearer ${ownerJwt}` },
        });
        assert(bearerRes.status === 200, `Expected 200 for Authorization Bearer download, got ${bearerRes.status}`);
      } finally {
        await new Promise<void>((resolve) => server.close(() => resolve()));
        require("fs").rmSync(tmpPath, { force: true });
      }
      passed++;
      console.log("  [PASS] 3. HTTP download route enforces single-use tickets, rejects ?token= JWTs, preserves Bearer");
    }

    console.log(`\nAll ${passed} download-ticket security tests passed!\n`);
  } finally {
    DownloadTicketService.resetStoreForTesting();
    (prisma.user as any).findUnique = origFindUnique;
    (DocumentService as any).getDocumentForDownload = origGetDocForDownload;
    (DocumentService as any).getDocumentById = origGetDocById;
    (S3Service as any).shouldUseS3 = origShouldUseS3;
  }
}

runDownloadTicketTests().catch((err) => {
  console.error("[FAIL]", err);
  process.exit(1);
});
