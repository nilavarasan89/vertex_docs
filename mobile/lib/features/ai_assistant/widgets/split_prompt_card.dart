import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import '../../../core/theme/ai_agent_theme.dart';
import '../../../core/utils/page_range_parser.dart';

class SplitPromptCard extends StatefulWidget {
  final String filePath;
  final String fileName;
  final int? initialPageCount;
  final String? initialRange;
  final bool isProcessing;
  final void Function(String splitMode, String rangeString, List<int> selectedPages) onSplit;
  final VoidCallback? onCancel;

  const SplitPromptCard({
    super.key,
    required this.filePath,
    required this.fileName,
    this.initialPageCount,
    this.initialRange,
    this.isProcessing = false,
    required this.onSplit,
    this.onCancel,
  });

  @override
  State<SplitPromptCard> createState() => _SplitPromptCardState();
}

class _SplitPromptCardState extends State<SplitPromptCard> {
  final TextEditingController _rangeController = TextEditingController();
  int _totalPages = 0;
  bool _loading = true;
  String? _loadError;
  final Set<int> _selectedPages = <int>{};
  final Map<int, Uint8List> _thumbnails = <int, Uint8List>{};
  String _splitMode = 'by_range'; // by_range | every_page | two_halves | custom_ranges
  String? _rangeError;

  @override
  void initState() {
    super.initState();
    if (widget.initialRange != null && widget.initialRange!.trim().isNotEmpty) {
      _rangeController.text = widget.initialRange!.trim();
      _splitMode = 'custom_ranges';
    }
    _initDocument();
  }

  @override
  void dispose() {
    _rangeController.dispose();
    super.dispose();
  }

  Future<void> _initDocument() async {
    if (widget.initialPageCount != null && widget.initialPageCount! > 0) {
      _totalPages = widget.initialPageCount!;
      _loading = false;
      if (_rangeController.text.isNotEmpty) {
        _validateAndSyncRange(_rangeController.text, setStateNow: false);
      }
      if (mounted) setState(() {});
    }

    final file = File(widget.filePath);
    if (!file.existsSync()) {
      if (mounted && _totalPages == 0) {
        setState(() {
          _loading = false;
          _loadError = 'PDF file not found on device.';
        });
      }
      return;
    }

    try {
      final bytes = await file.readAsBytes();
      final doc = sf.PdfDocument(inputBytes: bytes);
      final count = doc.pages.count;
      doc.dispose();

      if (!mounted) return;
      setState(() {
        _totalPages = count;
        _loading = false;
        if (_rangeController.text.isNotEmpty) {
          _validateAndSyncRange(_rangeController.text, setStateNow: false);
        }
      });

      _loadThumbnails(bytes, count);
    } catch (e) {
      if (mounted && _totalPages == 0) {
        setState(() {
          _loading = false;
          _loadError = 'Unable to read PDF pages.';
        });
      }
    }
  }

  Future<void> _loadThumbnails(Uint8List bytes, int count) async {
    final limit = count > 24 ? 24 : count;
    try {
      int pageIdx = 1;
      await for (final raster in Printing.raster(
        bytes,
        pages: List.generate(limit, (i) => i),
        dpi: 56,
      )) {
        final png = await raster.toPng();
        if (!mounted) return;
        setState(() {
          _thumbnails[pageIdx] = png;
        });
        pageIdx++;
      }
    } catch (_) {
      // Headless/test fallback
    }
  }

  void _togglePage(int page) {
    if (_splitMode == 'every_page' || _splitMode == 'two_halves') {
      _splitMode = 'custom_ranges';
    }
    setState(() {
      if (_selectedPages.contains(page)) {
        _selectedPages.remove(page);
      } else {
        _selectedPages.add(page);
      }
      _rangeError = null;
      final sorted = _selectedPages.toList()..sort();
      _rangeController.text = sorted.join(', ');
    });
  }

  void _validateAndSyncRange(String value, {bool setStateNow = true}) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      _selectedPages.clear();
      _rangeError = null;
      if (setStateNow) setState(() {});
      return;
    }
    if (_totalPages <= 0) return;

    // Validate token syntax & bounds strictly against _totalPages
    final tokens = trimmed.split(',').map((t) => t.trim()).where((t) => t.isNotEmpty).toList();
    if (tokens.isEmpty) {
      _selectedPages.clear();
      _rangeError = 'Enter valid pages between 1 and $_totalPages.';
      if (setStateNow) setState(() {});
      return;
    }

    for (final token in tokens) {
      if (token.contains('-')) {
        final parts = token.split('-').map((p) => p.trim()).toList();
        if (parts.length != 2) {
          _rangeError = 'Invalid range "$token" (use e.g. 1-3, 4-6).';
          if (setStateNow) setState(() {});
          return;
        }
        final start = int.tryParse(parts[0]);
        final end = int.tryParse(parts[1]);
        if (start == null || end == null || start < 1 || end > _totalPages || start > end) {
          _rangeError = 'Range "$token" is out of bounds (1-$_totalPages).';
          if (setStateNow) setState(() {});
          return;
        }
      } else {
        final page = int.tryParse(token);
        if (page == null || page < 1 || page > _totalPages) {
          _rangeError = 'Page "$token" is out of bounds (1-$_totalPages).';
          if (setStateNow) setState(() {});
          return;
        }
      }
    }

    final parsed = PageRangeParser.parse(trimmed, _totalPages);
    _selectedPages
      ..clear()
      ..addAll(parsed);
    _rangeError = parsed.isEmpty ? 'Enter valid pages between 1 and $_totalPages.' : null;
    if (setStateNow) setState(() {});
  }

  void _selectMode(String mode) {
    setState(() {
      _splitMode = mode;
      _rangeError = null;
      if (mode == 'every_page' && _totalPages > 0) {
        _selectedPages
          ..clear()
          ..addAll(List.generate(_totalPages, (i) => i + 1));
      } else if (mode == 'two_halves' && _totalPages > 0) {
        _selectedPages
          ..clear()
          ..addAll(List.generate(_totalPages, (i) => i + 1));
      } else if (mode == 'by_range' || mode == 'custom_ranges') {
        _validateAndSyncRange(_rangeController.text, setStateNow: false);
      }
    });
  }

  bool get _canSubmit {
    if (widget.isProcessing || _totalPages <= 0 || _loadError != null) return false;
    if (_splitMode == 'every_page') return true;
    if (_splitMode == 'two_halves') return _totalPages >= 2;
    return _rangeError == null && _selectedPages.isNotEmpty && _rangeController.text.trim().isNotEmpty;
  }

  String _effectiveRangeString() {
    if (_splitMode == 'every_page') return 'all';
    if (_splitMode == 'two_halves') {
      final mid = (_totalPages / 2).ceil();
      return '1-$mid, ${mid + 1}-$_totalPages';
    }
    return _rangeController.text.trim();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sortedSelected = _selectedPages.toList()..sort();
    final needsRangeInput = _splitMode == 'by_range' || _splitMode == 'custom_ranges';

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF09120D) : const Color(0xFFF7FAF8),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AiAgentTheme.primaryGreen.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.call_split_rounded, size: 18, color: AiAgentTheme.primaryGreen),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Split PDF',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: isDark ? Colors.white : const Color(0xFF14231A),
                  ),
                ),
              ),
              if (_totalPages > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF14231A) : const Color(0xFFE9F8EE),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '$_totalPages pages',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: AiAgentTheme.primaryGreen,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            widget.fileName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155),
            ),
          ),
          const SizedBox(height: 10),
          if (_loading)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(12),
                child: CircularProgressIndicator(strokeWidth: 2, color: AiAgentTheme.primaryGreen),
              ),
            )
          else if (_loadError != null)
            Text(
              _loadError!,
              style: const TextStyle(fontSize: 12, color: Color(0xFFDC2626)),
            )
          else ...[
            // Page thumbnails grid
            SizedBox(
              height: _totalPages > 4 ? 150 : 86,
              child: GridView.builder(
                shrinkWrap: true,
                itemCount: _totalPages,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 4,
                  mainAxisSpacing: 6,
                  crossAxisSpacing: 6,
                  childAspectRatio: 0.78,
                ),
                itemBuilder: (context, index) {
                  final pageNum = index + 1;
                  final isSelected = _selectedPages.contains(pageNum);
                  final thumb = _thumbnails[pageNum];

                  return InkWell(
                    onTap: widget.isProcessing ? null : () => _togglePage(pageNum),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF14231A) : Colors.white,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isSelected
                              ? AiAgentTheme.primaryGreen
                              : const Color(0xFFCBD5E1),
                          width: isSelected ? 2 : 1,
                        ),
                      ),
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(7),
                              child: thumb != null
                                  ? Image.memory(thumb, fit: BoxFit.cover)
                                  : Center(
                                      child: Icon(
                                        Icons.description_outlined,
                                        size: 20,
                                        color: isSelected
                                            ? AiAgentTheme.primaryGreen
                                            : const Color(0xFF94A3B8),
                                      ),
                                    ),
                            ),
                          ),
                          Positioned(
                            bottom: 3,
                            left: 0,
                            right: 0,
                            child: Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? AiAgentTheme.primaryGreen
                                      : Colors.black.withValues(alpha: 0.6),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  '$pageNum',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (isSelected)
                            const Positioned(
                              top: 3,
                              right: 3,
                              child: Icon(
                                Icons.check_circle_rounded,
                                size: 14,
                                color: AiAgentTheme.primaryGreen,
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
            // 4 Split Options
            Column(
              children: [
                _buildModeOption(
                  value: 'by_range',
                  title: 'Split by page range',
                  subtitle: 'Extract each range (e.g. 1-3, 4-6) as a PDF',
                  isDark: isDark,
                ),
                const SizedBox(height: 6),
                _buildModeOption(
                  value: 'every_page',
                  title: 'Split every page',
                  subtitle: 'Create $_totalPages separate 1-page PDFs',
                  isDark: isDark,
                ),
                const SizedBox(height: 6),
                _buildModeOption(
                  value: 'two_halves',
                  title: 'Split into two halves',
                  subtitle: _totalPages >= 2
                      ? 'Part 1: 1-${(_totalPages / 2).ceil()}, Part 2: ${(_totalPages / 2).ceil() + 1}-$_totalPages'
                      : 'Requires at least 2 pages',
                  enabled: _totalPages >= 2,
                  isDark: isDark,
                ),
                const SizedBox(height: 6),
                _buildModeOption(
                  value: 'custom_ranges',
                  title: 'Custom page ranges',
                  subtitle: 'Extract selected pages into one PDF (e.g. 1-3, 5, 7-10)',
                  isDark: isDark,
                ),
              ],
            ),
            if (needsRangeInput) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _rangeController,
                enabled: !widget.isProcessing,
                onChanged: (v) => _validateAndSyncRange(v),
                style: TextStyle(
                  fontSize: 13,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
                decoration: InputDecoration(
                  labelText: 'Page ranges (e.g. 1-3, 4-6 or 7-10)',
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  filled: true,
                  fillColor: isDark ? const Color(0xFF14231A) : Colors.white,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
            ],
            if (_rangeError != null) ...[
              const SizedBox(height: 4),
              Text(
                _rangeError!,
                style: const TextStyle(fontSize: 11, color: Color(0xFFDC2626), fontWeight: FontWeight.w600),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              _summaryText(sortedSelected),
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: isDark ? const Color(0xFF9EABA2) : const Color(0xFF475569),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                if (widget.onCancel != null) ...[
                  Expanded(
                    flex: 2,
                    child: OutlinedButton(
                      onPressed: widget.isProcessing ? null : widget.onCancel,
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(
                          color: isDark ? const Color(0xFF475569) : const Color(0xFFCBD5E1),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                      child: Text(
                        'Cancel',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white70 : const Color(0xFF475569),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  flex: 3,
                  child: ElevatedButton.icon(
                    onPressed: _canSubmit
                        ? () => widget.onSplit(
                              _splitMode,
                              _effectiveRangeString(),
                              sortedSelected,
                            )
                        : null,
                    icon: const Icon(Icons.call_split_rounded, size: 16, color: Colors.white),
                    label: const Text(
                      'Split PDF',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AiAgentTheme.primaryGreen,
                      disabledBackgroundColor: const Color(0xFF94A3B8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      elevation: 0,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  String _summaryText(List<int> sortedSelected) {
    if (_splitMode == 'every_page') {
      return 'Will generate $_totalPages separate PDF files (1 page each).';
    }
    if (_splitMode == 'two_halves') {
      if (_totalPages < 2) return 'PDF must have at least 2 pages to split in half.';
      final mid = (_totalPages / 2).ceil();
      return 'Will generate 2 PDFs: Pages 1-$mid and Pages ${mid + 1}-$_totalPages.';
    }
    if (sortedSelected.isEmpty) {
      return 'Select pages above or enter a range (1-$_totalPages).';
    }
    return 'Selected: ${sortedSelected.length} of $_totalPages page(s) (${sortedSelected.join(', ')})';
  }

  Widget _buildModeOption({
    required String value,
    required String title,
    required String subtitle,
    bool enabled = true,
    required bool isDark,
  }) {
    final selected = _splitMode == value;
    return InkWell(
      onTap: (!enabled || widget.isProcessing) ? null : () => _selectMode(value),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? AiAgentTheme.primaryGreen.withValues(alpha: 0.1)
              : (isDark ? const Color(0xFF14231A) : Colors.white),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? AiAgentTheme.primaryGreen : const Color(0xFFCBD5E1),
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
              size: 16,
              color: !enabled
                  ? const Color(0xFF94A3B8)
                  : (selected ? AiAgentTheme.primaryGreen : const Color(0xFF64748B)),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                      color: !enabled
                          ? const Color(0xFF94A3B8)
                          : (isDark ? Colors.white : const Color(0xFF1E293B)),
                    ),
                  ),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: isDark ? const Color(0xFF9EABA2) : const Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
