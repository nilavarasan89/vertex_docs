import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart' show ZLibDecoder;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import '../../../core/network/api_client.dart';
import '../../../core/services/tool_activity_tracker.dart';
import '../../../core/utils/file_utils.dart';
import '../../documents/models/document_model.dart';
import '../models/compress_pdf_config.dart';
import 'local_pdf_service.dart';

/// Validation report produced prior to running compression
class PdfValidationInfo {
  final bool isValid;
  final int pageCount;
  final int fileSizeBytes;
  final bool isEncrypted;
  final bool isCorrupted;
  final String? errorMessage;
  final DocumentContentType contentType;
  final int imageCount;

  const PdfValidationInfo({
    required this.isValid,
    required this.pageCount,
    required this.fileSizeBytes,
    this.isEncrypted = false,
    this.isCorrupted = false,
    this.errorMessage,
    this.contentType = DocumentContentType.textOnly,
    this.imageCount = 0,
  });
}

/// Helper model for embedded image streams
class _EmbeddedImageStream {
  final int dictStart;
  final int dictEnd;
  final int streamStart;
  final int streamEnd;
  final String dictText;
  final Uint8List streamBytes;
  final bool isJpg;
  final bool isFlate;
  final int width;
  final int height;

  const _EmbeddedImageStream({
    required this.dictStart,
    required this.dictEnd,
    required this.streamStart,
    required this.streamEnd,
    required this.dictText,
    required this.streamBytes,
    required this.isJpg,
    required this.isFlate,
    required this.width,
    required this.height,
  });
}

/// Input parameters for isolate execution
class _IsolateCompressionParams {
  final Uint8List inputBytes;
  final int originalSize;
  final CompressPdfConfig config;
  final String outputTitle;
  final String vaultDirPath;

  const _IsolateCompressionParams({
    required this.inputBytes,
    required this.originalSize,
    required this.config,
    required this.outputTitle,
    required this.vaultDirPath,
  });
}

/// Output payload from isolate execution
class _IsolateCompressionResult {
  final Uint8List outputBytes;
  final int originalSize;
  final int compressedSize;
  final double reductionPercentage;
  final bool isReduced;
  final bool targetMet;
  final DocumentContentType detectedType;
  final int pageCount;
  final int imagesOptimizedCount;
  final String summaryMessage;
  final CompressionPreset preset;
  final String? targetExplanation;

  const _IsolateCompressionResult({
    required this.outputBytes,
    required this.originalSize,
    required this.compressedSize,
    required this.reductionPercentage,
    required this.isReduced,
    required this.targetMet,
    required this.detectedType,
    required this.pageCount,
    required this.imagesOptimizedCount,
    required this.summaryMessage,
    this.preset = CompressionPreset.medium,
    this.targetExplanation,
  });
}

/// High-performance Smart PDF & File Compression Engine
/// Integrates on-device adaptive stream optimization with background isolate execution,
/// lossless stream filtering, raster image transcoding, grayscale conversion, and target-size enforcement.
class CompressPdfEngine {
  /// Validates a PDF or image file prior to compression, inspecting encryption, structure, and page count.
  static Future<PdfValidationInfo> validateFile(File file) async {
    if (!await file.exists()) {
      return const PdfValidationInfo(
        isValid: false,
        pageCount: 0,
        fileSizeBytes: 0,
        isCorrupted: true,
        errorMessage: 'The selected file does not exist on disk.',
      );
    }

    final bytes = await file.readAsBytes();
    if (bytes.length < 16) {
      return PdfValidationInfo(
        isValid: false,
        pageCount: 0,
        fileSizeBytes: bytes.length,
        isCorrupted: true,
        errorMessage: 'File is too small to be a valid document or image.',
      );
    }

    final pathLower = file.path.toLowerCase();
    final isImage = pathLower.endsWith('.jpg') ||
        pathLower.endsWith('.jpeg') ||
        pathLower.endsWith('.png') ||
        pathLower.endsWith('.webp');

    if (isImage) {
      try {
        final decoded = img.decodeImage(bytes);
        if (decoded != null) {
          return PdfValidationInfo(
            isValid: true,
            pageCount: 1,
            fileSizeBytes: bytes.length,
            contentType: DocumentContentType.photoHeavy,
            imageCount: 1,
          );
        }
      } catch (_) {}
      return PdfValidationInfo(
        isValid: false,
        pageCount: 0,
        fileSizeBytes: bytes.length,
        isCorrupted: true,
        errorMessage: 'Corrupted or unreadable image file.',
      );
    }

    final header = String.fromCharCodes(bytes.take(10));
    if (!header.contains('%PDF-')) {
      return PdfValidationInfo(
        isValid: false,
        pageCount: 0,
        fileSizeBytes: bytes.length,
        isCorrupted: true,
        errorMessage: 'Invalid file format: Missing %PDF- magic header.',
      );
    }

    sf.PdfDocument? doc;
    try {
      doc = sf.PdfDocument(inputBytes: bytes);
      final pageCount = doc.pages.count;

      // Detect content profile
      final imageStreams = _findImageStreams(bytes);
      bool hasText = false;
      try {
        final extractor = sf.PdfTextExtractor(doc);
        final sampleText = extractor.extractText(startPageIndex: 0, endPageIndex: (pageCount > 2 ? 2 : pageCount) - 1);
        hasText = sampleText.trim().isNotEmpty;
      } catch (_) {}

      final contentType = _resolveContentType(
        imageCount: imageStreams.length,
        hasText: hasText,
        pageCount: pageCount,
      );

      doc.dispose();

      return PdfValidationInfo(
        isValid: true,
        pageCount: pageCount,
        fileSizeBytes: bytes.length,
        contentType: contentType,
        imageCount: imageStreams.length,
      );
    } catch (e) {
      final str = e.toString().toLowerCase();
      if (str.contains('password') || str.contains('encrypt')) {
        return PdfValidationInfo(
          isValid: false,
          pageCount: 0,
          fileSizeBytes: bytes.length,
          isEncrypted: true,
          errorMessage: 'This document is protected with a password. Please unlock it before compressing.',
        );
      }
      return PdfValidationInfo(
        isValid: false,
        pageCount: 0,
        fileSizeBytes: bytes.length,
        isCorrupted: true,
        errorMessage: 'Corrupted or unreadable PDF: ${e.toString()}',
      );
    } finally {
      doc?.dispose();
    }
  }

  /// Backward-compatible alias for validateFile
  static Future<PdfValidationInfo> validatePdf(File file) => validateFile(file);

  /// Internal classifier for document characteristics
  static DocumentContentType _resolveContentType({
    required int imageCount,
    required bool hasText,
    required int pageCount,
  }) {
    if (imageCount == 0) {
      return DocumentContentType.textOnly;
    }
    if (!hasText && imageCount >= pageCount) {
      return DocumentContentType.scanned;
    }
    if (imageCount >= 3 || (imageCount >= pageCount && hasText)) {
      return DocumentContentType.photoHeavy;
    }
    return DocumentContentType.mixed;
  }

  /// Low-level parser locating /Subtype /Image XObject streams in PDF bytes
  static List<_EmbeddedImageStream> _findImageStreams(Uint8List bytes) {
    final list = <_EmbeddedImageStream>[];
    final latinString = latin1.decode(bytes, allowInvalid: true);
    final imageRegex = RegExp(r'/Subtype\s*/Image\b', caseSensitive: false);

    for (final match in imageRegex.allMatches(latinString)) {
      try {
        final matchPos = match.start;

        // Walk backwards from matchPos to find the enclosing top-level '<<'
        // rather than a nested dictionary like /DecodeParms << ... >>.
        int depth = 0;
        int dictStart = -1;
        for (int i = matchPos - 1; i >= 1; i--) {
          if (latinString.codeUnitAt(i) == 62 && latinString.codeUnitAt(i - 1) == 62) {
            depth++;
            i--;
          } else if (latinString.codeUnitAt(i) == 60 && latinString.codeUnitAt(i - 1) == 60) {
            if (depth == 0) {
              dictStart = i - 1;
              break;
            }
            depth--;
            i--;
          }
        }
        if (dictStart == -1) continue;

        // Walk forward from dictStart to find the matching '>>'
        int fwdDepth = 0;
        int dictCloseEnd = -1;
        for (int i = dictStart; i < latinString.length - 1; i++) {
          if (latinString.codeUnitAt(i) == 60 && latinString.codeUnitAt(i + 1) == 60) {
            fwdDepth++;
            i++;
          } else if (latinString.codeUnitAt(i) == 62 && latinString.codeUnitAt(i + 1) == 62) {
            fwdDepth--;
            i++;
            if (fwdDepth == 0) {
              dictCloseEnd = i + 1;
              break;
            }
          }
        }
        if (dictCloseEnd == -1 || dictCloseEnd <= matchPos) continue;

        // Ensure 'stream' immediately follows '>>' (only whitespace between)
        final afterDict = latinString.substring(
          dictCloseEnd,
          (dictCloseEnd + 32).clamp(0, latinString.length),
        );
        final streamMatch = RegExp(r'^\s*stream\r?\n').firstMatch(afterDict);
        if (streamMatch == null) continue;

        final streamStart = dictCloseEnd + streamMatch.end;
        final dictEnd = dictCloseEnd;
        final dictText = latinString.substring(dictStart, dictEnd);

        // Indirect /Length references (e.g., /Length 12 0 R) are handled by
        // replacing them with an inline /Length <N> when re-encoding the stream.

        int width = 0;
        final wMatch = RegExp(r'/Width\s+(\d+)').firstMatch(dictText);
        if (wMatch != null) width = int.tryParse(wMatch.group(1)!) ?? 0;

        int height = 0;
        final hMatch = RegExp(r'/Height\s+(\d+)').firstMatch(dictText);
        if (hMatch != null) height = int.tryParse(hMatch.group(1)!) ?? 0;

        final isJpg = dictText.contains('/DCTDecode') || dictText.contains('/DCT');
        final isFlate = dictText.contains('/FlateDecode') || dictText.contains('/Fl');

        final endStreamIndex = latinString.indexOf('endstream', streamStart);
        if (endStreamIndex == -1 || endStreamIndex <= streamStart) continue;

        int streamLen = endStreamIndex - streamStart;
        if (latinString.codeUnitAt(streamStart + streamLen - 1) == 10) streamLen--;
        if (streamLen > 0 && latinString.codeUnitAt(streamStart + streamLen - 1) == 13) streamLen--;

        if (streamLen <= 0 || (streamStart + streamLen) > bytes.length) continue;

        // Prevent overlapping ranges
        final blockEnd = endStreamIndex + 'endstream'.length;
        final overlaps = list.any((existing) =>
            !(blockEnd <= existing.dictStart ||
              dictStart >= existing.streamEnd + 'endstream'.length));
        if (overlaps) continue;

        final rawBytes = bytes.sublist(streamStart, streamStart + streamLen);
        list.add(_EmbeddedImageStream(
          dictStart: dictStart,
          dictEnd: dictEnd,
          streamStart: streamStart,
          streamEnd: endStreamIndex,
          dictText: dictText,
          streamBytes: rawBytes,
          isJpg: isJpg,
          isFlate: isFlate,
          width: width,
          height: height,
        ));
      } catch (_) {}
    }
    return list;
  }

  /// Decodes raw uncompressed or Flate decompressed pixel samples into an Image object
  static img.Image? _decodeRawPixelData(Uint8List data, int width, int height, String dict) {
    try {
      // Skip complex indexed/separation/deviceN color spaces that cannot be
      // safely interpreted as raw 8-bit RGB/Gray/CMYK samples.
      if (dict.contains('/Indexed') ||
          dict.contains('/Separation') ||
          dict.contains('/DeviceN')) {
        return null;
      }

      final isGray = dict.contains('/DeviceGray') ||
          (dict.contains('/ICCBased') && RegExp(r'/N\s+1\b').hasMatch(dict));
      final isCmyk = dict.contains('/DeviceCMYK') ||
          (dict.contains('/ICCBased') && RegExp(r'/N\s+4\b').hasMatch(dict));
      final predictorMatch = RegExp(r'/Predictor\s+(\d+)').firstMatch(dict);
      final predictor = predictorMatch != null ? int.tryParse(predictorMatch.group(1)!) ?? 1 : 1;
      final isPngPredictor = predictor >= 10;

      if (width <= 0 || height <= 0) return null;
      final int w = width;
      final int h = height;
      final int bpp = isGray ? 1 : (isCmyk ? 4 : 3);
      final int stride = w * bpp;

      // Unfilter PNG predictor scanlines (Predictor 10-15) if present
      Uint8List pixels;
      if (isPngPredictor) {
        if (data.length < h * (stride + 1)) return null;
        pixels = Uint8List(h * stride);
        for (int y = 0; y < h; y++) {
          final rowIn = y * (stride + 1);
          final filterType = data[rowIn];
          final rowOut = y * stride;
          final prevOut = (y - 1) * stride;
          for (int i = 0; i < stride; i++) {
            final raw = data[rowIn + 1 + i];
            final a = i >= bpp ? pixels[rowOut + i - bpp] : 0;
            final b = y > 0 ? pixels[prevOut + i] : 0;
            final c = (y > 0 && i >= bpp) ? pixels[prevOut + i - bpp] : 0;
            int val;
            switch (filterType) {
              case 0:
                val = raw;
                break;
              case 1:
                val = (raw + a) & 0xFF;
                break;
              case 2:
                val = (raw + b) & 0xFF;
                break;
              case 3:
                val = (raw + ((a + b) >> 1)) & 0xFF;
                break;
              case 4:
                final p = a + b - c;
                final pa = (p - a).abs();
                final pb = (p - b).abs();
                final pc = (p - c).abs();
                final pr = (pa <= pb && pa <= pc) ? a : (pb <= pc ? b : c);
                val = (raw + pr) & 0xFF;
                break;
              default:
                return null;
            }
            pixels[rowOut + i] = val;
          }
        }
      } else {
        if (data.length < h * stride) return null;
        pixels = data;
      }

      final image = img.Image(width: w, height: h);
      int byteIdx = 0;
      for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
          if (isGray) {
            final g = pixels[byteIdx++];
            image.setPixelRgb(x, y, g, g, g);
          } else if (isCmyk) {
            final c = pixels[byteIdx++] / 255.0;
            final m = pixels[byteIdx++] / 255.0;
            final yC = pixels[byteIdx++] / 255.0;
            final k = pixels[byteIdx++] / 255.0;
            final r = (255 * (1 - c) * (1 - k)).round().clamp(0, 255);
            final g = (255 * (1 - m) * (1 - k)).round().clamp(0, 255);
            final b = (255 * (1 - yC) * (1 - k)).round().clamp(0, 255);
            image.setPixelRgb(x, y, r, g, b);
          } else {
            final r = pixels[byteIdx++];
            final g = pixels[byteIdx++];
            final b = pixels[byteIdx++];
            image.setPixelRgb(x, y, r, g, b);
          }
        }
      }
      return image;
    } catch (_) {
      return null;
    }
  }

  /// Recalculates cross reference byte offsets for all objects in the modified PDF.
  /// Returns null if the PDF uses compressed XRef streams (PDF 1.5+) without a traditional trailer.
  static Uint8List? _rebuildXrefTable(List<int> bytes) {
    final latin = latin1.decode(bytes, allowInvalid: true);
    final objRegex = RegExp(r'(\d+)\s+(\d+)\s+obj');
    final matches = objRegex.allMatches(latin).toList();
    if (matches.isEmpty) return null;

    final trailerIdx = latin.lastIndexOf('trailer');
    if (trailerIdx == -1) return null;

    String trailerDict = '';
    final trailerPart = latin.substring(trailerIdx);
    final startDict = trailerPart.indexOf('<<');
    final endDict = trailerPart.indexOf('>>');
    if (startDict != -1 && endDict != -1) {
      trailerDict = trailerPart.substring(startDict, endDict + 2);
    }
    if (!trailerDict.contains('/Root')) return null;

    final offsetMap = <int, int>{};
    int maxObjNum = 0;
    for (final m in matches) {
      final objNum = int.tryParse(m.group(1)!) ?? 0;
      offsetMap[objNum] = m.start;
      if (objNum > maxObjNum) maxObjNum = objNum;
    }

    final lastEndObj = latin.lastIndexOf('endobj');
    final bodyEnd = lastEndObj != -1 ? lastEndObj + 'endobj'.length : bytes.length;
    final cleanBody = bytes.sublist(0, bodyEnd);

    final sb = StringBuffer();
    sb.write('\r\nxref\r\n');
    sb.write('0 ${maxObjNum + 1}\r\n');
    sb.write('0000000000 65535 f \r\n');

    for (int i = 1; i <= maxObjNum; i++) {
      final off = offsetMap[i] ?? 0;
      final offStr = off.toString().padLeft(10, '0');
      sb.write('$offStr 00000 n \r\n');
    }

    final xrefOffset = cleanBody.length + 2;
    sb.write('trailer\r\n');
    final updatedTrailer = trailerDict.replaceAll(RegExp(r'/Size\s+\d+'), '/Size ${maxObjNum + 1}');
    sb.write('$updatedTrailer\r\n');
    sb.write('startxref\r\n');
    sb.write('$xrefOffset\r\n');
    sb.write('%%EOF\r\n');

    return Uint8List.fromList([...cleanBody, ...latin1.encode(sb.toString())]);
  }

  /// Top-level worker function running inside a background Dart isolate
  static Future<_IsolateCompressionResult> _runCompressionWorker(_IsolateCompressionParams params) async {
    final originalBytes = params.inputBytes;
    final originalSize = params.originalSize;
    final config = params.config;

    // 1. Initial Document Inspection
    final doc = sf.PdfDocument(inputBytes: originalBytes);
    final pageCount = doc.pages.count;

    final imageStreams = _findImageStreams(originalBytes);
    bool hasText = false;
    try {
      final extractor = sf.PdfTextExtractor(doc);
      hasText = extractor.extractText().trim().isNotEmpty;
    } catch (_) {}

    final detectedType = _resolveContentType(
      imageCount: imageStreams.length,
      hasText: hasText,
      pageCount: pageCount,
    );

    // 2. Adaptive Quality & DPI Calculation + Iterative Target-Size Tiers
    int baseDpi = config.advanced.targetDpi;
    int baseQuality = config.advanced.jpegQuality;

    if (config.targetSizeBytes != null && config.targetSizeBytes! < originalSize) {
      final ratio = config.targetSizeBytes! / originalSize;
      if (ratio < 0.35) {
        baseDpi = 96;
        baseQuality = 42;
      } else if (ratio < 0.65) {
        baseDpi = 120;
        baseQuality = 60;
      }
    }

    // Build iterative compression passes when a target size is requested
    // Note: Grayscale is ONLY enabled when explicitly selected by the user.
    final useGray = config.advanced.convertToGrayscale;
    final passes = <({int dpi, int quality, bool grayscale})>[
      (dpi: baseDpi, quality: baseQuality, grayscale: useGray),
    ];
    if (config.targetSizeBytes != null && config.targetSizeBytes! < originalSize) {
      if (baseDpi > 110) {
        passes.add((dpi: 110, quality: 52, grayscale: useGray));
      }
      passes.add((dpi: 85, quality: 38, grayscale: useGray));
      passes.add((dpi: 72, quality: 26, grayscale: useGray));
      passes.add((dpi: 56, quality: 20, grayscale: useGray));
      passes.add((dpi: 42, quality: 16, grayscale: useGray));
      passes.add((dpi: 32, quality: 12, grayscale: useGray));
    }

    doc.dispose();

    // Helper: Validate candidate PDF bytes without re-inflating already compressed streams
    Future<bool> isValidPdfBytes(List<int> candidateBytes) async {
      sf.PdfDocument? vDoc;
      try {
        vDoc = sf.PdfDocument(inputBytes: candidateBytes);
        return vDoc.pages.count == pageCount;
      } catch (_) {
        return false;
      } finally {
        vDoc?.dispose();
      }
    }

    // Helper: Flate-compress any uncompressed non-image streams in PDF bytes
    List<int>? compressUncompressedStreams(List<int> sourceBytes) {
      try {
        final rawStr = latin1.decode(sourceBytes, allowInvalid: true);
        final streamReg = RegExp(r'<<((?:(?!<<|>>).)*?)>>\s*stream\r?\n', dotAll: true);
        final matches = streamReg.allMatches(rawStr).toList();
        if (matches.isEmpty) return null;

        final bufferList = List<int>.from(sourceBytes);
        int replaced = 0;

        for (final m in matches.reversed) {
          final dictBody = m.group(1) ?? '';
          if (dictBody.contains('/Filter') || dictBody.contains('/Subtype /Image') || dictBody.contains('/Subtype/Image')) {
            continue;
          }
          final streamHeaderEnd = m.end;
          final endStreamIdx = rawStr.indexOf('endstream', streamHeaderEnd);
          if (endStreamIdx == -1 || endStreamIdx <= streamHeaderEnd) continue;

          int streamEnd = endStreamIdx;
          if (streamEnd > streamHeaderEnd && bufferList[streamEnd - 1] == 10) streamEnd--;
          if (streamEnd > streamHeaderEnd && bufferList[streamEnd - 1] == 13) streamEnd--;

          final rawStream = bufferList.sublist(streamHeaderEnd, streamEnd);
          if (rawStream.length < 64) continue;

          final deflated = zlib.encode(rawStream);
          if (deflated.length + 24 >= rawStream.length) continue;

          var newDict = '<<$dictBody>>'
              .replaceAll(RegExp(r'/Length\s+\d+(?:\s+\d+\s+R)?'), '/Length ${deflated.length}');
          if (!newDict.contains('/Filter')) {
            newDict = newDict.replaceFirst('<<', '<< /Filter /FlateDecode ');
          }
          final newBlock = [
            ...latin1.encode(newDict),
            ...'stream\r\n'.codeUnits,
            ...deflated,
            ...'\r\nendstream'.codeUnits,
          ];
          bufferList.replaceRange(m.start, endStreamIdx + 'endstream'.length, newBlock);
          replaced++;
        }

        if (replaced == 0) return null;
        return _rebuildXrefTable(bufferList);
      } catch (_) {
        return null;
      }
    }

    // Helper: Structural Re-encoding & Stream Compaction via Syncfusion (with safe fallback)
    Future<List<int>?> trySyncfusionCompress(Uint8List sourceBytes) async {
      List<int>? smallestValid;
      for (final xrefType in [
        sf.PdfCrossReferenceType.crossReferenceStream,
        sf.PdfCrossReferenceType.crossReferenceTable,
      ]) {
        sf.PdfDocument? wDoc;
        sf.PdfDocument? vDoc;
        try {
          wDoc = sf.PdfDocument(inputBytes: sourceBytes);
          wDoc.fileStructure.incrementalUpdate = false;
          wDoc.fileStructure.crossReferenceType = xrefType;
          if (config.advanced.removeMetadata) {
            wDoc.documentInformation.title = '';
            wDoc.documentInformation.author = '';
            wDoc.documentInformation.subject = '';
            wDoc.documentInformation.keywords = '';
            wDoc.documentInformation.creator = '';
            wDoc.documentInformation.producer = '';
          }
          wDoc.compressionLevel = config.preset == CompressionPreset.low
              ? sf.PdfCompressionLevel.normal
              : sf.PdfCompressionLevel.best;
          final saved = await wDoc.save();
          vDoc = sf.PdfDocument(inputBytes: saved);
          if (vDoc.pages.count == pageCount) {
            if (smallestValid == null || saved.length < smallestValid.length) {
              smallestValid = saved;
            }
          }
        } catch (_) {
          // Try next xrefType
        } finally {
          wDoc?.dispose();
          vDoc?.dispose();
        }
      }
      return smallestValid;
    }

    // Normalize PDF 1.5+ XRef streams into standard XRef tables if needed so
    // embedded image stream optimization & XRef rebuilding succeed on all PDFs.
    Uint8List baseStreamSource = originalBytes;
    var activeImageStreams = imageStreams;
    if (activeImageStreams.isEmpty || _rebuildXrefTable(originalBytes) == null) {
      final normalized = await trySyncfusionCompress(originalBytes);
      if (normalized != null && normalized.isNotEmpty) {
        baseStreamSource = Uint8List.fromList(normalized);
        activeImageStreams = _findImageStreams(baseStreamSource);
      }
    }

    List<int>? bestCompressedBytes;
    int imagesOptimized = 0;

    for (final pass in passes) {
      Uint8List workingBytes = baseStreamSource;
      int passImagesOptimized = 0;

      if (!config.advanced.losslessOptimization &&
          config.advanced.optimizeImages &&
          activeImageStreams.isNotEmpty) {
        final sortedStreams = List<_EmbeddedImageStream>.from(activeImageStreams)
          ..sort((a, b) => b.dictStart.compareTo(a.dictStart));
        final bufferList = List<int>.from(workingBytes);

        for (final item in sortedStreams) {
          try {
            img.Image? decoded;
            if (item.isJpg) {
              decoded = img.decodeJpg(item.streamBytes);
            } else if (item.isFlate) {
              Uint8List? decompressed;
              try {
                decompressed = Uint8List.fromList(zlib.decode(item.streamBytes));
              } catch (_) {
                try {
                  decompressed = Uint8List.fromList(ZLibDecoder().decodeBytes(item.streamBytes));
                } catch (_) {}
              }
              if (decompressed != null && decompressed.isNotEmpty) {
                decoded = _decodeRawPixelData(decompressed, item.width, item.height, item.dictText);
              }
            }

            if (decoded != null) {
              img.Image processed = decoded;
              if (pass.grayscale) {
                processed = img.grayscale(processed);
              }
              if (config.advanced.enableDownsampling) {
                final maxDim = ((8.5) * pass.dpi).round().clamp(120, 4096);
                if (processed.width > maxDim || processed.height > maxDim) {
                  if (processed.width >= processed.height) {
                    processed = img.copyResize(processed, width: maxDim, interpolation: img.Interpolation.linear);
                  } else {
                    processed = img.copyResize(processed, height: maxDim, interpolation: img.Interpolation.linear);
                  }
                } else if (pass.dpi <= 110 && processed.width > 300 && processed.height > 300) {
                  // Ensure High preset / aggressive target passes still downsample medium-res images
                  final scale = (pass.dpi / 150.0).clamp(0.4, 0.85);
                  final newW = (processed.width * scale).round().clamp(120, processed.width);
                  processed = img.copyResize(processed, width: newW, interpolation: img.Interpolation.linear);
                }
              }

              final encodedJpg = Uint8List.fromList(img.encodeJpg(processed, quality: pass.quality));
              if (encodedJpg.length < item.streamBytes.length || pass.grayscale) {
                var newDict = item.dictText
                    .replaceAll(RegExp(r'/Filter\s*(\[[^\]]*\]|/[A-Za-z0-9]+)'), '/Filter /DCTDecode')
                    .replaceAll(RegExp(r'/DecodeParms\s*<<[^>]*>>'), '')
                    .replaceAll(RegExp(r'/Decode\s*\[[^\]]*\]'), '')
                    .replaceAll(RegExp(r'/SMask\s+\d+\s+\d+\s+R'), '')
                    .replaceAll(RegExp(r'/Mask\s+\d+\s+\d+\s+R'), '')
                    .replaceAll(RegExp(r'/Width\s+\d+'), '/Width ${processed.width}')
                    .replaceAll(RegExp(r'/Height\s+\d+'), '/Height ${processed.height}')
                    .replaceAll(RegExp(r'/Length\s+\d+(?:\s+\d+\s+R)?'), '/Length ${encodedJpg.length}');

                if (newDict.contains('/BitsPerComponent')) {
                  newDict = newDict.replaceAll(RegExp(r'/BitsPerComponent\s+\d+'), '/BitsPerComponent 8');
                } else {
                  newDict = newDict.replaceFirst('<<', '<< /BitsPerComponent 8 ');
                }

                if (pass.grayscale) {
                  if (newDict.contains('/ColorSpace')) {
                    newDict = newDict.replaceAll(RegExp(r'/ColorSpace\s*(?:\[[^\]]*\]|/[A-Za-z0-9]+(?:\s+\d+\s+\d+\s+R)?)'), '/ColorSpace /DeviceGray');
                  } else {
                    newDict = newDict.replaceFirst('<<', '<< /ColorSpace /DeviceGray ');
                  }
                } else if (!item.isJpg) {
                  if (newDict.contains('/ColorSpace')) {
                    newDict = newDict.replaceAll(RegExp(r'/ColorSpace\s*(?:\[[^\]]*\]|/[A-Za-z0-9]+(?:\s+\d+\s+\d+\s+R)?)'), '/ColorSpace /DeviceRGB');
                  } else {
                    newDict = newDict.replaceFirst('<<', '<< /ColorSpace /DeviceRGB ');
                  }
                }

                final newDictBytes = latin1.encode(newDict);
                final newBlock = [
                  ...newDictBytes,
                  ...'stream\r\n'.codeUnits,
                  ...encodedJpg,
                  ...'\r\nendstream'.codeUnits,
                ];

                bufferList.replaceRange(item.dictStart, item.streamEnd + 'endstream'.length, newBlock);
                passImagesOptimized++;
              }
            }
          } catch (_) {}
        }

        if (passImagesOptimized > 0) {
          final rebuilt = _rebuildXrefTable(bufferList);
          if (rebuilt != null) {
            workingBytes = rebuilt;
          } else {
            passImagesOptimized = 0;
          }
        }
      }

      List<int>? candidate;
      final sfCandidate = await trySyncfusionCompress(workingBytes);
      if (passImagesOptimized > 0 && await isValidPdfBytes(workingBytes)) {
        // Keep whichever valid output is smaller: direct rebuilt streams or Syncfusion re-saved
        if (sfCandidate != null && sfCandidate.length < workingBytes.length) {
          candidate = sfCandidate;
        } else {
          candidate = workingBytes;
        }
      } else {
        candidate = sfCandidate;
      }

      if (candidate == null && workingBytes != baseStreamSource) {
        passImagesOptimized = 0;
        candidate = await trySyncfusionCompress(baseStreamSource);
      }
      if (candidate == null && workingBytes != originalBytes) {
        candidate = await trySyncfusionCompress(originalBytes);
      }

      if (candidate != null) {
        final streamPacked = compressUncompressedStreams(candidate);
        if (streamPacked != null &&
            streamPacked.length < candidate.length &&
            await isValidPdfBytes(streamPacked)) {
          candidate = streamPacked;
        }
        if (bestCompressedBytes == null || candidate.length < bestCompressedBytes.length) {
          bestCompressedBytes = candidate;
          imagesOptimized = passImagesOptimized;
        }
        if (config.targetSizeBytes != null && bestCompressedBytes.length <= config.targetSizeBytes!) {
          break;
        }
      }
    }

    final List<int>? compressedBytes = bestCompressedBytes;

    // 5. Size Comparison & Non-Expansion Guarantee
    final int compressedSize = compressedBytes?.length ?? originalSize;
    final bool isReduced = compressedBytes != null && compressedSize < originalSize;
    Uint8List finalOutputBytes;
    int finalSize;
    double reductionPercentage;

    if (isReduced) {
      finalOutputBytes = Uint8List.fromList(compressedBytes);
      finalSize = compressedSize;
      reductionPercentage = double.parse(
        (((originalSize - compressedSize) / originalSize) * 100).toStringAsFixed(1),
      );
    } else {
      // Never return an expanded file
      finalOutputBytes = originalBytes;
      finalSize = originalSize;
      reductionPercentage = 0.0;
    }

    // Target size validation
    bool targetMet = true;
    String? targetExplanation;
    if (config.targetSizeBytes != null) {
      targetMet = finalSize <= config.targetSizeBytes!;
      if (!targetMet) {
        targetExplanation = 'Target size of ${FileUtils.formatBytes(config.targetSizeBytes!)} could not be reached without excessive visual corruption. Preserved at ${FileUtils.formatBytes(finalSize)}.';
      }
    }

    String summary;
    if (isReduced) {
      summary = 'Reduced by $reductionPercentage% ($originalSize -> $finalSize bytes).';
    } else {
      summary = 'Document is already maximally optimized; original retained.';
    }

    return _IsolateCompressionResult(
      outputBytes: finalOutputBytes,
      originalSize: originalSize,
      compressedSize: finalSize,
      reductionPercentage: reductionPercentage,
      isReduced: isReduced,
      targetMet: targetMet,
      detectedType: detectedType,
      pageCount: pageCount,
      imagesOptimizedCount: imagesOptimized,
      summaryMessage: summary,
      preset: config.preset,
      targetExplanation: targetExplanation,
    );
  }

  /// Primary smart compression execution method supporting PDF and Image files
  static Future<CompressPdfExecutionResult> executeSmartCompression({
    required File file,
    required CompressPdfConfig config,
    String? outputTitle,
    void Function(double progress, String step)? onProgress,
  }) {
    return ToolActivityTracker.trackOperation(
      toolId: 'compress-pdf',
      toolName: 'PDF Compress',
      metadata: {'preset': config.preset.name},
      action: () async {
    final startTime = DateTime.now();

    // Step 1: Pre-flight validation
    onProgress?.call(0.1, 'Validating file integrity and security...');
    final val = await validateFile(file);
    if (!val.isValid) {
      throw FormatException(val.errorMessage ?? 'Invalid document or image.');
    }

    final ext = file.path.split('.').last.toLowerCase();
    if (['jpg', 'jpeg', 'png', 'webp'].contains(ext)) {
      return executeImageCompression(
        file: file,
        config: config,
        outputTitle: outputTitle,
        onProgress: onProgress,
      );
    }

    final originalSize = val.fileSizeBytes;
    final title = outputTitle ?? '${file.path.split(RegExp(r'[\\/]')).last.replaceAll('.pdf', '')}_compressed';

    // Step 2: Target Size Pre-Check
    if (config.targetSizeBytes != null && originalSize <= config.targetSizeBytes!) {
      onProgress?.call(1.0, 'Document already meets target size.');
      final vaultDir = await LocalPdfService.getLocalVaultDirectory();
      final targetFile = File('${vaultDir.path}/$title.pdf');
      await file.copy(targetFile.path);

      final docModel = DocumentModel(
        id: 'compressed-${DateTime.now().millisecondsSinceEpoch}',
        title: title,
        fileName: '$title.pdf',
        mimeType: 'application/pdf',
        fileSizeBytes: originalSize,
        storagePath: targetFile.path,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
        syncStatus: SyncStatus.localOnly,
      );

      return CompressPdfExecutionResult(
        document: docModel,
        outputFile: targetFile,
        originalSizeBytes: originalSize,
        compressedSizeBytes: originalSize,
        spaceSavedBytes: 0,
        reductionPercentage: 0.0,
        isReduced: false,
        targetMet: true,
        targetSizeBytes: config.targetSizeBytes,
        duration: DateTime.now().difference(startTime),
        detectedType: val.contentType,
        pageCount: val.pageCount,
        imagesOptimizedCount: 0,
        summaryMessage: 'Document is already smaller than or equal to the requested target size.',
        preset: config.preset,
        targetExplanation: 'Current size (${FileUtils.formatBytes(originalSize)}) already meets or is below target (${FileUtils.formatBytes(config.targetSizeBytes!)}).',
      );
    }

    // Step 3: Stream Analysis
    onProgress?.call(0.25, 'Analyzing ${val.contentType.displayName}...');
    final originalBytes = await file.readAsBytes();
    final vaultDir = await LocalPdfService.getLocalVaultDirectory();

    onProgress?.call(0.5, 'Optimizing streams and re-encoding embedded resources...');
    final params = _IsolateCompressionParams(
      inputBytes: originalBytes,
      originalSize: originalSize,
      config: config,
      outputTitle: title,
      vaultDirPath: vaultDir.path,
    );

    // Run in background worker isolate
    final workerResult = await compute(_runCompressionWorker, params);

    onProgress?.call(0.85, 'Writing verified output to local vault...');
    final targetFile = File('${vaultDir.path}/$title.pdf');
    await targetFile.writeAsBytes(workerResult.outputBytes, flush: true);

    final finalSize = await targetFile.length();
    final spaceSaved = originalSize > finalSize ? originalSize - finalSize : 0;
    final duration = DateTime.now().difference(startTime);

    final docModel = DocumentModel(
      id: 'compressed-${DateTime.now().millisecondsSinceEpoch}',
      title: title,
      fileName: '$title.pdf',
      mimeType: 'application/pdf',
      fileSizeBytes: finalSize,
      storagePath: targetFile.path,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      syncStatus: SyncStatus.localOnly,
    );

    onProgress?.call(1.0, 'Compression completed.');

    return CompressPdfExecutionResult(
      document: docModel,
      outputFile: targetFile,
      originalSizeBytes: originalSize,
      compressedSizeBytes: finalSize,
      spaceSavedBytes: spaceSaved,
      reductionPercentage: workerResult.reductionPercentage,
      isReduced: workerResult.isReduced,
      targetMet: workerResult.targetMet,
      targetSizeBytes: config.targetSizeBytes,
      duration: duration,
      detectedType: workerResult.detectedType,
      pageCount: workerResult.pageCount,
      imagesOptimizedCount: workerResult.imagesOptimizedCount,
      summaryMessage: workerResult.summaryMessage,
      preset: workerResult.preset,
      targetExplanation: workerResult.targetExplanation,
    );
      },
    );
  }

  /// Compresses a standalone raster image file (JPG, PNG, WEBP)
  static Future<CompressPdfExecutionResult> executeImageCompression({
    required File file,
    required CompressPdfConfig config,
    String? outputTitle,
    void Function(double progress, String step)? onProgress,
  }) {
    return ToolActivityTracker.trackOperation(
      toolId: 'compress-pdf',
      toolName: 'PDF Compress',
      metadata: {'kind': 'image', 'preset': config.preset.name},
      action: () async {
    final startTime = DateTime.now();
    onProgress?.call(0.1, 'Reading image file...');

    final bytes = await file.readAsBytes();
    final originalSize = bytes.length;
    final title = outputTitle ?? '${file.path.split(RegExp(r'[\\/]')).last.split('.').first}_compressed';

    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      throw const FormatException('Unable to decode image. File may be corrupted or unsupported.');
    }

    onProgress?.call(0.3, 'Applying image optimization parameters...');
    img.Image processed = decoded;

    if (config.advanced.convertToGrayscale) {
      processed = img.grayscale(processed);
    }

    int targetDpi = config.advanced.targetDpi;
    int jpegQuality = config.advanced.jpegQuality;

    if (config.targetSizeBytes != null && config.targetSizeBytes! < originalSize) {
      final ratio = config.targetSizeBytes! / originalSize;
      if (ratio < 0.35) {
        targetDpi = 96;
        jpegQuality = 42;
      } else if (ratio < 0.65) {
        targetDpi = 120;
        jpegQuality = 60;
      }
    }

    if (config.advanced.enableDownsampling) {
      final maxDim = ((11.69) * targetDpi).round();
      if (processed.width > maxDim || processed.height > maxDim) {
        if (processed.width >= processed.height) {
          processed = img.copyResize(processed, width: maxDim, interpolation: img.Interpolation.linear);
        } else {
          processed = img.copyResize(processed, height: maxDim, interpolation: img.Interpolation.linear);
        }
      }
    }

    onProgress?.call(0.65, 'Encoding compressed image...');
    Uint8List encodedBytes;
    if (config.advanced.losslessOptimization) {
      encodedBytes = Uint8List.fromList(img.encodePng(processed, level: 9));
    } else {
      encodedBytes = Uint8List.fromList(img.encodeJpg(processed, quality: jpegQuality));
    }

    // Non-expansion check
    final isReduced = encodedBytes.length < originalSize;
    final finalBytes = isReduced ? encodedBytes : bytes;
    final finalSize = finalBytes.length;
    final reductionPct = isReduced
        ? double.parse((((originalSize - finalSize) / originalSize) * 100).toStringAsFixed(1))
        : 0.0;

    onProgress?.call(0.85, 'Saving to Local Vault...');
    final vaultDir = await LocalPdfService.getLocalVaultDirectory();
    final outExt = config.advanced.losslessOptimization ? 'png' : 'jpg';
    final targetFile = File('${vaultDir.path}/$title.$outExt');
    await targetFile.writeAsBytes(finalBytes, flush: true);

    bool targetMet = true;
    String? targetExplanation;
    if (config.targetSizeBytes != null) {
      targetMet = finalSize <= config.targetSizeBytes!;
      if (!targetMet) {
        targetExplanation = 'Target size could not be fully met without severe artifacts. Preserved at ${FileUtils.formatBytes(finalSize)}.';
      }
    }

    final docModel = DocumentModel(
      id: 'compressed-${DateTime.now().millisecondsSinceEpoch}',
      title: title,
      fileName: '$title.$outExt',
      mimeType: outExt == 'png' ? 'image/png' : 'image/jpeg',
      fileSizeBytes: finalSize,
      storagePath: targetFile.path,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      syncStatus: SyncStatus.localOnly,
    );

    onProgress?.call(1.0, 'Image compression complete.');

    return CompressPdfExecutionResult(
      document: docModel,
      outputFile: targetFile,
      originalSizeBytes: originalSize,
      compressedSizeBytes: finalSize,
      spaceSavedBytes: originalSize > finalSize ? originalSize - finalSize : 0,
      reductionPercentage: reductionPct,
      isReduced: isReduced,
      targetMet: targetMet,
      targetSizeBytes: config.targetSizeBytes,
      duration: DateTime.now().difference(startTime),
      detectedType: DocumentContentType.photoHeavy,
      pageCount: 1,
      imagesOptimizedCount: 1,
      summaryMessage: isReduced
          ? 'Reduced by $reductionPct% (${FileUtils.formatBytes(originalSize)} -> ${FileUtils.formatBytes(finalSize)}).'
          : 'Image is already maximally optimized; original retained.',
      preset: config.preset,
      targetExplanation: targetExplanation,
    );
      },
    );
  }

  /// Backward-compatible processing endpoint
  static Future<CompressPdfExecutionResult> process({
    required File file,
    required String level,
    String? outputTitle,
    void Function(double progress, String step)? onProgress,
  }) {
    return ToolActivityTracker.trackOperation(
      toolId: 'compress-pdf',
      toolName: 'PDF Compress',
      metadata: {'level': level},
      action: () async {
    final title = outputTitle ?? '${file.path.split(RegExp(r'[\\/]')).last.replaceAll('.pdf', '')}_compressed';

    // 1. Try Backend Adaptive Compression (Tier 2/3) if authenticated & online
    try {
      onProgress?.call(0.2, 'Connecting to high-performance compression core...');
      final multipartFile = await http.MultipartFile.fromPath('file', file.path);
      final response = await ApiClient.multipartPost(
        '/pdf/compress',
        files: [multipartFile],
        fields: {'level': level},
      );

      if (response is Map && response.containsKey('compressedSizeBytes')) {
        onProgress?.call(0.7, 'Applying adaptive stream optimization...');

        final origSize = (response['originalSizeBytes'] as num?)?.toInt() ?? await file.length();
        final compSize = (response['compressedSizeBytes'] as num?)?.toInt() ?? origSize;
        final reductionPct = (response['reductionPercentage'] as num?)?.toDouble() ?? 0.0;
        final isReduced = response['isReduced'] as bool? ?? (compSize < origSize);

        final vaultDir = await LocalPdfService.getLocalVaultDirectory();
        final localFile = File('${vaultDir.path}/$title.pdf');

        final docJson = response['document'] as Map<String, dynamic>?;
        final docId = docJson?['id']?.toString();

        if (docId != null) {
          final bytes = await ApiClient.downloadBytes('/documents/$docId/download');
          await localFile.writeAsBytes(bytes, flush: true);
        } else {
          await file.copy(localFile.path);
        }

        final docModel = DocumentModel(
          id: docId ?? 'compressed-${DateTime.now().millisecondsSinceEpoch}',
          title: title,
          fileName: '$title.pdf',
          mimeType: 'application/pdf',
          fileSizeBytes: compSize,
          storagePath: localFile.path,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
          syncStatus: docId != null ? SyncStatus.synced : SyncStatus.localOnly,
        );

        onProgress?.call(1.0, 'Compression completed successfully.');

        return CompressPdfExecutionResult(
          document: docModel,
          outputFile: localFile,
          originalSizeBytes: origSize,
          compressedSizeBytes: compSize,
          spaceSavedBytes: origSize > compSize ? origSize - compSize : 0,
          reductionPercentage: reductionPct,
          isReduced: isReduced,
          targetMet: true,
          duration: const Duration(seconds: 1),
          detectedType: DocumentContentType.mixed,
          pageCount: 1,
          imagesOptimizedCount: 1,
          summaryMessage: isReduced ? 'Reduced by $reductionPct%' : 'Document maximally optimized',
          preset: level == 'low'
              ? CompressionPreset.low
              : (level == 'high' ? CompressionPreset.high : CompressionPreset.medium),
        );
      }
    } catch (_) {
      // Backend unavailable or offline: smoothly fall through to on-device compression
    }

    // 2. Client-Side On-Device Adaptive Fallback (Tier 1)
    CompressionPreset preset = CompressionPreset.medium;
    if (level == 'low') preset = CompressionPreset.low;
    if (level == 'high') preset = CompressionPreset.high;

    final config = CompressPdfConfig(
      preset: preset,
      advanced: AdvancedCompressionSettings.fromPreset(preset),
    );

    return executeSmartCompression(
      file: file,
      config: config,
      outputTitle: title,
      onProgress: onProgress,
    );
      },
    );
  }
}
