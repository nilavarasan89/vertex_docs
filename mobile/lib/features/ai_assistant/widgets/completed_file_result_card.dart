import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:open_filex/open_filex.dart';
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import '../../../core/services/download_service.dart';
import '../../../core/theme/ai_agent_theme.dart';
import '../../documents/models/document_model.dart';
import '../../documents/providers/document_provider.dart';
import '../../pdf_intelligence/services/local_pdf_intelligence_service.dart';
import '../../pdf_tools/screens/pdf_annotator_screen.dart';
import '../../pdf_tools/screens/pdf_reader_screen.dart';
import '../../pdf_tools/screens/request_signatures_screen.dart';
import '../../pdf_tools/services/local_pdf_service.dart';
import '../../pdf_tools/widgets/continuous_pdf_preview.dart';
import '../../preview/screens/pdf_preview_screen.dart';
import '../models/ai_message_model.dart';
import '../providers/ai_assistant_provider.dart';

class CompletedFileResultCard extends StatefulWidget {
  final AiMessageModel message;

  const CompletedFileResultCard({
    super.key,
    required this.message,
  });

  @override
  State<CompletedFileResultCard> createState() =>
      _CompletedFileResultCardState();
}

class _CompletedFileResultCardState extends State<CompletedFileResultCard> {
  int _currentPage = 1;
  int _totalPages = 1;
  final Map<int, Uint8List> _pagePreviews = {};
  bool _showRawMarkdown = false;
  bool _showBeforePreview = false;
  Uint8List? _beforePage1Preview;

  @override
  void initState() {
    super.initState();
    _loadPreviewMetadata();
  }

  Future<void> _loadPreviewMetadata() async {
    final path = widget.message.convertedFilePath;
    if (path == null || path.isEmpty) return;
    final file = File(path);
    if (!file.existsSync()) return;

    if (path.toLowerCase().endsWith('.pdf')) {
      try {
        final size = file.lengthSync();
        // Skip heavy inline rasterization on very large PDFs to prevent Android OOM crashes
        if (size <= 0 || size > 20 * 1024 * 1024) return;
        final bytes = file.readAsBytesSync();
        final doc = sf.PdfDocument(inputBytes: bytes);
        final count = doc.pages.count;
        doc.dispose();
        _totalPages = count > 0 ? count : 1;
        await _renderPage(bytes, 1);
      } catch (_) {}
    }
  }

  Future<void> _renderPage(Uint8List bytes, int pageNum) async {
    if (_pagePreviews.containsKey(pageNum)) return;
    try {
      await for (final raster in Printing.raster(
        bytes,
        pages: [pageNum - 1],
        dpi: 72,
      )) {
        final png = await raster.toPng();
        if (!mounted) return;
        setState(() {
          _pagePreviews[pageNum] = png;
        });
        break;
      }
    } catch (_) {}
  }

  Future<void> _goToPage(int page) async {
    if (page < 1 || page > _totalPages) return;
    setState(() => _currentPage = page);
    final path = widget.message.convertedFilePath;
    if (path != null &&
        path.toLowerCase().endsWith('.pdf') &&
        !_pagePreviews.containsKey(page) &&
        File(path).existsSync()) {
      final bytes = await File(path).readAsBytes();
      await _renderPage(bytes, page);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final path = widget.message.convertedFilePath;
    if (path == null || path.isEmpty) {
      return const SizedBox.shrink();
    }
    final fileName = path.split(RegExp(r'[\\/]')).last;
    final file = File(path);
    final sizeBytes = widget.message.fileSizeBytes ??
        (file.existsSync() ? file.lengthSync() : 0);
    final formattedSize = _formatBytes(sizeBytes);
    final ext = fileName.contains('.')
        ? fileName.split('.').last.toUpperCase()
        : 'FILE';

    final origSize = widget.message.toolCall?['originalSize'] as int?;
    final requestedSize = widget.message.toolCall?['requestedSize'] as int?;
    final rawGenFiles = widget.message.toolCall?['generatedFiles'];
    final generatedFiles = rawGenFiles is List
        ? rawGenFiles.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : const <Map<String, dynamic>>[];
    final zipFilePath = widget.message.toolCall?['zipFilePath']?.toString();
    final extraData = widget.message.toolCall?['extraData'] is Map
        ? Map<String, dynamic>.from(widget.message.toolCall!['extraData'] as Map)
        : const <String, dynamic>{};
    final textContent = widget.message.toolCall?['textContent']?.toString();
    final toolId = widget.message.toolCall?['toolId']?.toString() ?? '';
    final reduction =
        (widget.message.toolCall?['reductionPercentage'] as num?)?.toDouble();
    final toolName = widget.message.toolCall?['toolName']?.toString() ?? '';
    final isCompression = toolName.contains('Compress') || reduction != null;

    String heading = 'Conversion successful';
    if (isCompression) {
      heading = 'Compression successful';
    } else if (toolName.contains('Split')) {
      heading = 'Split successful';
    } else if (toolName.contains('Translate')) {
      heading = 'Translation successful';
    } else if (toolId == 'pdf_compare') {
      heading = 'Comparison complete';
    } else if (toolId == 'pdf_redact') {
      heading = 'Redaction completed';
    } else if (toolId == 'pdf_deskew') {
      heading = 'Deskew completed';
    } else if (toolId == 'pdf_to_markdown') {
      heading = 'Markdown conversion successful';
    }

    final meta = _fileTypeMeta(ext);
    final previewImg = _pagePreviews[_currentPage];

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF09120D) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AiAgentTheme.primaryGreen.withValues(alpha: 0.45),
        ),
        boxShadow: [
          BoxShadow(
            color: AiAgentTheme.primaryGreen.withValues(alpha: 0.08),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Success Header
          Row(
            children: [
              const Icon(
                Icons.check_circle_rounded,
                size: 17,
                color: AiAgentTheme.primaryGreen,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  heading,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AiAgentTheme.primaryGreen,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // File Icon + Name + Format/Size + Ready to download
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 48,
                decoration: BoxDecoration(
                  color: meta.badgeBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Center(
                  child: Text(
                    meta.shortLabel,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                      color: meta.badgeFg,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white : const Color(0xFF14231A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    if (isCompression && origSize != null && origSize > 0) ...[
                      Text(
                        'Original: ${_formatBytes(origSize)} → Output: $formattedSize',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: isDark
                              ? const Color(0xFF9EABA2)
                              : const Color(0xFF5E7366),
                        ),
                      ),
                      if (requestedSize != null && requestedSize > 0) ...[
                        Text(
                          'Requested: ${_formatBytes(requestedSize)}${reduction != null && reduction > 0 ? ' · Saved: ${reduction.toStringAsFixed(1)}%' : ''}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AiAgentTheme.primaryGreen,
                          ),
                        ),
                        if (widget.message.toolCall?['targetMet'] is bool)
                          Text(
                            widget.message.toolCall!['targetMet'] == true
                                ? 'Target achieved'
                                : 'Target not achieved (smallest achievable size)',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: widget.message.toolCall!['targetMet'] == true
                                  ? AiAgentTheme.primaryGreen
                                  : Colors.orange.shade700,
                            ),
                          ),
                      ] else if (reduction != null && reduction > 0)
                        Text(
                          'Saved: ${reduction.toStringAsFixed(1)}%',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AiAgentTheme.primaryGreen,
                          ),
                        ),
                    ] else
                      Text(
                        '${meta.formatName} · $formattedSize',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: isDark
                              ? const Color(0xFF9EABA2)
                              : const Color(0xFF5E7366),
                        ),
                      ),
                    const SizedBox(height: 3),
                    const Row(
                      children: [
                        Icon(
                          Icons.download_rounded,
                          size: 13,
                          color: AiAgentTheme.primaryGreen,
                        ),
                        SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            'Ready to download',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AiAgentTheme.primaryGreen,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),

          // Compare PDF circular similarity & page breakdown
          if (toolId == 'pdf_compare' && extraData['similarityPercentage'] != null) ...[
            const SizedBox(height: 10),
            Builder(builder: (context) {
              final sim = (extraData['similarityPercentage'] as num).toDouble();
              final diff = (extraData['differencePercentage'] as num?)?.toDouble() ??
                  double.parse((100.0 - sim).toStringAsFixed(1));
              final tier = extraData['matchTier']?.toString() ?? 'Match';
              final tierColor = sim >= 80
                  ? AiAgentTheme.primaryGreen
                  : (sim >= 50 ? Colors.orange : Colors.redAccent);
              final fileAName = extraData['fileAName']?.toString() ?? 'PDF 1';
              final fileBName = extraData['fileBName']?.toString() ?? 'PDF 2';
              final fileASize = (extraData['fileASize'] as num?)?.toInt() ?? 0;
              final fileBSize = (extraData['fileBSize'] as num?)?.toInt() ?? 0;
              final fileAPages = (extraData['fileAPages'] as num?)?.toInt() ?? 0;
              final fileBPages = (extraData['fileBPages'] as num?)?.toInt() ?? 0;
              final commonTopics = (extraData['commonTopics'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
              final uniqueTopicsA = (extraData['uniqueTopicsA'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
              final uniqueTopicsB = (extraData['uniqueTopicsB'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
              return Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: tierColor.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: tierColor.withValues(alpha: 0.3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF102419) : Colors.white.withValues(alpha: 0.8),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.grey.withValues(alpha: 0.2)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'PDF 1: $fileAName (${_formatBytes(fileASize)}, $fileAPages pages)',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'PDF 2: $fileBName (${_formatBytes(fileBSize)}, $fileBPages pages)',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                    Row(
                      children: [
                        SizedBox(
                          width: 52,
                          height: 52,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              CircularProgressIndicator(
                                value: (sim / 100.0).clamp(0.0, 1.0),
                                strokeWidth: 5,
                                backgroundColor: tierColor.withValues(alpha: 0.2),
                                valueColor: AlwaysStoppedAnimation<Color>(tierColor),
                              ),
                              Text(
                                '${sim.round()}%',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: tierColor),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '$tier • ${sim.toStringAsFixed(1)}% Similar / ${diff.toStringAsFixed(1)}% Diff',
                                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: tierColor),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Matched: ${extraData['matchedPages'] ?? 0} • Modified: ${extraData['modifiedPages'] ?? 0} • Added/Removed: ${(extraData['addedPages'] ?? 0) + (extraData['removedPages'] ?? 0)}',
                                style: const TextStyle(fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (commonTopics.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Common Topics: ${commonTopics.join(", ")}',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF15803D)),
                      ),
                    ],
                    if (uniqueTopicsA.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        'Unique to PDF 1: ${uniqueTopicsA.join(", ")}',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFFB91C1C)),
                      ),
                    ],
                    if (uniqueTopicsB.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        'Unique to PDF 2: ${uniqueTopicsB.join(", ")}',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF92400E)),
                      ),
                    ],
                    if (extraData['pageDiffs'] is List && (extraData['pageDiffs'] as List).isNotEmpty) ...[
                      const SizedBox(height: 8),
                      ...(extraData['pageDiffs'] as List).take(4).map((d) {
                        final m = d as Map;
                        final mods = (m['modifiedPairs'] as List?) ?? const [];
                        final adds = (m['addedParagraphs'] as List?) ?? const [];
                        final rems = (m['removedParagraphs'] as List?) ?? const [];
                        return Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.7),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.grey.withValues(alpha: 0.25)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Page ${m['page']}: +${(m['additions'] as List?)?.length ?? 0} / -${(m['deletions'] as List?)?.length ?? 0} words',
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                              ),
                              for (final mod in mods.take(2))
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        child: Container(
                                          padding: const EdgeInsets.all(5),
                                          decoration: BoxDecoration(
                                            color: Colors.red.withValues(alpha: 0.08),
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            'Orig: ${(mod as Map)['original'] ?? ''}',
                                            style: const TextStyle(fontSize: 10, color: Color(0xFFB91C1C)),
                                            maxLines: 3,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Expanded(
                                        child: Container(
                                          padding: const EdgeInsets.all(5),
                                          decoration: BoxDecoration(
                                            color: Colors.amber.withValues(alpha: 0.14),
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            'Mod: ${mod['modified'] ?? ''}',
                                            style: const TextStyle(fontSize: 10, color: Color(0xFF92400E)),
                                            maxLines: 3,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              for (final add in adds.take(2))
                                Padding(
                                  padding: const EdgeInsets.only(top: 3),
                                  child: Text(
                                    '+ $add',
                                    style: const TextStyle(fontSize: 10.5, color: Color(0xFF15803D)),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              for (final rem in rems.take(2))
                                Padding(
                                  padding: const EdgeInsets.only(top: 3),
                                  child: Text(
                                    '- $rem',
                                    style: const TextStyle(fontSize: 10.5, color: Color(0xFFB91C1C)),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                          ),
                        );
                      }),
                    ],
                    if (textContent != null && textContent.trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        textContent.trim(),
                        style: const TextStyle(fontSize: 11, height: 1.35),
                        maxLines: 6,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              );
            }),
            if (zipFilePath != null && zipFilePath.isNotEmpty && File(zipFilePath).existsSync()) ...[
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => _downloadFile(context, zipFilePath),
                  icon: const Icon(Icons.folder_zip_outlined, size: 16),
                  label: const Text('Download All (ZIP)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AiAgentTheme.primaryGreen,
                    side: BorderSide(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.6)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
            ],
          ],

          // Redact PDF summary badge & Before/After toggle (Image 6)
          if (toolId == 'pdf_redact' && extraData['redactedCount'] != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Chip(
                  avatar: const Icon(Icons.shield_rounded, size: 15, color: AiAgentTheme.primaryGreen),
                  label: Text('${extraData['redactedCount']} Item(s) Redacted', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                  visualDensity: VisualDensity.compact,
                ),
                const Spacer(),
                if (extraData['originalFilePath'] != null)
                  TextButton(
                    onPressed: () async {
                      setState(() => _showBeforePreview = !_showBeforePreview);
                      if (_showBeforePreview && _beforePage1Preview == null) {
                        final orig = File(extraData['originalFilePath'].toString());
                        if (orig.existsSync()) {
                          await for (final r in Printing.raster(await orig.readAsBytes(), pages: [0], dpi: 72)) {
                            final png = await r.toPng();
                            if (mounted) setState(() => _beforePage1Preview = png);
                            break;
                          }
                        }
                      }
                    },
                    child: Text(_showBeforePreview ? 'Show Redacted' : 'Show Original', style: const TextStyle(fontSize: 11)),
                  ),
              ],
            ),
            if (_showBeforePreview && _beforePage1Preview != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.memory(_beforePage1Preview!, height: 150, fit: BoxFit.contain),
              ),
          ],

          // Rendered / Raw Markdown preview (Image 1)
          if (toolId == 'pdf_to_markdown' && textContent != null && textContent.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                ChoiceChip(
                  label: const Text('Rendered', style: TextStyle(fontSize: 11)),
                  selected: !_showRawMarkdown,
                  onSelected: (_) => setState(() => _showRawMarkdown = false),
                  visualDensity: VisualDensity.compact,
                ),
                const SizedBox(width: 6),
                ChoiceChip(
                  label: const Text('Raw .md', style: TextStyle(fontSize: 11)),
                  selected: _showRawMarkdown,
                  onSelected: (_) => setState(() => _showRawMarkdown = true),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Container(
              constraints: const BoxConstraints(maxHeight: 160),
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF102419) : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: isDark ? const Color(0xFF1E3D2B) : const Color(0xFFE2E8F0)),
              ),
              child: SingleChildScrollView(
                child: _showRawMarkdown
                    ? SelectableText(
                        textContent,
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                      )
                    : MarkdownBody(data: textContent),
              ),
            ),
          ],

          // Repair diagnostics & warnings
          if (toolId == 'pdf_repair' && extraData['repairsApplied'] is List && (extraData['repairsApplied'] as List).isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF102419) : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: isDark ? const Color(0xFF1E3D2B) : const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final r in (extraData['repairsApplied'] as List))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Text('• $r', style: const TextStyle(fontSize: 11)),
                    ),
                ],
              ),
            ),
          ],

          if (extraData['warning'] is String && (extraData['warning'] as String).trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.amber.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.amber.withValues(alpha: 0.45)),
              ),
              child: Text(
                extraData['warning'].toString(),
                style: TextStyle(
                  fontSize: 11,
                  color: isDark ? Colors.amber.shade200 : Colors.amber.shade900,
                ),
              ),
            ),
          ],

          // Inline summary / OCR / Question Generator / Reader preview
          if ((toolId == 'pdf_summarize' ||
                  toolId == 'pdf_ocr' ||
                  toolId == 'ai_question_generator' ||
                  toolId == 'pdf_reader') &&
              textContent != null &&
              textContent.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              constraints: const BoxConstraints(maxHeight: 160),
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF102419) : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: isDark ? const Color(0xFF1E3D2B) : const Color(0xFFE2E8F0)),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  textContent,
                  style: const TextStyle(fontSize: 11.5, height: 1.4),
                ),
              ),
            ),
          ],

          if (extraData['openScreen'] == 'pdf_reader' ||
              extraData['openScreen'] == 'pdf_annotator' ||
              extraData['openScreen'] == 'request_signatures') ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () {
                  final targetPath = extraData['inputFilePath']?.toString() ?? path;
                  final targetName = extraData['fileName']?.toString() ?? fileName;
                  if (extraData['openScreen'] == 'pdf_reader' && targetPath.isNotEmpty) {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => PdfReaderScreen(
                          initialFile: File(targetPath),
                          initialFileName: targetName,
                        ),
                      ),
                    );
                  } else if (extraData['openScreen'] == 'pdf_annotator' && targetPath.isNotEmpty) {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => PdfAnnotatorScreen(
                          initialFile: File(targetPath),
                          initialFileName: targetName,
                        ),
                      ),
                    );
                  } else if (extraData['openScreen'] == 'request_signatures') {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => RequestSignaturesScreen(
                          initialFile: targetPath.isNotEmpty ? File(targetPath) : null,
                          initialFileName: targetName.isNotEmpty ? targetName : null,
                        ),
                      ),
                    );
                  }
                },
                icon: Icon(
                  extraData['openScreen'] == 'pdf_reader'
                      ? Icons.menu_book_rounded
                      : extraData['openScreen'] == 'pdf_annotator'
                          ? Icons.draw_rounded
                          : Icons.verified_user_rounded,
                  size: 16,
                ),
                label: Text(
                  extraData['openScreen'] == 'pdf_reader'
                      ? 'Open in PDF Reader'
                      : extraData['openScreen'] == 'pdf_annotator'
                          ? 'Open PDF Annotator'
                          : 'Open Signature Tracker',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AiAgentTheme.primaryGreen,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                ),
              ),
            ),
          ],

          // All generated files list (e.g. Split PDF producing multiple PDFs)
          if (generatedFiles.length > 1) ...[
            const SizedBox(height: 10),
            Text(
              'Generated files (${generatedFiles.length})',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155),
              ),
            ),
            const SizedBox(height: 6),
            ...generatedFiles.map((gf) {
              final gPath = gf['path']?.toString() ?? '';
              final gName = gf['name']?.toString() ?? gf['fileName']?.toString() ?? 'Split.pdf';
              final gSize = (gf['size'] as num?)?.toInt() ?? (gf['sizeBytes'] as num?)?.toInt() ?? 0;
              final gRange = gf['pageRange']?.toString() ?? '';
              final isImage = gf['isImage'] == true;
              final gWidth = (gf['width'] as num?)?.toInt();
              final gHeight = (gf['height'] as num?)?.toInt();
              final gPage = (gf['pageNumber'] as num?)?.toInt();
              final subtitleParts = <String>[
                if (gWidth != null && gHeight != null && gWidth > 0) '${gWidth}×$gHeight',
                if (gPage != null && gPage > 0) 'Page $gPage',
                if (gSize > 0) _formatBytes(gSize),
              ];
              return Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF102419) : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isDark ? const Color(0xFF1E3D2B) : const Color(0xFFE2E8F0),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (isImage && gPath.isNotEmpty && File(gPath).existsSync())
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: Image.file(
                              File(gPath),
                              width: 40,
                              height: 40,
                              fit: BoxFit.cover,
                            ),
                          )
                        else
                          Icon(
                            gPath.toLowerCase().endsWith('.zip')
                                ? Icons.folder_zip_rounded
                                : Icons.picture_as_pdf_rounded,
                            size: 18,
                            color: gPath.toLowerCase().endsWith('.zip')
                                ? AiAgentTheme.primaryGreen
                                : const Color(0xFFDC2626),
                          ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                gName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                                ),
                              ),
                              if (subtitleParts.isNotEmpty)
                                Text(
                                  subtitleParts.join(' • '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: isDark ? const Color(0xFF9EABA2) : const Color(0xFF64748B),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (gRange.isNotEmpty)
                          Flexible(
                            flex: 0,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 6),
                              child: Text(
                                gRange,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: AiAgentTheme.primaryGreen,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        TextButton.icon(
                          onPressed: () async {
                            if (File(gPath).existsSync()) {
                              await OpenFilex.open(gPath);
                            }
                          },
                          icon: const Icon(Icons.visibility_outlined, size: 14),
                          label: const Text('Open File', style: TextStyle(fontSize: 11)),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () => _downloadFile(context, gPath),
                          icon: const Icon(Icons.download_rounded, size: 14),
                          label: const Text('Download', style: TextStyle(fontSize: 11)),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () {
                            if (File(gPath).existsSync()) {
                              SharePlus.instance.share(
                                ShareParams(files: [XFile(gPath)], text: 'Created with VertexAI'),
                              );
                            }
                          },
                          icon: const Icon(Icons.share_outlined, size: 14),
                          label: const Text('Share', style: TextStyle(fontSize: 11)),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            }),
            if (zipFilePath != null && zipFilePath.isNotEmpty && File(zipFilePath).existsSync()) ...[
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => _downloadFile(context, zipFilePath),
                  icon: const Icon(Icons.folder_zip_outlined, size: 16),
                  label: const Text('Download All (ZIP)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AiAgentTheme.primaryGreen,
                    side: BorderSide(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.6)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
            ],
          ],

          const SizedBox(height: 10),

          // Continuous Vertical PDF Preview (all pages, thumbnails, zoom, grid, fullscreen)
          if (path.toLowerCase().endsWith('.pdf'))
            ContinuousPdfPreviewWidget(
              filePath: path,
              fileName: fileName,
              fileSizeBytes: sizeBytes,
              onOpenFullscreen: () => _openFullscreenPreview(context, path, fileName),
            )
          else
          // Document Preview Box with < > and Fullscreen controls (non-PDF files)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: isDark
                  ? const Color(0xFF102419)
                  : const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              children: [
                Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      width: 110,
                      height: 120,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(6),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.08),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: previewImg != null
                            ? Image.memory(previewImg, fit: BoxFit.contain)
                            : Padding(
                                padding: const EdgeInsets.all(10),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      fileName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 8.5,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    for (int i = 0; i < 5; i++)
                                      Container(
                                        margin: const EdgeInsets.only(bottom: 5),
                                        height: 5,
                                        width: i == 4 ? 55 : double.infinity,
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFE2E8F0),
                                          borderRadius: BorderRadius.circular(3),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                      ),
                    ),
                    Positioned(
                      top: 0,
                      right: 0,
                      child: Material(
                        color: isDark ? const Color(0xFF14231A) : Colors.white,
                        borderRadius: BorderRadius.circular(6),
                        child: InkWell(
                          onTap: () => _openFullscreenPreview(context, path, fileName),
                          borderRadius: BorderRadius.circular(6),
                          child: const Padding(
                            padding: EdgeInsets.all(5),
                            child: Icon(
                              Icons.fullscreen_rounded,
                              size: 18,
                              color: Color(0xFF475569),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.chevron_left_rounded, size: 18),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                      onPressed: _currentPage > 1
                          ? () => _goToPage(_currentPage - 1)
                          : null,
                    ),
                    Flexible(
                      child: Text(
                        'Preview ($_currentPage of $_totalPages)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: isDark
                              ? const Color(0xFFCBD5E1)
                              : const Color(0xFF475569),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.chevron_right_rounded, size: 18),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                      onPressed: _currentPage < _totalPages
                          ? () => _goToPage(_currentPage + 1)
                          : null,
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 10),

          // Full-width green Download button
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () => _downloadFile(context, path),
              icon: const Icon(Icons.download_rounded, size: 17, color: Colors.white),
              label: Text(
                toolId == 'pdf_compare' ? 'Download Comparison Report' : meta.downloadLabel,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0A7A42),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.symmetric(vertical: 11),
                elevation: 0,
              ),
            ),
          ),

          if (toolId == 'pdf_compare') ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _openSideBySideComparison(context, extraData),
                    icon: const Icon(Icons.compare_rounded, size: 15),
                    label: const Text('View Side-by-Side', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AiAgentTheme.primaryGreen,
                      side: BorderSide(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.6)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      if (file.existsSync()) {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => PdfReaderScreen(
                              initialFile: file,
                              initialFileName: fileName,
                            ),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.menu_book_rounded, size: 15),
                    label: const Text('Open in PDF Reader', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AiAgentTheme.primaryGreen,
                      side: BorderSide(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.6)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                    ),
                  ),
                ),
              ],
            ),
          ],

          const SizedBox(height: 8),

          // View File and Share side by side
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    if (!file.existsSync()) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('File not found on device')),
                      );
                      return;
                    }
                    if (path.toLowerCase().endsWith('.pdf')) {
                      final doc = DocumentModel(
                        id: 'preview_${DateTime.now().millisecondsSinceEpoch}',
                        title: fileName,
                        fileName: fileName,
                        mimeType: 'application/pdf',
                        fileSizeBytes: await file.length(),
                        storagePath: path,
                        createdAt: DateTime.now(),
                        updatedAt: DateTime.now(),
                        syncStatus: SyncStatus.localOnly,
                      );
                      if (!context.mounted) return;
                      await Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => PdfPreviewScreen(document: doc),
                        ),
                      );
                    } else {
                      await OpenFilex.open(path);
                    }
                  },
                  icon: Icon(
                    Icons.visibility_outlined,
                    size: 15,
                    color: isDark ? Colors.white : const Color(0xFF1E293B),
                  ),
                  label: Text(
                    'View File',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : const Color(0xFF1E293B),
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(
                      color: isDark
                          ? const Color(0xFF2D4A39)
                          : const Color(0xFFCBD5E1),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    if (file.existsSync()) {
                      SharePlus.instance.share(
                        ShareParams(
                          files: [XFile(path)],
                          text: 'Created with VertexAI',
                        ),
                      );
                    }
                  },
                  icon: Icon(
                    Icons.share_outlined,
                    size: 15,
                    color: isDark ? Colors.white : const Color(0xFF1E293B),
                  ),
                  label: Text(
                    'Share',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : const Color(0xFF1E293B),
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(
                      color: isDark
                          ? const Color(0xFF2D4A39)
                          : const Color(0xFFCBD5E1),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                  ),
                ),
              ),
            ],
          ),
          if (widget.message.toolCall?['textContent'] is String &&
              (widget.message.toolCall!['textContent'] as String).trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                OutlinedButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(
                      text: widget.message.toolCall!['textContent'].toString(),
                    ));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Copied text to clipboard')),
                    );
                  },
                  icon: const Icon(Icons.copy_rounded, size: 15, color: AiAgentTheme.primaryGreen),
                  label: const Text(
                    'Copy Text',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AiAgentTheme.primaryGreen),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.5)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () => _openTextModal(
                    context,
                    title: toolId == 'pdf_ocr' ? 'Edit Extracted Text' : 'Full Text',
                    initialText: widget.message.toolCall!['textContent'].toString(),
                    editable: toolId == 'pdf_ocr',
                    filePath: path,
                  ),
                  icon: Icon(
                    toolId == 'pdf_ocr' ? Icons.edit_outlined : Icons.article_outlined,
                    size: 15,
                    color: AiAgentTheme.primaryGreen,
                  ),
                  label: Text(
                    toolId == 'pdf_ocr' ? 'View / Edit Text' : 'View Full',
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AiAgentTheme.primaryGreen),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.5)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                  ),
                ),
                if (toolId == 'pdf_summarize')
                  OutlinedButton.icon(
                    onPressed: () => context
                        .read<AiAssistantProvider>()
                        .retryToolExecution(widget.message),
                    icon: const Icon(Icons.refresh_rounded, size: 15, color: AiAgentTheme.primaryGreen),
                    label: const Text(
                      'Regenerate',
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AiAgentTheme.primaryGreen),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.5)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                onPressed: () => _saveToLocalVault(context, path, fileName),
                icon: const Icon(Icons.folder_copy_outlined, size: 15, color: AiAgentTheme.primaryGreen),
                label: const Text(
                  'Save to Local Vault',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AiAgentTheme.primaryGreen),
                ),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.5)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                ),
              ),
              if (extraData['txtPath'] is String && File(extraData['txtPath'].toString()).existsSync())
                OutlinedButton.icon(
                  onPressed: () => _downloadFile(context, extraData['txtPath'].toString()),
                  icon: const Icon(Icons.description_outlined, size: 14),
                  label: const Text('TXT', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AiAgentTheme.primaryGreen,
                    side: BorderSide(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.5)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                  ),
                ),
              if (extraData['docxPath'] is String && File(extraData['docxPath'].toString()).existsSync())
                OutlinedButton.icon(
                  onPressed: () => _downloadFile(context, extraData['docxPath'].toString()),
                  icon: const Icon(Icons.article_outlined, size: 14),
                  label: const Text('DOCX', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AiAgentTheme.primaryGreen,
                    side: BorderSide(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.5)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                  ),
                ),
              if (extraData['pdfPath'] is String && File(extraData['pdfPath'].toString()).existsSync())
                OutlinedButton.icon(
                  onPressed: () => _downloadFile(context, extraData['pdfPath'].toString()),
                  icon: const Icon(Icons.picture_as_pdf_outlined, size: 14),
                  label: const Text('PDF', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AiAgentTheme.primaryGreen,
                    side: BorderSide(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.5)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                  ),
                )
              else if (toolId == 'pdf_summarize' && textContent != null && textContent.trim().isNotEmpty)
                OutlinedButton.icon(
                  onPressed: () async {
                    final lang = extraData['summaryLanguage']?.toString() ?? '';
                    final pdfDoc = await LocalPdfIntelligenceService.exportTextToPdf(
                      title: '$fileName — AI Summary',
                      textContent: textContent,
                      subtitle: lang.isNotEmpty ? 'Language: $lang' : null,
                      isRtl: lang.toLowerCase() == 'arabic',
                    );
                    if (!context.mounted || pdfDoc.storagePath == null) return;
                    await _downloadFile(context, pdfDoc.storagePath!);
                  },
                  icon: const Icon(Icons.picture_as_pdf_outlined, size: 14),
                  label: const Text('Export PDF', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AiAgentTheme.primaryGreen,
                    side: BorderSide(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.5)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                  ),
                ),
            ],
          ),
          if (widget.message.toolCall?['stepResults'] is List &&
              (widget.message.toolCall!['stepResults'] as List).isNotEmpty) ...[
            const SizedBox(height: 8),
            ...(widget.message.toolCall!['stepResults'] as List).map((sr) {
              final m = sr is Map ? sr : const {};
              final ok = m['success'] == true;
              return Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    Icon(
                      ok ? Icons.check_circle_rounded : Icons.error_rounded,
                      size: 14,
                      color: ok ? AiAgentTheme.primaryGreen : Colors.redAccent,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Step ${m['step']}: ${m['toolName']} — ${m['message']}',
                        style: const TextStyle(fontSize: 11),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              );
            }),
            if (zipFilePath != null && zipFilePath.isNotEmpty && File(zipFilePath).existsSync()) ...[
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => _downloadFile(context, zipFilePath),
                  icon: const Icon(Icons.folder_zip_outlined, size: 16),
                  label: const Text('Download All (ZIP)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AiAgentTheme.primaryGreen,
                    side: BorderSide(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.6)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  void _openFullscreenPreview(
    BuildContext context,
    String path,
    String fileName,
  ) {
    final file = File(path);
    if (!file.existsSync()) return;
    if (path.toLowerCase().endsWith('.pdf')) {
      final sizeBytes = widget.message.fileSizeBytes ?? file.lengthSync();
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => FullscreenContinuousPdfPreviewScreen(
            filePath: path,
            fileName: fileName,
            fileSizeBytes: sizeBytes,
            onDownload: () => _downloadFile(context, path),
            onViewFile: () async {
              final doc = DocumentModel(
                id: 'preview_${DateTime.now().millisecondsSinceEpoch}',
                title: fileName,
                fileName: fileName,
                mimeType: 'application/pdf',
                fileSizeBytes: await file.length(),
                storagePath: path,
                createdAt: DateTime.now(),
                updatedAt: DateTime.now(),
                syncStatus: SyncStatus.localOnly,
              );
              if (!context.mounted) return;
              await Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => PdfPreviewScreen(document: doc),
                ),
              );
            },
            onShare: () {
              if (file.existsSync()) {
                SharePlus.instance.share(
                  ShareParams(
                    files: [XFile(path)],
                    text: 'Created with VertexAI',
                  ),
                );
              }
            },
            onSaveToVault: () => _saveToLocalVault(context, path, fileName),
          ),
        ),
      );
      return;
    }
    final previewImg = _pagePreviews[_currentPage];
    if (previewImg != null) {
      showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          insetPadding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppBar(
                title: Text(
                  '$fileName ($_currentPage/$_totalPages)',
                  style: const TextStyle(fontSize: 14),
                ),
                automaticallyImplyLeading: false,
                actions: [
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
              Flexible(
                child: InteractiveViewer(
                  child: Image.memory(previewImg, fit: BoxFit.contain),
                ),
              ),
            ],
          ),
        ),
      );
    } else if (File(path).existsSync()) {
      OpenFilex.open(path);
    }
  }

  Future<void> _downloadFile(BuildContext context, String filePath) async {
    final source = File(filePath);
    if (!await source.exists()) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Output file not found on device.')),
        );
      }
      return;
    }
    try {
      final fileName = source.path.split(RegExp(r'[\\/]')).last;
      final result = await DownloadService.saveToDownloads(
        sourcePath: source.path,
        preferredFileName: fileName,
      );
      if (!result.success) {
        throw Exception(result.message ?? 'Unable to save to Downloads.');
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.check_circle_outline_rounded, color: Colors.white, size: 16),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Saved to Downloads: ${result.displayName ?? fileName}',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
            backgroundColor: AiAgentTheme.primaryGreen,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Download failed: $e')),
        );
      }
    }
  }

  Future<void> _saveToLocalVault(
    BuildContext context,
    String filePath,
    String title,
  ) async {
    final source = File(filePath);
    if (!await source.exists()) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('File not found to save.')),
        );
      }
      return;
    }
    try {
      final vaultDir = await LocalPdfService.getLocalVaultDirectory();
      final fileName = source.path.split(RegExp(r'[\\/]')).last;
      final destPath = '${vaultDir.path}${Platform.pathSeparator}$fileName';
      if (source.path != destPath) {
        await source.copy(destPath);
      }
      final doc = DocumentModel(
        id: 'vault_${DateTime.now().millisecondsSinceEpoch}',
        title: title,
        fileName: fileName,
        mimeType: _inferMimeType(fileName),
        fileSizeBytes: await File(destPath).length(),
        storagePath: destPath,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
        syncStatus: SyncStatus.localOnly,
      );
      if (context.mounted) {
        try {
          await context.read<DocumentProvider>().addDocument(doc);
        } catch (_) {}
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Saved "$fileName" to Local Vault'),
              backgroundColor: AiAgentTheme.primaryGreen,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Save to Local Vault failed: $e')),
        );
      }
    }
  }

  Future<void> _openTextModal(
    BuildContext context, {
    required String title,
    required String initialText,
    required bool editable,
    required String filePath,
  }) async {
    final ctrl = TextEditingController(text: initialText);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AiAgentTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.72,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: ctrl.text));
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(content: Text('Copied to clipboard')),
                        );
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: editable
                      ? TextField(
                          controller: ctrl,
                          maxLines: null,
                          expands: true,
                          decoration: const InputDecoration(border: InputBorder.none),
                        )
                      : SingleChildScrollView(
                          child: SelectableText(
                            initialText,
                            style: const TextStyle(fontSize: 13, height: 1.45),
                          ),
                        ),
                ),
              ),
              if (editable)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                  child: SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () async {
                        widget.message.toolCall?['textContent'] = ctrl.text;
                        if (filePath.toLowerCase().endsWith('.txt')) {
                          await File(filePath).writeAsString(ctrl.text, flush: true);
                        }
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        if (mounted) setState(() {});
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AiAgentTheme.primaryGreen,
                        foregroundColor: Colors.white,
                      ),
                      child: const Text('Save Changes'),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _openSideBySideComparison(BuildContext context, Map<String, dynamic> extraData) {
    final fileAName = extraData['fileAName']?.toString() ?? 'PDF 1';
    final fileBName = extraData['fileBName']?.toString() ?? 'PDF 2';
    final pageDiffs = (extraData['pageDiffs'] as List?) ?? const [];
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(14),
        child: SizedBox(
          width: double.maxFinite,
          height: MediaQuery.of(ctx).size.height * 0.78,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                child: Row(
                  children: [
                    const Icon(Icons.compare_rounded, color: AiAgentTheme.primaryGreen, size: 20),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Side-by-Side Comparison',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'PDF 1: $fileAName',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFFB91C1C)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'PDF 2: $fileBName',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF15803D)),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: pageDiffs.isEmpty
                    ? const Center(
                        child: Text(
                          'No content differences detected between the two PDFs.',
                          style: TextStyle(fontSize: 13),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.all(12),
                        itemCount: pageDiffs.length,
                        itemBuilder: (_, idx) {
                          final m = pageDiffs[idx] as Map;
                          final mods = (m['modifiedPairs'] as List?) ?? const [];
                          final adds = (m['addedParagraphs'] as List?) ?? const [];
                          final rems = (m['removedParagraphs'] as List?) ?? const [];
                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: Padding(
                              padding: const EdgeInsets.all(10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Page ${m['page']} (A: ${m['docAWords'] ?? 0}w • B: ${m['docBWords'] ?? 0}w)',
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                                  ),
                                  const SizedBox(height: 6),
                                  for (final mod in mods)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 6),
                                      child: Row(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Expanded(
                                            child: Container(
                                              padding: const EdgeInsets.all(6),
                                              decoration: BoxDecoration(
                                                color: Colors.red.withValues(alpha: 0.08),
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                (mod as Map)['original']?.toString() ?? '',
                                                style: const TextStyle(fontSize: 11, color: Color(0xFFB91C1C)),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Container(
                                              padding: const EdgeInsets.all(6),
                                              decoration: BoxDecoration(
                                                color: Colors.green.withValues(alpha: 0.08),
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                mod['modified']?.toString() ?? '',
                                                style: const TextStyle(fontSize: 11, color: Color(0xFF15803D)),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  for (final rem in rems)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 4),
                                      child: Text('- $rem', style: const TextStyle(fontSize: 11, color: Color(0xFFB91C1C))),
                                    ),
                                  for (final add in adds)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 4),
                                      child: Text('+ $add', style: const TextStyle(fontSize: 11, color: Color(0xFF15803D))),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _inferMimeType(String fileName) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.pdf')) return 'application/pdf';
    if (lower.endsWith('.docx')) return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
    if (lower.endsWith('.xlsx')) return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    if (lower.endsWith('.pptx')) return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.zip')) return 'application/zip';
    if (lower.endsWith('.md')) return 'text/markdown';
    return 'text/plain';
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  _FileTypeMeta _fileTypeMeta(String ext) {
    switch (ext) {
      case 'DOCX':
      case 'DOC':
        return const _FileTypeMeta(
          shortLabel: 'W',
          formatName: 'Microsoft Word',
          downloadLabel: 'Download Word',
          badgeBg: Color(0xFF2563EB),
          badgeFg: Colors.white,
        );
      case 'XLSX':
      case 'XLS':
        return const _FileTypeMeta(
          shortLabel: 'X',
          formatName: 'Microsoft Excel',
          downloadLabel: 'Download Excel',
          badgeBg: Color(0xFF16A34A),
          badgeFg: Colors.white,
        );
      case 'PPTX':
      case 'PPT':
        return const _FileTypeMeta(
          shortLabel: 'P',
          formatName: 'PowerPoint',
          downloadLabel: 'Download PPT',
          badgeBg: Color(0xFFEA580C),
          badgeFg: Colors.white,
        );
      case 'PDF':
        return const _FileTypeMeta(
          shortLabel: 'PDF',
          formatName: 'PDF Document',
          downloadLabel: 'Download PDF',
          badgeBg: Color(0xFFDC2626),
          badgeFg: Colors.white,
        );
      case 'ZIP':
        return const _FileTypeMeta(
          shortLabel: 'ZIP',
          formatName: 'ZIP Archive',
          downloadLabel: 'Download ZIP',
          badgeBg: Color(0xFF7C3AED),
          badgeFg: Colors.white,
        );
      default:
        return _FileTypeMeta(
          shortLabel: ext.length > 4 ? ext.substring(0, 4) : ext,
          formatName: '$ext Document',
          downloadLabel: 'Download $ext',
          badgeBg: const Color(0xFF0A7A42),
          badgeFg: Colors.white,
        );
    }
  }
}

class _FileTypeMeta {
  final String shortLabel;
  final String formatName;
  final String downloadLabel;
  final Color badgeBg;
  final Color badgeFg;

  const _FileTypeMeta({
    required this.shortLabel,
    required this.formatName,
    required this.downloadLabel,
    required this.badgeBg,
    required this.badgeFg,
  });
}
