import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import 'package:vertexdoxs/core/constants/file_type_registry.dart';
import 'package:vertexdoxs/core/services/download_service.dart';
import 'package:vertexdoxs/features/ai_assistant/services/ai_tool_orchestrator.dart';
import 'package:vertexdoxs/features/pdf_intelligence/models/ai_summary_model.dart';
import 'package:vertexdoxs/features/pdf_intelligence/services/ai_intelligence_api_service.dart';
import 'package:vertexdoxs/features/pdf_intelligence/services/local_pdf_intelligence_service.dart';
import 'package:vertexdoxs/features/pdf_tools/models/pdf_annotation_model.dart';
import 'package:vertexdoxs/features/pdf_tools/models/signature_request_models.dart';
import 'package:vertexdoxs/features/pdf_tools/services/document_conversion_engine.dart';
import 'package:vertexdoxs/features/pdf_tools/services/local_pdf_service.dart';
import 'package:vertexdoxs/features/pdf_tools/services/pdf_annotator_engine.dart';
import 'package:vertexdoxs/features/pdf_tools/services/pdf_reader_service.dart';

class _FakePathProvider extends Fake
    with MockPlatformInterfaceMixin
    implements PathProviderPlatform {
  final String rootPath;
  _FakePathProvider(this.rootPath);

  @override
  Future<String?> getApplicationDocumentsPath() async => rootPath;
  @override
  Future<String?> getTemporaryPath() async => rootPath;
  @override
  Future<String?> getDownloadsPath() async => rootPath;
}

Future<File> _createTextPdf(Directory dir, String name, List<String> pagesText) async {
  final doc = sf.PdfDocument();
  final font = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 12);
  for (final text in pagesText) {
    final page = doc.pages.add();
    page.graphics.drawString(
      text,
      font,
      bounds: const Rect.fromLTWH(20, 20, 500, 700),
    );
  }
  final bytes = await doc.save();
  doc.dispose();
  final file = File('${dir.path}/$name');
  await file.writeAsBytes(bytes, flush: true);
  return file;
}

Future<File> _createZipFile(Directory dir, String name, Map<String, List<int>> entries) async {
  final archive = Archive();
  for (final e in entries.entries) {
    archive.addFile(ArchiveFile(e.key, e.value.length, e.value));
  }
  final bytes = ZipEncoder().encode(archive)!;
  final file = File('${dir.path}/$name');
  await file.writeAsBytes(bytes, flush: true);
  return file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('vertexai_10_tools_test_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
  });

  tearDownAll(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('1. Compare PDF: dynamic similarity, topics, diffs & valid PDF report', () async {
    final pdfA = await _createTextPdf(tempDir, 'contract_v1.pdf', [
      'Vertex Docs Service Agreement.\nConfidentiality Clause applies to all partners.\nPayment terms are net 30 days.',
    ]);
    final pdfB = await _createTextPdf(tempDir, 'contract_v2.pdf', [
      'Vertex Docs Service Agreement.\nConfidentiality Clause applies to all partners.\nPayment terms are net 45 days.\nArbitration venue is Chennai.',
    ]);

    final cmp = await LocalPdfService.comparePdfs(fileA: pdfA, fileB: pdfB);
    expect(cmp.docAPageCount, 1);
    expect(cmp.docBPageCount, 1);
    expect(cmp.isIdentical, false);
    expect(cmp.similarityPercentage, greaterThan(0));
    expect(cmp.similarityPercentage, lessThan(100));
    expect(cmp.differencePercentage, closeTo(100.0 - cmp.similarityPercentage, 0.2));
    expect(cmp.commonTopics, isNotEmpty);
    expect(cmp.uniqueTopicsB.map((e) => e.toLowerCase()), contains('arbitration'));

    final report = await LocalPdfService.generateComparisonReport(
      result: cmp,
      docAName: 'contract_v1.pdf',
      docBName: 'contract_v2.pdf',
    );
    final reportFile = File(report.document.storagePath!);
    expect(reportFile.existsSync(), true);
    expect(report.sizeBytes, greaterThan(500));

    final reopened = sf.PdfDocument(inputBytes: await reportFile.readAsBytes());
    expect(reopened.pages.count, greaterThanOrEqualTo(1));
    reopened.dispose();

    // Non-PDF file must be rejected cleanly without crashing
    final badFile = File('${tempDir.path}/not_a_pdf.pdf');
    await badFile.writeAsString('plain text', flush: true);
    await expectLater(
      LocalPdfService.comparePdfs(fileA: pdfA, fileB: badFile),
      throwsException,
    );
  });

  test('2. AI PDF Summarizer: all modes, Tamil Unicode PDF export, and override flow', () async {
    final pdf = await _createTextPdf(tempDir, 'report.pdf', [
      'Quarterly financial review shows 24% growth in cloud document processing.',
    ]);

    AiIntelligenceApiService.summarizeOverride = ({
      Uint8List? fileBytes,
      String? fileName,
      String? documentId,
      required SummaryMode mode,
      String? customInstruction,
      String? language,
    }) async {
      return AiSummaryResult(
        documentTitle: fileName ?? 'report.pdf',
        totalPages: 1,
        summary: language == 'Tamil'
            ? 'காலாண்டு நிதி ஆய்வு 24% வளர்ச்சியைக் காட்டுகிறது.'
            : 'Summary (${mode.label}): 24% growth in cloud document processing.',
        keyTopics: const ['Financial Review', 'Cloud Processing'],
        importantFindings: const ['24% growth'],
        conclusion: 'Positive trajectory.',
        pageReferences: const [],
        durationMs: 120,
      );
    };

    try {
      for (final mode in SummaryMode.values) {
        final res = await AiToolOrchestrator.executeTool(
          toolId: 'pdf_summarize',
          inputFile: pdf,
          params: {
            'confirmed': true,
            'mode': mode.name,
            'language': mode == SummaryMode.quick ? 'Tamil' : 'English',
            'summaryLength': 'medium',
            'exportFormat': 'pdf',
            if (mode == SummaryMode.custom) 'customInstruction': 'Focus on growth',
          },
        );
        expect(res.success, true, reason: 'Failed mode: ${mode.name}');
        expect(res.outputFilePath, isNotNull);
        expect(File(res.outputFilePath!).existsSync(), true);
      }

      // Verify Tamil Unicode PDF export directly
      final tamilDoc = await LocalPdfIntelligenceService.exportTextToPdf(
        title: 'Tamil Summary',
        textContent: 'காலாண்டு நிதி ஆய்வு 24% வளர்ச்சியைக் காட்டுகிறது.',
        subtitle: 'Language: Tamil',
      );
      expect(File(tamilDoc.storagePath!).existsSync(), true);
    } finally {
      AiIntelligenceApiService.summarizeOverride = null;
    }
  });

  test('3. Automated Workflows: sequential chaining & safe stop on invalid step', () async {
    final pdf = await _createTextPdf(tempDir, 'workflow_input.pdf', ['Page one content.']);

    final res = await AiToolOrchestrator.executeTool(
      toolId: 'automated_workflows',
      inputFile: pdf,
      params: {
        'confirmed': true,
        'steps': [
          {'toolId': 'pdf_rotate', 'toolName': 'Rotate PDF', 'params': {'degrees': 90}},
          {'toolId': 'pdf_watermark', 'toolName': 'Add Watermark', 'params': {'text': 'VERIFIED'}},
        ],
      },
    );
    expect(res.success, true);
    expect(res.stepResults?.length, 2);
    expect(res.outputFilePath, isNotNull);
    expect(File(res.outputFilePath!).existsSync(), true);

    // Incompatible step chaining must stop safely
    final badRes = await AiToolOrchestrator.executeTool(
      toolId: 'automated_workflows',
      inputFile: pdf,
      params: {
        'confirmed': true,
        'steps': [
          {'toolId': 'pdf_to_text', 'toolName': 'PDF to Text', 'params': <String, dynamic>{}},
          {'toolId': 'pdf_rotate', 'toolName': 'Rotate PDF', 'params': <String, dynamic>{}},
        ],
      },
    );
    expect(badRes.success, false);
  });

  test('4-7. ZIP, ODT, ODS, ODP file type registry, MIME types & real PDF conversions', () async {
    expect(FileTypeRegistry.getMimeType('archive.zip'), 'application/zip');
    expect(FileTypeRegistry.getMimeType('doc.odt'), 'application/vnd.oasis.opendocument.text');
    expect(FileTypeRegistry.getMimeType('sheet.ods'), 'application/vnd.oasis.opendocument.spreadsheet');
    expect(FileTypeRegistry.getMimeType('deck.odp'), 'application/vnd.oasis.opendocument.presentation');

    // ZIP to PDF
    final innerPdf = await _createTextPdf(tempDir, 'inner.pdf', ['Inner PDF content']);
    final zipFile = await _createZipFile(tempDir, 'bundle.zip', {
      'b_notes.txt': utf8.encode('Hello from text entry inside ZIP'),
      'a_inner.pdf': await innerPdf.readAsBytes(),
      'c_unknown.xyz': utf8.encode('unsupported'),
    });
    final zipRes = await DocumentConversionEngine.convertZipToPdf(file: zipFile);
    expect(File(zipRes.document.storagePath!).existsSync(), true);
    expect(zipRes.pageCount, greaterThanOrEqualTo(2));

    // ODT to PDF
    final odtFile = await _createZipFile(tempDir, 'sample.odt', {
      'mimetype': utf8.encode('application/vnd.oasis.opendocument.text'),
      'content.xml': utf8.encode(
        '<?xml version="1.0" encoding="UTF-8"?>'
        '<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" '
        'xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0">'
        '<office:body><office:text>'
        '<text:h>ODT Heading</text:h>'
        '<text:p>ODT body paragraph content.</text:p>'
        '</office:text></office:body></office:document-content>',
      ),
    });
    final odtRes = await DocumentConversionEngine.convertOdtToPdf(file: odtFile);
    expect(File(odtRes.document.storagePath!).existsSync(), true);
    expect(odtRes.pageCount, greaterThanOrEqualTo(1));

    // ODS to PDF
    final odsFile = await _createZipFile(tempDir, 'sample.ods', {
      'mimetype': utf8.encode('application/vnd.oasis.opendocument.spreadsheet'),
      'content.xml': utf8.encode(
        '<?xml version="1.0" encoding="UTF-8"?>'
        '<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" '
        'xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" '
        'xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0">'
        '<office:body><office:spreadsheet>'
        '<table:table table:name="Sheet1">'
        '<table:table-row><table:table-cell><text:p>Item</text:p></table:table-cell><table:table-cell><text:p>Amount</text:p></table:table-cell></table:table-row>'
        '<table:table-row><table:table-cell><text:p>License</text:p></table:table-cell><table:table-cell><text:p>100</text:p></table:table-cell></table:table-row>'
        '</table:table></office:spreadsheet></office:body></office:document-content>',
      ),
    });
    final odsRes = await DocumentConversionEngine.convertOdsToPdf(file: odsFile);
    expect(File(odsRes.document.storagePath!).existsSync(), true);
    expect(odsRes.pageCount, greaterThanOrEqualTo(1));

    // ODP to PDF
    final odpFile = await _createZipFile(tempDir, 'sample.odp', {
      'mimetype': utf8.encode('application/vnd.oasis.opendocument.presentation'),
      'content.xml': utf8.encode(
        '<?xml version="1.0" encoding="UTF-8"?>'
        '<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" '
        'xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0" '
        'xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0">'
        '<office:body><office:presentation>'
        '<draw:page draw:name="Slide 1"><draw:frame><draw:text-box><text:p>Slide One Title</text:p></draw:text-box></draw:frame></draw:page>'
        '<draw:page draw:name="Slide 2"><draw:frame><draw:text-box><text:p>Slide Two Title</text:p></draw:text-box></draw:frame></draw:page>'
        '</office:presentation></office:body></office:document-content>',
      ),
    });
    final odpRes = await DocumentConversionEngine.convertOdpToPdf(file: odpFile);
    expect(File(odpRes.document.storagePath!).existsSync(), true);
    expect(odpRes.pageCount, 2);
  });

  test('8-9. PDF Annotator & PDF Reader: embed annotations, preserve original, read back', () async {
    final orig = await _createTextPdf(tempDir, 'annotate_src.pdf', ['Original readable document text.']);
    final origBytesLen = await orig.length();

    final anns = [
      PdfAnnotationItem(
        id: 'a1',
        type: PdfAnnotationType.highlight,
        pageNumber: 1,
        rect: const Rect.fromLTWH(20, 20, 120, 18),
        color: const Color(0xFFFFD54F),
        createdAt: DateTime.now(),
      ),
      PdfAnnotationItem(
        id: 'a2',
        type: PdfAnnotationType.textBox,
        pageNumber: 1,
        rect: const Rect.fromLTWH(40, 100, 160, 28),
        text: 'Approved',
        color: const Color(0xFF10B981),
        createdAt: DateTime.now(),
      ),
      PdfAnnotationItem(
        id: 'a3',
        type: PdfAnnotationType.arrow,
        pageNumber: 1,
        rect: Rect.zero,
        points: const [Offset(30, 150), Offset(180, 200)],
        color: const Color(0xFFEF4444),
        createdAt: DateTime.now(),
      ),
    ];

    final annRes = await PdfAnnotatorEngine.applyAnnotations(file: orig, annotations: anns);
    expect(annRes.totalAnnotationsApplied, 3);
    expect(await orig.length(), origBytesLen); // original untouched

    final annFile = File(annRes.document.storagePath!);
    expect(annFile.existsSync(), true);
    expect(await PdfAnnotatorEngine.countEmbeddedAnnotations(annFile), greaterThanOrEqualTo(3));

    // Reopen in PDF Reader service
    final loaded = await PdfReaderService.loadDocument(annFile);
    expect(loaded.pages.count, 1);
    loaded.dispose();
    final pageText = await PdfReaderService.extractPageText(annFile, 1);
    expect(pageText, contains('Original readable document text'));
  });

  test('10-11. Request Signatures model & DownloadService MIME checks', () {
    final field = SignatureFieldItem(
      id: 'f1',
      recipientId: 'r1',
      recipientEmail: 'signer@example.com',
      fieldType: SignatureFieldType.signature,
      pageIndex: 1,
      normalizedX: 0.2,
      normalizedY: 0.7,
      normalizedWidth: 0.3,
      normalizedHeight: 0.08,
    );
    final moved = field.copyWith(normalizedX: 0.4, normalizedY: 0.5, pageIndex: 2);
    expect(moved.normalizedX, 0.4);
    expect(moved.normalizedY, 0.5);
    expect(moved.pageIndex, 2);
    expect(moved.recipientEmail, 'signer@example.com');

    expect(DownloadService.inferMimeType('out.pdf'), 'application/pdf');
    expect(DownloadService.inferMimeType('out.zip'), 'application/zip');
    expect(DownloadService.inferMimeType('out.odt'), 'application/vnd.oasis.opendocument.text');
    expect(DownloadService.inferMimeType('out.ods'), 'application/vnd.oasis.opendocument.spreadsheet');
    expect(DownloadService.inferMimeType('out.odp'), 'application/vnd.oasis.opendocument.presentation');
  });
}
