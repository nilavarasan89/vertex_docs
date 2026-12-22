import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import '../../../core/services/tool_activity_tracker.dart';
import '../../../core/utils/file_utils.dart';
import '../../documents/models/document_model.dart';

/// Information regarding a single PDF page within an analyzed document.
class PdfPageInfo {
  final int pageIndex; // 1-based page index
  final Size size;
  final sf.PdfPageOrientation orientation;
  final String formatDescription;
  final String fingerprint;
  final bool isPotentiallyBlank;
  final String textPreview;

  const PdfPageInfo({
    required this.pageIndex,
    required this.size,
    required this.orientation,
    required this.formatDescription,
    required this.fingerprint,
    required this.isPotentiallyBlank,
    required this.textPreview,
  });
}

/// Analysis metadata for a single input PDF file.
class PdfDocumentAnalysis {
  final File file;
  final String fileName;
  final int fileSizeBytes;
  final int pageCount;
  final bool isValid;
  final bool isEncrypted;
  final String? validationError;
  final List<PdfPageInfo> pages;
  final bool hasMixedOrientations;
  final bool hasMixedSizes;

  const PdfDocumentAnalysis({
    required this.file,
    required this.fileName,
    required this.fileSizeBytes,
    required this.pageCount,
    required this.isValid,
    required this.isEncrypted,
    this.validationError,
    required this.pages,
    required this.hasMixedOrientations,
    required this.hasMixedSizes,
  });

  String get formattedSize => FileUtils.formatBytes(fileSizeBytes);
}

/// Detected candidate duplicate page between two files/pages.
class DuplicatePageCandidate {
  final int sourceFileIndex;
  final String sourceFileName;
  final int sourcePageIndex; // 1-based
  final int targetFileIndex;
  final String targetFileName;
  final int targetPageIndex; // 1-based
  final String fingerprint;
  final String textPreview;

  const DuplicatePageCandidate({
    required this.sourceFileIndex,
    required this.sourceFileName,
    required this.sourcePageIndex,
    required this.targetFileIndex,
    required this.targetFileName,
    required this.targetPageIndex,
    required this.fingerprint,
    required this.textPreview,
  });

  String get uniqueKey =>
      '$targetFileIndex-$targetPageIndex'; // Target page to potentially omit
}

/// A recommendation for optimizing the merge sequence.
class MergeRecommendation {
  final String title;
  final String reason;
  final List<int> recommendedFileIndices;

  const MergeRecommendation({
    required this.title,
    required this.reason,
    required this.recommendedFileIndices,
  });
}

/// Consolidated multi-document analysis before merging.
class ComprehensiveMergeAnalysis {
  final List<PdfDocumentAnalysis> documentAnalyses;
  final int totalFiles;
  final int totalPages;
  final int totalSizeBytes;
  final bool hasMixedOrientations;
  final bool hasMixedSizes;
  final int potentialBlankPagesCount;
  final List<DuplicatePageCandidate> duplicateCandidates;
  final MergeRecommendation? recommendation;

  const ComprehensiveMergeAnalysis({
    required this.documentAnalyses,
    required this.totalFiles,
    required this.totalPages,
    required this.totalSizeBytes,
    required this.hasMixedOrientations,
    required this.hasMixedSizes,
    required this.potentialBlankPagesCount,
    required this.duplicateCandidates,
    this.recommendation,
  });

  String get formattedTotalSize => FileUtils.formatBytes(totalSizeBytes);
}

/// Telemetry metrics recorded during the merge execution.
class MergeTelemetry {
  final int inputFilesCount;
  final int inputPagesCount;
  final int outputPageCount;
  final int outputSizeBytes;
  final Duration duration;
  final int duplicatesOmitted;

  const MergeTelemetry({
    required this.inputFilesCount,
    required this.inputPagesCount,
    required this.outputPageCount,
    required this.outputSizeBytes,
    required this.duration,
    required this.duplicatesOmitted,
  });

  String get formattedOutputSize => FileUtils.formatBytes(outputSizeBytes);
  String get formattedDuration => '${duration.inMilliseconds} ms';
}

/// Result returned upon successful execution of Merge PDF.
class MergePdfEngineResult {
  final DocumentModel document;
  final File outputFile;
  final MergeTelemetry telemetry;
  final ComprehensiveMergeAnalysis analysis;

  const MergePdfEngineResult({
    required this.document,
    required this.outputFile,
    required this.telemetry,
    required this.analysis,
  });
}

/// Custom exception thrown by [MergePdfEngine].
class MergePdfException implements Exception {
  final String message;
  final String? failedFileName;
  final int? failedFileIndex;

  const MergePdfException(
    this.message, {
    this.failedFileName,
    this.failedFileIndex,
  });

  @override
  String toString() => message;
}

/// Production-grade on-device PDF Merge Engine.
class MergePdfEngine {
  /// Internal directory for saved Local Vault documents.
  static Future<Directory> getLocalVaultDirectory() async {
    Directory baseDir;
    try {
      baseDir = await getApplicationDocumentsDirectory();
    } catch (_) {
      baseDir = Directory.systemTemp;
    }
    final vaultDir = Directory('${baseDir.path}/vault_documents');
    if (!await vaultDir.exists()) {
      await vaultDir.create(recursive: true);
    }
    return vaultDir;
  }

  /// Classifies standard page dimensions (A4, Letter, Legal, etc.).
  static String classifyPageFormat(Size size) {
    final w = min(size.width, size.height);
    final h = max(size.width, size.height);

    // Standard points (72 points/inch)
    // A4: 595.28 x 841.89
    if ((w - 595).abs() < 10 && (h - 842).abs() < 10) return 'A4';
    // Letter: 612 x 792
    if ((w - 612).abs() < 10 && (h - 792).abs() < 10) return 'Letter';
    // Legal: 612 x 1008
    if ((w - 612).abs() < 10 && (h - 1008).abs() < 10) return 'Legal';
    // A3: 841.89 x 1190.55
    if ((w - 842).abs() < 10 && (h - 1191).abs() < 10) return 'A3';
    // A5: 419.53 x 595.28
    if ((w - 420).abs() < 10 && (h - 595).abs() < 10) return 'A5';

    return '${w.round()}x${h.round()} pt';
  }

  /// Validates and analyzes a single PDF document.
  static Future<PdfDocumentAnalysis> analyzeSingleDocument(
    File file, {
    String? password,
  }) async {
    final fileName = file.path.split(RegExp(r'[\\/]')).last;

    if (!await file.exists()) {
      return PdfDocumentAnalysis(
        file: file,
        fileName: fileName,
        fileSizeBytes: 0,
        pageCount: 0,
        isValid: false,
        isEncrypted: false,
        validationError: 'File does not exist on device storage.',
        pages: const [],
        hasMixedOrientations: false,
        hasMixedSizes: false,
      );
    }

    final fileSize = await file.length();
    if (fileSize == 0) {
      return PdfDocumentAnalysis(
        file: file,
        fileName: fileName,
        fileSizeBytes: 0,
        pageCount: 0,
        isValid: false,
        isEncrypted: false,
        validationError: 'File is empty (0 bytes).',
        pages: const [],
        hasMixedOrientations: false,
        hasMixedSizes: false,
      );
    }

    Uint8List bytes;
    try {
      bytes = file.existsSync() ? file.readAsBytesSync() : await file.readAsBytes();
    } catch (e) {
      return PdfDocumentAnalysis(
        file: file,
        fileName: fileName,
        fileSizeBytes: fileSize,
        pageCount: 0,
        isValid: false,
        isEncrypted: false,
        validationError: 'Unable to read file bytes: $e',
        pages: const [],
        hasMixedOrientations: false,
        hasMixedSizes: false,
      );
    }

    // Check %PDF- signature in first 1024 bytes
    final headerSlice = bytes.take(min(bytes.length, 1024)).toList();
    final headerString = latin1.decode(headerSlice, allowInvalid: true);
    if (!headerString.contains('%PDF-')) {
      return PdfDocumentAnalysis(
        file: file,
        fileName: fileName,
        fileSizeBytes: fileSize,
        pageCount: 0,
        isValid: false,
        isEncrypted: false,
        validationError: 'File is corrupted or not a valid PDF (missing %PDF- header).',
        pages: const [],
        hasMixedOrientations: false,
        hasMixedSizes: false,
      );
    }

    sf.PdfDocument? doc;
    bool isEncrypted = false;
    try {
      if (password != null && password.isNotEmpty) {
        doc = sf.PdfDocument(inputBytes: bytes, password: password);
      } else {
        doc = sf.PdfDocument(inputBytes: bytes);
      }
    } catch (e) {
      final err = e.toString().toLowerCase();
      if (err.contains('password') || err.contains('encrypted')) {
        isEncrypted = true;
        return PdfDocumentAnalysis(
          file: file,
          fileName: fileName,
          fileSizeBytes: fileSize,
          pageCount: 0,
          isValid: false,
          isEncrypted: true,
          validationError: 'Password protected. Please provide document password.',
          pages: const [],
          hasMixedOrientations: false,
          hasMixedSizes: false,
        );
      }

      return PdfDocumentAnalysis(
        file: file,
        fileName: fileName,
        fileSizeBytes: fileSize,
        pageCount: 0,
        isValid: false,
        isEncrypted: false,
        validationError: 'Corrupted or unreadable PDF document: $e',
        pages: const [],
        hasMixedOrientations: false,
        hasMixedSizes: false,
      );
    }

    try {
      final pageCount = doc.pages.count;
      final pages = <PdfPageInfo>[];
      bool hasPortrait = false;
      bool hasLandscape = false;
      Size? firstSize;
      bool hasMixedSizes = false;

      sf.PdfTextExtractor? extractor;
      try {
        extractor = sf.PdfTextExtractor(doc);
      } catch (_) {}

      for (int i = 0; i < pageCount; i++) {
        final page = doc.pages[i];
        final size = page.size;
        final isRotated = page.rotation == sf.PdfPageRotateAngle.rotateAngle90 ||
            page.rotation == sf.PdfPageRotateAngle.rotateAngle270;
        final effWidth = isRotated ? size.height : size.width;
        final effHeight = isRotated ? size.width : size.height;

        final orientation = effWidth > effHeight
            ? sf.PdfPageOrientation.landscape
            : sf.PdfPageOrientation.portrait;

        if (orientation == sf.PdfPageOrientation.portrait) {
          hasPortrait = true;
        } else {
          hasLandscape = true;
        }

        if (firstSize == null) {
          firstSize = size;
        } else if ((firstSize.width - size.width).abs() > 2 ||
            (firstSize.height - size.height).abs() > 2) {
          hasMixedSizes = true;
        }

        String pageText = '';
        if (extractor != null) {
          try {
            pageText = extractor.extractText(
              startPageIndex: i,
              endPageIndex: i,
            ).trim();
          } catch (_) {}
        }

        final isBlank = pageText.isEmpty;
        final preview = pageText.length > 120
            ? '${pageText.substring(0, 120)}...'
            : pageText;

        // Fingerprint combines normalized dimensions + text hash
        final normalizedDims = '${size.width.round()}x${size.height.round()}';
        final textSignature = pageText.isEmpty
            ? 'blank'
            : '${pageText.length}_${pageText.hashCode}';
        final fingerprint = '$normalizedDims#$textSignature';

        pages.add(
          PdfPageInfo(
            pageIndex: i + 1,
            size: size,
            orientation: orientation,
            formatDescription: classifyPageFormat(size),
            fingerprint: fingerprint,
            isPotentiallyBlank: isBlank,
            textPreview: preview,
          ),
        );
      }

      return PdfDocumentAnalysis(
        file: file,
        fileName: fileName,
        fileSizeBytes: fileSize,
        pageCount: pageCount,
        isValid: true,
        isEncrypted: isEncrypted,
        pages: pages,
        hasMixedOrientations: hasPortrait && hasLandscape,
        hasMixedSizes: hasMixedSizes,
      );
    } finally {
      try {
        doc.dispose();
      } catch (_) {}
    }
  }

  /// Runs multi-document analysis: aggregates telemetry, checks duplicates & order recommendations.
  static Future<ComprehensiveMergeAnalysis> analyzeDocumentSet(
    List<File> files, {
    Map<String, String>? passwords,
  }) async {
    final analyses = <PdfDocumentAnalysis>[];
    int totalPages = 0;
    int totalBytes = 0;
    bool anyMixedOrientations = false;
    bool anyMixedSizes = false;
    int totalBlankPages = 0;

    for (int fIdx = 0; fIdx < files.length; fIdx++) {
      final file = files[fIdx];
      final pwd = passwords?[file.path];
      final analysis = await analyzeSingleDocument(file, password: pwd);
      analyses.add(analysis);

      if (analysis.isValid) {
        totalPages += analysis.pageCount;
        totalBytes += analysis.fileSizeBytes;
        if (analysis.hasMixedOrientations) anyMixedOrientations = true;
        if (analysis.hasMixedSizes) anyMixedSizes = true;
        totalBlankPages +=
            analysis.pages.where((p) => p.isPotentiallyBlank).length;
      }
    }

    // Check cross-document orientation/size uniformity
    bool seenPortrait = false;
    bool seenLandscape = false;
    for (final a in analyses.where((a) => a.isValid)) {
      for (final p in a.pages) {
        if (p.orientation == sf.PdfPageOrientation.portrait) {
          seenPortrait = true;
        } else {
          seenLandscape = true;
        }
      }
    }
    if (seenPortrait && seenLandscape) {
      anyMixedOrientations = true;
    }

    if (analyses.length > 1) {
      final firstValid = analyses.firstWhere((a) => a.isValid, orElse: () => analyses.first);
      if (firstValid.pages.isNotEmpty) {
        final refSize = firstValid.pages.first.size;
        for (final a in analyses.where((a) => a.isValid)) {
          for (final p in a.pages) {
            if ((p.size.width - refSize.width).abs() > 2 ||
                (p.size.height - refSize.height).abs() > 2) {
              anyMixedSizes = true;
              break;
            }
          }
        }
      }
    }

    // Duplicate Page Candidate Detection (excluding blank pages to prevent false positives)
    final duplicateCandidates = <DuplicatePageCandidate>[];
    final seenFingerprints = <String, Map<String, dynamic>>{};

    for (int fIdx = 0; fIdx < analyses.length; fIdx++) {
      final a = analyses[fIdx];
      if (!a.isValid) continue;

      for (final page in a.pages) {
        if (page.isPotentiallyBlank) continue; // Don't match blanks

        final fp = page.fingerprint;
        if (seenFingerprints.containsKey(fp)) {
          final original = seenFingerprints[fp]!;
          duplicateCandidates.add(
            DuplicatePageCandidate(
              sourceFileIndex: original['fileIndex'] as int,
              sourceFileName: original['fileName'] as String,
              sourcePageIndex: original['pageIndex'] as int,
              targetFileIndex: fIdx,
              targetFileName: a.fileName,
              targetPageIndex: page.pageIndex,
              fingerprint: fp,
              textPreview: page.textPreview,
            ),
          );
        } else {
          seenFingerprints[fp] = {
            'fileIndex': fIdx,
            'fileName': a.fileName,
            'pageIndex': page.pageIndex,
          };
        }
      }
    }

    // Merge Recommendation (Natural Sort Order check)
    MergeRecommendation? recommendation;
    if (files.length > 1) {
      final indexedNames = List.generate(
        files.length,
        (i) => MapEntry(i, files[i].path.split(RegExp(r'[\\/]')).last),
      );

      final naturalSorted = List.of(indexedNames)
        ..sort((a, b) => _naturalCompare(a.value, b.value));

      final naturalIndices = naturalSorted.map((e) => e.key).toList();
      final isDifferentOrder = !listEquals(
        naturalIndices,
        List.generate(files.length, (i) => i),
      );

      if (isDifferentOrder) {
        recommendation = MergeRecommendation(
          title: 'Natural Number Sequence Detected',
          reason:
              'Files have numeric or alphabetical sequences (${naturalSorted.map((e) => e.value).join(", ")}).',
          recommendedFileIndices: naturalIndices,
        );
      }
    }

    return ComprehensiveMergeAnalysis(
      documentAnalyses: analyses,
      totalFiles: files.length,
      totalPages: totalPages,
      totalSizeBytes: totalBytes,
      hasMixedOrientations: anyMixedOrientations,
      hasMixedSizes: anyMixedSizes,
      potentialBlankPagesCount: totalBlankPages,
      duplicateCandidates: duplicateCandidates,
      recommendation: recommendation,
    );
  }

  /// Natural Alphanumeric Sort Comparator.
  static int _naturalCompare(String a, String b) {
    final regex = RegExp(r'(\d+|\D+)');
    final aMatches = regex.allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
    final bMatches = regex.allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();

    final minLen = min(aMatches.length, bMatches.length);
    for (int i = 0; i < minLen; i++) {
      final aPart = aMatches[i];
      final bPart = bMatches[i];

      final aNum = int.tryParse(aPart);
      final bNum = int.tryParse(bPart);

      if (aNum != null && bNum != null) {
        final diff = aNum.compareTo(bNum);
        if (diff != 0) return diff;
      } else {
        final diff = aPart.compareTo(bPart);
        if (diff != 0) return diff;
      }
    }
    return aMatches.length.compareTo(bMatches.length);
  }

  /// Primary Merge Execution Method.
  static Future<MergePdfEngineResult> mergePdfs({
    required List<File> files,
    Map<String, String>? passwords,
    Set<String>? excludedPageKeys, // Set of "$fileIndex-$pageIndex"
    String? outputTitle,
    File? customOutputFile,
    ComprehensiveMergeAnalysis? precomputedAnalysis,
    void Function(double progress, String step)? onProgress,
    bool Function()? isCancelled,
  }) {
    return ToolActivityTracker.trackOperation(
      toolId: 'merge-pdf',
      toolName: 'PDF Merge',
      metadata: {'fileCount': files.length},
      action: () async {
    final stopwatch = Stopwatch()..start();

    if (files.length < 2) {
      throw const MergePdfException('At least 2 PDF files are required for merging.');
    }

    if (isCancelled?.call() == true) {
      throw const MergePdfException('Merge operation was cancelled by user.');
    }

    onProgress?.call(0.05, 'Validating input files and security posture...');

    if (isCancelled?.call() == true) {
      throw const MergePdfException('Merge operation was cancelled by user.');
    }

    // Validate precomputed analysis if provided
    if (precomputedAnalysis != null) {
      for (int i = 0; i < precomputedAnalysis.documentAnalyses.length; i++) {
        final docAnalysis = precomputedAnalysis.documentAnalyses[i];
        if (!docAnalysis.isValid) {
          throw MergePdfException(
            'File ${i + 1} ("${docAnalysis.fileName}") cannot be merged: ${docAnalysis.validationError ?? "Invalid PDF"}',
            failedFileName: docAnalysis.fileName,
            failedFileIndex: i,
          );
        }
      }
    }

    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final rawTitle = outputTitle?.trim().isNotEmpty == true
        ? outputTitle!.trim()
        : 'Merged_Document_${timestamp % 10000}';
    final safeFileName =
        '${rawTitle.replaceAll(RegExp(r'[^a-zA-Z0-9_\-\.]'), '_')}.pdf';

    File targetFile;
    if (customOutputFile != null) {
      targetFile = customOutputFile;
    } else {
      final vaultDir = await getLocalVaultDirectory();
      targetFile = File('${vaultDir.path}/$safeFileName');
    }

    onProgress?.call(0.15, 'Merging ${files.length} PDF documents in background...');

    final tempDir = await Directory.systemTemp.createTemp('vertex_merge_');
    final isolateReq = _MergeIsolateRequest(
      filePaths: files.map((f) => f.path).toList(),
      passwords: passwords ?? const {},
      excludedPageKeys: excludedPageKeys ?? const {},
      targetPath: targetFile.path,
      tempDirPath: tempDir.path,
    );

    final receivePort = ReceivePort();
    _MergeIsolateResponse? isolateRes;
    Object? isolateError;
    final completer = Completer<void>();

    final sub = receivePort.listen((msg) {
      if (msg is Map && msg['type'] == 'progress') {
        final p = (msg['progress'] as num?)?.toDouble() ?? 0.2;
        final s = msg['step']?.toString() ?? 'Merging PDFs...';
        onProgress?.call(p, s);
      } else if (msg is Map && msg['type'] == 'result') {
        isolateRes = msg['data'] as _MergeIsolateResponse;
        if (!completer.isCompleted) completer.complete();
      } else if (msg is Map && msg['type'] == 'error') {
        isolateError = msg['error'];
        if (!completer.isCompleted) completer.complete();
      }
    });

    try {
      await Isolate.spawn(
        _mergeIsolateEntry,
        {'req': isolateReq, 'sendPort': receivePort.sendPort},
      );
      await completer.future;
    } finally {
      await sub.cancel();
      receivePort.close();
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {}
    }

    if (isolateError != null) {
      if (isolateError is MergePdfException) throw isolateError!;
      throw MergePdfException(isolateError.toString());
    }
    if (isolateRes == null) {
      throw const MergePdfException('Merge isolate terminated without a result.');
    }
    final resData = isolateRes!;

    if (isCancelled?.call() == true) {
      try {
        if (await targetFile.exists()) await targetFile.delete();
      } catch (_) {}
      throw const MergePdfException('Merge operation was cancelled by user.');
    }

    onProgress?.call(0.96, 'Finalizing merged document...');
    stopwatch.stop();

    final telemetry = MergeTelemetry(
      inputFilesCount: files.length,
      inputPagesCount: resData.inputPagesCount,
      outputPageCount: resData.outputPagesCount,
      outputSizeBytes: resData.fileSize,
      duration: stopwatch.elapsed,
      duplicatesOmitted: resData.duplicatesOmitted,
    );

    final analysis = precomputedAnalysis ??
        ComprehensiveMergeAnalysis(
          documentAnalyses: [
            for (int i = 0; i < files.length; i++)
              PdfDocumentAnalysis(
                file: files[i],
                fileName: files[i].path.split(RegExp(r'[\\/]')).last,
                fileSizeBytes: resData.fileSizes[i],
                pageCount: resData.filePageCounts[i],
                isValid: true,
                isEncrypted: false,
                pages: const [],
                hasMixedOrientations: false,
                hasMixedSizes: false,
              ),
          ],
          totalFiles: files.length,
          totalPages: resData.inputPagesCount,
          totalSizeBytes: resData.fileSizes.fold(0, (a, b) => a + b),
          hasMixedOrientations: false,
          hasMixedSizes: false,
          potentialBlankPagesCount: 0,
          duplicateCandidates: const [],
        );

    final documentId = 'local-merged-$timestamp';
    final document = DocumentModel(
      id: documentId,
      title: rawTitle,
      fileName: safeFileName,
      fileSizeBytes: resData.fileSize,
      mimeType: 'application/pdf',
      storagePath: targetFile.path,
      syncStatus: SyncStatus.localOnly,
      description:
          'Merged PDF (${resData.outputPagesCount} pages from ${files.length} source files)',
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );

    onProgress?.call(1.0, 'Merge completed successfully!');

    return MergePdfEngineResult(
      document: document,
      outputFile: targetFile,
      telemetry: telemetry,
      analysis: analysis,
    );
      },
    );
  }

  /// Batch Merging: merges multiple distinct lists of files into separate output files.
  static Future<List<MergePdfEngineResult>> batchMerge({
    required List<List<File>> batches,
    List<String>? batchTitles,
    void Function(int currentBatch, int totalBatches, double batchProgress, String step)?
        onBatchProgress,
  }) async {
    final results = <MergePdfEngineResult>[];
    for (int i = 0; i < batches.length; i++) {
      final batchFiles = batches[i];
      final title = (batchTitles != null && i < batchTitles.length)
          ? batchTitles[i]
          : 'Batch_Merged_${i + 1}';

      final res = await mergePdfs(
        files: batchFiles,
        outputTitle: title,
        onProgress: (p, s) {
          onBatchProgress?.call(i + 1, batches.length, p, s);
        },
      );
      results.add(res);
    }
    return results;
  }
}

class _MergeIsolateRequest {
  final List<String> filePaths;
  final Map<String, String> passwords;
  final Set<String> excludedPageKeys;
  final String targetPath;
  final String tempDirPath;

  const _MergeIsolateRequest({
    required this.filePaths,
    required this.passwords,
    required this.excludedPageKeys,
    required this.targetPath,
    required this.tempDirPath,
  });
}

class _MergeIsolateResponse {
  final int inputPagesCount;
  final int outputPagesCount;
  final int fileSize;
  final int duplicatesOmitted;
  final List<int> fileSizes;
  final List<int> filePageCounts;

  const _MergeIsolateResponse({
    required this.inputPagesCount,
    required this.outputPagesCount,
    required this.fileSize,
    required this.duplicatesOmitted,
    required this.fileSizes,
    required this.filePageCounts,
  });
}

Future<void> _mergeIsolateEntry(Map<String, dynamic> args) async {
  final req = args['req'] as _MergeIsolateRequest;
  final sendPort = args['sendPort'] as SendPort;
  try {
    final res = await _executeMergeInIsolate(
      req,
      onProgress: (p, step) {
        sendPort.send({'type': 'progress', 'progress': p, 'step': step});
      },
    );
    sendPort.send({'type': 'result', 'data': res});
  } catch (e) {
    sendPort.send({'type': 'error', 'error': e});
  }
}

Future<bool> _hasPdfHeader(File file) async {
  final headerBytes = <int>[];
  await for (final chunk in file.openRead(0, 1024)) {
    headerBytes.addAll(chunk);
    if (headerBytes.length >= 1024) break;
  }
  if (headerBytes.isEmpty) return false;
  final headerString = latin1.decode(headerBytes, allowInvalid: true);
  return headerString.contains('%PDF-');
}

Future<({int inputPages, int outputPages, int duplicatesOmitted, List<int> fileSizes, List<int> filePageCounts})>
    _mergeBatchToFile({
  required List<String> filePaths,
  required int startFileIndex,
  required Map<String, String> passwords,
  required Set<String> excludedPageKeys,
  required String outPath,
  void Function(int completedInBatch, String currentName)? onFileMerged,
}) async {
  final sf.PdfDocument outputDocument = sf.PdfDocument();
  outputDocument.pageSettings.margins.all = 0;

  int inputPagesCount = 0;
  int outputPagesCount = 0;
  int duplicatesOmitted = 0;
  final fileSizes = <int>[];
  final filePageCounts = <int>[];

  List<int>? mergedBytes;
  try {
    for (int i = 0; i < filePaths.length; i++) {
      final fileIdx = startFileIndex + i;
      final path = filePaths[i];
      final file = File(path);
      final fileName = path.split(RegExp(r'[\\/]')).last;

      if (!await file.exists()) {
        throw MergePdfException(
          'File ${fileIdx + 1} ("$fileName") does not exist on device storage.',
          failedFileName: fileName,
          failedFileIndex: fileIdx,
        );
      }

      final length = await file.length();
      if (length == 0) {
        throw MergePdfException(
          'File ${fileIdx + 1} ("$fileName") is empty (0 bytes).',
          failedFileName: fileName,
          failedFileIndex: fileIdx,
        );
      }

      if (!await _hasPdfHeader(file)) {
        throw MergePdfException(
          'File ${fileIdx + 1} ("$fileName") is corrupted or not a valid PDF.',
          failedFileName: fileName,
          failedFileIndex: fileIdx,
        );
      }

      Uint8List? bytes = await file.readAsBytes();
      fileSizes.add(bytes.length);

      final pwd = passwords[path];
      sf.PdfDocument? sourceDoc;
      try {
        if (pwd != null && pwd.isNotEmpty) {
          sourceDoc = sf.PdfDocument(inputBytes: bytes, password: pwd);
        } else {
          sourceDoc = sf.PdfDocument(inputBytes: bytes);
        }
      } catch (e) {
        bytes = null;
        throw MergePdfException(
          'Failed to decrypt or load "$fileName": $e',
          failedFileName: fileName,
          failedFileIndex: fileIdx,
        );
      }
      bytes = null; // Allow GC of raw input buffer while Syncfusion holds parsed doc

      try {
        final count = sourceDoc.pages.count;
        filePageCounts.add(count);
        inputPagesCount += count;

        final sections = outputDocument.sections;
        if (sections == null) {
          throw const MergePdfException(
            'Unable to initialize output PDF sections.',
          );
        }

        for (int pIdx = 0; pIdx < count; pIdx++) {
          final pageNumber = pIdx + 1;
          final pageKey = '$fileIdx-$pageNumber';
          if (excludedPageKeys.contains(pageKey)) {
            duplicatesOmitted++;
            continue;
          }

          final sourcePage = sourceDoc.pages[pIdx];
          final rawSize = sourcePage.size;
          final safeSize = (rawSize.width > 0 && rawSize.height > 0)
              ? rawSize
              : const Size(595.28, 841.89);

          final sf.PdfTemplate template;
          try {
            template = sourcePage.createTemplate();
          } catch (e) {
            throw MergePdfException(
              'Failed to render page $pageNumber of "$fileName": $e',
              failedFileName: fileName,
              failedFileIndex: fileIdx,
            );
          }

          final section = sections.add();
          section.pageSettings.margins.all = 0;
          if (safeSize.width > safeSize.height) {
            section.pageSettings.orientation = sf.PdfPageOrientation.landscape;
            section.pageSettings.size = Size(safeSize.height, safeSize.width);
          } else {
            section.pageSettings.orientation = sf.PdfPageOrientation.portrait;
            section.pageSettings.size = safeSize;
          }

          final newPage = section.pages.add();
          newPage.rotation = sourcePage.rotation;
          newPage.graphics.drawPdfTemplate(
            template,
            const Offset(0, 0),
            safeSize,
          );
          outputPagesCount++;
        }
      } finally {
        try {
          sourceDoc.dispose();
        } catch (_) {}
      }

      onFileMerged?.call(i + 1, fileName);
      await Future<void>.delayed(Duration.zero);
    }

    if (outputPagesCount == 0) {
      throw const MergePdfException('Output document has no pages to save.');
    }

    mergedBytes = await outputDocument.save();
    outputDocument.dispose();

    final outFile = File(outPath);
    await outFile.writeAsBytes(mergedBytes, flush: true);
    mergedBytes = null;

    return (
      inputPages: inputPagesCount,
      outputPages: outputPagesCount,
      duplicatesOmitted: duplicatesOmitted,
      fileSizes: fileSizes,
      filePageCounts: filePageCounts,
    );
  } on OutOfMemoryError {
    try {
      outputDocument.dispose();
    } catch (_) {}
    throw const MergePdfException(
      'Insufficient device memory to merge these PDFs. Try merging fewer or smaller files.',
    );
  } catch (e) {
    try {
      outputDocument.dispose();
    } catch (_) {}
    if (e is MergePdfException) rethrow;
    throw MergePdfException('Failed to merge documents: $e');
  } finally {
    mergedBytes = null;
  }
}

Future<_MergeIsolateResponse> _executeMergeInIsolate(
  _MergeIsolateRequest req, {
  void Function(double progress, String step)? onProgress,
}) async {
  try {
    final totalFiles = req.filePaths.length;
    final allSizes = <int>[];
    final allPageCounts = <int>[];
    int totalInputPages = 0;
    int totalOutputPages = 0;
    int totalDuplicatesOmitted = 0;

    if (totalFiles > 10) {
      // Chunked two-level merge keeps peak Syncfusion template memory bounded
      // when merging 15-30+ PDFs on mobile devices.
      const chunkSize = 8;
      final chunkPaths = <String>[];
      int processedFiles = 0;

      for (int start = 0; start < totalFiles; start += chunkSize) {
        final end = min(start + chunkSize, totalFiles);
        final batch = req.filePaths.sublist(start, end);
        final chunkPath = '${req.tempDirPath}/chunk_${chunkPaths.length}.pdf';

        final batchRes = await _mergeBatchToFile(
          filePaths: batch,
          startFileIndex: start,
          passwords: req.passwords,
          excludedPageKeys: req.excludedPageKeys,
          outPath: chunkPath,
          onFileMerged: (completedInBatch, name) {
            final overall = processedFiles + completedInBatch;
            final p = 0.18 + (0.62 * (overall / totalFiles));
            onProgress?.call(p, 'Merging file $overall of $totalFiles: $name');
          },
        );

        processedFiles += batch.length;
        totalInputPages += batchRes.inputPages;
        totalOutputPages += batchRes.outputPages;
        totalDuplicatesOmitted += batchRes.duplicatesOmitted;
        allSizes.addAll(batchRes.fileSizes);
        allPageCounts.addAll(batchRes.filePageCounts);
        chunkPaths.add(chunkPath);
      }

      onProgress?.call(0.84, 'Consolidating ${chunkPaths.length} merged batches...');
      final finalBatch = await _mergeBatchToFile(
        filePaths: chunkPaths,
        startFileIndex: 0,
        passwords: const {},
        excludedPageKeys: const {},
        outPath: req.targetPath,
      );
      totalOutputPages = finalBatch.outputPages;
    } else {
      final singleRes = await _mergeBatchToFile(
        filePaths: req.filePaths,
        startFileIndex: 0,
        passwords: req.passwords,
        excludedPageKeys: req.excludedPageKeys,
        outPath: req.targetPath,
        onFileMerged: (completed, name) {
          final p = 0.18 + (0.72 * (completed / totalFiles));
          onProgress?.call(p, 'Merging file $completed of $totalFiles: $name');
        },
      );
      totalInputPages = singleRes.inputPages;
      totalOutputPages = singleRes.outputPages;
      totalDuplicatesOmitted = singleRes.duplicatesOmitted;
      allSizes.addAll(singleRes.fileSizes);
      allPageCounts.addAll(singleRes.filePageCounts);
    }

    onProgress?.call(0.92, 'Verifying merged PDF integrity...');
    final targetFile = File(req.targetPath);
    final fileSize = await targetFile.length();
    if (fileSize == 0) {
      throw const MergePdfException('Generated output file is empty (0 bytes).');
    }

    sf.PdfDocument? verifyDoc;
    try {
      final verifyBytes = await targetFile.readAsBytes();
      verifyDoc = sf.PdfDocument(inputBytes: verifyBytes);
      final verifiedCount = verifyDoc.pages.count;
      if (verifiedCount != totalOutputPages) {
        throw MergePdfException(
          'Integrity check mismatch: expected $totalOutputPages pages, got $verifiedCount.',
        );
      }
    } catch (e) {
      if (e is MergePdfException) rethrow;
      throw MergePdfException('Output verification failed: $e');
    } finally {
      try {
        verifyDoc?.dispose();
      } catch (_) {}
    }

    return _MergeIsolateResponse(
      inputPagesCount: totalInputPages,
      outputPagesCount: totalOutputPages,
      fileSize: fileSize,
      duplicatesOmitted: totalDuplicatesOmitted,
      fileSizes: allSizes,
      filePageCounts: allPageCounts,
    );
  } on OutOfMemoryError {
    throw const MergePdfException(
      'Insufficient device memory to complete this merge. Please try with fewer or smaller files.',
    );
  } catch (e) {
    if (e is MergePdfException) rethrow;
    throw MergePdfException('Failed to merge documents: $e');
  }
}
