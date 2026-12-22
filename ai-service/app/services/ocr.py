import base64
import binascii
import os
import re
import shutil
import subprocess
import tempfile
from typing import Callable, List, Optional

import pymupdf
from fastapi import HTTPException, status

from app.schemas.models import ChunkItem, OcrResponse
from app.services.extraction import estimate_token_count


def find_tesseract_binary() -> Optional[str]:
    configured = os.getenv("TESSERACT_CMD", "").strip()
    if configured and os.path.isfile(configured):
        return configured
    return shutil.which("tesseract")


def run_tesseract_ocr(image_bytes: bytes, language: str, tesseract_bin: str) -> str:
    safe_lang = re.sub(r"[^a-zA-Z0-9_+]", "", language or "eng") or "eng"
    with tempfile.NamedTemporaryFile(suffix=".png", delete=False) as tmp:
        tmp.write(image_bytes)
        tmp_path = tmp.name

    try:
        proc = subprocess.run(
            [tesseract_bin, tmp_path, "stdout", "-l", safe_lang],
            capture_output=True,
            text=True,
            timeout=30,
        )
        if proc.returncode != 0 and safe_lang != "eng":
            # Fallback to 'eng' only if additional traineddata pack is missing
            proc = subprocess.run(
                [tesseract_bin, tmp_path, "stdout", "-l", "eng"],
                capture_output=True,
                text=True,
                timeout=30,
            )
        if proc.returncode != 0:
            raise HTTPException(
                status_code=status.HTTP_502_BAD_GATEWAY,
                detail=f"Tesseract OCR execution failed: {(proc.stderr or '').strip() or 'unknown error'}",
            )
        return (proc.stdout or "").strip()
    finally:
        if os.path.exists(tmp_path):
            try:
                os.unlink(tmp_path)
            except OSError:
                pass


def process_ocr_document(
    *,
    document_id: str,
    file_base64: Optional[str],
    force_ocr: bool = False,
    language: str = "eng+tam",
    ocr_runner: Optional[Callable[[bytes, str], str]] = None,
) -> OcrResponse:
    """
    Processes a real PDF or image document payload cleanly without fabricated OCR text.
    - Extracts embedded digital text via PyMuPDF when present and `force_ocr=False`.
    - Requires an actual installed OCR engine (Tesseract) for scanned pages / images or `force_ocr=True`.
    - Raises HTTP 501 Not Implemented if OCR is required and no OCR engine is installed.
    """
    if not file_base64 or not file_base64.strip():
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Document file payload (file_base64) is required for OCR processing.",
        )

    payload_str = file_base64.strip()
    if "," in payload_str and payload_str.lower().startswith("data:"):
        payload_str = payload_str.split(",", 1)[1]

    try:
        file_bytes = base64.b64decode(payload_str, validate=True)
    except (binascii.Error, ValueError):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid base64 document payload provided to OCR endpoint.",
        )

    if not file_bytes:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Decoded document payload is empty.",
        )

    def resolve_ocr_runner() -> Callable[[bytes, str], str]:
        if ocr_runner is not None:
            return ocr_runner
        tesseract_bin = find_tesseract_binary()
        if not tesseract_bin:
            raise HTTPException(
                status_code=status.HTTP_501_NOT_IMPLEMENTED,
                detail=(
                    "Real OCR engine (Tesseract) is not installed on this AI service host. "
                    "Scanned-page OCR is unavailable; fabricated OCR results are disabled."
                ),
            )
        return lambda img_bytes, lang: run_tesseract_ocr(img_bytes, lang, tesseract_bin)

    is_pdf = file_bytes.startswith(b"%PDF-")
    is_png = file_bytes.startswith(b"\x89PNG\r\n\x1a\n")
    is_jpeg = file_bytes.startswith(b"\xff\xd8\xff")

    chunks: List[ChunkItem] = []
    page_texts: List[str] = []

    if is_pdf:
        try:
            doc = pymupdf.open(stream=file_bytes, filetype="pdf")
        except Exception as exc:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Failed to parse PDF document for OCR: {exc}",
            )

        try:
            page_count = len(doc)
            if page_count == 0:
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail="PDF document contains zero pages.",
                )

            runner: Optional[Callable[[bytes, str], str]] = None
            for idx in range(page_count):
                page = doc[idx]
                page_num = idx + 1
                embedded_text = (page.get_text("text") or "").strip()

                if not force_ocr and len(embedded_text) >= 20:
                    page_text = embedded_text
                    used_ocr = False
                else:
                    if runner is None:
                        runner = resolve_ocr_runner()
                    pixmap = page.get_pixmap(dpi=200)
                    img_bytes = pixmap.tobytes("png")
                    page_text = runner(img_bytes, language)
                    used_ocr = True

                page_texts.append(page_text)
                chunks.append(
                    ChunkItem(
                        chunk_index=idx,
                        page_number=page_num,
                        heading="OCR Extracted Content" if used_ocr else "Extracted Page Content",
                        content=f"<!-- page: {page_num} -->\n{page_text}",
                        token_count=estimate_token_count(page_text),
                        is_ocr=used_ocr,
                    )
                )
        finally:
            doc.close()

        return OcrResponse(
            document_id=document_id,
            text="\n\n".join(t for t in page_texts if t),
            page_count=len(chunks),
            chunks=chunks,
        )

    if is_png or is_jpeg:
        runner = resolve_ocr_runner()
        extracted = runner(file_bytes, language)
        chunk = ChunkItem(
            chunk_index=0,
            page_number=1,
            heading="OCR Extracted Content",
            content=f"<!-- page: 1 -->\n{extracted}",
            token_count=estimate_token_count(extracted),
            is_ocr=True,
        )
        return OcrResponse(
            document_id=document_id,
            text=extracted,
            page_count=1,
            chunks=[chunk],
        )

    raise HTTPException(
        status_code=status.HTTP_400_BAD_REQUEST,
        detail="Unsupported document format for OCR. Provide a valid PDF, PNG, or JPEG payload.",
    )
