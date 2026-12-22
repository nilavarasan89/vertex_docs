import pytest
from fastapi.testclient import TestClient
from app.main import app
from app.config import settings

client = TestClient(app)


def test_missing_internal_secret_rejected():
    response = client.post(
        "/rag/query",
        headers={"X-User-Id": "user-123"},
        json={"conversation_id": "c1", "document_id": "d1", "question": "What is this?"},
    )
    assert response.status_code == 401
    assert "Missing internal service secret" in response.text or "Not authenticated" in response.text or "detail" in response.json()


def test_invalid_internal_secret_rejected():
    response = client.post(
        "/rag/query",
        headers={"X-Internal-Secret": "wrong-secret", "X-User-Id": "user-123"},
        json={"conversation_id": "c1", "document_id": "d1", "question": "What is this?"},
    )
    assert response.status_code == 401
    assert "Invalid internal service secret" in response.json()["detail"]


def test_missing_user_id_rejected():
    response = client.post(
        "/rag/query",
        headers={"X-Internal-Secret": settings.INTERNAL_SERVICE_SECRET},
        json={"conversation_id": "c1", "document_id": "d1", "question": "What is this?"},
    )
    assert response.status_code == 400
    assert "X-User-Id header is required" in response.json()["detail"]



def test_empty_user_id_rejected():
    response = client.post(
        "/rag/query",
        headers={"X-Internal-Secret": settings.INTERNAL_SERVICE_SECRET, "X-User-Id": "   "},
        json={"conversation_id": "c1", "document_id": "d1", "question": "What is this?"},
    )
    assert response.status_code == 400
    assert "X-User-Id header is required" in response.json()["detail"]


def test_production_cors_rejects_wildcard_and_credentials_combination():
    from app.main import build_cors_config

    with pytest.raises(RuntimeError):
        build_cors_config(raw_origins="*", env_name="production")

    with pytest.raises(RuntimeError):
        build_cors_config(raw_origins="", env_name="production")

    dev_wild = build_cors_config(raw_origins="*", env_name="development")
    assert dev_wild["allow_credentials"] is False

    prod_valid = build_cors_config(
        raw_origins="https://jm-vertex-docs-admin.onrender.com,https://vertexdocs.com",
        env_name="production",
    )
    assert prod_valid["allow_origins"] == [
        "https://jm-vertex-docs-admin.onrender.com",
        "https://vertexdocs.com",
    ]
    assert prod_valid["allow_credentials"] is True
