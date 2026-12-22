import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import 'package:vertexdoxs/core/constants/file_type_registry.dart';
import 'package:vertexdoxs/features/ai_assistant/services/ai_tool_orchestrator.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/tool_config_prompt_card.dart';
import 'package:vertexdoxs/features/pdf_intelligence/models/pdf_translation_model.dart';
import 'package:vertexdoxs/features/pdf_intelligence/services/ai_intelligence_api_service.dart';
import 'package:vertexdoxs/features/pdf_intelligence/services/translation/cloud_translation_provider.dart';
import 'package:vertexdoxs/features/pdf_intelligence/services/translation/pdf_translation_service.dart';
import 'package:vertexdoxs/features/pdf_tools/models/compress_pdf_config.dart';
import 'package:vertexdoxs/features/pdf_tools/services/compress_pdf_engine.dart';
import 'package:vertexdoxs/features/pdf_tools/services/document_conversion_engine.dart';

class _TestPathProvider extends PathProviderPlatform {
  final String rootPath;
  _TestPathProvider(this.rootPath);

  @override
  Future<String?> getApplicationDocumentsPath() async => rootPath;

  @override
  Future<String?> getTemporaryPath() async => rootPath;
}

Future<File> _createTextPdf(Directory dir, String name, List<String> pageTexts) async {
  final doc = sf.PdfDocument();
  final font = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 12);
  for (final txt in pageTexts) {
    final page = doc.pages.add();
    sf.PdfTextElement(text: txt, font: font).draw(
      page: page,
      bounds: Rect.fromLTWH(32, 32, page.getClientSize().width - 64, page.getClientSize().height - 64),
    );
  }
  final out = File('${dir.path}/$name');
  await out.writeAsBytes(doc.saveSync(), flush: true);
  doc.dispose();
  return out;
}

Future<File> _createImageHeavyPdf(
  Directory dir,
  String name, {
  required int targetApproxBytes,
  int pageCount = 6,
}) async {
  final doc = sf.PdfDocument();
  final perPageBudget = (targetApproxBytes / pageCount).round();
  final dim = perPageBudget > 1200000
      ? 1000
      : (perPageBudget > 600000 ? 780 : 620);

  for (int p = 0; p < pageCount; p++) {
    final image = img.Image(width: dim, height: dim);
    for (int y = 0; y < dim; y += 2) {
      for (int x = 0; x < dim; x += 2) {
        final r = ((x * 13 + y * 7 + p * 41) % 256);
        final g = ((x * 5 + y * 19 + p * 23) % 256);
        final b = ((x * 11 + y * 3 + p * 59) % 256);
        image.setPixelRgb(x, y, r, g, b);
        if (x + 1 < dim) image.setPixelRgb(x + 1, y, r, g, b);
        if (y + 1 < dim) image.setPixelRgb(x, y + 1, r, g, b);
        if (x + 1 < dim && y + 1 < dim) image.setPixelRgb(x + 1, y + 1, r, g, b);
      }
    }
    final jpgBytes = img.encodeJpg(image, quality: 98);
    final page = doc.pages.add();
    final bmp = sf.PdfBitmap(Uint8List.fromList(jpgBytes));
    page.graphics.drawImage(
      bmp,
      Rect.fromLTWH(0, 0, page.getClientSize().width, page.getClientSize().height),
    );
  }
  final out = File('${dir.path}/$name');
  await out.writeAsBytes(doc.saveSync(), flush: true);
  doc.dispose();
  return out;
}

List<int> _buildZipBytes(Map<String, List<int>> files) {
  final archive = Archive();
  files.forEach((name, data) {
    archive.addFile(ArchiveFile(name, data.length, data));
  });
  return ZipEncoder().encode(archive);
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('vertex_rem_fixes_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir.path);
  });

  tearDownAll(() async {
    AiIntelligenceApiService.translateOverride = null;
    CloudTranslationProvider.connectivityCheckOverride = null;
    try {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  group('1. PDF Translator – Local Vault Chunked Multipart & Tamil PDF', () {
    test('Supports all 8 required translation languages', () {
      for (final code in ['en', 'ta', 'hi', 'te', 'ml', 'kn', 'fr', 'es']) {
        final lang = findLanguageByCode(code);
        expect(lang.code, code);
        expect(lang.cloudSupported, isTrue);
      }
    });

    test('Chunked Local Vault PDF always sends valid %PDF- fileBytes and never sends documentId', () async {
      final longParagraph = List.generate(
        80,
        (i) => 'Course Module $i: Honors computer science syllabus covers distributed systems and AI.',
      ).join('\n\n');
      final pdf = await _createTextPdf(tempDir, 'Honors_Course_Syllabus.pdf', [longParagraph]);
      final pdfBytes = await pdf.readAsBytes();

      int requestCount = 0;
      CloudTranslationProvider.connectivityCheckOverride = () async => true;
      AiIntelligenceApiService.translateOverride = ({
        Uint8List? fileBytes,
        String? fileName,
        String? documentId,
        required String targetLanguage,
        String sourceLanguage = 'auto',
        required TranslationMode mode,
        List<int>? selectedPages,
        String? selectedText,
      }) async {
        requestCount++;
        expect(documentId, isNull);
        expect(fileBytes, isNotNull);
        expect(fileBytes!.length, greaterThan(100));
        expect(utf8.decode(fileBytes.sublist(0, 5)), '%PDF-');
        expect(targetLanguage, 'Tamil');
        return PdfTranslationResult(
          documentTitle: fileName ?? 'Honors_Course_Syllabus.pdf',
          sourceLanguage: 'en',
          targetLanguage: 'ta',
          mode: mode,
          originalText: selectedText ?? '',
          translatedText: 'பாடத்திட்டம் தொகுதி $requestCount: கணினி அறிவியல் மற்றும் செயற்கை நுண்ணறிவு.',
          sideBySideEntries: const [],
          pageReferences: selectedPages ?? const [1],
          durationMs: 10,
        );
      };

      final output = await PdfTranslationService().translateDocument(
        fileBytes: pdfBytes,
        fileName: 'Honors_Course_Syllabus.pdf',
        documentId: null,
        targetLanguage: findLanguageByCode('ta'),
        hybridMode: HybridTranslationMode.automatic,
      );

      expect(requestCount, greaterThan(1));
      expect(output.result.translatedText, contains('பாடத்திட்டம்'));
      final outFile = File(output.outputDocument.storagePath!);
      expect(outFile.existsSync(), isTrue);
      final reopened = sf.PdfDocument(inputBytes: await outFile.readAsBytes());
      expect(reopened.pages.count, greaterThanOrEqualTo(1));
      reopened.dispose();
    });
  });

  group('2. ZIP / ODT / ODS / ODP – Extensionless Content Detection', () {
    test('Detects ZIP, ODT, ODS, ODP, PDF from bytes even without file extensions', () async {
      final odtBytes = _buildZipBytes({
        'mimetype': utf8.encode('application/vnd.oasis.opendocument.text'),
        'content.xml': utf8.encode('<office:document-content><office:body><office:text><text:p>ODT</text:p></office:text></office:body></office:document-content>'),
      });
      final odsBytes = _buildZipBytes({
        'mimetype': utf8.encode('application/vnd.oasis.opendocument.spreadsheet'),
        'content.xml': utf8.encode('<office:document-content><office:body><office:spreadsheet><table:table table:name="Sheet1"/></office:spreadsheet></office:body></office:document-content>'),
      });
      final odpBytes = _buildZipBytes({
        'mimetype': utf8.encode('application/vnd.oasis.opendocument.presentation'),
        'content.xml': utf8.encode('<office:document-content><office:body><office:presentation><draw:page draw:name="p1"/></office:presentation></office:body></office:document-content>'),
      });
      final zipBytes = _buildZipBytes({
        'notes.txt': utf8.encode('Hello ZIP'),
      });

      expect(FileTypeRegistry.detectExtensionFromBytes(odtBytes), 'odt');
      expect(FileTypeRegistry.detectExtensionFromBytes(odsBytes), 'ods');
      expect(FileTypeRegistry.detectExtensionFromBytes(odpBytes), 'odp');
      expect(FileTypeRegistry.detectExtensionFromBytes(zipBytes), 'zip');
      expect(FileTypeRegistry.detectExtensionFromBytes(utf8.encode('plain text sample')), 'txt');
      expect(FileTypeRegistry.detectExtensionFromBytes(const [0x00, 0x01, 0x02, 0xFF, 0xFE, 0x99]), isNull);

      final extensionlessZip = File('${tempDir.path}/picked_12345');
      await extensionlessZip.writeAsBytes(zipBytes, flush: true);
      expect(await FileTypeRegistry.detectExtensionFromFile(extensionlessZip), 'zip');
      final res = await DocumentConversionEngine.convertZipToPdf(file: extensionlessZip);
      expect(res.pageCount, 1);
      expect(File(res.document.storagePath!).existsSync(), isTrue);
    });
  });

  group('3. Split by Bookmarks & Create Bookmarks Integration', () {
    testWidgets('No-bookmark PDF offers Create Bookmarks, Detect Headings, Split by Pages, embeds & splits', (tester) async {
      final pdf = await tester.runAsync(
        () => _createTextPdf(tempDir, 'no_bookmarks.pdf', ['Page 1 Intro', 'Page 2 Chapter Two', 'Page 3 Summary']),
      );
      Map<String, dynamic>? confirmedParams;
      String? switchedTool;

      await tester.binding.setSurfaceSize(const Size(360, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ToolConfigPromptCard(
                toolId: 'pdf_split_by_bookmarks',
                toolName: 'Split by Bookmarks',
                filePath: pdf!.path,
                fileName: 'no_bookmarks.pdf',
                originalSizeBytes: pdf.lengthSync(),
                onConfirm: (params, _) => confirmedParams = params,
                onCancel: () {},
                onSwitchTool: (id) => switchedTool = id,
              ),
            ),
          ),
        ),
      );

      for (int i = 0; i < 10; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
        await tester.pump();
        if (find.text('Create Bookmarks').evaluate().isNotEmpty) break;
      }

      expect(find.text('This PDF contains no embedded bookmarks or outline entries.'), findsOneWidget);
      expect(find.text('Create Bookmarks'), findsOneWidget);
      expect(find.text('Detect Headings'), findsOneWidget);
      expect(find.text('Split by Pages'), findsOneWidget);

      await tester.tap(find.text('Split by Pages'));
      await tester.pump();
      expect(switchedTool, 'pdf_split');

      await tester.tap(find.text('Create Bookmarks'));
      await tester.pump();

      await tester.enterText(find.widgetWithText(TextField, 'Bookmark Title'), 'Chapter 1');
      await tester.enterText(find.widgetWithText(TextField, 'Page'), '1');
      await tester.tap(find.text('Add'));
      await tester.pump();

      await tester.enterText(find.widgetWithText(TextField, 'Bookmark Title'), 'Chapter 2');
      await tester.enterText(find.widgetWithText(TextField, 'Page'), '2');
      await tester.tap(find.text('Add'));
      await tester.pump();

      final embedBtn = find.text('Embed Bookmarks & Return (2)');
      expect(embedBtn, findsOneWidget);
      await tester.ensureVisible(embedBtn);
      await tester.tap(embedBtn);

      for (int i = 0; i < 20; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
        await tester.pump();
        if (find.textContaining('Found 2 bookmark(s)').evaluate().isNotEmpty) break;
      }

      expect(find.textContaining('Found 2 bookmark(s)'), findsOneWidget);
      final confirmSplitBtn = find.text('Confirm Split by Bookmarks');
      await tester.ensureVisible(confirmSplitBtn);
      await tester.tap(confirmSplitBtn);
      await tester.pump();

      expect(confirmedParams, isNotNull);
      final overridePath = confirmedParams!['overrideInputFilePath']?.toString();
      expect(overridePath, isNotNull);

      final splitRes = await tester.runAsync(
        () => AiToolOrchestrator.executeTool(
          toolId: 'pdf_split_by_bookmarks',
          inputFile: pdf,
          params: {
            'confirmed': true,
            ...confirmedParams!,
          },
        ),
      );
      expect(splitRes!.success, isTrue);
      expect(splitRes.generatedFiles?.length, 2);
      expect(splitRes.zipFilePath, isNotNull);
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('4. Compress PDF – Target Matrix & Non-Original Guard', () {
    test(
      'Compresses across 10MB->3MB, 5MB->500KB, 4.1MB->50KB, 2MB->250KB, 8MB->2.5MB',
      timeout: const Timeout(Duration(minutes: 4)),
      () async {
        final pdf10 = await _createImageHeavyPdf(tempDir, 'c_10mb.pdf', targetApproxBytes: 10 * 1024 * 1024, pageCount: 10);
        final pdf8 = await _createImageHeavyPdf(tempDir, 'c_8mb.pdf', targetApproxBytes: 8 * 1024 * 1024, pageCount: 8);
        final pdf5 = await _createImageHeavyPdf(tempDir, 'c_5mb.pdf', targetApproxBytes: 5 * 1024 * 1024, pageCount: 6);
        final pdf41 = await _createImageHeavyPdf(tempDir, 'c_41mb.pdf', targetApproxBytes: (4.1 * 1024 * 1024).round(), pageCount: 6);
        final pdf2 = await _createImageHeavyPdf(tempDir, 'c_2mb.pdf', targetApproxBytes: 2 * 1024 * 1024, pageCount: 4);

        final matrix = <({File file, int targetBytes, String label})>[
          (file: pdf10, targetBytes: 3 * 1024 * 1024, label: '10 MB -> 3 MB'),
          (file: pdf5, targetBytes: 500 * 1024, label: '5 MB -> 500 KB'),
          (file: pdf41, targetBytes: 50 * 1024, label: '4.1 MB -> 50 KB'),
          (file: pdf2, targetBytes: 250 * 1024, label: '2 MB -> 250 KB'),
          (file: pdf8, targetBytes: (2.5 * 1024 * 1024).round(), label: '8 MB -> 2.5 MB'),
        ];

        for (final m in matrix) {
          final res = await CompressPdfEngine.executeSmartCompression(
            file: m.file,
            config: CompressPdfConfig(
              preset: CompressionPreset.high,
              targetSizeBytes: m.targetBytes,
            ),
          );
          expect(res.compressedSizeBytes, lessThan(res.originalSizeBytes));
          expect(res.targetMet, equals(res.compressedSizeBytes <= m.targetBytes));
          // ignore: avoid_print
          print('[MATRIX] ${m.label}: orig=${res.originalSizeBytes}B, target=${m.targetBytes}B, actual=${res.compressedSizeBytes}B, saved=${res.reductionPercentage}%, targetMet=${res.targetMet}');
        }
      },
    );

    test('Does not claim targetMet or reduction when unchanged original cannot be compressed further', () async {
      final tiny = await _createTextPdf(tempDir, 'already_min.pdf', ['Minimal text']);
      final firstPass = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_compress',
        inputFile: tiny,
        params: const {
          'confirmed': true,
          'targetSizeBytes': 100, // Impossible 100 bytes
        },
      );
      expect(firstPass.targetMet, isFalse);

      final secondPassInput = File(firstPass.outputFilePath!);
      final res = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_compress',
        inputFile: secondPassInput,
        params: const {
          'confirmed': true,
          'targetSizeBytes': 100, // Impossible 100 bytes
        },
      );
      expect(res.targetMet, isFalse);
      expect(res.reductionPercentage, 0.0);
    });
  });
}
