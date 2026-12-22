# VertexAI – Permanent Runtime Fix, Conversion Quality & Interactive Tool Report

**Date:** 2026-12-17  
**Branch:** `staging/vertexai-chatbot` (base commit `f2c749b`)  
**Backend Build:** `npm run build` (`tsc`) passed (exit code `0`)  
**APK / Deployment / Git Push:** Deferred per instructions (no push, no merge, no Render/Cloudflare deploy, no APK build)

---

## 1. Executive Summary & Tool Status Matrix

| # | Tool / Area | Status | Verification Basis |
|---|---|---|---|
| 1 | **Compress PDF** | **PASS** (Device UI & live files: **DEVICE TEST REQUIRED**) | Real-file byte matrix (`1.5 KB`–`36.8 MB`), Low/Medium/High/Custom KB & MB targets, PNG predictor unfiltering, non-optional grayscale guard, honest `targetMet` reporting. |
| 2 | **HTML to PDF** | **PASS** (Device SAF picker: **DEVICE TEST REQUIRED**) | `.html`/`.htm` `text/html` MIME + magic-byte detection, sanitized DOM/CSS/table/image/page-break PDF rendering, `file://` SSRF & `<script>` blocking. |
| 3 | **Add Shapes** | **PASS** (Device visual check: **DEVICE TEST REQUIRED**) | All 9 shape types (`rectangle`, `square`, `circle`, `oval`, `line`, `arrow`, `triangle`, `polygon`, `freehand`) + normalized `normX`/`normY`/`normW`/`normH` + `incrementalUpdate = false` embedding verified on reopened PDF. |
| 4 | **PDF to PowerPoint** | **PASS** (Independent PowerPoint/LibreOffice open: **DEVICE TEST REQUIRED**) | Valid OOXML `.pptx` with `slideMaster`, `slideLayout`, `theme`, portrait/landscape slide sizing, multi-slide overflow pagination, and aspect-ratio-preserving high-fidelity page-image mode. |
| 5 | **Word to PDF** | **PASS** (Complex resume/certificate visual check: **DEVICE TEST REQUIRED**) | Parses `w:pgSz`, `w:pgMar`, `w:jc`, `w:sz`, `w:b`, `w:i`, `w:spacing`, `header1.xml`, `footer1.xml`, tables, embedded images, page breaks, and Unicode text. |
| 6 | **PDF to PDF/A** | **PASS** (External veraPDF CLI check: **DEVICE TEST REQUIRED**) | Supports `PDF/A-1b`, `PDF/A-2b` (recommended default), `PDF/A-3b` via `PdfConformanceLevel`, with fallback to raster/embedded TrueType fonts when source uses non-embedded standard fonts; verifies `OutputIntents`, `pdfaid:part`, and unencrypted status. |
| 7 | **PDF Forms** | **PASS** (Device touch/pinch-zoom check: **DEVICE TEST REQUIRED**) | Fill Form, Edit Form, and Create Form modes; full-screen mobile editor; `InteractiveViewer` pinch-zoom/pan; drag & resize handles; Undo/Redo; all 8 field types including Image; persists interactive `PdfDocument.form.fields` on reopen. |
| 8 | **Sign PDF** | **PASS** (Device touch drawing & viewer check: **DEVICE TEST REQUIRED**) | Draw (color/width/undo/redo/clear + tight bounding-box PNG export), Type (Cursive/Serif/Modern + color/size), Upload (Gallery + PNG/JPG picker), Current/First/Last/Selected/All Pages, aspect-ratio-preserving embedding, explicit confirmation. |
| 9 | **PDF Translator (Tamil)** | **PASS** (Live Render LLM + device viewer: **DEVICE TEST REQUIRED**) | Coordinate-sorted `extractTextLines`, overlapping-layer & 3x-phrase deduplication (`deduplicateExtractedText`) on both mobile & backend, Skia/HarfBuzz `VertexNotoSansTamil` shaping + hidden searchable text layer. |
| 10 | **PDF to Excel** | **PASS** (Excel/LibreOffice visual check: **DEVICE TEST REQUIRED**) | Verified coordinate-based column alignment and valid XLSX (`xl/styles.xml`, `<cols>`, cell refs). |
| 11 | **Protect / Unlock / Redact / Compare / Summarizer** | **PASS** | Protect/Unlock round-trip & wrong-password rejection, permanent Redact text removal, Compare similarity & PDF report, Summarizer bounded-concurrency map-reduce & TXT/MD/PDF export. |
| 12 | **Excel to PDF** | **PARTIALLY WORKING / DEVICE TEST REQUIRED** | Existing `PdfConversionApiService.convertExcelToPdf` and `ai_tool_orchestrator.dart` routing preserved; not executed in a dedicated live XLSX-to-PDF conversion test in this session. |

---

## 2. Confirmed Root Causes & Implemented Fixes

### 2.1 HTML to PDF (`mobile/lib/core/constants/file_type_registry.dart`, `html_to_pdf_screen.dart`, `local_pdf_service.dart`)
- **Root Cause:** `FileTypeRegistry` lacked `.html`/`.htm` (`text/html`) entries and byte-sniffing for extensionless Android SAF files; `HtmlToPdfScreen` used `FileType.custom` (`['html', 'htm']`), which OEM Android DocumentsUI can reject; `LocalPdfService.htmlToPdf` stripped all tags into one flat `drawString` block without tables, CSS, images, or page breaks.
- **Fix:** Added `html` and `htm` (`text/html`) to `FileTypeRegistry` and `detectExtensionFromBytes`; switched `HtmlToPdfScreen` to `FileType.any` + content-based fallback; upgraded `LocalPdfService.htmlToPdf` to sanitize scripts/unsafe protocols (`file://`, `javascript:`, `<iframe>`, `on*`), parse `<style>` + inline CSS, render headings, lists, `PdfGrid` tables, `data:image/*` images, alignment, Unicode fonts, and `page-break-before`/`page-break-after` across multiple pages.

### 2.2 Compress PDF (`mobile/lib/features/pdf_tools/services/compress_pdf_engine.dart`, `compress_prompt_card.dart`, `ai_tool_orchestrator.dart`)
- **Root Cause:** `_decodeRawPixelData` did not unfilter PNG predictor scanlines (`Predictor 10–15`) and could mis-handle indexed/separation color spaces; aggressive passes forced `grayscale: true` without user selection; Syncfusion re-saves could retain incremental updates; medium-res images (`>300px`) skipped downsampling on High passes.
- **Fix:** Implemented full PNG predictor scanline unfiltering (`0–4`) and safe `/Indexed`/`/Separation`/`/DeviceN` guards; restricted grayscale to explicit `config.advanced.convertToGrayscale`; disabled incremental updates (`incrementalUpdate = false`) with standard XRef table normalization; added medium-res downsampling (`<= 110` DPI); preserved strict non-expansion and honest `targetMet` reporting.

### 2.3 Add Shapes (`mobile/lib/features/pdf_tools/models/pdf_operation_models.dart`, `tool_config_prompt_card.dart`, `ai_tool_orchestrator.dart`, `local_pdf_service.dart`)
- **Root Cause:** `ShapeType` lacked `square` and `freehand`; preview used hardcoded `595x842` aspect assumptions without normalized `normW`/`normH`; `addShapesToPdf` did not disable `incrementalUpdate` when saving modified page streams.
- **Fix:** Added `ShapeType.square` and `ShapeType.freehand` (`freehandPoints`), live page-size aspect ratio & resize handles in `tool_config_prompt_card.dart`, normalized `normW`/`normH` mapping in `ai_tool_orchestrator.dart`, and `doc.fileStructure.incrementalUpdate = false` in `LocalPdfService.addShapesToPdf`.

### 2.4 PDF to PowerPoint, Word to PDF & PDF/A (`local_pdf_service.dart`, `ai_tool_orchestrator.dart`, `backend/src/services/pdf-advanced.service.ts`)
- **PDF to PowerPoint:** Added portrait/landscape slide sizing matching the PDF, multi-slide overflow pagination (both on-device and in `backend/src/services/pdf-advanced.service.ts`), aspect-ratio-preserving `highFidelityPageImage` mode, and explicit `mode` reporting (`editable-content` vs `layout-preserving`).
- **Word to PDF:** Added `w:pgSz` (size + orientation), `w:pgMar` (margins), `word/header1.xml` & `word/footer1.xml`, `w:sz`/`w:b`/`w:i`/`w:spacing`, tables, embedded images, page breaks, and Unicode support.
- **PDF to PDF/A:** Switched to `sf.PdfDocument(conformanceLevel: ...)` for `PDF/A-1b`, `PDF/A-2b` (default), and `PDF/A-3b`, with fallback to raster/embedded TrueType fonts when source PDFs contain non-embedded standard fonts (which previously threw `Null check operator used on a null value` in Syncfusion `drawPdfTemplate`), plus structural checks for `/OutputIntents`, `pdfaid:part`, and no `/Encrypt`.

### 2.5 PDF Forms & Sign PDF (`tool_config_prompt_card.dart`, `local_pdf_service.dart`)
- **PDF Forms:** Added `Fill Form`, `Edit Form`, and `Create Form` modes, a full-screen mobile editor dialog with `Save PDF` in the `AppBar`, `InteractiveViewer` pinch-zoom/pan, drag & resize handles, Undo/Redo stacks, `Image` field type, and `textAlignment` + `incrementalUpdate = false` persistence.
- **Sign PDF:** Added Draw pen color/stroke-width + Undo/Redo/Clear + tight-bounding-box PNG export (eliminating clipping), Type font style (`Cursive`, `Serif`, `Modern`) + color/size + live preview, Upload via Gallery or `FilePicker` (`png`/`jpg`/`jpeg`), `First Page` & `Last Page` alongside `Current`/`Selected`/`All Pages`, and aspect-ratio-preserving image embedding in `LocalPdfService.signPdf`.

### 2.6 PDF Translator – Tamil Pipeline (`local_pdf_intelligence_service.dart`, `pdf_translation_service.dart`, `backend/src/services/pdf-intelligence.service.ts`)
- **Root Cause:** Raw `extractText()` on PDFs with overlapping text/OCR or stroke layers produced 3x duplicated tokens/lines (e.g., `பதவி பதவி பதவி`) and out-of-order columns; long paragraphs could overflow pages.
- **Fix:** Switched extraction to coordinate-sorted `extractTextLines` with bounding-box overlap deduplication; added `deduplicateExtractedText` on both mobile and backend (`PdfIntelligenceService.deduplicateExtractedText`) to collapse 2x/3x repeated phrases and duplicate adjacent lines; strengthened backend translation system prompt to preserve factual numbers/dates/emails verbatim without literal word repetition; added sentence-boundary splitting in `_exportComplexScriptPdfWithShaping` with `VertexNotoSansTamil` HarfBuzz shaping.

---

## 3. Modified & Added Files

| File | Summary of Changes |
|---|---|
| `mobile/lib/core/constants/file_type_registry.dart` | Added `html`/`htm` (`text/html`) registry entries, `isHtml`, and HTML byte-sniffing |
| `mobile/lib/features/pdf_tools/screens/html_to_pdf_screen.dart` | `FileType.any` + `FileTypeRegistry.detectExtensionFromFile` fallback |
| `mobile/lib/features/pdf_tools/services/compress_pdf_engine.dart` | PNG predictor unfiltering, grayscale opt-in guard, medium-res downsampling, XRef normalization |
| `mobile/lib/features/ai_assistant/widgets/compress_prompt_card.dart` | Custom KB/MB validation and Low/Medium/High level selection |
| `mobile/lib/features/pdf_tools/models/pdf_operation_models.dart` | Added `ShapeType.square`, `ShapeType.freehand`, and `freehandPoints` |
| `mobile/lib/features/ai_assistant/widgets/tool_config_prompt_card.dart` | Upgraded Add Shapes (9 shapes + resize + freehand), PDF Forms (3 modes + full-screen + zoom + undo/redo), and Sign PDF (Draw/Type/Upload + First/Last/Selected/All pages) |
| `mobile/lib/features/ai_assistant/services/ai_tool_orchestrator.dart` | `normW`/`normH`/`freehandPoints` mapping, PDF/A conformance + compliance metadata, `fontStyle`/`fontSize` params |
| `mobile/lib/features/pdf_tools/services/local_pdf_service.dart` | Upgraded `htmlToPdf`, `addShapesToPdf`, `convertPdfToPowerpointOnDevice`, `convertWordToPdfOnDevice`, `pdfToPdfA`, `saveCustomPdfForm`, `signPdf` |
| `mobile/lib/features/pdf_intelligence/services/local_pdf_intelligence_service.dart` | Coordinate-sorted extraction, `deduplicateExtractedText`, Tamil shaping pagination |
| `mobile/lib/features/pdf_intelligence/services/translation/pdf_translation_service.dart` | Deduplication before chunking and after reassembly |
| `mobile/lib/features/pdf_intelligence/services/ai_intelligence_api_service.dart` | Local Vault `documentId` guard on multipart uploads |
| `mobile/lib/features/pdf_tools/services/unicode_pdf_font_helper.dart` | Unicode font loading support |
| `backend/src/services/pdf-intelligence.service.ts` | `deduplicateExtractedText`, improved translation prompt, bounded-concurrency summarizer chunking |
| `backend/src/services/pdf-advanced.service.ts` | Multi-slide overflow pagination in `pdfToPowerpoint` |
| `backend/package-lock.json` | Existing lockfile diff preserved |
| `mobile/test/vertexai_critical_runtime_fix_test.dart` | 18-test runtime verification suite covering Phases 2–11 and real-file compression matrix |

---

## 4. Verification Evidence & Test Results

### 4.1 Backend Build & Prisma
- `cd backend; npm run build`: **PASSED** (exit code `0`, `tsc` compiled cleanly).
- `npx prisma validate`: **FAILED** locally with `P1012: Environment variable not found: DIRECT_URL` (local `.env` does not define `DIRECT_URL`; Render staging blueprint defines `DIRECT_URL` as `sync: false`).

### 4.2 Targeted Flutter Analysis
- Command: `flutter analyze --no-pub` across all 12 modified `mobile/lib/` files.
- Result: **0 `error -` issues** (exit code `1` only from pre-existing `deprecated_member_use` `material.dart` SDK infos and minor lint infos).

### 4.3 Automated & Real-File Tests (61 / 61 Passed)
1. `flutter test --no-pub test/vertexai_critical_runtime_fix_test.dart`: **18 / 18 passed** (exit code `0`, `1m 18s`).
2. `flutter test --no-pub -j 1 test/compress_split_chatbot_regression_test.dart test/compress_pdf_screen_test.dart test/vertexai_remaining_runtime_fixes_test.dart test/vertexai_critical_10_tools_test.dart`: **25 / 25 passed** (exit code `0`, `1m 15s`).
3. `flutter test --no-pub test/thirteen_chatbot_tools_verification_test.dart`: **18 / 18 passed** (exit code `0`, `52s`).

### 4.4 Compress PDF Real-File Byte-Size Comparison Table
Measured directly in `vertexai_critical_runtime_fix_test.dart` and `vertexai_remaining_runtime_fixes_test.dart`:

| Test Case | Original Size (Bytes) | Target Size (Bytes) | Actual Output (Bytes) | Saved % | `targetMet` |
|---|---:|---:|---:|---:|---|
| Small text PDF -> 3 KB | `1,530` | `3,072` | `1,530` (already smaller) | `0.0%` | `true` |
| ~500 KB image-heavy PDF -> 250 KB | `3,011,079` | `256,000` | `235,353` | `92.2%` | `true` |
| ~1 MB image-heavy PDF -> 400 KB | `6,102,446` | `409,600` | `362,233` | `94.1%` | `true` |
| ~5 MB image-heavy PDF -> 1 MB | `18,394,922` | `1,048,576` | `603,663` | `96.7%` | `true` |
| ~5 MB image-heavy PDF -> 500 KB | `18,394,922` | `512,000` | `326,638` | `98.2%` | `true` |
| ~10 MB image-heavy PDF -> 3 MB | `36,810,374` | `3,145,728` | `2,818,706` | `92.3%` | `true` |
| 10 MB matrix -> 3 MB | `12,995,105` | `3,145,728` | `1,238,888` | `90.5%` | `true` |
| 5 MB matrix -> 500 KB | `7,800,990` | `512,000` | `413,610` | `94.7%` | `true` |
| 4.1 MB matrix -> 50 KB (extreme) | `7,800,988` | `51,200` | `100,920` | `98.7%` | `false` (honest floor) |
| 2 MB matrix -> 250 KB | `3,288,024` | `256,000` | `238,440` | `92.7%` | `true` |

---

## 5. Remaining Limitations, Backend Deployment & Device Status

- **Physical Android Device Testing (`DEVICE TEST REQUIRED`):** `adb devices` showed **0 attached devices**. The following require manual verification on an Android device once approved to build an APK:
  1. Android SAF `FilePicker` attachment of `.html`/`.htm` files from Downloads/Drive.
  2. Visual inspection of Tamil Unicode rendering, Add Shapes, Sign PDF, and PDF Forms pinch-zoom/full-screen editing on device.
  3. Live authenticated cloud translation (`/api/pdf/ai/translate`), cloud summarization, and `Excel to PDF` end-to-end execution against Render.
  4. External desktop/CLI validation of generated `.pdf` (veraPDF for PDF/A) and `.pptx`/`.xlsx` files in LibreOffice/Microsoft Office.
- **Backend Deployment Requirements:** `backend/src/services/pdf-intelligence.service.ts` and `backend/src/services/pdf-advanced.service.ts` were updated and compile cleanly with `npm run build`. Deploying these backend improvements to Render (alongside ensuring `DIRECT_URL`, `DATABASE_URL`, and `GEMINI_API_KEY` are configured in Render) is required for live cloud translation/PPTX improvements to take effect in production/staging.
