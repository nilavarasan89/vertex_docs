# VertexAI – 6 Critical Chatbot Tools Fix Report

**Project:** Vertex Docs Mobile App (`Vertex-Docs-Mobile-App-Development`)  
**Branch:** `staging/vertexai-chatbot`  
**Date:** December 20, 2026  

---

## 1. Identified Root Causes

1. **Common File Attachment Pipeline ("Unsupported file type skipped"):**
   - `FileTypeRegistry` lacked entries for `rtf`, `hwp`, `hwpx`, `pages`, and `epub`, and `detectExtensionFromBytes` did not inspect OLE2 (`HWP 5.0`), ZIP-based `hwpx`/`pages`, RTF (`{\rtf`), CSV, or plain TXT for extensionless Android SAF/content-URI files.
   - `ai_chat_screen.dart` `allowedExts` omitted `hwpx`, and `backend/src/middlewares/upload.middleware.ts` `allowedExtensions` omitted `.hwp`, `.hwpx`, `.pages`, `.epub`, `.webp`.
2. **TXT to PDF:**
   - Did not decode UTF-16LE/BE or strip UTF-8 BOM, did not use `UnicodePdfFontHelper` for Tamil/Unicode text, and did not support direct inline text input in chatbot prompts without a separate file attachment.
3. **RTF to PDF:**
   - Only extracted plain stripped strings without preserving bold/italic formatting, `\colortbl` text colors, `\fs` font sizes, paragraph alignment (`\qc`, `\qr`, `\qj`, `\ql`), RTF tables (`\trowd`/`\cell`/`\row`), or embedded `\pict` PNG/JPEG images.
4. **HWP / HWPX to PDF:**
   - HWPX parser only matched `hp:p` / `hp:t` (missing unprefixed `p` / `t` and unsorted section XMLs) and used synchronous `saveSync()`.
5. **CSV to PDF:**
   - Used fixed equal/default column widths without proportional column sizing, lacked `grid.repeatHeader = true`, lacked Unicode font selection (`UnicodePdfFontHelper`), and did not yield to the event loop on large CSVs.
6. **Pages to PDF:**
   - Case-sensitive `QuickLook/Preview.pdf` lookup missed case variations, image-preview fallback only checked `.jpg`/`.png` with `saveSync()`, and largest preview image wasn't prioritized.
7. **Add Images & Stamps:**
   - Lacked a Local Vault image picker, lacked `REVIEWED` and `COMPLETED` presets and a Custom Text Stamp dialog (text, font, size, color), lacked Undo/Redo, lacked page navigation (`< Page X / N >`) and `Selected Pages` scope, and called `setState()` on every drag frame.

---

## 2. Modified & Created Files

- `mobile/lib/core/constants/file_type_registry.dart` — Added `rtf`, `hwp`, `hwpx`, `pages`, `epub` registry metadata and magic-byte/structure detection for extensionless `hwpx`, `pages`, `hwp` (OLE2), `rtf`, `csv`, and `txt`.
- `mobile/lib/features/ai_assistant/screens/ai_chat_screen.dart` — Added `hwpx` to `allowedExts` for device storage picking.
- `mobile/lib/features/ai_assistant/providers/ai_assistant_provider.dart` — Added MIME inference for `.rtf`, `.hwp`, `.hwpx`, `.pages`, `.md`, `.epub`, plus direct inline text support for `txt_to_pdf`.
- `backend/src/middlewares/upload.middleware.ts` — Added `.hwp`, `.hwpx`, `.pages`, `.epub`, `.webp` to `allowedExtensions`.
- `mobile/lib/features/pdf_tools/services/document_conversion_engine.dart` — Upgraded `convertTxtToPdf` (UTF-16/UTF-8 BOM + `UnicodePdfFontHelper` for Tamil/Unicode), `convertCsvToPdf` (proportional column sizing, `repeatHeader`, Unicode fonts, event-loop yield, VertexAI green header), `convertRtfToPdf` (`_parseRtfRichBlocks` with bold/italic/color/alignment/tables/embedded images), `convertHwpToPdf` (HWPX + HWP 5.0), and `convertPagesToPdf` (case-insensitive `QuickLook/Preview.pdf` + largest preview fallback).
- `mobile/lib/features/ai_assistant/services/ai_tool_orchestrator.dart` — Added inline text extraction (`colon` / `newline` payload) for `txt_to_pdf` intent detection.
- `mobile/lib/features/ai_assistant/widgets/tool_config_prompt_card.dart` — Completed Add Images & Stamps with Local Vault picker, `APPROVED`/`DRAFT`/`REVIEWED`/`COMPLETED`/`CONFIDENTIAL` + Custom Text Stamp dialog, Undo/Redo, `ValueNotifier` + `RepaintBoundary` smooth dragging, page navigation, and `Selected Pages` scope.
- `mobile/test/six_critical_chatbot_tools_test.dart` *(New)* — End-to-end tests for extensionless attachment detection and all 6 tools.

---

## 3. Tool-by-Tool Status

| Tool / Component | Status | Verification |
|---|---|---|
| Common File Attachment Pipeline | **PASS** | `FileTypeRegistry.detectExtensionFromFile` verified for extensionless `rtf`, `csv`, `txt`, `hwpx`, `pages` |
| 1. TXT to PDF | **PASS** | English + Tamil (`வணக்கம் தமிழ்`) + Unicode converted to valid paginated PDF via `AiToolOrchestrator` |
| 2. RTF to PDF | **PASS** | Bold, color (`\colortbl`), center alignment (`\qc`), and table converted cleanly without raw `\rtf1` codes |
| 3. HWP / HWPX to PDF | **PARTIALLY WORKING** | HWPX Korean XML verified (`sample.hwpx` -> valid PDF); HWP 5.0 OLE2 supported; encrypted/HWP 3.0 rejected honestly |
| 4. CSV to PDF | **PASS** | Quoted fields & Unicode converted to proportional-width paginated PDF table with repeated headers |
| 5. Pages to PDF | **PASS** | Valid `.pages` `QuickLook/Preview.pdf` extracted to valid PDF; legacy pre-2013 binary Pages rejected honestly |
| 6. Add Images & Stamps | **PASS** | PNG overlay embedded via `AiToolOrchestrator` preserving page count; Gallery/Device/Vault + Custom Stamp + Undo/Redo UI implemented |
| Common Output Actions | **PASS** | Inherited `CompletedFileResultCard` + `ContinuousPdfPreviewWidget` (continuous scroll, zoom, fullscreen, Download, View File, Share, Save to Vault) |

---

## 4. Verification & Test Results

- **Backend TypeScript Build (`cd backend && npm run build`):** **PASS** (exit code `0`).
- **Dart Static Analysis (`dart analyze` on modified files):** **PASS (0 errors)** (warnings/infos only: 1 unused `_parseRtfText` helper warning and pre-existing lint infos).
- **6-Tools Test Suite (`flutter test --no-pub test/six_critical_chatbot_tools_test.dart`):** **PASS (7/7 passed)**
  - `FileTypeRegistry & Attachment Pipeline`: detects extensionless `TXT`, `RTF`, `CSV`, `HWPX`, `Pages`.
  - `TXT to PDF`: English & Tamil/Unicode -> valid paginated PDF.
  - `RTF to PDF`: heading, bold/italic, color, table -> valid PDF without raw RTF tokens.
  - `HWPX to PDF`: Korean HWPX package -> valid PDF.
  - `CSV to PDF`: quoted & Unicode CSV -> valid paginated table PDF.
  - `Pages to PDF`: `QuickLook/Preview.pdf` extraction -> valid PDF.
  - `Add Images & Stamps`: PNG overlay embedded -> valid PDF.
- **Previous Regression Suites (`intelligent_ocr_engine_test.dart`, `compress_split_chatbot_regression_test.dart`, `vertexai_critical_tool_fixes_test.dart`):** **PASS (36/36 passed)**.

---

## 5. Remaining Limitations & Physical Android Testing Requirements

1. **Legacy HWP 3.0 & Encrypted HWP 5.0:** Proprietary encrypted HWP streams and pre-5.0 binary HWP 3.0 files cannot be decrypted on-device and surface an explicit format error.
2. **Apple Pages Without Preview:** `.pages` packages saved without `QuickLook/Preview.pdf` or preview images (e.g. legacy pre-2013 binary `.pages` or IWA-only saves with preview disabled) cannot be rendered on-device and surface an explicit error rather than producing a blank PDF.
3. **Physical Android Device Testing Required (`DEVICE TEST REQUIRED`):**
   - Android Storage Access Framework (SAF) / `content://` URI picking for `.txt`, `.rtf`, `.hwp`, `.hwpx`, `.csv`, `.pages` from Downloads, Google Drive, and WhatsApp/Telegram.
   - Smooth 60fps drag-and-drop & pinch-to-zoom for Add Images & Stamps and transparent PNG rendering on physical Android hardware.
   - Download notification, `Share`, `View File`, and `Save to Local Vault` verification on Android 13/14/15.
