import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show Offset, Rect;

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;
import 'package:xml/xml.dart' as xml;

import '../../../core/utils/page_range_parser.dart';
import '../../documents/models/document_model.dart';
import 'local_pdf_service.dart';
import 'unicode_pdf_font_helper.dart';

// ============================================================================
// DATA MODELS & RESULT WRAPPERS FOR PHASE F CONVERSIONS
// ============================================================================

enum DocumentPageSizePreset {
  a4,
  letter,
  legal,
}

enum DocumentOrientationPreset {
  portrait,
  landscape,
}

enum TxtFontFamilyPreset {
  helvetica,
  timesRoman,
  courier,
}

/// Metadata and extracted content items for ZIP archives
class ZipEntryItem {
  final String name;
  final String cleanPath;
  final int compressedSize;
  final int uncompressedSize;
  final String extension;
  final bool isSupported;
  final Uint8List bytes;

  ZipEntryItem({
    required this.name,
    required this.cleanPath,
    required this.compressedSize,
    required this.uncompressedSize,
    required this.extension,
    required this.isSupported,
    required this.bytes,
  });
}

/// Parsed CSV inspection summary
class CsvInspectionResult {
  final String delimiter;
  final int totalRows;
  final int totalColumns;
  final List<String> headers;
  final List<List<String>> previewRows;

  CsvInspectionResult({
    required this.delimiter,
    required this.totalRows,
    required this.totalColumns,
    required this.headers,
    required this.previewRows,
  });
}

class _RtfBlock {
  final String text;
  final bool bold;
  final bool italic;
  final double fontSize;
  final sf.PdfColor? color;
  final String align;
  final List<List<String>>? tableRows;
  final Uint8List? imageBytes;

  const _RtfBlock({
    this.text = '',
    this.bold = false,
    this.italic = false,
    this.fontSize = 11.0,
    this.color,
    this.align = 'left',
    this.tableRows,
    this.imageBytes,
  });
}

/// Parsed ODS sheet inspection summary
class OdsSheetInfo {
  final String name;
  final int rowCount;
  final int columnCount;

  OdsSheetInfo({
    required this.name,
    required this.rowCount,
    required this.columnCount,
  });
}

// ============================================================================
// DOCUMENT CONVERSION ENGINE (PHASE F: CAPABILITIES 59 - 67)
// ============================================================================

class DocumentConversionEngine {
  // --------------------------------------------------------------------------
  // 59. TXT TO PDF
  // --------------------------------------------------------------------------

  /// Converts plain text (.txt, .log) into a cleanly formatted, paginated PDF.
  static Future<LocalPdfResult> convertTxtToPdf({
    required File file,
    double fontSize = 11.0,
    TxtFontFamilyPreset fontPreset = TxtFontFamilyPreset.helvetica,
    DocumentPageSizePreset pageSize = DocumentPageSizePreset.a4,
    DocumentOrientationPreset orientation = DocumentOrientationPreset.portrait,
    double margin = 40.0,
    double lineSpacing = 1.2,
    String? outputTitle,
    Function(double progress, String step)? onProgress,
  }) async {
    if (!file.existsSync()) {
      throw ArgumentError('Input TXT file does not exist: ${file.path}');
    }

    onProgress?.call(0.1, 'Reading text file...');
    final rawBytes = await file.readAsBytes();
    if (rawBytes.isEmpty) {
      throw FormatException('Cannot convert an empty text file.');
    }

    // Decode UTF-16 (LE/BE BOM), UTF-8 (with BOM strip), or Latin-1 fallback
    String textContent;
    if (rawBytes.length >= 2 && rawBytes[0] == 0xFF && rawBytes[1] == 0xFE) {
      final units = <int>[];
      for (int i = 2; i + 1 < rawBytes.length; i += 2) {
        units.add(rawBytes[i] | (rawBytes[i + 1] << 8));
      }
      textContent = String.fromCharCodes(units);
    } else if (rawBytes.length >= 2 && rawBytes[0] == 0xFE && rawBytes[1] == 0xFF) {
      final units = <int>[];
      for (int i = 2; i + 1 < rawBytes.length; i += 2) {
        units.add((rawBytes[i] << 8) | rawBytes[i + 1]);
      }
      textContent = String.fromCharCodes(units);
    } else {
      try {
        textContent = utf8.decode(rawBytes).replaceFirst('\uFEFF', '');
      } catch (_) {
        textContent = latin1.decode(rawBytes);
      }
    }
    textContent = textContent.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

    onProgress?.call(0.25, 'Initializing PDF layout engine...');
    await UnicodePdfFontHelper.ensureLoaded();
    final pdfDoc = sf.PdfDocument();

    // Configure page settings
    final pageSettings = pdfDoc.pageSettings;
    pageSettings.margins.all = margin;
    pageSettings.orientation = orientation == DocumentOrientationPreset.landscape
        ? sf.PdfPageOrientation.landscape
        : sf.PdfPageOrientation.portrait;

    if (pageSize == DocumentPageSizePreset.letter) {
      pageSettings.size = sf.PdfPageSize.letter;
    } else if (pageSize == DocumentPageSizePreset.legal) {
      pageSettings.size = sf.PdfPageSize.legal;
    } else {
      pageSettings.size = sf.PdfPageSize.a4;
    }

    // Determine font (use Unicode TrueType font for Tamil / Indic / non-ASCII text)
    final hasNonAscii = textContent.runes.any((r) => r > 127);
    sf.PdfFont font;
    if (hasNonAscii && UnicodePdfFontHelper.hasUnicodeFonts) {
      font = UnicodePdfFontHelper.selectFont(text: textContent, size: fontSize);
    } else {
      switch (fontPreset) {
        case TxtFontFamilyPreset.timesRoman:
          font = sf.PdfStandardFont(sf.PdfFontFamily.timesRoman, fontSize);
          break;
        case TxtFontFamilyPreset.courier:
          font = sf.PdfStandardFont(sf.PdfFontFamily.courier, fontSize);
          break;
        case TxtFontFamilyPreset.helvetica:
          font = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, fontSize);
          break;
      }
    }

    onProgress?.call(0.4, 'Paginating text across sheets...');
    final textElement = sf.PdfTextElement(
      text: textContent,
      font: font,
      format: sf.PdfStringFormat(
        lineSpacing: lineSpacing,
        wordWrap: sf.PdfWordWrapType.word,
      ),
    );

    final layoutFormat = sf.PdfLayoutFormat(
      layoutType: sf.PdfLayoutType.paginate,
      breakType: sf.PdfLayoutBreakType.fitPage,
    );

    final page = pdfDoc.pages.add();
    final clientSize = page.getClientSize();
    final layoutBounds = Rect.fromLTWH(0, 0, clientSize.width, clientSize.height);

    textElement.draw(
      page: page,
      bounds: layoutBounds,
      format: layoutFormat,
    );

    final totalPages = pdfDoc.pages.count;
    onProgress?.call(0.85, 'Saving $totalPages-page PDF to Local Vault...');

    final outBytes = await pdfDoc.save();
    pdfDoc.dispose();

    final baseName = outputTitle?.trim().isNotEmpty == true
        ? outputTitle!.trim()
        : '${file.path.split(RegExp(r"[\\/]")).last.replaceAll(RegExp(r"\.[a-zA-Z0-9]+$"), "")}_converted';

    final vaultDir = await LocalPdfService.getLocalVaultDirectory();
    final outFile = File('${vaultDir.path}/$baseName.pdf');
    await outFile.writeAsBytes(outBytes, flush: true);

    final docModel = DocumentModel(
      id: 'doc_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(9999)}',
      title: baseName,
      fileName: '$baseName.pdf',
      mimeType: 'application/pdf',
      fileSizeBytes: outBytes.length,
      storagePath: outFile.path,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      syncStatus: SyncStatus.localOnly,
    );

    onProgress?.call(1.0, 'TXT to PDF conversion complete!');
    return LocalPdfResult(
      document: docModel,
      pageCount: totalPages,
      sizeBytes: outBytes.length,
    );
  }

  // --------------------------------------------------------------------------
  // 60. RTF TO PDF
  // --------------------------------------------------------------------------

  /// Converts Rich Text Format (.rtf) documents to PDF, preserving supported text,
  /// formatting, bold/italics, and paragraph structures.
  static Future<LocalPdfResult> convertRtfToPdf({
    required File file,
    DocumentPageSizePreset pageSize = DocumentPageSizePreset.a4,
    double margin = 40.0,
    String? outputTitle,
    Function(double progress, String step)? onProgress,
  }) async {
    if (!file.existsSync()) {
      throw ArgumentError('Input RTF file does not exist: ${file.path}');
    }

    onProgress?.call(0.1, 'Validating RTF signature...');
    final rawBytes = await file.readAsBytes();
    if (rawBytes.length < 5) {
      throw FormatException('Invalid or empty RTF file.');
    }

    final header = latin1.decode(rawBytes.sublist(0, min(rawBytes.length, 10)));
    if (!header.startsWith('{\\rtf')) {
      throw FormatException('File does not have a valid RTF signature ({\\rtf).');
    }

    onProgress?.call(0.3, 'Parsing RTF syntax, formatting, tables & images...');
    final rtfString = latin1.decode(rawBytes, allowInvalid: true);
    final parsedBlocks = _parseRtfRichBlocks(rtfString);

    if (parsedBlocks.isEmpty) {
      throw FormatException('Could not extract readable text or content from RTF document.');
    }

    onProgress?.call(0.5, 'Constructing paginated PDF document...');
    await UnicodePdfFontHelper.ensureLoaded();
    final pdfDoc = sf.PdfDocument();
    pdfDoc.pageSettings.margins.all = margin;
    pdfDoc.pageSettings.size = pageSize == DocumentPageSizePreset.letter
        ? sf.PdfPageSize.letter
        : sf.PdfPageSize.a4;

    var currentPage = pdfDoc.pages.add();
    var clientSize = currentPage.getClientSize();
    double cursorY = 0;

    void ensureSpace(double needed) {
      if (cursorY + needed > clientSize.height) {
        currentPage = pdfDoc.pages.add();
        clientSize = currentPage.getClientSize();
        cursorY = 0;
      }
    }

    for (final block in parsedBlocks) {
      if (block.imageBytes != null) {
        try {
          final bitmap = sf.PdfBitmap(block.imageBytes!);
          final double maxW = clientSize.width;
          final double scale = bitmap.width > maxW ? (maxW / bitmap.width) : 1.0;
          final double drawW = (bitmap.width * scale).clamp(24.0, maxW);
          final double drawH = (bitmap.height * scale).clamp(24.0, clientSize.height * 0.65);
          ensureSpace(drawH + 8);
          currentPage.graphics.drawImage(
            bitmap,
            Rect.fromLTWH(0, cursorY, drawW, drawH),
          );
          cursorY += drawH + 10;
        } catch (_) {}
        continue;
      }

      if (block.tableRows != null && block.tableRows!.isNotEmpty) {
        final colCount = block.tableRows!.map((r) => r.length).reduce(max);
        if (colCount > 0) {
          final grid = sf.PdfGrid();
          grid.columns.add(count: colCount);
          final colW = clientSize.width / colCount;
          for (int c = 0; c < colCount; c++) {
            grid.columns[c].width = colW;
          }
          grid.style = sf.PdfGridStyle(
            cellPadding: sf.PdfPaddings(left: 5, right: 5, top: 4, bottom: 4),
            font: sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 10),
          );
          for (final row in block.tableRows!) {
            final gr = grid.rows.add();
            for (int c = 0; c < colCount; c++) {
              gr.cells[c].value = c < row.length ? row[c] : '';
            }
          }
          final res = grid.draw(
            page: currentPage,
            bounds: Rect.fromLTWH(0, cursorY, clientSize.width, clientSize.height - cursorY),
            format: sf.PdfLayoutFormat(
              layoutType: sf.PdfLayoutType.paginate,
              breakType: sf.PdfLayoutBreakType.fitPage,
            ),
          );
          if (res != null) {
            currentPage = res.page;
            clientSize = currentPage.getClientSize();
            cursorY = res.bounds.bottom + 8;
          }
        }
        continue;
      }

      final text = block.text.trim();
      if (text.isEmpty) {
        cursorY += 8;
        continue;
      }

      final hasNonAscii = text.runes.any((r) => r > 127);
      final double fSize = block.fontSize.clamp(8.0, 28.0);
      final sf.PdfFont font = (hasNonAscii && UnicodePdfFontHelper.hasUnicodeFonts)
          ? UnicodePdfFontHelper.selectFont(text: text, size: fSize)
          : sf.PdfStandardFont(
              sf.PdfFontFamily.helvetica,
              fSize,
              style: block.bold && block.italic
                  ? sf.PdfFontStyle.bold
                  : (block.bold
                      ? sf.PdfFontStyle.bold
                      : (block.italic ? sf.PdfFontStyle.italic : sf.PdfFontStyle.regular)),
            );
      final brush = block.color != null
          ? sf.PdfSolidBrush(block.color!)
          : sf.PdfSolidBrush(sf.PdfColor(15, 23, 42));

      final sf.PdfTextAlignment align = block.align == 'center'
          ? sf.PdfTextAlignment.center
          : (block.align == 'right'
              ? sf.PdfTextAlignment.right
              : (block.align == 'justify'
                  ? sf.PdfTextAlignment.justify
                  : sf.PdfTextAlignment.left));

      final el = sf.PdfTextElement(
        text: text,
        font: font,
        brush: brush,
        format: sf.PdfStringFormat(
          alignment: align,
          lineSpacing: 1.2,
          wordWrap: sf.PdfWordWrapType.word,
        ),
      );

      final res = el.draw(
        page: currentPage,
        bounds: Rect.fromLTWH(0, cursorY, clientSize.width, clientSize.height - cursorY),
        format: sf.PdfLayoutFormat(
          layoutType: sf.PdfLayoutType.paginate,
          breakType: sf.PdfLayoutBreakType.fitPage,
        ),
      );
      if (res != null) {
        currentPage = res.page;
        clientSize = currentPage.getClientSize();
        cursorY = res.bounds.bottom + (block.fontSize >= 14 ? 10 : 6);
      }
    }

    final totalPages = pdfDoc.pages.count;
    onProgress?.call(0.85, 'Finalizing RTF-generated PDF...');

    final outBytes = await pdfDoc.save();
    pdfDoc.dispose();

    final baseName = outputTitle?.trim().isNotEmpty == true
        ? outputTitle!.trim()
        : '${file.path.split(RegExp(r"[\\/]")).last.replaceAll(".rtf", "")}_converted';

    final vaultDir = await LocalPdfService.getLocalVaultDirectory();
    final outFile = File('${vaultDir.path}/$baseName.pdf');
    await outFile.writeAsBytes(outBytes, flush: true);

    final docModel = DocumentModel(
      id: 'doc_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(9999)}',
      title: baseName,
      fileName: '$baseName.pdf',
      mimeType: 'application/pdf',
      fileSizeBytes: outBytes.length,
      storagePath: outFile.path,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      syncStatus: SyncStatus.localOnly,
    );

    onProgress?.call(1.0, 'RTF to PDF conversion complete!');
    return LocalPdfResult(
      document: docModel,
      pageCount: totalPages,
      sizeBytes: outBytes.length,
    );
  }

  static List<_RtfBlock> _parseRtfRichBlocks(String rtf) {
    final blocks = <_RtfBlock>[];
    final colorTable = <sf.PdfColor>[sf.PdfColor(15, 23, 42)];

    // Extract \colortbl entries if present
    final colorTblMatch = RegExp(r'\{\\colortbl\s*;?([^}]*)\}').firstMatch(rtf);
    if (colorTblMatch != null) {
      final rawColors = (colorTblMatch.group(1) ?? '').split(';');
      for (final c in rawColors) {
        if (c.trim().isEmpty) continue;
        final r = int.tryParse(RegExp(r'\\red(\d+)').firstMatch(c)?.group(1) ?? '0') ?? 0;
        final g = int.tryParse(RegExp(r'\\green(\d+)').firstMatch(c)?.group(1) ?? '0') ?? 0;
        final b = int.tryParse(RegExp(r'\\blue(\d+)').firstMatch(c)?.group(1) ?? '0') ?? 0;
        colorTable.add(sf.PdfColor(r.clamp(0, 255), g.clamp(0, 255), b.clamp(0, 255)));
      }
    }

    final buffer = StringBuffer();
    final stack = <({bool bold, bool italic, double fontSize, sf.PdfColor? color, String align})>[];
    bool bold = false;
    bool italic = false;
    double fontSize = 11.0;
    sf.PdfColor? color;
    String align = 'left';

    bool inTable = false;
    List<String> currentRow = [];
    List<List<String>> pendingTableRows = [];

    int i = 0;
    int groupDepth = 0;
    bool skipGroup = false;
    int skipDepth = 0;
    bool inPict = false;
    int pictDepth = 0;
    bool pictIsSupportedImage = false;
    final pictHexBuf = StringBuffer();

    void flushParagraph() {
      final txt = buffer.toString().trim();
      buffer.clear();
      if (txt.isEmpty) return;
      blocks.add(_RtfBlock(
        text: txt,
        bold: bold,
        italic: italic,
        fontSize: fontSize,
        color: color,
        align: align,
      ));
    }

    void flushTable() {
      if (pendingTableRows.isNotEmpty) {
        blocks.add(_RtfBlock(tableRows: List<List<String>>.from(pendingTableRows)));
        pendingTableRows.clear();
      }
      inTable = false;
    }

    while (i < rtf.length) {
      final ch = rtf[i];

      if (ch == '{') {
        stack.add((bold: bold, italic: italic, fontSize: fontSize, color: color, align: align));
        groupDepth++;
        if (i + 1 < rtf.length && rtf[i + 1] == '\\') {
          final nextSlice = rtf.substring(i + 1, min(i + 24, rtf.length));
          if (nextSlice.startsWith(r'\pict')) {
            inPict = true;
            pictDepth = groupDepth;
            pictIsSupportedImage = nextSlice.contains(r'\pngblip') || nextSlice.contains(r'\jpegblip');
            pictHexBuf.clear();
          } else if (nextSlice.startsWith(r'\fonttbl') ||
              nextSlice.startsWith(r'\colortbl') ||
              nextSlice.startsWith(r'\stylesheet') ||
              nextSlice.startsWith(r'\info') ||
              nextSlice.startsWith(r'\header') ||
              nextSlice.startsWith(r'\footer')) {
            skipGroup = true;
            skipDepth = groupDepth;
          }
        }
        i++;
      } else if (ch == '}') {
        if (inPict && groupDepth == pictDepth) {
          inPict = false;
          if (pictIsSupportedImage && pictHexBuf.length >= 16) {
            final hexStr = pictHexBuf.toString().replaceAll(RegExp(r'[^0-9a-fA-F]'), '');
            final bytes = <int>[];
            for (int h = 0; h + 1 < hexStr.length; h += 2) {
              bytes.add(int.parse(hexStr.substring(h, h + 2), radix: 16));
            }
            if (bytes.isNotEmpty) {
              flushParagraph();
              blocks.add(_RtfBlock(imageBytes: Uint8List.fromList(bytes)));
            }
          }
          pictHexBuf.clear();
        }
        if (skipGroup && groupDepth == skipDepth) {
          skipGroup = false;
        }
        groupDepth--;
        if (stack.isNotEmpty) {
          final prev = stack.removeLast();
          bold = prev.bold;
          italic = prev.italic;
          fontSize = prev.fontSize;
          color = prev.color;
          align = prev.align;
        }
        i++;
      } else if (skipGroup) {
        i++;
      } else if (inPict) {
        if (ch == '\\') {
          i++;
          while (i < rtf.length && RegExp(r'[a-zA-Z0-9\-]').hasMatch(rtf[i])) {
            final ws = i;
            while (i < rtf.length && RegExp(r'[a-zA-Z0-9\-]').hasMatch(rtf[i])) {
              i++;
            }
            final w = rtf.substring(ws, i);
            if (w == 'pngblip' || w == 'jpegblip') pictIsSupportedImage = true;
            if (i < rtf.length && rtf[i] == ' ') i++;
            break;
          }
        } else {
          if (RegExp(r'[0-9a-fA-F]').hasMatch(ch)) {
            pictHexBuf.write(ch);
          }
          i++;
        }
      } else if (ch == '\\') {
        i++;
        if (i >= rtf.length) break;

        final nextCh = rtf[i];
        if (nextCh == '\\' || nextCh == '{' || nextCh == '}') {
          buffer.write(nextCh);
          i++;
        } else if (nextCh == "'") {
          i++;
          if (i + 2 <= rtf.length) {
            final hex = rtf.substring(i, i + 2);
            final byteVal = int.tryParse(hex, radix: 16);
            if (byteVal != null) buffer.writeCharCode(byteVal);
            i += 2;
          }
        } else {
          final wordStart = i;
          while (i < rtf.length && RegExp(r'[a-zA-Z0-9\-]').hasMatch(rtf[i])) {
            i++;
          }
          final word = rtf.substring(wordStart, i);
          if (i < rtf.length && rtf[i] == ' ') i++;

          if (word == 'par' || word == 'line') {
            if (!inTable) {
              flushParagraph();
            } else {
              buffer.write(' ');
            }
          } else if (word == 'pard') {
            if (inTable) flushTable();
            align = 'left';
          } else if (word == 'trowd') {
            inTable = true;
            currentRow = [];
          } else if (word == 'cell') {
            currentRow.add(buffer.toString().trim());
            buffer.clear();
          } else if (word == 'row') {
            if (buffer.toString().trim().isNotEmpty) {
              currentRow.add(buffer.toString().trim());
              buffer.clear();
            }
            if (currentRow.isNotEmpty) {
              pendingTableRows.add(List<String>.from(currentRow));
              currentRow.clear();
            }
          } else if (word == 'tab') {
            buffer.write('    ');
          } else if (word == 'b') {
            bold = true;
          } else if (word == 'b0') {
            bold = false;
          } else if (word == 'i') {
            italic = true;
          } else if (word == 'i0') {
            italic = false;
          } else if (word == 'qc') {
            align = 'center';
          } else if (word == 'qr') {
            align = 'right';
          } else if (word == 'qj') {
            align = 'justify';
          } else if (word == 'ql') {
            align = 'left';
          } else if (word.startsWith('fs') && word.length > 2) {
            final halfPts = int.tryParse(word.substring(2));
            if (halfPts != null && halfPts > 0) {
              fontSize = halfPts / 2.0;
            }
          } else if (word.startsWith('cf') && word.length > 2) {
            final idx = int.tryParse(word.substring(2));
            if (idx != null && idx >= 0 && idx < colorTable.length) {
              color = colorTable[idx];
            }
          } else if (word.startsWith('u') && word.length > 1) {
            final code = int.tryParse(word.substring(1));
            if (code != null) {
              final actualCode = code < 0 ? code + 65536 : code;
              buffer.writeCharCode(actualCode);
              if (i < rtf.length && rtf[i] == '?') i++;
            }
          }
        }
      } else {
        if (ch != '\r' && ch != '\n') {
          buffer.write(ch);
        }
        i++;
      }
    }

    if (inTable) flushTable();
    flushParagraph();
    return blocks;
  }

  /// Internal lightweight RTF parser extracting plain paragraphs and decoding escapes
  static List<String> _parseRtfText(String rtf) {
    return _parseRtfRichBlocks(rtf)
        .where((b) => b.text.trim().isNotEmpty)
        .map((b) => b.text.trim())
        .toList();
  }

  // --------------------------------------------------------------------------
  // 61. HWP TO PDF
  // --------------------------------------------------------------------------

  /// Converts Hangul Word Processor documents (.hwp and modern .hwpx) into PDF.
  /// Clearly reports unsupported legacy or encrypted versions without false claims.
  static Future<LocalPdfResult> convertHwpToPdf({
    required File file,
    DocumentPageSizePreset pageSize = DocumentPageSizePreset.a4,
    double margin = 40.0,
    String? outputTitle,
    Function(double progress, String step)? onProgress,
  }) async {
    if (!file.existsSync()) {
      throw ArgumentError('Input HWP file does not exist: ${file.path}');
    }

    onProgress?.call(0.1, 'Inspecting HWP file structure...');
    final rawBytes = await file.readAsBytes();
    if (rawBytes.length < 32) {
      throw FormatException('File is too small to be a valid Hangul document.');
    }

    final ext = file.path.split('.').last.toLowerCase();
    final paragraphs = <String>[];

    if (ext == 'hwpx' || _isZipArchive(rawBytes)) {
      // ----------------------------------------------------
      // HWPX (KS X 6101 Open XML format inside ZIP container)
      // ----------------------------------------------------
      onProgress?.call(0.3, 'Decompressing HWPX Open XML package...');
      final archive = ZipDecoder().decodeBytes(rawBytes);

      // Locate section XML files (Contents/section0.xml, etc.)
      final sectionFiles = archive.files
          .where((f) => f.isFile && f.name.toLowerCase().contains('section') && f.name.toLowerCase().endsWith('.xml'))
          .toList()
        ..sort((a, b) => a.name.compareTo(b.name));

      if (sectionFiles.isEmpty) {
        throw FormatException('HWPX archive contains no readable document sections.');
      }

      onProgress?.call(0.5, 'Extracting Korean paragraphs and tables from HWPX markup...');
      for (final sec in sectionFiles) {
        final xmlContent = utf8.decode(sec.content as List<int>, allowMalformed: true);
        final doc = xml.XmlDocument.parse(xmlContent);

        final pNodes = doc.findAllElements('hp:p').isNotEmpty
            ? doc.findAllElements('hp:p')
            : doc.findAllElements('p');
        for (final p in pNodes) {
          final pBuffer = StringBuffer();
          final tNodes = p.findAllElements('hp:t').isNotEmpty
              ? p.findAllElements('hp:t')
              : p.findAllElements('t');
          for (final t in tNodes) {
            pBuffer.write(t.innerText);
          }
          final text = pBuffer.toString().trim();
          if (text.isNotEmpty) paragraphs.add(text);
        }
      }
    } else {
      // ----------------------------------------------------
      // HWP 5.0 (OLE Compound Document File)
      // ----------------------------------------------------
      onProgress?.call(0.2, 'Checking HWP 5.0 OLE Compound File Header...');
      final headerStr = latin1.decode(rawBytes.sublist(0, min(64, rawBytes.length)));

      // Check standard HWP 5.0 signature
      final isHwp5 = headerStr.contains('HWP Document File') ||
          (rawBytes[0] == 0xD0 && rawBytes[1] == 0xCF && rawBytes[2] == 0x11 && rawBytes[3] == 0xE0);

      if (!isHwp5) {
        throw FormatException(
          'Unsupported Hangul format. Only HWP 5.0 and HWPX Open XML formats are supported. '
          'Ancient HWP 3.0 or proprietary encrypted files cannot be processed.',
        );
      }

      onProgress?.call(0.4, 'Extracting BodyText streams from HWP container...');
      final extractedKorean = _extractHwp5BodyText(rawBytes);
      if (extractedKorean.isEmpty) {
        throw FormatException(
          'Could not extract text from HWP document. Document may be encrypted or password-protected.',
        );
      }
      paragraphs.addAll(extractedKorean);
    }

    if (paragraphs.isEmpty) {
      throw FormatException('Hangul document contains no readable text content.');
    }

    onProgress?.call(0.7, 'Rendering Korean typography onto PDF...');
    final pdfDoc = sf.PdfDocument();
    pdfDoc.pageSettings.margins.all = margin;
    pdfDoc.pageSettings.size = pageSize == DocumentPageSizePreset.letter
        ? sf.PdfPageSize.letter
        : sf.PdfPageSize.a4;

    // Use Korean standard CJK font for genuine Korean typography support
    final font = sf.PdfCjkStandardFont(sf.PdfCjkFontFamily.hanyangSystemsGothicMedium, 11);
    final fullText = paragraphs.join('\n\n');

    final textElement = sf.PdfTextElement(
      text: fullText,
      font: font,
      format: sf.PdfStringFormat(
        lineSpacing: 1.25,
        wordWrap: sf.PdfWordWrapType.word,
      ),
    );

    final page = pdfDoc.pages.add();
    final clientSize = page.getClientSize();
    textElement.draw(
      page: page,
      bounds: Rect.fromLTWH(0, 0, clientSize.width, clientSize.height),
      format: sf.PdfLayoutFormat(
        layoutType: sf.PdfLayoutType.paginate,
        breakType: sf.PdfLayoutBreakType.fitPage,
      ),
    );

    final totalPages = pdfDoc.pages.count;
    onProgress?.call(0.9, 'Saving converted Hangul PDF to Vault...');

    final outBytes = await pdfDoc.save();
    pdfDoc.dispose();

    final baseName = outputTitle?.trim().isNotEmpty == true
        ? outputTitle!.trim()
        : '${file.path.split(RegExp(r"[\\/]")).last.replaceAll(RegExp(r"\.hwp[x]?$"), "")}_converted';

    final vaultDir = await LocalPdfService.getLocalVaultDirectory();
    final outFile = File('${vaultDir.path}/$baseName.pdf');
    await outFile.writeAsBytes(outBytes, flush: true);

    final docModel = DocumentModel(
      id: 'doc_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(9999)}',
      title: baseName,
      fileName: '$baseName.pdf',
      mimeType: 'application/pdf',
      fileSizeBytes: outBytes.length,
      storagePath: outFile.path,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      syncStatus: SyncStatus.localOnly,
    );

    onProgress?.call(1.0, 'HWP to PDF conversion complete!');
    return LocalPdfResult(
      document: docModel,
      pageCount: totalPages,
      sizeBytes: outBytes.length,
    );
  }

  /// Scans HWP 5.0 binary container and decompresses Deflate text streams
  static List<String> _extractHwp5BodyText(Uint8List bytes) {
    final lines = <String>[];

    // Scan for Deflate stream signatures (0x78 0x9C, 0x78 0x01, 0x78 0xDA)
    for (int i = 512; i < bytes.length - 100; i++) {
      if (bytes[i] == 0x78 && (bytes[i + 1] == 0x9C || bytes[i + 1] == 0xDA || bytes[i + 1] == 0x01)) {
        try {
          final decompressed = ZLibDecoder().decodeBytes(bytes.sublist(i));
          if (decompressed.isNotEmpty) {
            // Attempt UTF-16LE Korean decode
            final text = _decodeHwpUtf16Le(Uint8List.fromList(decompressed));
            if (text.length > 5) {
              lines.addAll(text.split(RegExp(r'[\r\n]+')).where((s) => s.trim().isNotEmpty));
            }
          }
        } catch (_) {}
      }
    }

    // Direct UTF-16LE scan fallback if streams were not compressed
    if (lines.isEmpty) {
      final fallback = _decodeHwpUtf16Le(bytes);
      lines.addAll(fallback.split(RegExp(r'[\r\n]+')).where((s) => s.trim().length > 3));
    }

    return lines;
  }

  /// Helper to decode clean readable strings from UTF-16LE binary runs
  static String _decodeHwpUtf16Le(Uint8List bytes) {
    final buffer = StringBuffer();
    for (int i = 0; i < bytes.length - 1; i += 2) {
      final code = bytes[i] | (bytes[i + 1] << 8);
      // Valid Korean Hangul range (0xAC00-0xD7A3), ASCII (0x20-0x7E), or common punct
      if ((code >= 0x20 && code <= 0x7E) ||
          (code >= 0xAC00 && code <= 0xD7A3) ||
          (code >= 0x1100 && code <= 0x11FF) ||
          code == 0x0A ||
          code == 0x0D) {
        buffer.writeCharCode(code);
      } else if (code == 0x00) {
        // null separator
      }
    }
    return buffer.toString();
  }

  // --------------------------------------------------------------------------
  // 62. EPUB TO PDF
  // --------------------------------------------------------------------------

  /// Converts EPUB digital book into paginated PDF preserving spine chapter order.
  static Future<LocalPdfResult> convertEpubToPdf({
    required File file,
    DocumentPageSizePreset pageSize = DocumentPageSizePreset.a4,
    double fontSize = 11.0,
    double margin = 40.0,
    String? outputTitle,
    Function(double progress, String step)? onProgress,
  }) async {
    if (!file.existsSync()) {
      throw ArgumentError('Input EPUB file does not exist: ${file.path}');
    }

    onProgress?.call(0.1, 'Validating EPUB container package...');
    final rawBytes = await file.readAsBytes();
    if (!_isZipArchive(rawBytes)) {
      throw FormatException('Invalid EPUB book: not a valid ZIP container.');
    }

    final archive = ZipDecoder().decodeBytes(rawBytes);

    // 1. Locate META-INF/container.xml
    onProgress?.call(0.2, 'Locating OPF package metadata...');
    final containerFile = archive.files.firstWhere(
      (f) => f.name == 'META-INF/container.xml',
      orElse: () => throw FormatException('EPUB is missing META-INF/container.xml manifest.'),
    );

    final containerXml = utf8.decode(containerFile.content as List<int>);
    final containerDoc = xml.XmlDocument.parse(containerXml);
    final rootfileElem = containerDoc.findAllElements('rootfile').firstOrNull;
    if (rootfileElem == null) {
      throw FormatException('EPUB container.xml missing rootfile declaration.');
    }

    final opfPath = rootfileElem.getAttribute('full-path') ?? 'content.opf';
    final opfDir = opfPath.contains('/') ? opfPath.substring(0, opfPath.lastIndexOf('/') + 1) : '';

    // 2. Parse OPF package document
    onProgress?.call(0.35, 'Parsing OPF manifest and chapter spine...');
    final opfFile = archive.files.firstWhere(
      (f) => f.name == opfPath,
      orElse: () => throw FormatException('Could not find OPF package document at $opfPath.'),
    );

    final opfXml = utf8.decode(opfFile.content as List<int>);
    final opfDoc = xml.XmlDocument.parse(opfXml);

    // Map manifest items: id -> href
    final manifestMap = <String, String>{};
    for (final item in opfDoc.findAllElements('item')) {
      final id = item.getAttribute('id');
      final href = item.getAttribute('href');
      if (id != null && href != null) {
        manifestMap[id] = href;
      }
    }

    // Read linear spine order
    final spineItems = <String>[];
    for (final itemref in opfDoc.findAllElements('itemref')) {
      final idref = itemref.getAttribute('idref');
      if (idref != null && manifestMap.containsKey(idref)) {
        spineItems.add(manifestMap[idref]!);
      }
    }

    if (spineItems.isEmpty) {
      // Fallback: collect all html/xhtml files in archive
      final htmlFiles = archive.files
          .where((f) => f.isFile && (f.name.endsWith('.html') || f.name.endsWith('.xhtml')))
          .map((f) => f.name)
          .toList();
      spineItems.addAll(htmlFiles);
    }

    // 3. Extract chapters in spine order
    onProgress?.call(0.5, 'Extracting text and structure across ${spineItems.length} chapters...');
    final chapterTexts = <String>[];

    for (final href in spineItems) {
      final fullPath = opfDir.isNotEmpty ? '$opfDir$href' : href;
      final cleanPath = fullPath.replaceAll('//', '/');

      ArchiveFile? chapterFile;
      for (final f in archive.files) {
        if (f.name == cleanPath || f.name.endsWith(href)) {
          chapterFile = f;
          break;
        }
      }

      if (chapterFile != null) {
        final contentStr = utf8.decode(chapterFile.content as List<int>, allowMalformed: true);
        final cleanText = _stripHtmlToReadableText(contentStr);
        if (cleanText.trim().isNotEmpty) {
          chapterTexts.add(cleanText);
        }
      }
    }

    if (chapterTexts.isEmpty) {
      throw FormatException('Could not extract any readable chapter text from EPUB.');
    }

    // 4. Construct PDF
    onProgress?.call(0.7, 'Binding chapters into paginated PDF book...');
    final pdfDoc = sf.PdfDocument();
    pdfDoc.pageSettings.margins.all = margin;
    pdfDoc.pageSettings.size = pageSize == DocumentPageSizePreset.letter
        ? sf.PdfPageSize.letter
        : sf.PdfPageSize.a4;

    final bodyFont = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, fontSize);
    final headerFont = sf.PdfStandardFont(
      sf.PdfFontFamily.helvetica,
      fontSize + 4,
      style: sf.PdfFontStyle.bold,
    );

    for (int chIdx = 0; chIdx < chapterTexts.length; chIdx++) {
      final chapterText = chapterTexts[chIdx];
      final page = pdfDoc.pages.add();
      final clientSize = page.getClientSize();

      // Draw Chapter Title banner
      final title = 'Chapter ${chIdx + 1}';
      page.graphics.drawString(
        title,
        headerFont,
        bounds: Rect.fromLTWH(0, 0, clientSize.width, 30),
      );

      // Draw chapter body
      final textElement = sf.PdfTextElement(
        text: chapterText,
        font: bodyFont,
        format: sf.PdfStringFormat(
          lineSpacing: 1.25,
          wordWrap: sf.PdfWordWrapType.word,
        ),
      );

      textElement.draw(
        page: page,
        bounds: Rect.fromLTWH(0, 40, clientSize.width, clientSize.height - 40),
        format: sf.PdfLayoutFormat(
          layoutType: sf.PdfLayoutType.paginate,
          breakType: sf.PdfLayoutBreakType.fitPage,
        ),
      );
    }

    final totalPages = pdfDoc.pages.count;
    onProgress?.call(0.9, 'Saving EPUB PDF to Local Vault...');

    final outBytes = await pdfDoc.save();
    pdfDoc.dispose();

    final baseName = outputTitle?.trim().isNotEmpty == true
        ? outputTitle!.trim()
        : '${file.path.split(RegExp(r"[\\/]")).last.replaceAll(".epub", "")}_converted';

    final vaultDir = await LocalPdfService.getLocalVaultDirectory();
    final outFile = File('${vaultDir.path}/$baseName.pdf');
    await outFile.writeAsBytes(outBytes, flush: true);

    final docModel = DocumentModel(
      id: 'doc_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(9999)}',
      title: baseName,
      fileName: '$baseName.pdf',
      mimeType: 'application/pdf',
      fileSizeBytes: outBytes.length,
      storagePath: outFile.path,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      syncStatus: SyncStatus.localOnly,
    );

    onProgress?.call(1.0, 'EPUB to PDF conversion complete!');
    return LocalPdfResult(
      document: docModel,
      pageCount: totalPages,
      sizeBytes: outBytes.length,
    );
  }

  /// Strips HTML tags and preserves readable paragraphs and headings
  static String _stripHtmlToReadableText(String html) {
    var text = html
        .replaceAll(RegExp(r'<style[^>]*?>.*?</style>', caseSensitive: false, dotAll: true), '')
        .replaceAll(RegExp(r'<script[^>]*?>.*?</script>', caseSensitive: false, dotAll: true), '')
        .replaceAll(RegExp(r'</?(?:p|div|h[1-6]|li|blockquote)[^>]*?>', caseSensitive: false), '\n\n')
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]*>'), ' ')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");

    return text
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .join('\n\n');
  }

  // --------------------------------------------------------------------------
  // 63. ZIP TO PDF
  // --------------------------------------------------------------------------

  /// Inspects a ZIP archive and extracts metadata with strict security defenses
  /// against path traversal, archive bombs, and executable file attacks.
  static Future<List<ZipEntryItem>> inspectZipArchive(File file) async {
    if (!file.existsSync()) {
      throw ArgumentError('Input ZIP file does not exist: ${file.path}');
    }

    final rawBytes = await file.readAsBytes();
    if (_isEmptyZipArchive(rawBytes)) {
      throw FormatException('ZIP archive is empty and contains no files.');
    }
    if (!_isZipArchive(rawBytes)) {
      throw FormatException('Selected file is not a valid ZIP archive.');
    }

    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(rawBytes);
    } catch (e) {
      throw FormatException('ZIP archive is corrupted or password-protected: $e');
    }

    final items = <ZipEntryItem>[];
    int totalDecompressedBytes = 0;

    const maxAllowedDecompressedSize = 250 * 1024 * 1024; // 250 MB
    const supportedExtensions = {
      'pdf', 'png', 'jpg', 'jpeg', 'webp',
      'txt', 'csv', 'md', 'docx', 'odt', 'ods', 'odp',
    };
    const dangerousExtensions = {'exe', 'bat', 'cmd', 'sh', 'apk', 'jar', 'js', 'py', 'vbs', 'dll', 'so'};

    for (final entry in archive.files) {
      if (!entry.isFile) continue;

      // 1. Path traversal defense
      final cleanName = entry.name.replaceAll('\\', '/');
      if (cleanName.contains('../') || cleanName.startsWith('/') || cleanName.contains(':')) {
        throw SecurityException('ZIP archive contains illegal path traversal sequences: ${entry.name}');
      }

      // 2. Archive bomb defense
      totalDecompressedBytes += entry.size;
      if (totalDecompressedBytes > maxAllowedDecompressedSize) {
        throw SecurityException(
          'ZIP archive exceeds safe decompression limit (potential zip bomb detected).',
        );
      }

      final ext = cleanName.contains('.') ? cleanName.split('.').last.toLowerCase() : '';

      // 3. Executable file protection
      if (dangerousExtensions.contains(ext)) {
        debugPrint('Warning: Potentially dangerous file in archive skipped: $cleanName');
      }

      final isSupported = supportedExtensions.contains(ext);
      List<int> entryBytes;
      try {
        entryBytes = entry.content as List<int>;
      } catch (e) {
        throw FormatException('ZIP entry "$cleanName" is password-protected or corrupted.');
      }

      items.add(ZipEntryItem(
        name: cleanName.split('/').last,
        cleanPath: cleanName,
        compressedSize: entry.rawContent?.length ?? entry.size,
        uncompressedSize: entry.size,
        extension: ext,
        isSupported: isSupported,
        bytes: Uint8List.fromList(entryBytes),
      ));
    }

    if (items.isEmpty) {
      throw FormatException('ZIP archive is empty and contains no files.');
    }

    return items;
  }

  /// Converts selected documents and images from a ZIP archive into a unified PDF.
  static Future<LocalPdfResult> convertZipToPdf({
    required File file,
    List<String>? selectedPaths, // null means all supported
    String? outputTitle,
    Function(double progress, String step)? onProgress,
  }) async {
    onProgress?.call(0.1, 'Auditing ZIP archive security posture...');
    final items = await inspectZipArchive(file);

    final selected = ((selectedPaths != null && selectedPaths.isNotEmpty)
        ? items.where((i) => selectedPaths.contains(i.cleanPath) && i.isSupported).toList()
        : items.where((i) => i.isSupported).toList())
      ..sort((a, b) => a.cleanPath.toLowerCase().compareTo(b.cleanPath.toLowerCase()));

    if (selected.isEmpty) {
      final unsupportedNames = items.map((e) => e.name).take(5).join(', ');
      throw FormatException(
        'No supported document or image files found in ZIP archive${unsupportedNames.isNotEmpty ? ' (found: $unsupportedNames)' : ''}.',
      );
    }

    await UnicodePdfFontHelper.ensureLoaded();
    onProgress?.call(0.25, 'Processing ${selected.length} archive entries...');
    final finalPdf = sf.PdfDocument();
    final tempDir = await Directory.systemTemp.createTemp('vertex_zip_');

    Future<void> appendPdfBytes(Uint8List pdfBytes) async {
      final srcDoc = sf.PdfDocument(inputBytes: pdfBytes);
      try {
        for (int p = 0; p < srcDoc.pages.count; p++) {
          final srcPage = srcDoc.pages[p];
          final tpl = srcPage.createTemplate();
          final section = finalPdf.sections!.add();
          section.pageSettings.size = srcPage.size;
          section.pageSettings.margins.all = 0;
          final newPage = section.pages.add();
          newPage.graphics.drawPdfTemplate(tpl, Offset.zero, srcPage.size);
        }
      } finally {
        srcDoc.dispose();
      }
    }

    try {
      for (int i = 0; i < selected.length; i++) {
        final item = selected[i];
        final prog = 0.25 + (0.6 * (i / selected.length));
        onProgress?.call(prog, 'Integrating ${item.name} into document...');

        if (item.extension == 'pdf') {
          try {
            await appendPdfBytes(item.bytes);
          } catch (e) {
            debugPrint('Failed to merge inner PDF ${item.name}: $e');
          }
        } else if (item.extension == 'jpg' ||
            item.extension == 'jpeg' ||
            item.extension == 'png' ||
            item.extension == 'webp') {
          try {
            Uint8List imgBytes = item.bytes;
            if (item.extension == 'webp') {
              final decoded = img.decodeWebP(item.bytes);
              if (decoded == null) continue;
              imgBytes = Uint8List.fromList(img.encodePng(decoded));
            }
            final bitmap = sf.PdfBitmap(imgBytes);
            final section = finalPdf.sections!.add();
            section.pageSettings.size = sf.PdfPageSize.a4;
            section.pageSettings.margins.all = 20;

            final newPage = section.pages.add();
            final clientSize = newPage.getClientSize();

            final imgAspect = bitmap.width / bitmap.height;
            final pageAspect = clientSize.width / clientSize.height;

            double drawW, drawH;
            if (imgAspect > pageAspect) {
              drawW = clientSize.width;
              drawH = clientSize.width / imgAspect;
            } else {
              drawH = clientSize.height;
              drawW = clientSize.height * imgAspect;
            }

            final drawX = (clientSize.width - drawW) / 2;
            final drawY = (clientSize.height - drawH) / 2;

            newPage.graphics.drawImage(
              bitmap,
              Rect.fromLTWH(drawX, drawY, drawW, drawH),
            );
          } catch (e) {
            debugPrint('Failed to add inner image ${item.name}: $e');
          }
        } else if (item.extension == 'txt' || item.extension == 'md') {
          try {
            final text = utf8.decode(item.bytes, allowMalformed: true);
            final font = UnicodePdfFontHelper.selectFont(text: text, size: 10);
            final section = finalPdf.sections!.add();
            section.pageSettings.size = sf.PdfPageSize.a4;
            section.pageSettings.margins.all = 36;
            final page = section.pages.add();
            final clientSize = page.getClientSize();

            final textElement = sf.PdfTextElement(
              text: text,
              font: font,
              format: sf.PdfStringFormat(wordWrap: sf.PdfWordWrapType.word),
            );

            textElement.draw(
              page: page,
              bounds: Rect.fromLTWH(0, 0, clientSize.width, clientSize.height),
              format: sf.PdfLayoutFormat(
                layoutType: sf.PdfLayoutType.paginate,
                breakType: sf.PdfLayoutBreakType.fitPage,
              ),
            );
          } catch (_) {}
        } else if (item.extension == 'docx' ||
            item.extension == 'odt' ||
            item.extension == 'ods' ||
            item.extension == 'odp' ||
            item.extension == 'csv') {
          try {
            final safeEntryName = item.name.replaceAll(RegExp(r'[^\w.\-]+'), '_');
            final tmpInput = File('${tempDir.path}/entry_${i}_$safeEntryName');
            await tmpInput.writeAsBytes(item.bytes, flush: true);

            LocalPdfResult? convRes;
            if (item.extension == 'docx') {
              convRes = await LocalPdfService.convertWordToPdfOnDevice(file: tmpInput);
            } else if (item.extension == 'odt') {
              convRes = await convertOdtToPdf(file: tmpInput);
            } else if (item.extension == 'ods') {
              convRes = await convertOdsToPdf(file: tmpInput);
            } else if (item.extension == 'odp') {
              convRes = await convertOdpToPdf(file: tmpInput);
            } else if (item.extension == 'csv') {
              convRes = await convertCsvToPdf(file: tmpInput);
            }
            final outPath = convRes?.document.storagePath;
            if (outPath != null && File(outPath).existsSync()) {
              await appendPdfBytes(await File(outPath).readAsBytes());
            }
          } catch (e) {
            debugPrint('Failed to convert inner document ${item.name}: $e');
          }
        }
      }
    } finally {
      try {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {}
    }

    final totalPages = finalPdf.pages.count;
    if (totalPages == 0) {
      finalPdf.dispose();
      throw StateError('Conversion produced an empty PDF.');
    }

    onProgress?.call(0.9, 'Saving combined PDF to Local Vault...');
    final outBytes = finalPdf.saveSync();
    finalPdf.dispose();

    final baseName = outputTitle?.trim().isNotEmpty == true
        ? outputTitle!.trim()
        : '${file.path.split(RegExp(r"[\\/]")).last.replaceAll(".zip", "")}_from_zip';

    final vaultDir = await LocalPdfService.getLocalVaultDirectory();
    final outFile = File('${vaultDir.path}/$baseName.pdf');
    await outFile.writeAsBytes(outBytes, flush: true);

    final docModel = DocumentModel(
      id: 'doc_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(9999)}',
      title: baseName,
      fileName: '$baseName.pdf',
      mimeType: 'application/pdf',
      fileSizeBytes: outBytes.length,
      storagePath: outFile.path,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      syncStatus: SyncStatus.localOnly,
    );

    onProgress?.call(1.0, 'ZIP to PDF conversion complete!');
    return LocalPdfResult(
      document: docModel,
      pageCount: totalPages,
      sizeBytes: outBytes.length,
    );
  }

  // --------------------------------------------------------------------------
  // 64. CSV TO PDF
  // --------------------------------------------------------------------------

  /// Inspects CSV file and detects delimiter, header row, and dimensions
  static Future<CsvInspectionResult> inspectCsvFile(File file) async {
    if (!file.existsSync()) {
      throw ArgumentError('Input CSV file does not exist: ${file.path}');
    }

    final rawBytes = await file.readAsBytes();
    String content;
    try {
      content = utf8.decode(rawBytes);
    } catch (_) {
      content = latin1.decode(rawBytes);
    }

    final delimiter = _detectCsvDelimiter(content);
    final rows = _parseCsv(content, delimiter);

    if (rows.isEmpty) {
      throw FormatException('CSV file is empty or contains no parseable data.');
    }

    final headers = rows.first;
    final preview = rows.skip(1).take(5).toList();

    return CsvInspectionResult(
      delimiter: delimiter,
      totalRows: rows.length,
      totalColumns: headers.length,
      headers: headers,
      previewRows: preview,
    );
  }

  /// Converts CSV / TSV spreadsheets into structured paginated PDF tables.
  static Future<LocalPdfResult> convertCsvToPdf({
    required File file,
    String? explicitDelimiter,
    bool hasHeaderRow = true,
    DocumentOrientationPreset? orientation,
    DocumentPageSizePreset pageSize = DocumentPageSizePreset.a4,
    double margin = 30.0,
    String? outputTitle,
    Function(double progress, String step)? onProgress,
  }) async {
    if (!file.existsSync()) {
      throw ArgumentError('Input CSV file does not exist: ${file.path}');
    }

    onProgress?.call(0.1, 'Parsing CSV records...');
    final rawBytes = await file.readAsBytes();
    String content;
    try {
      content = utf8.decode(rawBytes).replaceFirst('\uFEFF', '');
    } catch (_) {
      content = latin1.decode(rawBytes);
    }

    final delimiter = explicitDelimiter ?? _detectCsvDelimiter(content);
    final rows = _parseCsv(content, delimiter);

    if (rows.isEmpty) {
      throw FormatException('CSV file has no data.');
    }

    final columnCount = rows.map((r) => r.length).reduce(max);
    // Auto-select landscape orientation for wide tables (> 5 columns)
    final isLandscape = orientation != null
        ? orientation == DocumentOrientationPreset.landscape
        : columnCount > 5;

    onProgress?.call(0.3, 'Configuring PDF table grid (${rows.length} rows, $columnCount columns)...');
    await UnicodePdfFontHelper.ensureLoaded();
    final hasNonAscii = content.runes.any((r) => r > 127);
    final cellFontSize = columnCount > 8 ? 8.0 : 9.0;
    final sf.PdfFont baseFont = (hasNonAscii && UnicodePdfFontHelper.hasUnicodeFonts)
        ? UnicodePdfFontHelper.selectFont(text: content, size: cellFontSize)
        : sf.PdfStandardFont(sf.PdfFontFamily.helvetica, cellFontSize);
    final sf.PdfFont headerFont = (hasNonAscii && UnicodePdfFontHelper.hasUnicodeFonts)
        ? UnicodePdfFontHelper.selectFont(text: content, size: cellFontSize)
        : sf.PdfStandardFont(sf.PdfFontFamily.helvetica, cellFontSize, style: sf.PdfFontStyle.bold);

    final pdfDoc = sf.PdfDocument();
    pdfDoc.pageSettings.margins.all = margin;
    pdfDoc.pageSettings.orientation = isLandscape
        ? sf.PdfPageOrientation.landscape
        : sf.PdfPageOrientation.portrait;
    pdfDoc.pageSettings.size = pageSize == DocumentPageSizePreset.letter
        ? sf.PdfPageSize.letter
        : sf.PdfPageSize.a4;

    final page = pdfDoc.pages.add();
    final availWidth = page.getClientSize().width;

    final grid = sf.PdfGrid();
    grid.columns.add(count: columnCount);
    grid.repeatHeader = true;

    // Automatic proportional column sizing based on sampled max cell length
    final colWeights = List<double>.filled(columnCount, 6.0);
    final sampleRows = rows.length > 100 ? rows.sublist(0, 100) : rows;
    for (final row in sampleRows) {
      for (int c = 0; c < columnCount && c < row.length; c++) {
        final len = row[c].trim().length.clamp(3, 40).toDouble();
        if (len > colWeights[c]) colWeights[c] = len;
      }
    }
    final totalWeight = colWeights.reduce((a, b) => a + b);
    for (int c = 0; c < columnCount; c++) {
      grid.columns[c].width = (availWidth * (colWeights[c] / totalWeight)).clamp(32.0, availWidth);
    }

    // Apply clean VertexAI green styling
    grid.style = sf.PdfGridStyle(
      cellPadding: sf.PdfPaddings(left: 5, right: 5, top: 4, bottom: 4),
      font: baseFont,
    );

    int startRow = 0;
    if (hasHeaderRow && rows.isNotEmpty) {
      grid.headers.add(1);
      final headerRow = grid.headers[0];
      final headerData = rows[0];

      for (int c = 0; c < columnCount; c++) {
        final val = c < headerData.length ? headerData[c] : '';
        headerRow.cells[c].value = val;
        headerRow.cells[c].style.backgroundBrush = sf.PdfSolidBrush(sf.PdfColor(22, 163, 74)); // VertexAI Green
        headerRow.cells[c].style.textBrush = sf.PdfSolidBrush(sf.PdfColor(255, 255, 255));
        headerRow.cells[c].style.font = headerFont;
      }
      startRow = 1;
    }

    onProgress?.call(0.6, 'Populating table cells and alternating row styles...');
    for (int r = startRow; r < rows.length; r++) {
      if (r % 250 == 0 && r > startRow) {
        await Future<void>.delayed(Duration.zero);
      }
      final rowData = rows[r];
      final gridRow = grid.rows.add();
      final isEven = (r - startRow) % 2 == 1;

      for (int c = 0; c < columnCount; c++) {
        final val = c < rowData.length ? rowData[c] : '';
        gridRow.cells[c].value = val;
        if (isEven) {
          gridRow.cells[c].style.backgroundBrush = sf.PdfSolidBrush(sf.PdfColor(242, 249, 244));
        }
      }
    }

    onProgress?.call(0.8, 'Drawing multi-page table to PDF canvas...');
    grid.draw(
      page: page,
      bounds: Rect.fromLTWH(0, 0, page.getClientSize().width, page.getClientSize().height),
      format: sf.PdfLayoutFormat(
        layoutType: sf.PdfLayoutType.paginate,
        breakType: sf.PdfLayoutBreakType.fitPage,
      ),
    );

    final totalPages = pdfDoc.pages.count;
    onProgress?.call(0.9, 'Saving CSV PDF to Local Vault...');

    final outBytes = await pdfDoc.save();
    pdfDoc.dispose();

    final baseName = outputTitle?.trim().isNotEmpty == true
        ? outputTitle!.trim()
        : '${file.path.split(RegExp(r"[\\/]")).last.replaceAll(".csv", "")}_table';

    final vaultDir = await LocalPdfService.getLocalVaultDirectory();
    final outFile = File('${vaultDir.path}/$baseName.pdf');
    await outFile.writeAsBytes(outBytes, flush: true);

    final docModel = DocumentModel(
      id: 'doc_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(9999)}',
      title: baseName,
      fileName: '$baseName.pdf',
      mimeType: 'application/pdf',
      fileSizeBytes: outBytes.length,
      storagePath: outFile.path,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      syncStatus: SyncStatus.localOnly,
    );

    onProgress?.call(1.0, 'CSV to PDF conversion complete!');
    return LocalPdfResult(
      document: docModel,
      pageCount: totalPages,
      sizeBytes: outBytes.length,
    );
  }

  /// Detects delimiter among comma, semicolon, tab, and pipe
  static String _detectCsvDelimiter(String content) {
    final firstLines = content.split(RegExp(r'\r?\n')).take(5).join('\n');
    final candidates = [',', ';', '\t', '|'];
    String best = ',';
    int maxCount = -1;

    for (final d in candidates) {
      final count = d.allMatches(firstLines).length;
      if (count > maxCount) {
        maxCount = count;
        best = d;
      }
    }
    return best;
  }

  /// RFC 4180 compliant CSV parser with quote escaping support
  static List<List<String>> _parseCsv(String csv, String delimiter) {
    final rows = <List<String>>[];
    final currentField = StringBuffer();
    final currentRow = <String>[];
    bool inQuotes = false;
    int i = 0;

    while (i < csv.length) {
      final ch = csv[i];

      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < csv.length && csv[i + 1] == '"') {
            currentField.write('"');
            i += 2;
          } else {
            inQuotes = false;
            i++;
          }
        } else {
          currentField.write(ch);
          i++;
        }
      } else {
        if (ch == '"') {
          inQuotes = true;
          i++;
        } else if (csv.startsWith(delimiter, i)) {
          currentRow.add(currentField.toString().trim());
          currentField.clear();
          i += delimiter.length;
        } else if (ch == '\r') {
          if (i + 1 < csv.length && csv[i + 1] == '\n') i++;
          currentRow.add(currentField.toString().trim());
          currentField.clear();
          if (currentRow.any((c) => c.isNotEmpty)) {
            rows.add(List.from(currentRow));
          }
          currentRow.clear();
          i++;
        } else if (ch == '\n') {
          currentRow.add(currentField.toString().trim());
          currentField.clear();
          if (currentRow.any((c) => c.isNotEmpty)) {
            rows.add(List.from(currentRow));
          }
          currentRow.clear();
          i++;
        } else {
          currentField.write(ch);
          i++;
        }
      }
    }

    if (currentField.isNotEmpty || currentRow.isNotEmpty) {
      currentRow.add(currentField.toString().trim());
      if (currentRow.any((c) => c.isNotEmpty)) {
        rows.add(List.from(currentRow));
      }
    }

    return rows;
  }

  // --------------------------------------------------------------------------
  // 65. PAGES TO PDF
  // --------------------------------------------------------------------------

  /// Converts Apple Pages documents (.pages) to PDF.
  /// Uses embedded Apple QuickLook vector preview when present in modern Pages archives,
  /// with clear reporting of unsupported legacy formats without false claims.
  static Future<LocalPdfResult> convertPagesToPdf({
    required File file,
    String? outputTitle,
    String? pageRange,
    String quality = 'high',
    Function(double progress, String step)? onProgress,
  }) async {
    if (!file.existsSync()) {
      throw ArgumentError('Input Pages file does not exist: ${file.path}');
    }

    onProgress?.call(0.1, 'Inspecting Apple Pages package structure...');
    final rawBytes = await file.readAsBytes();

    if (!_isZipArchive(rawBytes)) {
      throw FormatException(
        'Unsupported Pages format. Only Pages 2013+ packages containing QuickLook previews '
        'are supported. Legacy pre-2013 binary Pages documents cannot be parsed on-device.',
      );
    }

    final archive = ZipDecoder().decodeBytes(rawBytes);

    // Look for QuickLook/Preview.pdf (genuine vector PDF generated by Pages)
    onProgress?.call(0.3, 'Searching for Apple QuickLook vector preview...');
    ArchiveFile? previewFile;
    for (final f in archive.files) {
      final lower = f.name.toLowerCase();
      if (lower == 'quicklook/preview.pdf' || lower.endsWith('/preview.pdf')) {
        previewFile = f;
        break;
      }
    }

    Uint8List? pdfBytes;

    if (previewFile != null && (previewFile.content as List<int>).isNotEmpty) {
      pdfBytes = Uint8List.fromList(previewFile.content as List<int>);
    } else {
      // Look for QuickLook/Thumbnail.jpg or preview.jpg fallback
      onProgress?.call(0.5, 'Searching for embedded high-resolution page previews...');
      final imagePreviews = archive.files.where((f) {
        final lower = f.name.toLowerCase();
        return f.isFile &&
            (lower.contains('preview') || lower.contains('thumbnail')) &&
            (lower.endsWith('.jpg') || lower.endsWith('.jpeg') || lower.endsWith('.png'));
      }).toList()
        ..sort((a, b) => b.size.compareTo(a.size));

      if (imagePreviews.isNotEmpty) {
        final imgBytes = Uint8List.fromList(imagePreviews.first.content as List<int>);
        final doc = sf.PdfDocument();
        final page = doc.pages.add();
        final bitmap = sf.PdfBitmap(imgBytes);
        final clientSize = page.getClientSize();
        page.graphics.drawImage(
          bitmap,
          Rect.fromLTWH(0, 0, clientSize.width, clientSize.height),
        );
        pdfBytes = Uint8List.fromList(await doc.save());
        doc.dispose();
      }
    }

    if (pdfBytes == null || pdfBytes.isEmpty) {
      throw FormatException(
        'Apple Pages document does not contain an embedded QuickLook preview or readable vector stream. '
        'In Apple Pages, ensure "Include Preview in Document" is enabled when saving.',
      );
    }

    onProgress?.call(0.85, 'Validating output Pages PDF...');
    final testDoc = sf.PdfDocument(inputBytes: pdfBytes);
    int totalPages = testDoc.pages.count;

    if (pageRange != null && pageRange.trim().isNotEmpty && totalPages > 1) {
      final keepPages = PageRangeParser.parse(pageRange.trim(), totalPages).toList()..sort();
      if (keepPages.isNotEmpty && keepPages.length < totalPages) {
        final trimmedDoc = sf.PdfDocument();
        trimmedDoc.pageSettings.margins.all = 0;
        for (final pNum in keepPages) {
          final srcPage = testDoc.pages[pNum - 1];
          final sec = trimmedDoc.sections!.add();
          sec.pageSettings.size = srcPage.size;
          sec.pageSettings.margins.all = 0;
          final outPage = sec.pages.add();
          outPage.graphics.drawPdfTemplate(srcPage.createTemplate(), Offset.zero, srcPage.size);
        }
        pdfBytes = Uint8List.fromList(await trimmedDoc.save());
        trimmedDoc.dispose();
        totalPages = keepPages.length;
      }
    }
    testDoc.dispose();

    final baseName = outputTitle?.trim().isNotEmpty == true
        ? outputTitle!.trim()
        : '${file.path.split(RegExp(r"[\\/]")).last.replaceAll(".pages", "")}_converted';

    final vaultDir = await LocalPdfService.getLocalVaultDirectory();
    final outFile = File('${vaultDir.path}/$baseName.pdf');
    await outFile.writeAsBytes(pdfBytes, flush: true);

    final docModel = DocumentModel(
      id: 'doc_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(9999)}',
      title: baseName,
      fileName: '$baseName.pdf',
      mimeType: 'application/pdf',
      fileSizeBytes: pdfBytes.length,
      storagePath: outFile.path,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      syncStatus: SyncStatus.localOnly,
    );

    onProgress?.call(1.0, 'Pages to PDF conversion complete!');
    return LocalPdfResult(
      document: docModel,
      pageCount: totalPages,
      sizeBytes: pdfBytes.length,
    );
  }

  // --------------------------------------------------------------------------
  // 66. ODT TO PDF
  // --------------------------------------------------------------------------

  /// Converts OpenDocument Text (.odt) files to PDF preserving headings, paragraphs, and tables.
  static Future<LocalPdfResult> convertOdtToPdf({
    required File file,
    DocumentPageSizePreset pageSize = DocumentPageSizePreset.a4,
    double margin = 40.0,
    String? outputTitle,
    Function(double progress, String step)? onProgress,
  }) async {
    if (!file.existsSync()) {
      throw ArgumentError('Input ODT file does not exist: ${file.path}');
    }

    onProgress?.call(0.1, 'Validating OpenDocument Text container...');
    final rawBytes = await file.readAsBytes();
    if (!_isZipArchive(rawBytes)) {
      throw FormatException('File is not a valid OpenDocument ZIP archive.');
    }

    final archive = ZipDecoder().decodeBytes(rawBytes);

    // Validate mimetype
    ArchiveFile? mimeFile;
    for (final f in archive.files) {
      if (f.name == 'mimetype') {
        mimeFile = f;
        break;
      }
    }
    if (mimeFile != null) {
      final mimeStr = utf8.decode(mimeFile.content as List<int>).trim();
      if (!mimeStr.contains('opendocument.text')) {
        debugPrint('Warning: ODT mimetype mismatch: $mimeStr');
      }
    }

    // Locate content.xml
    onProgress?.call(0.3, 'Parsing ODT content.xml markup...');
    final contentFile = archive.files.firstWhere(
      (f) => f.name == 'content.xml',
      orElse: () => throw FormatException('ODT archive is missing content.xml.'),
    );

    final contentXml = utf8.decode(contentFile.content as List<int>, allowMalformed: true);
    final doc = xml.XmlDocument.parse(contentXml);

    await UnicodePdfFontHelper.ensureLoaded();

    // Index embedded images inside the ODT package (e.g. Pictures/img1.png)
    final archiveImages = <String, Uint8List>{};
    for (final entry in archive.files) {
      if (entry.isFile && entry.name.startsWith('Pictures/')) {
        try {
          archiveImages[entry.name] = Uint8List.fromList(entry.content as List<int>);
        } catch (_) {}
      }
    }

    onProgress?.call(0.6, 'Constructing paginated ODT PDF...');
    final pdfDoc = sf.PdfDocument();
    pdfDoc.pageSettings.margins.all = margin;
    pdfDoc.pageSettings.size = pageSize == DocumentPageSizePreset.letter
        ? sf.PdfPageSize.letter
        : sf.PdfPageSize.a4;

    sf.PdfPage page = pdfDoc.pages.add();
    var clientSize = page.getClientSize();
    double y = 0;
    bool hasContent = false;

    void ensureSpace(double needed) {
      if (y + needed > clientSize.height) {
        page = pdfDoc.pages.add();
        clientSize = page.getClientSize();
        y = 0;
      }
    }

    void drawParagraph(String text, {double size = 11, bool bold = false, double spacingAfter = 8}) {
      if (text.trim().isEmpty) return;
      hasContent = true;
      final font = UnicodePdfFontHelper.selectFont(text: text, size: size, bold: bold);
      final element = sf.PdfTextElement(
        text: text,
        font: font,
        format: sf.PdfStringFormat(
          lineSpacing: 1.25,
          wordWrap: sf.PdfWordWrapType.word,
        ),
      );
      if (y > clientSize.height - 24) {
        page = pdfDoc.pages.add();
        clientSize = page.getClientSize();
        y = 0;
      }
      final res = element.draw(
        page: page,
        bounds: Rect.fromLTWH(0, y, clientSize.width, clientSize.height - y),
        format: sf.PdfLayoutFormat(
          layoutType: sf.PdfLayoutType.paginate,
          breakType: sf.PdfLayoutBreakType.fitPage,
        ),
      );
      if (res != null) {
        page = res.page;
        clientSize = page.getClientSize();
        y = res.bounds.bottom + spacingAfter;
      } else {
        y += size * 1.5 + spacingAfter;
      }
    }

    void drawOdtTable(xml.XmlElement tableEl) {
      final rows = <List<String>>[];
      for (final rowEl in tableEl.findElements('table:table-row')) {
        final cells = <String>[];
        for (final cellEl in rowEl.findElements('table:table-cell')) {
          final cellText = cellEl.descendants
              .whereType<xml.XmlElement>()
              .where((e) => e.name.local == 'p' || e.name.local == 'h')
              .map((e) => e.innerText.trim())
              .where((t) => t.isNotEmpty)
              .join('\n');
          cells.add(cellText);
        }
        if (cells.isNotEmpty) rows.add(cells);
      }
      if (rows.isEmpty) return;
      final colCount = rows.map((r) => r.length).reduce(max);
      if (colCount == 0) return;

      hasContent = true;
      ensureSpace(40);
      final grid = sf.PdfGrid();
      grid.columns.add(count: colCount);
      final allText = rows.expand((r) => r).join(' ');
      final cellFont = UnicodePdfFontHelper.selectFont(text: allText, size: colCount > 5 ? 8.5 : 9.5);
      grid.style = sf.PdfGridStyle(
        cellPadding: sf.PdfPaddings(left: 5, right: 5, top: 4, bottom: 4),
        font: cellFont,
      );
      for (int r = 0; r < rows.length; r++) {
        final gridRow = grid.rows.add();
        for (int c = 0; c < colCount; c++) {
          gridRow.cells[c].value = c < rows[r].length ? rows[r][c] : '';
          if (r == 0) {
            gridRow.cells[c].style.backgroundBrush = sf.PdfSolidBrush(sf.PdfColor(232, 245, 238));
            gridRow.cells[c].style.font = UnicodePdfFontHelper.selectFont(
              text: gridRow.cells[c].value.toString(),
              size: colCount > 5 ? 8.5 : 9.5,
              bold: true,
            );
          }
        }
      }
      final res = grid.draw(
        page: page,
        bounds: Rect.fromLTWH(0, y, clientSize.width, clientSize.height - y),
        format: sf.PdfLayoutFormat(
          layoutType: sf.PdfLayoutType.paginate,
          breakType: sf.PdfLayoutBreakType.fitPage,
        ),
      );
      if (res != null) {
        page = res.page;
        clientSize = page.getClientSize();
        y = res.bounds.bottom + 10;
      }
    }

    void drawInlineImages(xml.XmlElement el) {
      for (final imgEl in el.descendants.whereType<xml.XmlElement>().where((e) => e.name.local == 'image')) {
        final href = imgEl.getAttribute('xlink:href') ?? imgEl.getAttribute('href') ?? '';
        final rawImg = archiveImages[href];
        if (rawImg == null || rawImg.isEmpty) continue;
        try {
          final bitmap = sf.PdfBitmap(rawImg);
          if (bitmap.width <= 0 || bitmap.height <= 0) continue;
          final maxW = clientSize.width * 0.85;
          final aspect = bitmap.height / bitmap.width;
          double drawW = min(maxW, bitmap.width.toDouble());
          double drawH = drawW * aspect;
          if (drawH > clientSize.height * 0.55) {
            drawH = clientSize.height * 0.55;
            drawW = drawH / aspect;
          }
          ensureSpace(drawH + 8);
          page.graphics.drawImage(bitmap, Rect.fromLTWH(0, y, drawW, drawH));
          y += drawH + 8;
          hasContent = true;
        } catch (_) {}
      }
    }

    final officeText = doc.findAllElements('office:text').firstOrNull;
    if (officeText != null) {
      for (final child in officeText.children.whereType<xml.XmlElement>()) {
        final local = child.name.local;
        if (local == 'h') {
          final level = int.tryParse(child.getAttribute('text:outline-level') ?? '1') ?? 1;
          final size = level == 1 ? 16.0 : (level == 2 ? 13.5 : 12.0);
          drawParagraph(child.innerText.trim(), size: size, bold: true, spacingAfter: 10);
          drawInlineImages(child);
        } else if (local == 'p') {
          drawParagraph(child.innerText.trim(), size: 11, bold: false, spacingAfter: 8);
          drawInlineImages(child);
        } else if (local == 'list') {
          for (final item in child.descendants.whereType<xml.XmlElement>().where((e) => e.name.local == 'p')) {
            final t = item.innerText.trim();
            if (t.isNotEmpty) {
              drawParagraph('• $t', size: 11, bold: false, spacingAfter: 5);
            }
          }
        } else if (local == 'table') {
          drawOdtTable(child);
        } else {
          drawInlineImages(child);
        }
      }
    } else {
      for (final node in doc.descendants.whereType<xml.XmlElement>()) {
        if (node.name.local == 'h') {
          drawParagraph(node.innerText.trim(), size: 15, bold: true, spacingAfter: 10);
        } else if (node.name.local == 'p') {
          drawParagraph(node.innerText.trim(), size: 11, bold: false, spacingAfter: 8);
        }
      }
    }

    if (!hasContent) {
      pdfDoc.dispose();
      throw FormatException('OpenDocument Text document contains no readable content.');
    }

    final totalPages = pdfDoc.pages.count;
    onProgress?.call(0.9, 'Saving ODT PDF to Local Vault...');

    final outBytes = await pdfDoc.save();
    pdfDoc.dispose();

    final baseName = outputTitle?.trim().isNotEmpty == true
        ? outputTitle!.trim()
        : '${file.path.split(RegExp(r"[\\/]")).last.replaceAll(".odt", "")}_converted';

    final vaultDir = await LocalPdfService.getLocalVaultDirectory();
    final outFile = File('${vaultDir.path}/$baseName.pdf');
    await outFile.writeAsBytes(outBytes, flush: true);

    final docModel = DocumentModel(
      id: 'doc_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(9999)}',
      title: baseName,
      fileName: '$baseName.pdf',
      mimeType: 'application/pdf',
      fileSizeBytes: outBytes.length,
      storagePath: outFile.path,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      syncStatus: SyncStatus.localOnly,
    );

    onProgress?.call(1.0, 'ODT to PDF conversion complete!');
    return LocalPdfResult(
      document: docModel,
      pageCount: totalPages,
      sizeBytes: outBytes.length,
    );
  }

  // --------------------------------------------------------------------------
  // 67. ODS TO PDF
  // --------------------------------------------------------------------------

  /// Inspects ODS spreadsheet and returns list of sheet names and metrics
  static Future<List<OdsSheetInfo>> inspectOdsFile(File file) async {
    if (!file.existsSync()) {
      throw ArgumentError('Input ODS file does not exist: ${file.path}');
    }

    final rawBytes = await file.readAsBytes();
    if (!_isZipArchive(rawBytes)) {
      throw FormatException('File is not a valid OpenDocument Spreadsheet ZIP archive.');
    }

    final archive = ZipDecoder().decodeBytes(rawBytes);
    final contentFile = archive.files.firstWhere(
      (f) => f.name == 'content.xml',
      orElse: () => throw FormatException('ODS archive is missing content.xml.'),
    );

    final contentXml = utf8.decode(contentFile.content as List<int>);
    final doc = xml.XmlDocument.parse(contentXml);

    final sheets = <OdsSheetInfo>[];
    for (final table in doc.findAllElements('table:table')) {
      final name = table.getAttribute('table:name') ?? 'Sheet ${sheets.length + 1}';
      final rows = table.findAllElements('table:table-row').length;
      sheets.add(OdsSheetInfo(name: name, rowCount: rows, columnCount: 0));
    }

    return sheets;
  }

  /// Converts OpenDocument Spreadsheet (.ods) files to PDF tables with multi-sheet support.
  static Future<LocalPdfResult> convertOdsToPdf({
    required File file,
    String? selectedSheetName, // null means all sheets
    DocumentOrientationPreset orientation = DocumentOrientationPreset.landscape,
    DocumentPageSizePreset pageSize = DocumentPageSizePreset.a4,
    double margin = 30.0,
    String? outputTitle,
    Function(double progress, String step)? onProgress,
  }) async {
    if (!file.existsSync()) {
      throw ArgumentError('Input ODS file does not exist: ${file.path}');
    }

    onProgress?.call(0.1, 'Validating OpenDocument Spreadsheet archive...');
    final rawBytes = await file.readAsBytes();
    if (!_isZipArchive(rawBytes)) {
      throw FormatException('File is not a valid OpenDocument Spreadsheet ZIP archive.');
    }

    final archive = ZipDecoder().decodeBytes(rawBytes);
    final contentFile = archive.files.firstWhere(
      (f) => f.name == 'content.xml',
      orElse: () => throw FormatException('ODS archive is missing content.xml.'),
    );

    onProgress?.call(0.3, 'Extracting spreadsheet tables and cell values...');
    final contentXml = utf8.decode(contentFile.content as List<int>, allowMalformed: true);
    final doc = xml.XmlDocument.parse(contentXml);

    await UnicodePdfFontHelper.ensureLoaded();

    final tables = doc.findAllElements('table:table').toList();
    if (tables.isEmpty) {
      throw FormatException('ODS document contains no spreadsheet tables.');
    }

    final pdfDoc = sf.PdfDocument();
    pdfDoc.pageSettings.margins.all = margin;
    pdfDoc.pageSettings.orientation = orientation == DocumentOrientationPreset.landscape
        ? sf.PdfPageOrientation.landscape
        : sf.PdfPageOrientation.portrait;
    pdfDoc.pageSettings.size = pageSize == DocumentPageSizePreset.letter
        ? sf.PdfPageSize.letter
        : sf.PdfPageSize.a4;

    int processedSheets = 0;

    for (final table in tables) {
      final sheetName = table.getAttribute('table:name') ?? 'Sheet';
      if (selectedSheetName != null && selectedSheetName.isNotEmpty && sheetName != selectedSheetName) {
        continue;
      }

      onProgress?.call(0.5, 'Building PDF grid for "$sheetName"...');
      final rows = <List<String>>[];

      for (final rowElem in table.findAllElements('table:table-row')) {
        final rowRepeatStr = rowElem.getAttribute('table:number-rows-repeated');
        final rowRepeat = min((rowRepeatStr != null ? int.tryParse(rowRepeatStr) : 1) ?? 1, 50);

        final rowData = <String>[];
        for (final cellElem in rowElem.findAllElements('table:table-cell')) {
          final repeatStr = cellElem.getAttribute('table:number-columns-repeated');
          final repeatCount = (repeatStr != null ? int.tryParse(repeatStr) : 1) ?? 1;

          final textBuffer = StringBuffer();
          for (final p in cellElem.findAllElements('text:p')) {
            if (textBuffer.isNotEmpty) textBuffer.write('\n');
            textBuffer.write(p.innerText);
          }
          String val = textBuffer.toString().trim();
          if (val.isEmpty) {
            val = cellElem.getAttribute('office:value') ??
                cellElem.getAttribute('office:date-value') ??
                cellElem.getAttribute('office:string-value') ??
                '';
          }

          // Skip trailing empty repeated columns (e.g. 1024-col template padding)
          final effectiveRepeat = val.isEmpty ? min(repeatCount, 8) : min(repeatCount, 50);
          for (int rep = 0; rep < effectiveRepeat; rep++) {
            rowData.add(val);
          }
        }

        // Trim trailing empty cells
        while (rowData.isNotEmpty && rowData.last.isEmpty) {
          rowData.removeLast();
        }

        // Only add non-empty rows
        if (rowData.any((c) => c.isNotEmpty)) {
          for (int rr = 0; rr < rowRepeat; rr++) {
            rows.add(List<String>.from(rowData));
          }
        }
      }

      if (rows.isEmpty) continue;

      final columnCount = rows.map((r) => r.length).reduce(max);
      if (columnCount == 0) continue;

      final allSheetText = '$sheetName ${rows.take(30).expand((r) => r).join(' ')}';
      const maxColsPerSlice = 10;
      for (int colStart = 0; colStart < columnCount; colStart += maxColsPerSlice) {
        final colEnd = min(colStart + maxColsPerSlice, columnCount);
        final sliceColCount = colEnd - colStart;
        final fontSize = sliceColCount > 7 ? 8.0 : 9.0;

        final grid = sf.PdfGrid();
        grid.columns.add(count: sliceColCount);
        grid.style = sf.PdfGridStyle(
          cellPadding: sf.PdfPaddings(left: 5, right: 5, top: 4, bottom: 4),
          font: UnicodePdfFontHelper.selectFont(text: allSheetText, size: fontSize),
        );

        // Add Header Row
        grid.headers.add(1);
        final headerRow = grid.headers[0];
        final firstRow = rows[0];

        for (int c = 0; c < sliceColCount; c++) {
          final srcIdx = colStart + c;
          final val = srcIdx < firstRow.length ? firstRow[srcIdx] : '';
          headerRow.cells[c].value = val;
          headerRow.cells[c].style.backgroundBrush = sf.PdfSolidBrush(sf.PdfColor(0, 143, 69));
          headerRow.cells[c].style.textBrush = sf.PdfSolidBrush(sf.PdfColor(255, 255, 255));
          headerRow.cells[c].style.font = UnicodePdfFontHelper.selectFont(
            text: val,
            size: fontSize,
            bold: true,
          );
        }

        // Populate data rows
        for (int r = 1; r < rows.length; r++) {
          final rowData = rows[r];
          final gridRow = grid.rows.add();
          final isEven = r % 2 == 1;

          for (int c = 0; c < sliceColCount; c++) {
            final srcIdx = colStart + c;
            final val = srcIdx < rowData.length ? rowData[srcIdx] : '';
            gridRow.cells[c].value = val;
            if (val.isNotEmpty) {
              gridRow.cells[c].style.font = UnicodePdfFontHelper.selectFont(text: val, size: fontSize);
            }
            if (isEven) {
              gridRow.cells[c].style.backgroundBrush = sf.PdfSolidBrush(sf.PdfColor(244, 249, 246));
            }
          }
        }

        final page = pdfDoc.pages.add();
        final clientSize = page.getClientSize();
        final sliceTitle = columnCount > maxColsPerSlice
            ? '$sheetName (Cols ${colStart + 1}–$colEnd)'
            : sheetName;

        page.graphics.drawString(
          sliceTitle,
          UnicodePdfFontHelper.selectFont(text: sliceTitle, size: 12, bold: true),
          brush: sf.PdfSolidBrush(sf.PdfColor(20, 35, 26)),
          bounds: Rect.fromLTWH(0, 0, clientSize.width, 20),
        );

        grid.draw(
          page: page,
          bounds: Rect.fromLTWH(0, 24, clientSize.width, clientSize.height - 24),
          format: sf.PdfLayoutFormat(
            layoutType: sf.PdfLayoutType.paginate,
            breakType: sf.PdfLayoutBreakType.fitPage,
          ),
        );
      }

      processedSheets++;
    }

    final totalPages = pdfDoc.pages.count;
    if (totalPages == 0 || processedSheets == 0) {
      pdfDoc.dispose();
      throw StateError('ODS conversion found no printable tabular data.');
    }

    onProgress?.call(0.9, 'Saving ODS PDF to Local Vault...');
    final outBytes = await pdfDoc.save();
    pdfDoc.dispose();

    final baseName = outputTitle?.trim().isNotEmpty == true
        ? outputTitle!.trim()
        : '${file.path.split(RegExp(r"[\\/]")).last.replaceAll(".ods", "")}_converted';

    final vaultDir = await LocalPdfService.getLocalVaultDirectory();
    final outFile = File('${vaultDir.path}/$baseName.pdf');
    await outFile.writeAsBytes(outBytes, flush: true);

    final docModel = DocumentModel(
      id: 'doc_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(9999)}',
      title: baseName,
      fileName: '$baseName.pdf',
      mimeType: 'application/pdf',
      fileSizeBytes: outBytes.length,
      storagePath: outFile.path,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      syncStatus: SyncStatus.localOnly,
    );

    onProgress?.call(1.0, 'ODS to PDF conversion complete!');
    return LocalPdfResult(
      document: docModel,
      pageCount: totalPages,
      sizeBytes: outBytes.length,
    );
  }

  // --------------------------------------------------------------------------
  // 67. ODP TO PDF
  // --------------------------------------------------------------------------

  /// Converts OpenDocument Presentation (.odp) files to landscape PDF slides,
  /// extracting slide titles, bullet/paragraph text, and speaker notes.
  static Future<LocalPdfResult> convertOdpToPdf({
    required File file,
    DocumentPageSizePreset pageSize = DocumentPageSizePreset.a4,
    double margin = 36.0,
    String? outputTitle,
    Function(double progress, String step)? onProgress,
  }) async {
    if (!file.existsSync()) {
      throw ArgumentError('Input ODP file does not exist: ${file.path}');
    }

    onProgress?.call(0.1, 'Validating OpenDocument Presentation archive...');
    final rawBytes = await file.readAsBytes();
    if (!_isZipArchive(rawBytes)) {
      throw FormatException('File is not a valid OpenDocument Presentation ZIP archive.');
    }

    final archive = ZipDecoder().decodeBytes(rawBytes);

    ArchiveFile? mimeFile;
    for (final f in archive.files) {
      if (f.name == 'mimetype') {
        mimeFile = f;
        break;
      }
    }
    if (mimeFile != null) {
      final mime = utf8.decode(mimeFile.content as List<int>, allowMalformed: true).trim();
      if (mime.isNotEmpty && !mime.contains('presentation') && !mime.contains('opendocument')) {
        throw FormatException('Archive mimetype "$mime" is not an OpenDocument Presentation.');
      }
    }

    final contentFile = archive.files.firstWhere(
      (f) => f.name == 'content.xml',
      orElse: () => throw FormatException('ODP archive is missing content.xml.'),
    );

    onProgress?.call(0.3, 'Parsing ODP slide deck XML...');
    final xmlStr = utf8.decode(contentFile.content as List<int>, allowMalformed: true);
    final xmlDoc = xml.XmlDocument.parse(xmlStr);

    await UnicodePdfFontHelper.ensureLoaded();

    // Index embedded images inside ODP archive (e.g. Pictures/slide1.png)
    final archiveImages = <String, Uint8List>{};
    for (final entry in archive.files) {
      if (entry.isFile && entry.name.startsWith('Pictures/')) {
        try {
          archiveImages[entry.name] = Uint8List.fromList(entry.content as List<int>);
        } catch (_) {}
      }
    }

    final slideElements = xmlDoc
        .descendants
        .whereType<xml.XmlElement>()
        .where((e) => e.name.local == 'page' && e.name.prefix == 'draw')
        .toList();

    if (slideElements.isEmpty) {
      throw FormatException('No presentation slides (<draw:page>) found in ODP file.');
    }

    final pdfDoc = sf.PdfDocument();
    pdfDoc.pageSettings.orientation = sf.PdfPageOrientation.landscape;
    pdfDoc.pageSettings.size = pageSize == DocumentPageSizePreset.letter
        ? sf.PdfPageSize.letter
        : pageSize == DocumentPageSizePreset.legal
            ? sf.PdfPageSize.legal
            : sf.PdfPageSize.a4;
    pdfDoc.pageSettings.margins.all = margin;

    final titleBrush = sf.PdfSolidBrush(sf.PdfColor(17, 24, 39));
    final bodyBrush = sf.PdfSolidBrush(sf.PdfColor(55, 65, 81));
    final mutedBrush = sf.PdfSolidBrush(sf.PdfColor(107, 114, 128));

    int renderedSlides = 0;
    for (int i = 0; i < slideElements.length; i++) {
      onProgress?.call(
        0.35 + (0.55 * (i / slideElements.length)),
        'Rendering slide ${i + 1} of ${slideElements.length}...',
      );
      final slide = slideElements[i];
      final slideName = slide.getAttribute('name', namespace: '*') ??
          slide.getAttribute('draw:name') ??
          'Slide ${i + 1}';

      // Extract paragraphs/headings inside slide frames, excluding speaker notes
      final lines = <String>[];
      final slideImageHrefs = <String>[];
      void collectSlideContent(xml.XmlElement el) {
        if (el.name.local == 'notes') return;
        if (el.name.local == 'p' || el.name.local == 'h') {
          final text = el.innerText.replaceAll(RegExp(r'\s+'), ' ').trim();
          if (text.isNotEmpty) lines.add(text);
          return;
        }
        if (el.name.local == 'image') {
          final href = el.getAttribute('xlink:href') ?? el.getAttribute('href') ?? '';
          if (href.isNotEmpty) slideImageHrefs.add(href);
        }
        for (final child in el.children.whereType<xml.XmlElement>()) {
          collectSlideContent(child);
        }
      }
      collectSlideContent(slide);

      final page = pdfDoc.pages.add();
      final pageSizePx = page.getClientSize();
      double y = 0;

      final headerTitle = lines.isNotEmpty ? lines.first : slideName;
      final titleFont = UnicodePdfFontHelper.selectFont(text: headerTitle, size: 18, bold: true);
      final titleLayout = sf.PdfTextElement(
        text: headerTitle,
        font: titleFont,
        brush: titleBrush,
      ).draw(
        page: page,
        bounds: Rect.fromLTWH(0, y, pageSizePx.width, 52),
      );
      y = (titleLayout?.bounds.bottom ?? 28) + 14;

      final textWidth = slideImageHrefs.isNotEmpty ? pageSizePx.width * 0.56 : pageSizePx.width;
      final bodyLines = lines.length > 1 ? lines.sublist(1) : <String>[];
      if (bodyLines.isEmpty && lines.isEmpty && slideImageHrefs.isEmpty) {
        page.graphics.drawString(
          '(Empty slide: $slideName)',
          UnicodePdfFontHelper.selectFont(text: slideName, size: 12),
          brush: mutedBrush,
          bounds: Rect.fromLTWH(0, y, pageSizePx.width, 24),
        );
      } else {
        for (final line in bodyLines) {
          if (y > pageSizePx.height - 32) break;
          final res = sf.PdfTextElement(
            text: '• $line',
            font: UnicodePdfFontHelper.selectFont(text: line, size: 12),
            brush: bodyBrush,
          ).draw(
            page: page,
            bounds: Rect.fromLTWH(8, y, textWidth - 16, pageSizePx.height - y - 24),
          );
          y = (res?.bounds.bottom ?? (y + 18)) + 8;
        }
      }

      // Render embedded slide images on the right side
      double imgY = 48;
      for (final href in slideImageHrefs) {
        final rawImg = archiveImages[href];
        if (rawImg == null || rawImg.isEmpty) continue;
        try {
          final bitmap = sf.PdfBitmap(rawImg);
          if (bitmap.width <= 0 || bitmap.height <= 0) continue;
          final maxImgW = pageSizePx.width * 0.38;
          final aspect = bitmap.height / bitmap.width;
          double drawW = maxImgW;
          double drawH = drawW * aspect;
          if (drawH > pageSizePx.height - imgY - 24) {
            drawH = pageSizePx.height - imgY - 24;
            drawW = drawH / aspect;
          }
          if (drawH > 20) {
            final drawX = pageSizePx.width - drawW;
            page.graphics.drawImage(bitmap, Rect.fromLTWH(drawX, imgY, drawW, drawH));
            imgY += drawH + 10;
          }
        } catch (_) {}
      }

      final footerText = 'Slide ${i + 1} of ${slideElements.length}';
      page.graphics.drawString(
        footerText,
        UnicodePdfFontHelper.selectFont(text: footerText, size: 9),
        brush: mutedBrush,
        bounds: Rect.fromLTWH(0, pageSizePx.height - 14, pageSizePx.width, 14),
      );
      renderedSlides++;
    }

    onProgress?.call(0.92, 'Saving ODP PDF to Local Vault...');
    final outBytes = await pdfDoc.save();
    pdfDoc.dispose();

    final baseName = outputTitle?.trim().isNotEmpty == true
        ? outputTitle!.trim()
        : '${file.path.split(RegExp(r"[\\/]")).last.replaceAll(RegExp(r"\.odp$", caseSensitive: false), "")}_converted';

    final vaultDir = await LocalPdfService.getLocalVaultDirectory();
    final outFile = File('${vaultDir.path}/$baseName.pdf');
    await outFile.writeAsBytes(outBytes, flush: true);

    final docModel = DocumentModel(
      id: 'doc_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(9999)}',
      title: baseName,
      fileName: '$baseName.pdf',
      mimeType: 'application/pdf',
      fileSizeBytes: outBytes.length,
      storagePath: outFile.path,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      syncStatus: SyncStatus.localOnly,
    );

    onProgress?.call(1.0, 'ODP to PDF conversion complete!');
    return LocalPdfResult(
      document: docModel,
      pageCount: renderedSlides,
      sizeBytes: outBytes.length,
    );
  }

  // --------------------------------------------------------------------------
  // UTILITIES & SIGNATURE VALIDATION
  // --------------------------------------------------------------------------

  /// Checks if bytes start with standard PK ZIP header (0x50, 0x4B, 0x03, 0x04)
  static bool _isZipArchive(Uint8List bytes) {
    if (bytes.length < 4) return false;
    return bytes[0] == 0x50 && bytes[1] == 0x4B && bytes[2] == 0x03 && bytes[3] == 0x04;
  }

  /// Checks if bytes represent an empty ZIP archive (End of Central Directory PK\x05\x06)
  static bool _isEmptyZipArchive(Uint8List bytes) {
    if (bytes.length < 4) return false;
    return bytes[0] == 0x50 && bytes[1] == 0x4B && bytes[2] == 0x05 && bytes[3] == 0x06;
  }
}

/// Custom security exception for path traversal or zip bomb defenses
class SecurityException implements Exception {
  final String message;
  SecurityException(this.message);

  @override
  String toString() => 'SecurityException: $message';
}
