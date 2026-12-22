import asyncio
import json
import pytest
from app.schemas.models import ChunkCandidate
from app.services.rag import rag_service, extract_citations_from_context


def test_rag_with_no_candidates():
    response = asyncio.run(
        rag_service.answer_query(
            question="What is Vertex Docs?",
            candidates=[],
        )
    )
    assert response.grounded is False
    assert "No document chunks are available" in response.answer
    assert response.citations == []


def test_rag_with_mock_embedding_retrieval():
    from app.services.embeddings import get_embedding_provider

    embedder = get_embedding_provider()
    q_vec = asyncio.run(embedder.embed_texts(["What is Vertex Docs?"]))[0]

    c1 = ChunkCandidate(
        id="chunk-1",
        chunk_index=0,
        page_number=3,
        heading="Product Overview",
        content="Vertex Docs is a private document management mobile application with local vault storage.",
        embedding_json=json.dumps(q_vec),  # exact match
        embedding_model=embedder.model_name,
    )

    response = asyncio.run(
        rag_service.answer_query(
            question="What is Vertex Docs?",
            candidates=[c1],
        )
    )

    assert response.grounded is True
    assert len(response.citations) > 0
    assert response.citations[0].page == 3
    assert "Vertex Docs" in response.answer


def test_rag_with_gemini_provider(monkeypatch):
    from app.config import settings
    from app.services import rag as rag_module
    from app.services.embeddings import get_embedding_provider

    embedder = get_embedding_provider()
    q_vec = asyncio.run(embedder.embed_texts(["What is Vertex Docs Gemini integration?"]))[0]

    c1 = ChunkCandidate(
        id="chunk-gem-1",
        chunk_index=0,
        page_number=2,
        heading="AI Integration",
        content="Vertex Docs uses gemini-3.5-flash-lite for grounded document Q&A.",
        embedding_json=json.dumps(q_vec),
        embedding_model=embedder.model_name,
    )

    class FakeResponse:
        status_code = 200

        def raise_for_status(self):
            return None

        def json(self):
            return {
                "candidates": [
                    {
                        "content": {
                            "parts": [
                                {
                                    "text": "Vertex Docs uses gemini-3.5-flash-lite for grounded Q&A [Page 2]."
                                }
                            ]
                        }
                    }
                ],
                "usageMetadata": {"totalTokenCount": 42},
            }

    class FakeAsyncClient:
        def __init__(self, *args, **kwargs):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, exc_type, exc, tb):
            return False

        async def post(self, url, headers=None, json=None):
            assert "gemini-3.5-flash-lite:generateContent" in url
            assert headers and headers.get("x-goog-api-key") == "AQ.Ab8RN6MockTestKey1234567890"
            return FakeResponse()

    monkeypatch.setattr(settings, "AI_PROVIDER", "gemini")
    monkeypatch.setattr(settings, "GEMINI_API_KEY", "AQ.Ab8RN6MockTestKey1234567890")
    monkeypatch.setattr(settings, "GEMINI_MODEL", "gemini-3.5-flash-lite")
    monkeypatch.setattr(rag_module.httpx, "AsyncClient", FakeAsyncClient)

    response = asyncio.run(
        rag_service.answer_query(
            question="What is Vertex Docs Gemini integration?",
            candidates=[c1],
        )
    )

    assert response.provider == "gemini"
    assert response.model_name == "gemini-3.5-flash-lite"
    assert response.tokens_used == 42
    assert response.grounded is True
    assert "gemini-3.5-flash-lite" in response.answer
    assert response.citations[0].page == 2


