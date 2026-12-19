import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;
import 'package:vertexdoxs/core/config/api_config.dart';
import 'package:vertexdoxs/core/localization/app_localizations.dart';
import 'package:vertexdoxs/core/storage/preference_storage.dart';
import 'package:vertexdoxs/features/pdf_tools/services/local_pdf_service.dart';
import 'package:vertexdoxs/features/pdf_tools/services/merge_pdf_engine.dart';
import 'package:vertexdoxs/features/pdf_tools/services/unicode_pdf_font_helper.dart';
import 'package:vertexdoxs/features/profile/screens/server_config_dialog.dart';

Future<File> _createSamplePdf(Directory dir, String name, List<String> pageTexts) async {
  final doc = sf.PdfDocument();
  final font = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 14);
  for (final text in pageTexts) {
    final page = doc.pages.add();
    page.graphics.drawString(text, font, bounds: const Rect.fromLTWH(40, 40, 400, 40));
  }
  final bytes = await doc.save();
  doc.dispose();
  final file = File('${dir.path}/$name');
  await file.writeAsBytes(bytes, flush: true);
  return file;
}

Future<File> _createUnicodeDocx(Directory dir, String name) async {
  const documentXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:body>
    <w:p><w:r><w:t>Vertex Docs Unicode Test Report</w:t></w:r></w:p>
    <w:p><w:r><w:t>English text with char 8181: \u1FF5 and math: ∑ ∫ ∞ ≈ ≠ ≤ ≥ √ π</w:t></w:r></w:p>
    <w:p><w:r><w:t>Tamil: வணக்கம் தமிழ்நாடு — ஆவணமாக்கல்</w:t></w:r></w:p>
    <w:tbl>
      <w:tr>
        <w:tc><w:p><w:r><w:t>Language</w:t></w:r></w:p></w:tc>
        <w:tc><w:p><w:r><w:t>Sample</w:t></w:r></w:p></w:tc>
      </w:tr>
      <w:tr>
        <w:tc><w:p><w:r><w:t>Tamil</w:t></w:r></w:p></w:tc>
        <w:tc><w:p><w:r><w:t>தமிழ்</w:t></w:r></w:p></w:tc>
      </w:tr>
    </w:tbl>
  </w:body>
</w:document>''';

  final archive = Archive();
  final docBytes = utf8.encode(documentXml);
  archive.addFile(ArchiveFile('word/document.xml', docBytes.length, docBytes));
  final zipBytes = ZipEncoder().encode(archive);
  final file = File('${dir.path}/$name');
  await file.writeAsBytes(zipBytes, flush: true);
  return file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    PreferenceStorage.resetForTesting();
    SharedPreferences.setMockInitialValues({});
  });

  group('1. Default Server URL & Custom URL Persistence', () {
    test('First install defaults to Render staging URL in debug mode', () async {
      final url = await PreferenceStorage.getBaseUrl();
      expect(
        url,
        'https://vertex-docs-mobile-app-development-51b6.onrender.com/api',
      );
      expect(ApiConfig.defaultCloudUrl, ApiConfig.stagingDefaultUrl);
    });

    test('Validates URLs accurately and persists custom URL across restart', () async {
      expect(ApiConfig.isValidUrl(''), isFalse);
      expect(ApiConfig.isValidUrl('not a url'), isFalse);
      expect(ApiConfig.isValidUrl('ftp://invalid'), isTrue == false);
      expect(ApiConfig.isValidUrl('https://custom.vertexdocs.example/api'), isTrue);
      expect(ApiConfig.isValidUrl('http://192.168.1.42:5000'), isTrue);

      await PreferenceStorage.setConnectionConfig(
        url: 'https://custom-staging.onrender.com/api',
        mode: ConnectionMode.custom,
      );
      PreferenceStorage.resetForTesting();
      expect(
        await PreferenceStorage.getBaseUrl(),
        'https://custom-staging.onrender.com/api',
      );
    });

    testWidgets('ServerConfigDialog renders Test Connection, Save & Apply, and Test & Apply', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: ServerConfigDialog()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Test Connection'), findsOneWidget);
      expect(find.text('Save & Apply'), findsOneWidget);
      expect(find.text('Test & Apply'), findsOneWidget);
    });
  });

  group('2. Merge PDF Real Execution & Order Verification', () {
    test('Merges multiple PDFs without crash and preserves exact page count and order', () async {
      final tempDir = await Directory.systemTemp.createTemp('vertex_merge_test_');
      try {
        final pdf1 = await _createSamplePdf(tempDir, 'doc1.pdf', ['Page1_Alpha', 'Page2_Beta']);
        final pdf2 = await _createSamplePdf(tempDir, 'doc2.pdf', ['Page3_Gamma']);
        final outFile = File('${tempDir.path}/merged_out.pdf');

        final result = await MergePdfEngine.mergePdfs(
          files: [pdf1, pdf2],
          customOutputFile: outFile,
          outputTitle: 'Merged_Test',
        );

        expect(await outFile.exists(), isTrue);
        expect(result.telemetry.outputPageCount, 3);

        final verifyBytes = await outFile.readAsBytes();
        final verifyDoc = sf.PdfDocument(inputBytes: verifyBytes);
        expect(verifyDoc.pages.count, 3);
        final extractor = sf.PdfTextExtractor(verifyDoc);
        expect(extractor.extractText(startPageIndex: 0, endPageIndex: 0), contains('Page1_Alpha'));
        expect(extractor.extractText(startPageIndex: 1, endPageIndex: 1), contains('Page2_Beta'));
        expect(extractor.extractText(startPageIndex: 2, endPageIndex: 2), contains('Page3_Gamma'));
        verifyDoc.dispose();
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });

  group('3. Word to PDF Unicode & Font Error 8181 Fix', () {
    test('Converts DOCX with char 8181, Tamil, math symbols, and tables without font error', () async {
      final tempDir = await Directory.systemTemp.createTemp('vertex_word_unicode_');
      try {
        await UnicodePdfFontHelper.ensureLoaded();
        expect(UnicodePdfFontHelper.hasUnicodeFonts, isTrue);

        final docxFile = await _createUnicodeDocx(tempDir, 'unicode_tamil_math.docx');
        final outFile = File('${tempDir.path}/unicode_out.pdf');

        final result = await LocalPdfService.convertWordToPdfOnDevice(
          file: docxFile,
          outputTitle: 'Unicode_Test',
          customOutputFile: outFile,
        );

        expect(await outFile.exists(), isTrue);
        expect(result.sizeBytes, greaterThan(0));
        expect(result.pageCount, greaterThanOrEqualTo(1));

        final pdfBytes = await outFile.readAsBytes();
        final doc = sf.PdfDocument(inputBytes: pdfBytes);
        expect(doc.pages.count, greaterThanOrEqualTo(1));
        doc.dispose();
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });
}
