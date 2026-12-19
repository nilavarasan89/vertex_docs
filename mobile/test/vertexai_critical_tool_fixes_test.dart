import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Color, Rect, Size;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;
import 'package:vertexdoxs/core/services/download_service.dart';
import 'package:vertexdoxs/features/pdf_tools/models/compress_pdf_config.dart';
import 'package:vertexdoxs/features/pdf_tools/services/compress_pdf_engine.dart';
import 'package:vertexdoxs/features/pdf_tools/services/local_pdf_service.dart';
import 'package:vertexdoxs/features/pdf_tools/services/merge_pdf_engine.dart';

Future<File> _createSamplePdf(
  Directory dir,
  String name, {
  int pages = 1,
  bool withImage = false,
}) async {
  final doc = sf.PdfDocument();
  for (int i = 0; i < pages; i++) {
    final page = doc.pages.add();
    page.graphics.drawString(
      '$name - Page ${i + 1}',
      sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 14),
      bounds: const Rect.fromLTWH(20, 20, 400, 30),
    );
    if (withImage) {
      final rawImg = img.Image(width: 800, height: 800);
      for (int y = 0; y < 800; y++) {
        for (int x = 0; x < 800; x++) {
          final r = ((x * 7 + y * 3) % 255);
          final g = ((x * 11 + y * 13) % 255);
          final b = ((x * 17 + y * 5) % 255);
          rawImg.setPixelRgb(x, y, r, g, b);
        }
      }
      final jpgBytes = img.encodeJpg(rawImg, quality: 98);
      page.graphics.drawImage(
        sf.PdfBitmap(jpgBytes),
        const Rect.fromLTWH(20, 60, 400, 400),
      );
    }
  }
  final bytes = await doc.save();
  doc.dispose();
  final f = File('${dir.path}/$name');
  await f.writeAsBytes(bytes, flush: true);
  return f;
}

Future<File> _createSampleDocx(Directory dir, String name, {int paragraphs = 10}) async {
  final archive = Archive();
  final buf = StringBuffer()
    ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
    ..write('<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>');
  for (int i = 0; i < paragraphs; i++) {
    buf.write('<w:p><w:r><w:t>Paragraph ${i + 1}: Vertex Docs Word to PDF verification content.</w:t></w:r></w:p>');
  }
  buf.write('</w:body></w:document>');
  final xmlBytes = utf8.encode(buf.toString());
  archive.addFile(ArchiveFile('word/document.xml', xmlBytes.length, xmlBytes));
  final zipBytes = ZipEncoder().encode(archive);
  final f = File('${dir.path}/$name');
  await f.writeAsBytes(zipBytes, flush: true);
  return f;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('vertex_critical_fixes_');
  });

  tearDownAll(() async {
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  group('1. Merge PDF - >10 files & invalid file rejection', () {
    for (final count in [2, 10, 15, 20, 25, 30]) {
      test('merges $count valid PDFs with exact page count', () async {
        final files = <File>[];
        for (int i = 0; i < count; i++) {
          files.add(await _createSamplePdf(tempDir, 'merge_${count}_$i.pdf', pages: 1));
        }
        final outFile = File('${tempDir.path}/merged_$count.pdf');
        final res = await MergePdfEngine.mergePdfs(
          files: files,
          customOutputFile: outFile,
        );
        expect(res.outputFile.existsSync(), isTrue);
        expect(res.telemetry.outputPageCount, equals(count));

        final verifyDoc = sf.PdfDocument(inputBytes: await res.outputFile.readAsBytes());
        expect(verifyDoc.pages.count, equals(count));
        verifyDoc.dispose();
      });
    }

    test('rejects XLSX and corrupted files with explicit filename', () async {
      final valid = await _createSamplePdf(tempDir, 'valid_for_reject.pdf');
      final fakeXlsx = File('${tempDir.path}/SCHOLARSHIP_2026-27.xlsx')
        ..writeAsBytesSync([0x50, 0x4B, 0x03, 0x04, 1, 2, 3]);
      final outFile = File('${tempDir.path}/should_fail.pdf');

      expect(
        () => MergePdfEngine.mergePdfs(
          files: [valid, fakeXlsx],
          customOutputFile: outFile,
        ),
        throwsA(
          isA<MergePdfException>().having(
            (e) => e.failedFileName,
            'failedFileName',
            'SCHOLARSHIP_2026-27.xlsx',
          ),
        ),
      );
    });
  });

  group('2. Organize PDF - Delete Pages & Reorder', () {
    test('deletes selected pages and preserves remaining order and original file', () async {
      final src = await _createSamplePdf(tempDir, 'organize_src.pdf', pages: 5);
      final items = [
        OrganizePageItem(id: 'p0', originalPageIndex: 0, sourceFile: src, sourceFileName: 'organize_src.pdf', rotation: 0),
        OrganizePageItem(id: 'p1', originalPageIndex: 1, sourceFile: src, sourceFileName: 'organize_src.pdf', isDeleted: true),
        OrganizePageItem(id: 'p2', originalPageIndex: 2, sourceFile: src, sourceFileName: 'organize_src.pdf', rotation: 90),
        OrganizePageItem(id: 'p3', originalPageIndex: 3, sourceFile: src, sourceFileName: 'organize_src.pdf', isDeleted: true),
        OrganizePageItem(id: 'p4', originalPageIndex: 4, sourceFile: src, sourceFileName: 'organize_src.pdf', rotation: 0),
      ];
      final res = await LocalPdfService.organizePdf(file: src, pages: items);
      expect(res.pageCount, equals(3));
      final outDoc = sf.PdfDocument(inputBytes: await File(res.document.storagePath!).readAsBytes());
      expect(outDoc.pages.count, equals(3));
      outDoc.dispose();
      // Original unchanged
      final origDoc = sf.PdfDocument(inputBytes: await src.readAsBytes());
      expect(origDoc.pages.count, equals(5));
      origDoc.dispose();
    });
  });

  group('3. Compress PDF - Iterative Target Size', () {
    test('compresses image-heavy PDF smaller than original and validates output', () async {
      final src = await _createSamplePdf(tempDir, 'heavy_src.pdf', pages: 2, withImage: true);
      final origSize = await src.length();
      final targetBytes = (origSize * 0.45).round();

      final res = await CompressPdfEngine.executeSmartCompression(
        file: src,
        config: CompressPdfConfig(
          preset: CompressionPreset.high,
          targetSizeBytes: targetBytes,
        ),
      );
      expect(res.outputFile.existsSync(), isTrue);
      expect(res.compressedSizeBytes, lessThan(origSize));
      final verifyDoc = sf.PdfDocument(inputBytes: await res.outputFile.readAsBytes());
      expect(verifyDoc.pages.count, equals(2));
      verifyDoc.dispose();
    });
  });

  group('4. Word to PDF - Safe Conversion & Validation', () {
    test('converts multi-paragraph DOCX to valid multi-page PDF without crash', () async {
      final docx = await _createSampleDocx(tempDir, 'large_sample.docx', paragraphs: 95);
      final outFile = File('${tempDir.path}/large_sample.pdf');
      final res = await LocalPdfService.convertWordToPdfOnDevice(
        file: docx,
        customOutputFile: outFile,
      );
      expect(outFile.existsSync(), isTrue);
      expect(res.pageCount, greaterThanOrEqualTo(2));
      final verifyDoc = sf.PdfDocument(inputBytes: await outFile.readAsBytes());
      expect(verifyDoc.pages.count, equals(res.pageCount));
      verifyDoc.dispose();
    });
  });

  group('5. Rotate PDF - Selected Pages & Angles', () {
    test('rotates only selected pages and preserves unselected pages', () async {
      final src = await _createSamplePdf(tempDir, 'rotate_src.pdf', pages: 3);
      final res = await LocalPdfService.rotatePdfAdvanced(
        file: src,
        defaultRotation: 90,
        selectedPages: [2],
      );
      final outDoc = sf.PdfDocument(inputBytes: await File(res.document.storagePath!).readAsBytes());
      expect(outDoc.pages.count, equals(3));
      expect(outDoc.pages[0].rotation, equals(sf.PdfPageRotateAngle.rotateAngle0));
      expect(outDoc.pages[1].rotation, equals(sf.PdfPageRotateAngle.rotateAngle90));
      expect(outDoc.pages[2].rotation, equals(sf.PdfPageRotateAngle.rotateAngle0));
      outDoc.dispose();
    });
  });

  group('6. Watermark PDF - Text & Image Watermarks', () {
    test('stamps text watermark with custom font, color, opacity, angle, and page range', () async {
      final src = await _createSamplePdf(tempDir, 'wm_src.pdf', pages: 3);
      final res = await LocalPdfService.addWatermarkAdvanced(
        file: src,
        config: const WatermarkConfig(
          isImage: false,
          text: 'CONFIDENTIAL',
          fontFamily: 'timesRoman',
          fontSize: 40,
          color: Color(0xFF10B981),
          opacity: 0.4,
          rotationDegrees: -45,
          position: 'center',
          pages: [1, 3],
        ),
      );
      final outFile = File(res.document.storagePath!);
      expect(outFile.existsSync(), isTrue);
      final outDoc = sf.PdfDocument(inputBytes: await outFile.readAsBytes());
      expect(outDoc.pages.count, equals(3));
      outDoc.dispose();
    });
  });

  group('7. PDF Forms - Create, Fill, Edit, Delete, Reopen', () {
    test('creates all interactive form fields, saves, and verifies persistence on reopen', () async {
      final src = await _createSamplePdf(tempDir, 'form_src.pdf', pages: 2);
      final saved = await LocalPdfService.saveCustomPdfForm(
        file: src,
        existingFieldValues: const {},
        customFields: [
          {'type': 'text_field', 'name': 'full_name', 'page': 1, 'nx': 0.1, 'ny': 0.2, 'nw': 0.4, 'nh': 0.05, 'defaultValue': 'Test User'},
          {'type': 'multiline_text', 'name': 'notes', 'page': 1, 'nx': 0.1, 'ny': 0.3, 'nw': 0.5, 'nh': 0.1, 'defaultValue': 'Line 1\nLine 2', 'multiline': true},
          {'type': 'checkbox', 'name': 'agree_terms', 'page': 1, 'nx': 0.1, 'ny': 0.45, 'nw': 0.1, 'nh': 0.05, 'checked': true},
          {'type': 'radio', 'name': 'choice_group', 'page': 1, 'nx': 0.1, 'ny': 0.55, 'nw': 0.3, 'nh': 0.1, 'options': ['A', 'B'], 'defaultValue': 'B'},
          {'type': 'dropdown', 'name': 'department', 'page': 1, 'nx': 0.5, 'ny': 0.2, 'nw': 0.3, 'nh': 0.05, 'options': ['IT', 'HR'], 'defaultValue': 'IT'},
          {'type': 'date', 'name': 'signed_date', 'page': 2, 'nx': 0.1, 'ny': 0.2, 'nw': 0.3, 'nh': 0.05, 'defaultValue': '2026-12-14'},
          {'type': 'signature', 'name': 'applicant_sig', 'page': 2, 'nx': 0.1, 'ny': 0.35, 'nw': 0.4, 'nh': 0.08, 'defaultValue': 'T. User', 'signatureConfirmed': true},
        ],
        flatten: false,
      );

      final outFile = File(saved.document.storagePath!);
      expect(outFile.existsSync(), isTrue);

      final inspected = await LocalPdfService.inspectFormFields(outFile);
      expect(inspected.totalFields, equals(7));
      final byName = {for (final f in inspected.fields) f.name: f};
      expect(byName['full_name']?.value, equals('Test User'));
      expect(byName['agree_terms']?.value, isTrue);
      expect(byName['department']?.value, equals('IT'));
      expect(byName['signed_date']?.value, equals('2026-12-14'));
    });
  });

  group('8. DownloadService MIME & Validation', () {
    test('infers MIME types accurately across all supported formats', () {
      expect(DownloadService.inferMimeType('a.pdf'), 'application/pdf');
      expect(DownloadService.inferMimeType('a.docx'), 'application/vnd.openxmlformats-officedocument.wordprocessingml.document');
      expect(DownloadService.inferMimeType('a.xlsx'), 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
      expect(DownloadService.inferMimeType('a.pptx'), 'application/vnd.openxmlformats-officedocument.presentationml.presentation');
      expect(DownloadService.inferMimeType('a.txt'), 'text/plain');
      expect(DownloadService.inferMimeType('a.md'), 'text/markdown');
      expect(DownloadService.inferMimeType('a.zip'), 'application/zip');
      expect(DownloadService.inferMimeType('a.jpg'), 'image/jpeg');
      expect(DownloadService.inferMimeType('a.png'), 'image/png');
    });

    test('fails gracefully when source file does not exist', () async {
      final res = await DownloadService.saveToDownloads(
        sourcePath: '${tempDir.path}/non_existent_file.pdf',
      );
      expect(res.success, isFalse);
    });
  });
}
