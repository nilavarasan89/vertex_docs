import 'dart:io';
import 'dart:ui' show Offset, Rect, Size;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;
import 'package:vertexdoxs/features/ai_assistant/models/ai_conversation_model.dart';
import 'package:vertexdoxs/features/ai_assistant/models/ai_message_model.dart';
import 'package:vertexdoxs/features/ai_assistant/services/ai_tool_orchestrator.dart';
import 'package:vertexdoxs/features/ai_assistant/services/local_ai_conversation_service.dart';
import 'package:vertexdoxs/features/pdf_intelligence/services/local_ai_history_service.dart';
import 'package:vertexdoxs/features/pdf_intelligence/services/local_pdf_intelligence_service.dart';
import 'package:vertexdoxs/features/pdf_tools/services/document_conversion_engine.dart';
import 'package:vertexdoxs/features/pdf_tools/services/extraction_format_engine.dart';
import 'package:vertexdoxs/features/pdf_tools/services/local_pdf_service.dart';
import 'package:vertexdoxs/features/pdf_tools/services/metadata_structure_engine.dart';
import 'package:vertexdoxs/features/pdf_tools/services/page_layout_engine.dart';

class _FakePathProvider extends Fake
    with MockPlatformInterfaceMixin
    implements PathProviderPlatform {
  final String rootPath;
  _FakePathProvider(this.rootPath);

  @override
  Future<String?> getApplicationDocumentsPath() async => rootPath;

  @override
  Future<String?> getTemporaryPath() async => rootPath;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('vertex_18_fixes_test_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
  });

  tearDownAll(() async {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
  });

  Future<File> createSamplePdf({
    required String name,
    int pages = 1,
    List<String>? pageTexts,
    bool addAnnotation = false,
    bool addFormField = false,
  }) async {
    final doc = sf.PdfDocument();
    doc.compressionLevel = sf.PdfCompressionLevel.none;
    final font = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 14);
    for (int i = 0; i < pages; i++) {
      final page = doc.pages.add();
      final text = (pageTexts != null && i < pageTexts.length)
          ? pageTexts[i]
          : 'Page ${i + 1} Confidential Report SECRET_TOKEN_${i + 1}';
      page.graphics.drawString(
        text,
        font,
        bounds: const Rect.fromLTWH(40, 40, 500, 100),
      );
      if (addAnnotation && i == 0) {
        page.annotations.add(
          sf.PdfTextWebLink(
            url: 'https://example.com',
            text: 'Link',
            font: font,
          ),
        );
        page.annotations.add(
          sf.PdfRectangleAnnotation(
            const Rect.fromLTWH(40, 160, 120, 40),
            'Review Note',
          ),
        );
      }
      if (addFormField && i == 0) {
        doc.form.fields.add(
          sf.PdfTextBoxField(
            page,
            'applicant_name',
            const Rect.fromLTWH(40, 220, 200, 24),
            text: 'Jane Doe',
          ),
        );
      }
    }
    final bytes = await doc.save();
    doc.dispose();
    final f = File('${tempDir.path}/$name');
    await f.writeAsBytes(bytes, flush: true);
    return f;
  }

  test('1. Past Conversations History saves, reloads, and isolates per user', () async {
    final now = DateTime.now();
    final conv = AiConversationModel(
      id: 'local_conv_1',
      title: 'Merge & Translate PDF',
      createdAt: now,
      updatedAt: now,
      messages: [
        AiMessageModel(
          id: 'm1',
          conversationId: 'local_conv_1',
          sender: 'USER',
          content: 'Translate to Tamil',
          createdAt: now,
        ),
        AiMessageModel(
          id: 'm2',
          conversationId: 'local_conv_1',
          sender: 'ASSISTANT',
          content: 'Translated successfully.',
          convertedFilePath: '${tempDir.path}/out.pdf',
          createdAt: now,
        ),
      ],
    );
    await LocalAiConversationService.saveConversation(conv, userId: 'user_test_1');

    final loaded = await LocalAiConversationService.getConversations(userId: 'user_test_1');
    expect(loaded.length, 1);
    expect(loaded.first.title, 'Merge & Translate PDF');
    expect(loaded.first.messages.length, 2);
    expect(loaded.first.messages.last.convertedFilePath, '${tempDir.path}/out.pdf');

    // User isolation check
    final otherUserConvs = await LocalAiConversationService.getConversations(userId: 'user_other');
    expect(otherUserConvs, isEmpty);
  });

  test('2. English-to-Tamil PDF generation embeds Tamil Unicode font and text', () async {
    const tamilText =
        '--- Page 1 ---\nவணக்கம்! இது ஆங்கிலத்திலிருந்து தமிழுக்கு மொழிபெயர்க்கப்பட்ட ஆவணம் ஆகும்.\n\n'
        '--- Page 2 ---\nசெயற்கை நுண்ணறிவு ஆவண மேலாண்மை அமைப்பு.';
    final docModel = await LocalPdfIntelligenceService.exportTextToPdf(
      title: 'Tamil Translation Test',
      subtitle: 'JM Doxs Translation (English → Tamil)',
      textContent: tamilText,
      keyTopics: const ['Tamil', 'Full PDF'],
    );

    final outFile = File(docModel.storagePath!);
    expect(outFile.existsSync(), isTrue);
    expect(outFile.lengthSync(), greaterThan(1000));

    final outBytes = await outFile.readAsBytes();
    final extracted = await LocalPdfIntelligenceService.extractFullText(outBytes);
    expect(extracted, contains('வணக்கம்'));
    expect(RegExp(r'[\u0B80-\u0BFF]').hasMatch(extracted), isTrue);
  });

  test('3. AI Document History intent & LocalAiHistoryService persistence', () async {
    expect(
      AiToolOrchestrator.detectIntent('open ai document history')?.toolId,
      'ai_document_history',
    );
    expect(
      AiToolOrchestrator.detectIntent('history kaattu')?.toolId,
      'ai_document_history',
    );
    expect(
      AiToolOrchestrator.detectIntent('ஆவண வரலாறு')?.toolId,
      'ai_document_history',
    );

    await LocalAiHistoryService.recordOperation(
      toolId: 'pdf_translate',
      toolName: 'PDF Translator',
      originalFileName: 'input.pdf',
      generatedFileName: 'input_ta.pdf',
      outputFilePath: '${tempDir.path}/input_ta.pdf',
      fileSizeBytes: 2048,
    );
    final entries = await LocalAiHistoryService.getHistory(type: 'TRANSLATION');
    expect(entries.length, 1);
    expect(entries.first.generatedFileName, 'input_ta.pdf');
  });

  test('4. PDF Forms creates real interactive AcroForm fields and flattens cleanly', () async {
    final basePdf = await createSamplePdf(name: 'form_base.pdf');
    final saved = await LocalPdfService.saveCustomPdfForm(
      file: basePdf,
      existingFieldValues: const {},
      customFields: [
        {
          'type': 'text_field',
          'name': 'full_name',
          'defaultValue': 'Alice',
          'page': 1,
          'nx': 0.1,
          'ny': 0.2,
          'nw': 0.4,
          'nh': 0.06,
        },
        {
          'type': 'checkbox',
          'name': 'agree_terms',
          'checked': true,
          'page': 1,
          'nx': 0.1,
          'ny': 0.3,
          'nw': 0.2,
          'nh': 0.05,
        },
      ],
      flatten: false,
      outputTitle: 'custom_form_interactive',
    );

    final outFile = File(saved.document.storagePath!);
    expect(outFile.existsSync(), isTrue);
    final inspected = await LocalPdfService.inspectFormFields(outFile);
    expect(inspected.totalFields, 2);
    expect(inspected.fields.map((f) => f.name), containsAll(['full_name', 'agree_terms']));

    // Now test Flatten PDF on the interactive form
    final flatRes = await AiToolOrchestrator.executeTool(
      toolId: 'pdf_flatten',
      inputFile: outFile,
      params: const {'confirmed': true, 'flattenForms': true, 'flattenAnnotations': true},
    );
    expect(flatRes.success, isTrue);
    final flatInspect = await LocalPdfService.inspectFormFields(File(flatRes.outputFilePath!));
    expect(flatInspect.totalFields, 0);
  });

  test('5. Redact PDF permanently removes matched text from content stream', () async {
    final pdf = await createSamplePdf(
      name: 'secret.pdf',
      pageTexts: ['Employee SSN is 123-45-6789 and secret code is ALPHA_999.'],
    );
    final res = await LocalPdfService.redactPdf(
      file: pdf,
      searchQuery: 'ALPHA_999',
      sanitizeMetadata: true,
      outputTitle: 'secret_redacted',
    );
    final outFile = File(res.document.storagePath!);
    expect(outFile.existsSync(), isTrue);

    final verifyDoc = sf.PdfDocument(inputBytes: await outFile.readAsBytes());
    final extracted = sf.PdfTextExtractor(verifyDoc).extractText();
    verifyDoc.dispose();
    expect(extracted.contains('ALPHA_999'), isFalse);
  });

  test('6. Create Bookmarks embeds nested outlines and extracts real headings', () async {
    final pdf = await createSamplePdf(
      name: 'headings.pdf',
      pages: 2,
      pageTexts: ['1. INTRODUCTION\nBody text here.', '2. METHODOLOGY\nMore text.'],
    );
    final extractedHeadings = await BookmarksEditorEngine.extractHeadingsAndToc(pdf);
    expect(extractedHeadings, isNotEmpty);

    final res = await BookmarksEditorEngine.addBookmarks(
      file: pdf,
      bookmarks: const [
        CustomBookmarkItem(
          title: '1. Introduction',
          pageNumber: 1,
          children: [
            CustomBookmarkItem(title: '1.1 Overview', pageNumber: 1),
          ],
        ),
        CustomBookmarkItem(title: '2. Methodology', pageNumber: 2),
      ],
      outputTitle: 'bookmarked_out',
    );
    final verifyDoc = sf.PdfDocument(
      inputBytes: await File(res.document.storagePath!).readAsBytes(),
    );
    expect(verifyDoc.bookmarks.count, 2);
    expect(verifyDoc.bookmarks[0].count, 1);
    verifyDoc.dispose();
  });

  test('7. Edit PDF Metadata updates, clears, and preserves page count', () async {
    final pdf = await createSamplePdf(name: 'meta_in.pdf', pages: 3);
    final res = await EditMetadataEngine.saveMetadata(
      file: pdf,
      metadata: const PdfMetadataModel(
        title: 'Quarterly Report',
        author: 'Vertex Tester',
        subject: '',
        keywords: 'finance,2026',
      ),
      outputTitle: 'meta_out',
    );
    expect(res.pageCount, 3);
    final readBack = await EditMetadataEngine.readMetadata(File(res.document.storagePath!));
    expect(readBack.title, 'Quarterly Report');
    expect(readBack.author, 'Vertex Tester');
    expect(readBack.subject, '');
    expect(readBack.keywords, 'finance,2026');
  });

  test('9. N-up PDF packs 12-page PDF with 4-up layout into 3 output pages', () async {
    final pdf12 = await createSamplePdf(name: 'twelve_pages.pdf', pages: 12);
    final nupRes = await NUpPdfEngine.createNUp(
      file: pdf12,
      layout: NUpLayout.fourUp,
      sheetStandard: PageResizeStandard.a4,
      orientation: SheetOrientation.portrait,
      addPageNumbers: true,
      outputTitle: 'twelve_4up',
    );
    expect(nupRes.pageCount, 3);
    final verifyDoc = sf.PdfDocument(
      inputBytes: await File(nupRes.document.storagePath!).readAsBytes(),
    );
    expect(verifyDoc.pages.count, 3);
    verifyDoc.dispose();
  });

  test('10. Header & Footer applies custom headers/footers with page range', () async {
    final pdf = await createSamplePdf(name: 'hf_in.pdf', pages: 2);
    final res = await HeaderFooterEngine.applyHeaderFooter(
      file: pdf,
      headerCenter: 'CONFIDENTIAL',
      footerCenter: 'Page {page} of {total}',
      pageRange: '1-2',
      outputTitle: 'hf_out',
    );
    expect(res.pageCount, 2);
    final extracted = await LocalPdfIntelligenceService.extractFullText(
      await File(res.document.storagePath!).readAsBytes(),
    );
    expect(extracted, contains('CONFIDENTIAL'));
    expect(extracted, contains('Page 1 of 2'));
  });

  test('11. Grayscale PDF converts multi-page PDF preserving page count', () async {
    final pdf = await createSamplePdf(name: 'color_in.pdf', pages: 2);
    final res = await ExtractionFormatEngine.grayscalePdf(
      file: pdf,
      dpi: 100,
      outputTitle: 'gray_out',
    );
    expect(res.pageCount, 2);
    expect(File(res.document.storagePath!).existsSync(), isTrue);
  });

  test('12. Remove Annotations removes annotations while preserving form fields', () async {
    final pdf = await createSamplePdf(
      name: 'annot_in.pdf',
      addAnnotation: true,
      addFormField: true,
    );
    final before = await RemoveAnnotationsEngine.inspectAnnotationTypes(pdf);
    expect(before.isNotEmpty, isTrue);

    final res = await RemoveAnnotationsEngine.removeAnnotations(
      file: pdf,
      outputTitle: 'annot_clean',
    );
    final after = await RemoveAnnotationsEngine.inspectAnnotationTypes(
      File(res.document.storagePath!),
    );
    // Links are preserved by default unless explicitly selected; Shapes removed
    expect(after['Shape'] ?? 0, 0);
    final formCheck = await LocalPdfService.inspectFormFields(
      File(res.document.storagePath!),
    );
    expect(formCheck.totalFields, 1);
  });

  test('13. Pages to PDF extracts QuickLook/Preview.pdf from genuine .pages package', () async {
    final innerPdf = await createSamplePdf(name: 'inner_ql.pdf', pages: 2);
    final innerBytes = await innerPdf.readAsBytes();
    final archive = Archive()
      ..addFile(ArchiveFile('QuickLook/Preview.pdf', innerBytes.length, innerBytes));
    final pagesZip = ZipEncoder().encode(archive)!;
    final pagesFile = File('${tempDir.path}/sample.pages');
    await pagesFile.writeAsBytes(pagesZip, flush: true);

    final res = await DocumentConversionEngine.convertPagesToPdf(
      file: pagesFile,
      pageRange: '1',
      outputTitle: 'pages_out',
    );
    expect(res.pageCount, 1);
    expect(File(res.document.storagePath!).existsSync(), isTrue);
  });

  test('14-18. Intent detection covers English, Tamil, and Thanglish', () {
    expect(AiToolOrchestrator.detectIntent('pdf forms')?.toolId, 'pdf_forms');
    expect(AiToolOrchestrator.detectIntent('edit pdf metadata')?.toolId, 'pdf_edit_metadata');
    expect(AiToolOrchestrator.detectIntent('flatten pdf')?.toolId, 'pdf_flatten');
    expect(AiToolOrchestrator.detectIntent('flat pannu')?.toolId, 'pdf_flatten');
    expect(AiToolOrchestrator.detectIntent('open pdf reader')?.toolId, 'pdf_reader');
    expect(AiToolOrchestrator.detectIntent('share this pdf')?.toolId, 'pdf_share');
    expect(AiToolOrchestrator.detectIntent('request signatures')?.toolId, 'request_signatures');
    expect(AiToolOrchestrator.detectIntent('generate questions from pdf')?.toolId, 'ai_question_generator');
    expect(AiToolOrchestrator.detectIntent('tamil ku maathu translate')?.toolId, 'pdf_translate');
  });
}
