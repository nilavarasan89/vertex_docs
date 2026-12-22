import assert from "node:assert/strict";
import { AiProviderManager } from "../lib/ai-provider";
import { env } from "../config/environment";
import { AssistantService } from "../modules/assistant/services/assistant.service";
import { AiService } from "../services/ai.service";
import { AiClient } from "../lib/ai-client";
import { prisma } from "../lib/prisma";

async function run() {
  // 1. Default Gemini model check
  assert.ok(env.GEMINI_MODEL.trim().length > 0, "GEMINI_MODEL must be non-empty");
  if (!process.env.GEMINI_MODEL) {
    assert.equal(env.GEMINI_MODEL, "gemini-3.5-flash-lite");
  }

  // 2. Redaction checks (including AQ. format keys)
  const sampleAqKey = "AQ.Ab8RN6FakeSecretKeyExample1234567890";
  const sampleAizaKey = "AIzaSyFakeSecretKeyExample1234567890";
  const sanitized = AiProviderManager.sanitizeErrorMessage(
    `Request failed for key=${sampleAqKey} alt=${sampleAizaKey} Bearer mySecretToken123`
  );
  assert.ok(!sanitized.includes(sampleAqKey), "AQ. key must be redacted");
  assert.ok(!sanitized.includes(sampleAizaKey), "AIza key must be redacted");
  assert.ok(!sanitized.includes("mySecretToken123"), "Bearer token must be redacted");
  assert.ok(sanitized.includes("[REDACTED_KEY]"), "Should contain redaction marker");

  // 3. AssistantService.getStatus includes active model and Gemini provider
  const origGetStatus = AiProviderManager.getProviderStatus;
  try {
    AiProviderManager.getProviderStatus = async () => ({
      configured: true,
      activeProvider: "gemini",
      model: "gemini-3.5-flash-lite",
    });
    const status = await AssistantService.getStatus();
    assert.equal(status.online, true);
    assert.equal(status.configured, true);
    assert.equal(status.provider, "gemini");
    assert.equal(status.model, "gemini-3.5-flash-lite");
  } finally {
    AiProviderManager.getProviderStatus = origGetStatus;
  }

  // 4. AiService.postMessage falls back cleanly to AiProviderManager when ai-service is offline or no document is attached
  const origFindFirst = prisma.aiConversation.findFirst;
  const origUpdate = prisma.aiConversation.update;
  const origMsgCreate = prisma.aiMessage.create;
  const origMsgFindMany = prisma.aiMessage.findMany;
  const origChunkFindMany = prisma.documentChunk.findMany;
  const origQueryRag = AiClient.queryRag;
  const origIsConfigured = AiProviderManager.isConfigured;
  const origGenerateCompletion = AiProviderManager.generateCompletion;

  const createdMessages: any[] = [];
  try {
    (prisma.aiConversation as any).findFirst = async () => ({
      id: "conv-test-1",
      documentId: "doc-test-1",
      document: { title: "Sample.pdf", fileName: "sample.pdf" },
    });
    (prisma.aiConversation as any).update = async () => ({ id: "conv-test-1" });
    (prisma.aiMessage as any).create = async ({ data }: any) => {
      const msg = { id: `msg-${createdMessages.length + 1}`, ...data, createdAt: new Date() };
      createdMessages.push(msg);
      return msg;
    };
    (prisma.aiMessage as any).findMany = async () => [];
    (prisma.documentChunk as any).findMany = async () => [
      {
        id: "chunk-1",
        chunkIndex: 0,
        pageNumber: 1,
        heading: "Summary",
        content: "Vertex Docs Gemini chatbot uses gemini-3.5-flash-lite.",
        embeddingJson: null,
      },
    ];
    AiClient.queryRag = async () => {
      throw new Error("ECONNREFUSED");
    };
    AiProviderManager.isConfigured = () => true;
    AiProviderManager.generateCompletion = async (prompt, opts) => {
      assert.ok(prompt.includes("Vertex Docs Gemini chatbot"), "Should pass document chunk context");
      assert.equal(opts?.maxTokens, 1024);
      return {
        text: "It uses gemini-3.5-flash-lite [Page 1].",
        model: "gemini-3.5-flash-lite",
        tokensUsed: 18,
      };
    };

    const result = await AiService.postMessage("user-1", "conv-test-1", {
      content: "Which Gemini model does Vertex Docs use?",
    });

    assert.equal(result.aiStatus, "COMPLETED");
    assert.ok(result.assistantMessage, "Expected persisted assistantMessage");
    assert.equal(result.assistantMessage.modelName, "gemini-3.5-flash-lite");
    assert.equal(result.assistantMessage.content, "It uses gemini-3.5-flash-lite [Page 1].");
    assert.equal(createdMessages.length, 2);
  } finally {
    (prisma.aiConversation as any).findFirst = origFindFirst;
    (prisma.aiConversation as any).update = origUpdate;
    (prisma.aiMessage as any).create = origMsgCreate;
    (prisma.aiMessage as any).findMany = origMsgFindMany;
    (prisma.documentChunk as any).findMany = origChunkFindMany;
    AiClient.queryRag = origQueryRag;
    AiProviderManager.isConfigured = origIsConfigured;
    AiProviderManager.generateCompletion = origGenerateCompletion;
  }

  console.log("ALL GEMINI CHATBOT UNIT TESTS PASSED (4/4)");
}

run().catch((err) => {
  console.error("Test failed:", err);
  process.exit(1);
});
