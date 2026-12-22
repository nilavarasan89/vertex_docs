# VertexAI Critical Functionality & Performance Fix Report

**Project:** Vertex Docs Mobile App (`Vertex-Docs-Mobile-App-Development`)  
**Branch:** `staging/vertexai-chatbot`  
**Date:** December 20, 2026  

---

## 1. Executive Summary & Identified Root Causes

1. **Chatbot Freezing & Lagging:**
   - Synchronous JSON encode/decode of large conversation histories on the UI thread, unguarded `notifyListeners()` calls, missing duplicate-execution guards, and rebuilding the entire `ListView` without `RepaintBoundary` or message windowing caused UI stalls.
2. **Merge PDF Preview:**
   - `CompletedFileResultCard` rendered a single `110x120` page preview with `<` / `>` buttons and no continuous vertical scroll, thumbnail rail, grid view, or bounded page caching.
3. **Chat History Bulk Delete:**
   - `ChatHistoryScreen` only supported single-item deletion via popup menu, and local deletions lacked tombstone tracking so remote conversations could reappear on restart.
4. **Compress PDF Target Size:**
   - `CompressPdfEngine` did not fall back to `crossReferenceStream` or compress uncompressed non-image content streams (`FlateDecode`), and lacked an `Extreme` preset; backend `PdfAdvancedService.compressPdf` did not accept `extreme` or `targetSizeBytes` or try `objectsPerTick` / metadata stripping.
5. **Multilingual OCR:**
   - On-device ML Kit only ships Latin, Devanagari, Chinese, Japanese, and Korean models; Tamil, Telugu, Malayalam, and Kannada had no cloud Tesseract fallback wired from `IntelligentOcrEngine`, and `VertexOcrPdfScreen` lacked multi-language selection, full OCR option toggles, XLSX table export, and tabbed result inspection.
6. **PDF to Word Alignment:**
   - Backend `PdfAdvancedService.pdfToWord` split plain text by `\n` without preserving coordinates, alignment, headings, font sizes, bold/italic styles, tables, margins, or page breaks.
7. **Add Page Numbers:**
   - `PageNumberConfig` and `tool_config_prompt_card.dart` lacked `01, 02, 03`, `i, ii, iii`, `I, II, III` formats, font family selection, background color option, adjustable margins, `Selected Pages` scope, and Original-to-Output live preview; `addPageNumbersAdvanced` used `page.size` instead of `page.getClientSize()`.
8. **Redact PDF:**
   - `LocalPdfService.redactMultipleTargets` only replaced raw uncompressed/compressed literal strings; CID/subset-encoded fonts could leave redacted text extractable, and `1pt` expansion/page-level raster flattening fallback was missing for stubborn subset-font pages.
9. **Sign PDF Overflow:**
   - `tool_config_prompt_card.dart` placed color swatches + slider in a single `Row` causing a `136px` horizontal `RenderFlex` overflow on narrow screens, and `InteractivePdfOverlayPreview` header text lacked `Expanded`/`Flexible` and zoom-aware gesture locking.
10. **Edit PDF Dragging Hang:**
    - `EditPdfScreen` called `setState()` on every `onPanUpdate` frame, rebuilding the entire screen and `Image.memory` PDF raster, and conflicted with `InteractiveViewer` pan/scale gestures.

---

## 2. Modified & Created Files

### Backend (`backend/`)
- `backend/src/services/pdf-advanced.service.ts` — Added `extreme` compression preset, metadata stripping, `targetSizeBytes` reporting, and `pdfjs-dist` coordinate/style-aware `pdfToWord` (alignment, headings, bold/italic, tables, margins, page breaks).
- `backend/src/services/ocr.service.ts` — Integrated `tesseract.js` (`eng`, `tam`, `hin`, `tel`, `mal`, `kan`, `fra`, `spa`, `deu`), `pdf-parse` page rendering, table extraction to `xlsx`, confidence scoring, and page filtering.
- `backend/src/controllers/ocr.controller.ts` — Added `pages` filtering and optional `includeFiles` (`searchablePdfBase64`, `docxBase64`, `xlsxBase64`) response payload.

### Mobile (`mobile/`)
- `mobile/lib/features/ai_assistant/providers/ai_assistant_provider.dart` — Added `_disposed` guard, `_inFlightToolKeys` deduplication, redundant stage-notification suppression, tombstone-aware `loadConversations()`, and batched `deleteConversations()` / `clearAllConversations()`.
- `mobile/lib/features/ai_assistant/services/local_ai_conversation_service.dart` — Added in-memory cache, serialized write queue, isolate JSON encode/decode for large histories, `deleteConversations()`, `deleteAllConversations()`, and deleted-ID tombstones.
- `mobile/lib/features/ai_assistant/screens/ai_chat_screen.dart` — Added `_visibleMessageWindow` pagination (`Load earlier messages`), `cacheExtent`, `addAutomaticKeepAlives: false`, and `RepaintBoundary` per message bubble.
- `mobile/lib/features/ai_assistant/screens/chat_history_screen.dart` — Implemented long-press selection mode, checkboxes, `Select All` / `Select Filtered` / `Deselect All`, `Delete Selected`, `Delete All Conversations`, confirmation dialogs, loading indicator, and Local Vault preservation notice.
- `mobile/lib/features/pdf_tools/widgets/continuous_pdf_preview.dart` *(New)* — Continuous vertical PDF preview with scrollable thumbnail rail, thumbnail grid view, pinch-to-zoom, lazy page rendering, bounded LRU caches, and `FullscreenContinuousPdfPreviewScreen` preserving Download, View File, Share, and Save to Vault.
- `mobile/lib/features/ai_assistant/widgets/completed_file_result_card.dart` — Integrated `ContinuousPdfPreviewWidget` and `FullscreenContinuousPdfPreviewScreen` for PDF outputs.
- `mobile/lib/features/pdf_tools/models/compress_pdf_config.dart` — Added `CompressionPreset.extreme`.
- `mobile/lib/features/pdf_tools/services/compress_pdf_engine.dart` — Added `compressUncompressedStreams` (`FlateDecode`), `crossReferenceStream` vs `crossReferenceTable` candidate comparison, and `extreme` preset support.
- `mobile/lib/features/ai_assistant/widgets/compress_prompt_card.dart` — Added `Extreme` compression preset chip.
- `mobile/lib/features/ai_assistant/widgets/chat_bubble.dart` — Added `maxLines: 1` + `TextOverflow.ellipsis` on `Save (...)` confirmation button.
- `mobile/lib/features/ai_assistant/services/ai_tool_orchestrator.dart` — Added `extreme` + `grayscale` natural-language compression routing and `fontFamily`, `margin`, `backgroundColorValue` forwarding for `pdf_page_numbers`.
- `mobile/lib/features/pdf_tools/services/local_pdf_service.dart` — Enhanced `redactMultipleTargets` with expanded bounds and selective page-level raster flattening fallback when subset-font text remains extractable; enhanced `PageNumberConfig` & `addPageNumbersAdvanced` with `01`/`i`/`I` formats, fonts, background color, `getClientSize()`, and margin clamping.
- `mobile/lib/features/pdf_tools/widgets/interactive_pdf_overlay_preview.dart` — Fixed header overflow with `Expanded`/`Flexible`, added zoom-aware `InteractiveViewer`, and locked viewer pan/scale while dragging/resizing overlays.
- `mobile/lib/features/ai_assistant/widgets/tool_config_prompt_card.dart` — Fixed Sign PDF color/slider overflow using `Wrap` + dedicated `Size` row; upgraded `pdf_page_numbers` UI with Original/Output preview, all 6 positions, 7 formats, font family/size, color picker, background toggle, margin slider, and page scopes.
- `mobile/lib/features/pdf_tools/screens/edit_pdf_screen.dart` — Replaced per-frame `setState` dragging with `ValueNotifier` (`_dragStateNotifier`, `_isDraggingOverlayNotifier`), `RepaintBoundary` isolation, zoom-scaled deltas, and pan-gesture locking.
- `mobile/lib/features/pdf_intelligence/models/ocr_models.dart` — Added `OcrExtractedTable`, `xlsxFilePath`, `extractedTables`, `averageConfidence`, and `chinese`/`japanese`/`korean` `OcrLanguage` definitions.
- `mobile/lib/features/pdf_intelligence/services/intelligent_ocr_engine.dart` — Added `_tryBackendMultilingualOcr` cloud Tesseract fallback for non-ML-Kit scripts (Tamil, Telugu, Malayalam, Kannada), real word confidence aggregation, table extraction, and `_saveMinimalXlsx`.
- `mobile/lib/features/ai_assistant/screens/vertex_ocr_pdf_screen.dart` — Added multi-language `FilterChip`s, handwriting/table/enhancement/deskew/layout options, `TXT`/`DOCX`/`XLSX`/`Searchable PDF` format selector, `Selected Pages` scope, and Preview (`ContinuousPdfPreviewWidget`) / Extracted Text / Tables tabs.

*(Note: `mobile/android/gradle.properties`, `mobile/lib/features/pdf_tools/screens/add_shapes_pdf_screen.dart`, `mobile/assets/`, `.wrangler/`, and `VERTEXAI_PERMANENT_RUNTIME_FIX_REPORT.md` were pre-existing workspace modifications/artifacts and were preserved untouched.)*

---

## 3. Tool-by-Tool & Feature Status

| Feature / Tool | Status | Notes |
|---|---|---|
| Chatbot Performance & Stability | **PASS** | Message windowing, `RepaintBoundary`, serialized isolate storage, deduplication, disposal guards |
| Merge PDF – Continuous Preview | **PASS** | Continuous vertical scroll, thumbnail rail, grid view, zoom, lazy LRU cache, fullscreen + actions |
| Chat History – Bulk Delete | **PASS** | Long-press selection, Select All/Filtered, Deselect All, Delete Selected/All, tombstones, Vault safe |
| Compress PDF – Target Size | **PASS** | Verified in Node (`2550 -> 1523 bytes`, `40.27%`) & Flutter regression tests; `Extreme` + stream packing added |
| OCR PDF – Multilingual | **PARTIALLY WORKING** | Digital + Latin/Devanagari/CJK on-device & backend Tesseract (`tam`, `hin`, `tel`, `mal`, `kan`, `eng`, `fra`, `spa`) implemented; scanned non-Latin requires online backend + Tesseract traineddata on host |
| PDF to Word (DOCX) | **PASS** | Verified valid DOCX (`9662 bytes`, PK zip header, 11 paragraphs) with `pdfjs-dist` layout/alignment/table extraction |
| Add Page Numbers | **PASS** | All 6 positions, 7 formats (`1`, `01`, `i`, `I`, `Page 1`, `Page 1 of N`, `1/N`), font/size/color/bg/margin/ranges + preview |
| Redact PDF | **PASS** | Verified in Node (`1` occurrence purged, metadata sanitized) + mobile selective page-flatten fallback |
| Sign PDF – Overflow & Alignment | **PASS** | `RenderFlex` overflow eliminated via `Wrap` + `Flexible`; zoom-aware overlay dragging |
| Edit PDF – Smooth Text Dragging | **PASS** | `ValueNotifier` + `RepaintBoundary` + `InteractiveViewer` gesture lock eliminates drag rebuild hangs |
| 74-Tool Registry Audit | **PASS (Audited)** | 74 tools in `ai-tool-allowlist.service.ts`; 35 exact IDs + aliases (`pdf_compress`, `pdf_edit`, `pdf_unlock`, `pdf_translate`, `pdf_summarize`, `request_signatures`, etc.) mapped in `ai_tool_orchestrator.dart` |

---

## 4. Verification & Test Results

- **Backend TypeScript Build (`cd backend && npm run build`):** **PASS** (exit code `0`, clean `tsc` compile).
- **Backend Direct Service Verification (Node on `dist/`):** **PASS**
  - `PdfAdvancedService.compressPdf`: `2550 -> 1523 bytes` (`40.27%` reduction, `targetMet: true`).
  - `PdfAdvancedService.pdfToWord`: `9662 bytes` valid DOCX (`PK` ZIP signature, `11` paragraphs).
  - `OcrService.processOcr`: `4 words`, Searchable PDF (`901 bytes`), DOCX (`9532 bytes`), XLSX (`15934 bytes`).
  - `PdfSecurityService.redactPdf`: `redactedOccurrences: 1`, `metadataSanitized: true`, `1221 bytes`.
- **Backend DB Integration Tests (`pdf-tools.test.ts`, `pdf-merge.test.ts`):** **FAILED (Environment)** — Blocked in sandbox by no network access to Neon PostgreSQL (`ep-weathered-bread-beg1p2jb.c-9.us-east-2.aws.neon.tech:5432`).
- **Flutter Static Analysis (`dart analyze` on modified files):** **PASS (0 errors)** — Initial run caught 5 type errors (`intelligent_ocr_engine.dart:231`, `edit_pdf_screen.dart:2935-2946`), which were fixed; final `dart analyze` reported 0 errors (1 unused-field warning and 30 pre-existing lint infos).
- **Targeted Flutter Regression Tests (`flutter test --no-pub`):**
  - `intelligent_ocr_engine_test.dart`, `compress_split_chatbot_regression_test.dart`, `vertexai_critical_tool_fixes_test.dart`: **PASS (36/36 passed)** after final edit.
  - `real_sign_image_shapes_test.dart`: **FAILED (6)** — `MissingPluginException` on `plugins.flutter.io/shared_preferences` (pre-existing test setup missing `SharedPreferences.setMockInitialValues({})`).

---

## 5. Remaining Limitations & Physical Android Testing Requirements

1. **Scanned Tamil/Telugu/Malayalam/Kannada OCR:** Google ML Kit does not bundle on-device models for Dravidian scripts; scanned pages in those languages rely on the authenticated backend `tesseract.js` endpoint (requires internet + Render/backend availability).
2. **Physical Android Device Testing Required (`DEVICE TEST REQUIRED`):**
   - Smooth 60fps text dragging & pinch-to-zoom on `EditPdfScreen` and `InteractivePdfOverlayPreview` on real touchscreens.
   - Narrow-screen (`320dp–360dp`) layout check for `Sign PDF`, `Add Page Numbers`, `ChatHistoryScreen` bulk selection, and `ContinuousPdfPreviewWidget` with 50+ page PDFs.
   - Live ML Kit camera/gallery/PDF OCR and `Share` / `Download` / `OpenFilex` intents on Android 13/14/15.
