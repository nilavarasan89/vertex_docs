# VertexAI Chatbot – Remaining Runtime Fixes & Verification Report

**Date:** 2026-12-15  
**Base Checkpoint Commit:** `b49afc7` (`staging/vertexai-chatbot`)  
**Backend Deployment Required:** **No** (no Render deployment, database changes, or backend URL changes required)  
**APK Build:** Deferred per instruction (*"Do not build an APK"*)

---

## 1. Root Causes & Implemented Fixes

### 1.1 PDF Translator – Local Vault Multipart Upload & Tamil Output
- **Root Cause:**
  1. In `PdfTranslationService._translateWithChunking`, documents with `> 3,500` characters of extracted text entered the chunk loop (`chunks.length > 1`) and explicitly passed `fileBytes: null` on every chunk request. For Local Vault PDFs (`documentId == null`), `PdfAiController.resolveFilePayload` on the backend (`backend/src/controllers/pdf-ai.controller.ts`) requires either `req.file` (`'file'` multipart upload) or a valid cloud `documentId`, returning `400 MissingFile`: *"Either a PDF file upload or a valid documentId is required."*
  2. In `PdfTranslatorScreen`, `_selectedDocument?.id` was passed even for Local Vault documents (`SyncStatus.localOnly`), risking sending a local ID (`doc_...` / `local_...`) to the backend.
- **Implemented Fixes:**
  - Added `PdfTranslationService.buildCompactChunkPdfBytes(String text)` (using `UnicodePdfFontHelper.selectFont` + Syncfusion `PdfDocument`) so every chunked or `> 15 MB` Local Vault translation request always attaches a valid compact `%PDF-` multipart `'file'` upload without hitting Multer's 25 MB `LIMIT_FILE_SIZE`.
  - Guarded `AiIntelligenceApiService.translate` so `fields['documentId']` is never sent when `fileBytes` is present or when `documentId` is a Local Vault identifier (`doc_*` / `local_*`).
  - Updated `PdfTranslatorScreen` to pass `documentId: null` for Local Vault documents (`SyncStatus.localOnly` / `doc_*` / `local_*`).

### 1.2 ZIP, ODT, ODS & ODP to PDF – Attachment Format Detection
- **Root Cause:**
  - Commit `b49afc7` already updated `ai_chat_screen.dart` and the dedicated conversion screens (`zip_to_pdf_screen.dart`, `odt_to_pdf_screen.dart`, `ods_to_pdf_screen.dart`) to use `FileType.any` + `FileTypeRegistry` MIME mappings (the screenshot error came from an older APK predating `b49afc7` or from Android files lacking visible extensions).
  - Remaining edge case: Android `FilePicker` can still return cached files with no visible extension or generic MIME metadata.
- **Implemented Fixes:**
  - Added `FileTypeRegistry.detectExtensionFromBytes` and `FileTypeRegistry.detectExtensionFromFile` in `mobile/lib/core/constants/file_type_registry.dart` to inspect magic bytes (`%PDF-`, PNG, JPEG, WebP) and ZIP/OpenDocument/OOXML internal structure (`mimetype` entry + `content.xml` root tags + `word/`/`xl/`/`ppt/` entries).
  - Wired `FileTypeRegistry.detectExtensionFromFile` fallback into `ai_chat_screen.dart` (`_pickFromDeviceStorage`), `zip_to_pdf_screen.dart`, `odt_to_pdf_screen.dart`, and `ods_to_pdf_screen.dart`.

### 1.3 Split by Bookmarks & Create Bookmarks Integration
- **Root Cause:**
  - When a PDF had no embedded bookmarks (`_bookmarks.isEmpty`), `ToolConfigPromptCard` (`pdf_split_by_bookmarks`) only displayed *"This PDF contains no embedded bookmarks or outline entries."* with a disabled `Confirm Split by Bookmarks` button and `Cancel`.
- **Implemented Fixes:**
  - Added **Create Bookmarks**, **Detect Headings**, and **Split by Pages** actions directly in `ToolConfigPromptCard` when `_bookmarks.isEmpty`.
  - Extracted shared `_buildCreateBookmarksEditor(isDark)` so users can run Auto Headings, From TOC, or Manual bookmark creation/editing/deletion inline while retaining the selected PDF.
  - Clicking **Embed Bookmarks & Return (N)** calls `BookmarksEditorEngine.addBookmarks`, reloads `_bookmarks` via `SplitByBookmarkEngine.extractBookmarks`, enables **Confirm Split by Bookmarks**, and passes `overrideInputFilePath` to `AiToolOrchestrator.executeTool('pdf_split_by_bookmarks', ...)` to split the newly bookmarked PDF into individual PDFs + ZIP.
  - Wired `onSwitchTool` through `ChatBubble` -> `AiAssistantProvider.switchPendingTool` so **Split by Pages** switches cleanly to `pdf_split` with the same attached PDF.

### 1.4 Compress PDF – Target-Size Matrix & Reporting
- **Root Cause & Verification:**
  - Screenshot 4 (`Original: 4.1 MB -> Smallest readable: 4.1 MB`) was from an earlier build predating `b49afc7`'s `CompressPdfEngine` fixes (PDF 1.5+ XRef normalization, indirect `/Length N 0 R`, `/DecodeParms`/`/SMask` cleanup, and direct stream comparison).
  - Verified that `CompressPdfEngine.executeSmartCompression` and `AiToolOrchestrator` (`pdf_compress`) pass integer and decimal KB/MB targets, compute accurate `targetMet` (`compressedSizeBytes <= targetSizeBytes`), trigger `AWAITING_COMPRESS_CONFIRMATION` when an extreme target (e.g., 50 KB) cannot be reached, and never claim `targetMet: true` or fake reduction when a file cannot be compressed further.

---

## 2. Modified & Added Files

| File | Purpose |
|---|---|
| `mobile/lib/core/constants/file_type_registry.dart` | Magic-byte & ZIP/OpenDocument internal structure format detection |
| `mobile/lib/features/ai_assistant/screens/ai_chat_screen.dart` | Content-based extension fallback in `_pickFromDeviceStorage` |
| `mobile/lib/features/pdf_tools/screens/zip_to_pdf_screen.dart` | Content-based `.zip` validation fallback |
| `mobile/lib/features/pdf_tools/screens/odt_to_pdf_screen.dart` | Content-based `.odt` validation fallback |
| `mobile/lib/features/pdf_tools/screens/ods_to_pdf_screen.dart` | Content-based `.ods` validation fallback |
| `mobile/lib/features/pdf_intelligence/services/translation/pdf_translation_service.dart` | `buildCompactChunkPdfBytes` so Local Vault chunked requests always upload `'file'` |
| `mobile/lib/features/pdf_intelligence/services/ai_intelligence_api_service.dart` | Guard against sending Local Vault `documentId` when uploading `fileBytes` |
| `mobile/lib/features/pdf_intelligence/screens/pdf_translator_screen.dart` | Omit `documentId` for Local Vault (`localOnly` / `doc_*` / `local_*`) documents |
| `mobile/lib/features/ai_assistant/widgets/tool_config_prompt_card.dart` | `Create Bookmarks`, `Detect Headings`, `Split by Pages`, and inline embed-and-return flow |
| `mobile/lib/features/ai_assistant/widgets/chat_bubble.dart` | Pass `onSwitchTool` callback to `ToolConfigPromptCard` |
| `mobile/lib/features/ai_assistant/providers/ai_assistant_provider.dart` | Add `switchPendingTool` retaining the attached PDF |
| `mobile/lib/features/ai_assistant/services/ai_tool_orchestrator.dart` | Support `overrideInputFilePath` in `pdf_split_by_bookmarks` |
| `mobile/test/vertexai_remaining_runtime_fixes_test.dart` | New integration & widget verification suite for all reported issues |

---

## 3. Verification Evidence

### 3.1 Targeted Flutter Analysis (`flutter analyze --no-pub`)
- **All modified/added files:** **0 errors** across all 12 modified `lib/` files and `test/vertexai_remaining_runtime_fixes_test.dart` (only pre-existing SDK `material.dart` deprecation infos and minor lint infos).

### 3.2 New Runtime Fixes Suite (`test/vertexai_remaining_runtime_fixes_test.dart`) — **6 / 6 Passed**
- **Mocked vs. Real Processing:**
  - *Mocked network layer:* `CloudTranslationProvider.connectivityCheckOverride` and `AiIntelligenceApiService.translateOverride` were used to verify the exact multipart payload (`fileBytes` starts with `%PDF-`, `documentId == null`, `targetLanguage == 'Tamil'`) without hitting live Render/LLM quotas.
  - *Real processing:* Real PDF text extraction, chunking (`> 3,500` chars), real Tamil Unicode PDF generation (`NotoSansTamil-Regular.ttf`), real ZIP/ODT/ODS/ODP byte detection & extensionless ZIP-to-PDF conversion, real widget interaction + bookmark embedding + `pdf_split_by_bookmarks` splitting into 2 PDFs + ZIP, and real image-heavy PDF compression.

### 3.3 Real-File Compression Measurements (`vertexai_remaining_runtime_fixes_test.dart`)
| Scenario | Original Size | Target Size | Actual Output | Saved | `targetMet` |
|---|---|---|---|---|---|
| `10 MB -> 3 MB` | `12,995,103 B` | `3,145,728 B` | `2,616,295 B` | `79.9%` | `true` |
| `5 MB -> 500 KB` | `7,800,990 B` | `512,000 B` | `220,178 B` | `97.2%` | `true` |
| `4.1 MB -> 50 KB` | `7,800,992 B` | `51,200 B` | `57,417 B` | `99.3%` | `false` (honest limit) |
| `2 MB -> 250 KB` | `3,288,024 B` | `256,000 B` | `136,213 B` | `95.9%` | `true` |
| `8 MB -> 2.5 MB` | `10,396,739 B` | `2,621,440 B` | `2,092,903 B` | `79.9%` | `true` |

### 3.4 Regression Test Results — **58 / 58 Passed**
- Sequential run (`-j 1`) of `compress_split_chatbot_regression_test.dart`, `compress_pdf_screen_test.dart`, `vertexai_critical_10_tools_test.dart`, `thirteen_chatbot_tools_verification_test.dart`, and `advanced_watermark_engine_test.dart`: **45 / 45 passed** (note: `vertexai_7_critical_runtime_fixes_test.dart` timed out on its 3-minute compression test during the combined run due to cumulative CPU load, and then passed **13 / 13** in `1m 35s` when run standalone).

---

## 4. Remaining Limitations & Physical-Device Testing
- **Extreme Compression Targets:** Image-heavy multi-page PDFs have a structural/minimum-JPEG floor (e.g., `57.4 KB` on the 6-page test PDF when `50 KB` was requested); `CompressPdfEngine` honestly reports `targetMet: false` and prompts the user via `AWAITING_COMPRESS_CONFIRMATION`.
- **Offline ML Kit Translation:** Offline translation for Tamil (`ta`) still requires downloading the on-device ML Kit model; online translation now succeeds for Local Vault PDFs without requiring the offline model.
- **Physical-Device Testing (`DEVICE TEST REQUIRED`):**
  1. Live authenticated English-to-Tamil translation against Render `/api/pdf/ai/translate` using a Local Vault PDF.
  2. Android SAF `FilePicker` selection of `.zip`, `.odt`, `.ods`, `.odp` files (including extensionless / `content://` items).
  3. Visual inspection of Tamil Unicode rendering, embedded bookmark navigation in PDF Reader, and compressed PDF readability on device.
