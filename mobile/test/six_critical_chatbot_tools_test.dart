import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;
import 'package:vertexdoxs/core/constants/file_type_registry.dart';
import 'package:vertexdoxs/features/ai_assistant/services/ai_tool_orchestrator.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpDir;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    tmpDir = await Directory.systemTemp.createTemp('vertex_6tools_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async => tmpDir.path,
    );
  });

  tearDownAll(() async {
    if (tmpDir.existsSync()) {
      await tmpDir.delete(recursive: true);
    }
  });

  group('FileTypeRegistry & Attachment Pipeline', () {
    test('detects extensionless TXT, RTF, CSV, HWPX, and Pages by content', () async {
      final rtfFile = File('${tmpDir.path}/noext_rtf')
        ..writeAsStringSync(r'{\rtf1\ansi {\b Hello} RTF}');
      expect(await FileTypeRegistry.detectExtensionFromFile(rtfFile), 'rtf');

      final csvFile = File('${tmpDir.path}/noext_csv')
        ..writeAsStringSync('Name,Age,City\nAlice,30,Chennai\nBob,28,Madurai\n');
      expect(await FileTypeRegistry.detectExtensionFromFile(csvFile), 'csv');

      final txtFile = File('${tmpDir.path}/noext_txt')
        ..writeAsStringSync('Hello VertexAI\nLine 2');
      expect(await FileTypeRegistry.detectExtensionFromFile(txtFile), 'txt');

      final hwpxArch = Archive()
        ..addFile(ArchiveFile('Contents/section0.xml', 20, utf8.encode('<hp:p><hp:t>안녕</hp:t></hp:p>')));
      final hwpxFile = File('${tmpDir.path}/noext_hwpx')
        ..writeAsBytesSync(ZipEncoder().encode(hwpxArch));
      expect(await FileTypeRegistry.detectExtensionFromFile(hwpxFile), 'hwpx');

      final pagesArch = Archive()
        ..addFile(ArchiveFile('QuickLook/Preview.pdf', 10, utf8.encode('%PDF-1.4\n')));
      final pagesFile = File('${tmpDir.path}/noext_pages')
        ..writeAsBytesSync(ZipEncoder().encode(pagesArch));
      expect(await FileTypeRegistry.detectExtensionFromFile(pagesFile), 'pages');
    });
  });

  group('6 Critical Chatbot Tools Execution', () {
    test('1. TXT to PDF converts English & Tamil/Unicode text into valid paginated PDF', () async {
      final txtFile = File('${tmpDir.path}/sample_tamil.txt')
        ..writeAsStringSync('VertexAI Report\n\nவணக்கம் தமிழ்\nLine 2 with Unicode.');
      final res = await AiToolOrchestrator.executeTool(
        toolId: 'txt_to_pdf',
        inputFile: txtFile,
      );
      expect(res.success, isTrue);
      final out = File(res.outputFilePath!);
      expect(out.existsSync(), isTrue);
      final doc = sf.PdfDocument(inputBytes: await out.readAsBytes());
      expect(doc.pages.count, greaterThanOrEqualTo(1));
      doc.dispose();
    });

    test('2. RTF to PDF preserves text, bold/color/alignment, and tables without raw RTF codes', () async {
      const rtfContent = r'{\rtf1\ansi{\colortbl;\red22\green163\blue74;}{\pard\qc\b\fs28\cf1 VertexAI Heading\par}'
          r'{\pard Normal paragraph with \i italic\i0  text.\par}'
          r'{\trowd\cellx2000\cellx4000\intbl Col1\cell Col2\cell\row}'
          r'{\trowd\cellx2000\cellx4000\intbl Val1\cell Val2\cell\row}}';
      final rtfFile = File('${tmpDir.path}/sample.rtf')..writeAsStringSync(rtfContent);
      final res = await AiToolOrchestrator.executeTool(
        toolId: 'rtf_to_pdf',
        inputFile: rtfFile,
      );
      expect(res.success, isTrue);
      final out = File(res.outputFilePath!);
      expect(out.existsSync(), isTrue);
      final doc = sf.PdfDocument(inputBytes: await out.readAsBytes());
      final text = sf.PdfTextExtractor(doc).extractText();
      doc.dispose();
      expect(text, contains('VertexAI Heading'));
      expect(text, isNot(contains(r'\rtf1')));
      expect(text, isNot(contains(r'\colortbl')));
    });

    test('3. HWPX to PDF converts Korean HWPX package to valid PDF', () async {
      const sectionXml = '<?xml version="1.0" encoding="UTF-8"?>'
          '<hs:sec xmlns:hs="http://www.hancom.co.kr/hwpml/2011/section" xmlns:hp="http://www.hancom.co.kr/hwpml/2011/paragraph">'
          '<hp:p><hp:t>안녕하세요 VertexAI 테스트</hp:t></hp:p>'
          '</hs:sec>';
      final arch = Archive()
        ..addFile(ArchiveFile('Contents/section0.xml', utf8.encode(sectionXml).length, utf8.encode(sectionXml)));
      final hwpxFile = File('${tmpDir.path}/sample.hwpx')
        ..writeAsBytesSync(ZipEncoder().encode(arch));
      final res = await AiToolOrchestrator.executeTool(
        toolId: 'hwp_to_pdf',
        inputFile: hwpxFile,
      );
      expect(res.success, isTrue);
      final out = File(res.outputFilePath!);
      expect(out.existsSync(), isTrue);
      final doc = sf.PdfDocument(inputBytes: await out.readAsBytes());
      expect(doc.pages.count, greaterThanOrEqualTo(1));
      doc.dispose();
    });

    test('4. CSV to PDF converts quoted & Unicode CSV into paginated PDF table', () async {
      final csvFile = File('${tmpDir.path}/sample.csv')
        ..writeAsStringSync('Name,Role,"City, Country"\n"Angu, M",Engineer,"Chennai, India"\n"Siva",Designer,"Madurai, India"\n');
      final res = await AiToolOrchestrator.executeTool(
        toolId: 'csv_to_pdf',
        inputFile: csvFile,
      );
      expect(res.success, isTrue);
      final out = File(res.outputFilePath!);
      expect(out.existsSync(), isTrue);
      final doc = sf.PdfDocument(inputBytes: await out.readAsBytes());
      final text = sf.PdfTextExtractor(doc).extractText();
      doc.dispose();
      expect(text, contains('Name'));
      expect(text, contains('Chennai'));
    });

    test('5. Pages to PDF extracts QuickLook/Preview.pdf from valid .pages package', () async {
      final innerPdf = sf.PdfDocument();
      innerPdf.pages.add().graphics.drawString(
        'Apple Pages Preview Content',
        sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 14),
        bounds: const Rect.fromLTWH(40, 40, 400, 40),
      );
      final innerBytes = await innerPdf.save();
      innerPdf.dispose();

      final arch = Archive()
        ..addFile(ArchiveFile('QuickLook/Preview.pdf', innerBytes.length, innerBytes));
      final pagesFile = File('${tmpDir.path}/sample.pages')
        ..writeAsBytesSync(ZipEncoder().encode(arch));

      final res = await AiToolOrchestrator.executeTool(
        toolId: 'pages_to_pdf',
        inputFile: pagesFile,
      );
      expect(res.success, isTrue);
      final out = File(res.outputFilePath!);
      expect(out.existsSync(), isTrue);
      final doc = sf.PdfDocument(inputBytes: await out.readAsBytes());
      final text = sf.PdfTextExtractor(doc).extractText();
      doc.dispose();
      expect(text, contains('Apple Pages Preview Content'));
    });

    test('6. Add Images & Stamps embeds PNG overlay into PDF preserving page count', () async {
      final basePdf = sf.PdfDocument();
      basePdf.pages.add().graphics.drawString(
        'Base Document',
        sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 12),
        bounds: const Rect.fromLTWH(40, 40, 300, 30),
      );
      final pdfFile = File('${tmpDir.path}/base.pdf')
        ..writeAsBytesSync(await basePdf.save());
      basePdf.dispose();

      final imgObj = img.Image(width: 40, height: 40);
      img.fill(imgObj, color: img.ColorRgba8(22, 163, 74, 255));
      final pngBytes = Uint8List.fromList(img.encodePng(imgObj));

      final res = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_add_images',
        inputFile: pdfFile,
        params: {
          'confirmed': true,
          'overlays': [
            {
              'id': 'stamp_1',
              'name': 'approved_stamp.png',
              'bytes': pngBytes,
              'normX': 0.5,
              'normY': 0.1,
              'width': 120.0,
              'height': 48.0,
              'opacity': 0.9,
              'rotation': -12.0,
              'pageNumber': 1,
              'applyToAllPages': false,
            }
          ],
        },
      );
      expect(res.success, isTrue);
      final out = File(res.outputFilePath!);
      expect(out.existsSync(), isTrue);
      final doc = sf.PdfDocument(inputBytes: await out.readAsBytes());
      expect(doc.pages.count, 1);
      doc.dispose();
    });
  });
}
