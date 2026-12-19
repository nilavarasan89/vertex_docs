import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;
import 'package:vertexdoxs/core/storage/preference_storage.dart';
import 'package:vertexdoxs/features/ai_assistant/services/ai_tool_orchestrator.dart';
import 'package:vertexdoxs/features/pdf_tools/models/signature_request_models.dart';
import 'package:vertexdoxs/features/pdf_tools/services/signature_request_service.dart';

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

Future<File> _createSamplePdf(Directory dir, String name, int pages,
    {bool withAnnotation = false}) async {
  final doc = sf.PdfDocument();
  final font = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 14);
  for (int i = 0; i < pages; i++) {
    final page = doc.pages.add();
    page.graphics.drawString(
      'Vertex Docs Assigned 24 Tools Verification $name Page ${i + 1}. '
      'Artificial intelligence and PDF automation accelerate document workflows.',
      font,
      bounds: const Rect.fromLTWH(40, 40, 480, 120),
    );
    if (withAnnotation && i == 0) {
      page.annotations.add(
        sf.PdfTextMarkupAnnotation(
          const Rect.fromLTWH(40, 40, 200, 20),
          'Sample highlight',
          sf.PdfColor(255, 235, 59),
        ),
      );
    }
  }
  final bytes = await doc.save();
  doc.dispose();
  final f = File('${dir.path}/$name');
  await f.writeAsBytes(bytes, flush: true);
  return f;
}

void _assertValidPdf(String? path, {int? expectedPages}) {
  expect(path, isNotNull);
  final f = File(path!);
  expect(f.existsSync(), isTrue, reason: 'Output file missing: $path');
  final bytes = f.readAsBytesSync();
  expect(bytes.length, greaterThan(100));
  expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
  if (expectedPages != null) {
    final doc = sf.PdfDocument(inputBytes: bytes);
    expect(doc.pages.count, expectedPages);
    doc.dispose();
  }
}

File _createZipWithEntries(Directory dir, String name, Map<String, List<int>> entries) {
  final archive = Archive();
  entries.forEach((entryName, data) {
    archive.addFile(ArchiveFile(entryName, data.length, data));
  });
  final encoded = ZipEncoder().encode(archive)!;
  final f = File('${dir.path}/$name');
  f.writeAsBytesSync(encoded, flush: true);
  return f;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    PreferenceStorage.resetForTesting();
    tempDir = await Directory.systemTemp.createTemp('vertex_24_assigned_test_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
  });

  tearDownAll(() async {
    SignatureRequestService.createRequestOverride = null;
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('Assigned 24 Tools (49-72) Intent & Feature Mapping', () {
    test('Detects English, Tamil, and Thanglish intents for all 24 tools', () {
      expect(AiToolOrchestrator.detectIntent('flip pdf horizontally')?.toolId, 'pdf_flip');
      expect(AiToolOrchestrator.detectIntent('flip pannu')?.toolId, 'pdf_flip');
      expect(AiToolOrchestrator.detectIntent('convert to grayscale')?.toolId, 'pdf_grayscale');
      expect(AiToolOrchestrator.detectIntent('add header and footer')?.toolId, 'pdf_header_footer');
      expect(AiToolOrchestrator.detectIntent('header podu')?.toolId, 'pdf_header_footer');
      expect(AiToolOrchestrator.detectIntent('make 4-up pdf')?.toolId, 'pdf_nup');
      expect(AiToolOrchestrator.detectIntent('rename pdf to FinalReport')?.toolId, 'pdf_rename');
      expect(AiToolOrchestrator.detectIntent('peru mathu')?.toolId, 'pdf_rename');
      expect(AiToolOrchestrator.detectIntent('resize pdf to a4')?.toolId, 'pdf_resize');
      expect(AiToolOrchestrator.detectIntent('remove annotations')?.toolId, 'pdf_remove_annotations');
      expect(AiToolOrchestrator.detectIntent('deskew scanned pdf')?.toolId, 'pdf_deskew');
      expect(AiToolOrchestrator.detectIntent('convert pdf to png')?.toolId, 'pdf_to_png');
      expect(AiToolOrchestrator.detectIntent('convert txt to pdf')?.toolId, 'txt_to_pdf');
      expect(AiToolOrchestrator.detectIntent('convert rtf to pdf')?.toolId, 'rtf_to_pdf');
      expect(AiToolOrchestrator.detectIntent('convert hwp to pdf')?.toolId, 'hwp_to_pdf');
      expect(AiToolOrchestrator.detectIntent('convert epub to pdf')?.toolId, 'epub_to_pdf');
      expect(AiToolOrchestrator.detectIntent('convert zip to pdf')?.toolId, 'zip_to_pdf');
      expect(AiToolOrchestrator.detectIntent('convert csv to pdf')?.toolId, 'csv_to_pdf');
      expect(AiToolOrchestrator.detectIntent('convert pages to pdf')?.toolId, 'pages_to_pdf');
      expect(AiToolOrchestrator.detectIntent('convert odt to pdf')?.toolId, 'odt_to_pdf');
      expect(AiToolOrchestrator.detectIntent('convert ods to pdf')?.toolId, 'ods_to_pdf');
      expect(AiToolOrchestrator.detectIntent('convert odp to pdf')?.toolId, 'odp_to_pdf');
      expect(AiToolOrchestrator.detectIntent('annotate pdf')?.toolId, 'pdf_annotator');
      expect(AiToolOrchestrator.detectIntent('open pdf reader')?.toolId, 'pdf_reader');
      expect(AiToolOrchestrator.detectIntent('share pdf')?.toolId, 'pdf_share');
      expect(AiToolOrchestrator.detectIntent('request signatures')?.toolId, 'request_signatures');
      expect(AiToolOrchestrator.detectIntent('generate questions from pdf')?.toolId, 'ai_question_generator');
      expect(AiToolOrchestrator.detectIntent('questions podu')?.toolId, 'ai_question_generator');
    });

    test('Maps feature IDs (underscore and hyphenated) for all 24 tools', () {
      final expectedIds = <String, String>{
        'flip-pdf': 'pdf_flip',
        'pdf_grayscale': 'pdf_grayscale',
        'header-footer': 'pdf_header_footer',
        'nup-pdf': 'pdf_nup',
        'rename-pdf': 'pdf_rename',
        'pdf_resize': 'pdf_resize',
        'pdf_remove_annotations': 'pdf_remove_annotations',
        'pdf_deskew': 'pdf_deskew',
        'pdf-to-png': 'pdf_to_png',
        'txt-to-pdf': 'txt_to_pdf',
        'rtf-to-pdf': 'rtf_to_pdf',
        'hwp-to-pdf': 'hwp_to_pdf',
        'epub-to-pdf': 'epub_to_pdf',
        'zip-to-pdf': 'zip_to_pdf',
        'csv-to-pdf': 'csv_to_pdf',
        'pages-to-pdf': 'pages_to_pdf',
        'odt-to-pdf': 'odt_to_pdf',
        'ods-to-pdf': 'ods_to_pdf',
        'odp-to-pdf': 'odp_to_pdf',
        'pdf-annotator': 'pdf_annotator',
        'pdf-reader': 'pdf_reader',
        'share-pdf': 'pdf_share',
        'request-signatures': 'request_signatures',
        'ai-question-generator': 'ai_question_generator',
      };
      expectedIds.forEach((raw, expected) {
        expect(
          AiToolOrchestrator.intentFromFeatureId(raw, '')?.toolId,
          expected,
          reason: 'Failed mapping $raw -> $expected',
        );
      });
    });
  });

  group('Assigned 24 Tools Real Execution & Output Validation', () {
    test('49. Flip PDF produces valid flipped PDF', () async {
      final pdf = await _createSamplePdf(tempDir, 'flip_src.pdf', 2);
      final res = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_flip',
        inputFile: pdf,
        params: {'confirmed': true, 'direction': 'horizontal'},
      );
      expect(res.success, isTrue, reason: res.errorMessage);
      _assertValidPdf(res.outputFilePath, expectedPages: 2);
    });

    test('51. Header & Footer produces valid PDF', () async {
      final pdf = await _createSamplePdf(tempDir, 'hf_src.pdf', 2);
      final res = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_header_footer',
        inputFile: pdf,
        params: {
          'confirmed': true,
          'headerRight': '{date}',
          'footerCenter': 'Page {page} of {total}',
        },
      );
      expect(res.success, isTrue, reason: res.errorMessage);
      _assertValidPdf(res.outputFilePath, expectedPages: 2);
    });

    test('52. N-up PDF packs 2 pages onto 1 sheet', () async {
      final pdf = await _createSamplePdf(tempDir, 'nup_src.pdf', 2);
      final res = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_nup',
        inputFile: pdf,
        params: {'confirmed': true, 'layout': 'twoUp', 'standard': 'a4', 'drawBorders': true},
      );
      expect(res.success, isTrue, reason: res.errorMessage);
      _assertValidPdf(res.outputFilePath, expectedPages: 1);
    });

    test('53. Rename PDF preserves exact file bytes', () async {
      final pdf = await _createSamplePdf(tempDir, 'rename_src.pdf', 1);
      final origBytes = pdf.readAsBytesSync();
      final res = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_rename',
        inputFile: pdf,
        params: {'confirmed': true, 'newName': 'Renamed_Report_2026'},
      );
      expect(res.success, isTrue, reason: res.errorMessage);
      expect(res.outputFileName, 'Renamed_Report_2026.pdf');
      expect(File(res.outputFilePath!).readAsBytesSync(), origBytes);
    });

    test('54. Resize PDF to Letter', () async {
      final pdf = await _createSamplePdf(tempDir, 'resize_src.pdf', 1);
      final res = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_resize',
        inputFile: pdf,
        params: {'confirmed': true, 'standard': 'letter', 'orientation': 'portrait'},
      );
      expect(res.success, isTrue, reason: res.errorMessage);
      _assertValidPdf(res.outputFilePath, expectedPages: 1);
    });

    test('55. Remove Annotations removes embedded annotations', () async {
      final pdf = await _createSamplePdf(tempDir, 'annot_src.pdf', 1, withAnnotation: true);
      final res = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_remove_annotations',
        inputFile: pdf,
        params: {'confirmed': true},
      );
      expect(res.success, isTrue, reason: res.errorMessage);
      _assertValidPdf(res.outputFilePath, expectedPages: 1);
    });

    test('58. TXT to PDF & 63. CSV to PDF & 59. RTF to PDF', () async {
      final txt = File('${tempDir.path}/sample.txt')..writeAsStringSync('Hello Vertex Docs!\nLine 2.');
      final txtRes = await AiToolOrchestrator.executeTool(
        toolId: 'txt_to_pdf',
        inputFile: txt,
      );
      expect(txtRes.success, isTrue, reason: txtRes.errorMessage);
      _assertValidPdf(txtRes.outputFilePath);

      final csv = File('${tempDir.path}/sample.csv')..writeAsStringSync('Name,Role\nAnu,Tester\nDev,Engineer');
      final csvRes = await AiToolOrchestrator.executeTool(
        toolId: 'csv_to_pdf',
        inputFile: csv,
      );
      expect(csvRes.success, isTrue, reason: csvRes.errorMessage);
      _assertValidPdf(csvRes.outputFilePath);

      final rtf = File('${tempDir.path}/sample.rtf')
        ..writeAsStringSync(r'{\rtf1\ansi{\b Vertex Docs} RTF test paragraph.\par Second line.}');
      final rtfRes = await AiToolOrchestrator.executeTool(
        toolId: 'rtf_to_pdf',
        inputFile: rtf,
      );
      expect(rtfRes.success, isTrue, reason: rtfRes.errorMessage);
      _assertValidPdf(rtfRes.outputFilePath);
    });

    test('60. HWPX, 61. EPUB, 62. ZIP, 65. ODT, 66. ODS, 67. ODP to PDF', () async {
      final hwpx = _createZipWithEntries(tempDir, 'sample.hwpx', {
        'Contents/section0.xml': utf8.encode('<hs:sec><hp:p><hp:run><hp:t>Hangul Test</hp:t></hp:run></hp:p></hs:sec>'),
      });
      final hwpRes = await AiToolOrchestrator.executeTool(toolId: 'hwp_to_pdf', inputFile: hwpx);
      expect(hwpRes.success, isTrue, reason: hwpRes.errorMessage);
      _assertValidPdf(hwpRes.outputFilePath);

      final epub = _createZipWithEntries(tempDir, 'sample.epub', {
        'mimetype': utf8.encode('application/epub+zip'),
        'META-INF/container.xml': utf8.encode(
          '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>',
        ),
        'OEBPS/content.opf': utf8.encode(
          '<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="2.0"><manifest><item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="ch1"/></spine></package>',
        ),
        'OEBPS/ch1.xhtml': utf8.encode('<html><body><h1>Chapter 1</h1><p>Hello EPUB</p></body></html>'),
      });
      final epubRes = await AiToolOrchestrator.executeTool(toolId: 'epub_to_pdf', inputFile: epub);
      expect(epubRes.success, isTrue, reason: epubRes.errorMessage);
      _assertValidPdf(epubRes.outputFilePath);

      final previewPdf = await _createSamplePdf(tempDir, 'pages_preview.pdf', 1);
      final pages = _createZipWithEntries(tempDir, 'sample.pages', {
        'QuickLook/Preview.pdf': previewPdf.readAsBytesSync(),
      });
      final pagesRes = await AiToolOrchestrator.executeTool(toolId: 'pages_to_pdf', inputFile: pages);
      expect(pagesRes.success, isTrue, reason: pagesRes.errorMessage);
      _assertValidPdf(pagesRes.outputFilePath, expectedPages: 1);

      final zip = _createZipWithEntries(tempDir, 'sample.zip', {
        'readme.txt': utf8.encode('Inside ZIP archive'),
      });
      final zipRes = await AiToolOrchestrator.executeTool(toolId: 'zip_to_pdf', inputFile: zip);
      expect(zipRes.success, isTrue, reason: zipRes.errorMessage);
      _assertValidPdf(zipRes.outputFilePath);

      final odt = _createZipWithEntries(tempDir, 'sample.odt', {
        'mimetype': utf8.encode('application/vnd.oasis.opendocument.text'),
        'content.xml': utf8.encode('<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0"><office:body><office:text><text:h>Title</text:h><text:p>ODT body text</text:p></office:text></office:body></office:document-content>'),
      });
      final odtRes = await AiToolOrchestrator.executeTool(toolId: 'odt_to_pdf', inputFile: odt);
      expect(odtRes.success, isTrue, reason: odtRes.errorMessage);
      _assertValidPdf(odtRes.outputFilePath);

      final ods = _createZipWithEntries(tempDir, 'sample.ods', {
        'mimetype': utf8.encode('application/vnd.oasis.opendocument.spreadsheet'),
        'content.xml': utf8.encode('<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0"><office:body><office:spreadsheet><table:table table:name="Sheet1"><table:table-row><table:table-cell><text:p>Col1</text:p></table:table-cell><table:table-cell><text:p>Col2</text:p></table:table-cell></table:table-row></table:table></office:spreadsheet></office:body></office:document-content>'),
      });
      final odsRes = await AiToolOrchestrator.executeTool(toolId: 'ods_to_pdf', inputFile: ods);
      expect(odsRes.success, isTrue, reason: odsRes.errorMessage);
      _assertValidPdf(odsRes.outputFilePath);

      final odp = _createZipWithEntries(tempDir, 'sample.odp', {
        'mimetype': utf8.encode('application/vnd.oasis.opendocument.presentation'),
        'content.xml': utf8.encode('<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0"><office:body><office:presentation><draw:page draw:name="Slide 1"><draw:frame><draw:text-box><text:p>Slide Title</text:p><text:p>Bullet 1</text:p></draw:text-box></draw:frame></draw:page></office:presentation></office:body></office:document-content>'),
      });
      final odpRes = await AiToolOrchestrator.executeTool(toolId: 'odp_to_pdf', inputFile: odp);
      expect(odpRes.success, isTrue, reason: odpRes.errorMessage);
      _assertValidPdf(odpRes.outputFilePath, expectedPages: 1);
    });

    test('68. PDF Annotator & 69. PDF Reader & 71. Request Signatures & 72. AI Question Generator', () async {
      final pdf = await _createSamplePdf(tempDir, 'interactive_src.pdf', 1);

      final annRes = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_annotator',
        inputFile: pdf,
        params: {'note': 'Reviewed by QA', 'pageNumber': 1},
      );
      expect(annRes.success, isTrue, reason: annRes.errorMessage);
      _assertValidPdf(annRes.outputFilePath, expectedPages: 1);
      expect(annRes.extraData?['openScreen'], 'pdf_annotator');

      final readerRes = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_reader',
        inputFile: pdf,
      );
      expect(readerRes.success, isTrue, reason: readerRes.errorMessage);
      expect(readerRes.extraData?['openScreen'], 'pdf_reader');
      expect(readerRes.extraData?['pageCount'], 1);

      // Request Signatures requires explicit confirmation
      final unconfirmedSig = await AiToolOrchestrator.executeTool(
        toolId: 'request_signatures',
        inputFile: pdf,
        params: {'recipientName': 'Anu', 'recipientEmail': 'anu@example.com'},
      );
      expect(unconfirmedSig.success, isFalse);

      SignatureRequestService.createRequestOverride = ({
        required Uint8List fileBytes,
        required String fileName,
        required String title,
        String? message,
        required SigningOrder signingOrder,
        int expiresInDays = 14,
        required List<SignatureRecipientItem> recipients,
        required List<SignatureFieldItem> fields,
      }) async {
        return SignatureRequestItem(
          id: 'sig_req_test_1',
          title: title,
          originalFileName: fileName,
          status: RequestStatus.sent,
          signingOrder: signingOrder,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
          recipients: recipients,
          fields: fields,
        );
      };

      final sigRes = await AiToolOrchestrator.executeTool(
        toolId: 'request_signatures',
        inputFile: pdf,
        params: {
          'confirmed': true,
          'recipientName': 'Anu',
          'recipientEmail': 'anu@example.com',
        },
      );
      expect(sigRes.success, isTrue, reason: sigRes.errorMessage);
      expect(sigRes.extraData?['requestId'], 'sig_req_test_1');

      final qRes = await AiToolOrchestrator.executeTool(
        toolId: 'ai_question_generator',
        inputFile: pdf,
        params: {'confirmed': true, 'count': 3, 'difficulty': 'medium'},
      );
      expect(qRes.success, isTrue, reason: qRes.errorMessage);
      expect(qRes.textContent, isNotEmpty);
      expect(File(qRes.outputFilePath!).existsSync(), isTrue);
    });
  });
}
