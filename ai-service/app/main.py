import os
from urllib.parse import urlparse
from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app.api.chat import router as chat_router
from app.api.health import router as health_router
from app.api.ingest import router as ingest_router
from app.api.jobs import router as jobs_router


def build_cors_config(raw_origins: str | None = None, env_name: str | None = None) -> dict:
    """
    Validates CORS origins for the AI microservice:
    - In production, requires explicit trusted http(s) origins (never '*').
    - Never enables allow_credentials alongside wildcard '*'.
    """
    effective_env = (
        env_name
        if env_name is not None
        else (os.getenv("ENVIRONMENT") or os.getenv("NODE_ENV") or "development")
    ).strip().lower()
    raw = (raw_origins if raw_origins is not None else os.getenv("CORS_ORIGIN", "")).strip()

    if raw:
        origins = [o.strip() for o in raw.split(",") if o.strip()]
    elif effective_env == "production":
        origins = []
    else:
        origins = ["http://localhost:5000", "http://127.0.0.1:5000"]

    has_wildcard = "*" in origins
    if effective_env == "production":
        if not origins or has_wildcard:
            raise RuntimeError(
                "CORS_ORIGIN must define explicit trusted origin(s) in production; wildcard '*' is not permitted."
            )
        for origin in origins:
            parsed = urlparse(origin)
            if parsed.scheme not in ("http", "https") or not parsed.netloc:
                raise RuntimeError(f"Invalid production CORS_ORIGIN entry: {origin}")

    return {
        "allow_origins": origins,
        "allow_credentials": bool(origins) and not has_wildcard,
    }


app = FastAPI(
    title="Vertex Docs AI Service",
    description="Dedicated microservice for document text extraction, chunking, embeddings, and RAG question answering.",
    version="1.0.0",
)

_cors_cfg = build_cors_config()

app.add_middleware(
    CORSMiddleware,
    allow_origins=_cors_cfg["allow_origins"],
    allow_credentials=_cors_cfg["allow_credentials"],
    allow_methods=["GET", "POST", "OPTIONS"],
    allow_headers=["Content-Type", "X-Internal-Secret", "X-User-Id"],
)

# Mount API Routers
app.include_router(health_router)
app.include_router(ingest_router)
app.include_router(chat_router)
app.include_router(jobs_router)


@app.get("/")
async def root():
    return {
        "name": "Vertex Docs AI Microservice",
        "status": "online",
        "docs": "/docs",
        "health": "/health",
    }


if __name__ == "__main__":
    import uvicorn
    from app.config import settings

    uvicorn.run("app.main:app", host=settings.HOST, port=settings.PORT, reload=False)
