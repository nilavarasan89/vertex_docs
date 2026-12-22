import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import '../../../core/theme/ai_agent_theme.dart';
import '../../../core/utils/file_utils.dart';

int _extractPdfPageCountIsolate(Uint8List bytes) {
  final doc = sf.PdfDocument(inputBytes: bytes);
  try {
    return doc.pages.count;
  } finally {
    doc.dispose();
  }
}

/// Bounded LRU cache for rendered PDF page PNGs so 50+ page documents stay memory-safe.
class _BoundedPageCache {
  final int maxEntries;
  final LinkedHashMap<int, Uint8List> _cache = LinkedHashMap<int, Uint8List>();

  _BoundedPageCache({this.maxEntries = 10});

  Uint8List? get(int page) {
    final val = _cache.remove(page);
    if (val != null) {
      _cache[page] = val;
    }
    return val;
  }

  void put(int page, Uint8List bytes) {
    _cache.remove(page);
    _cache[page] = bytes;
    while (_cache.length > maxEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  bool contains(int page) => _cache.containsKey(page);

  void clear() => _cache.clear();
}

/// Inline continuous vertical PDF preview with scrollable thumbnail strip,
/// direct page jump, pinch-to-zoom, lazy rendering, and full-screen mode.
class ContinuousPdfPreviewWidget extends StatefulWidget {
  final String filePath;
  final String fileName;
  final int fileSizeBytes;
  final VoidCallback? onOpenFullscreen;
  final double height;

  const ContinuousPdfPreviewWidget({
    super.key,
    required this.filePath,
    required this.fileName,
    required this.fileSizeBytes,
    this.onOpenFullscreen,
    this.height = 290,
  });

  @override
  State<ContinuousPdfPreviewWidget> createState() =>
      _ContinuousPdfPreviewWidgetState();
}

class _ContinuousPdfPreviewWidgetState
    extends State<ContinuousPdfPreviewWidget> {
  final ScrollController _pageScrollController = ScrollController();
  final ScrollController _thumbScrollController = ScrollController();
  final _BoundedPageCache _pageCache = _BoundedPageCache(maxEntries: 8);
  final _BoundedPageCache _thumbCache = _BoundedPageCache(maxEntries: 20);
  final Set<int> _renderingPages = {};
  final Set<int> _renderingThumbs = {};

  Uint8List? _pdfBytes;
  int _totalPages = 1;
  int _currentPage = 1;
  bool _isLoadingMeta = true;
  bool _showGrid = false;
  double _zoom = 1.0;

  @override
  void initState() {
    super.initState();
    _pageScrollController.addListener(_onPageScroll);
    _loadPdfMetadata();
  }

  @override
  void didUpdateWidget(covariant ContinuousPdfPreviewWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filePath != widget.filePath) {
      _pageCache.clear();
      _thumbCache.clear();
      _renderingPages.clear();
      _renderingThumbs.clear();
      _pdfBytes = null;
      _currentPage = 1;
      _loadPdfMetadata();
    }
  }

  @override
  void dispose() {
    _pageScrollController.removeListener(_onPageScroll);
    _pageScrollController.dispose();
    _thumbScrollController.dispose();
    _pageCache.clear();
    _thumbCache.clear();
    super.dispose();
  }

  void _onPageScroll() {
    if (!_pageScrollController.hasClients || _totalPages <= 1) return;
    final itemExtent = (widget.height - 64).clamp(140.0, 260.0) * _zoom + 8.0;
    final offset = _pageScrollController.offset;
    final estPage = (offset / itemExtent).floor() + 1;
    final clamped = estPage.clamp(1, _totalPages);
    if (clamped != _currentPage) {
      setState(() => _currentPage = clamped);
    }
  }

  Future<void> _loadPdfMetadata() async {
    setState(() => _isLoadingMeta = true);
    try {
      final file = File(widget.filePath);
      if (!await file.exists()) {
        if (mounted) setState(() => _isLoadingMeta = false);
        return;
      }
      final size = await file.length();
      if (size <= 0 || size > 40 * 1024 * 1024) {
        if (mounted) setState(() => _isLoadingMeta = false);
        return;
      }
      final bytes = await file.readAsBytes();
      final count = await compute(_extractPdfPageCountIsolate, bytes);
      if (!mounted) return;
      setState(() {
        _pdfBytes = bytes;
        _totalPages = count > 0 ? count : 1;
        _isLoadingMeta = false;
      });
      _ensurePageRendered(1);
      if (_totalPages > 1) {
        _ensurePageRendered(2);
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingMeta = false);
    }
  }

  Future<void> _ensurePageRendered(int pageNum) async {
    if (_pdfBytes == null ||
        pageNum < 1 ||
        pageNum > _totalPages ||
        _pageCache.contains(pageNum) ||
        _renderingPages.contains(pageNum)) {
      return;
    }
    _renderingPages.add(pageNum);
    try {
      await for (final raster in Printing.raster(
        _pdfBytes!,
        pages: [pageNum - 1],
        dpi: 96,
      )) {
        final png = await raster.toPng();
        if (!mounted) return;
        _pageCache.put(pageNum, png);
        setState(() {});
        break;
      }
    } catch (_) {
    } finally {
      _renderingPages.remove(pageNum);
    }
  }

  Future<void> _ensureThumbRendered(int pageNum) async {
    if (_pdfBytes == null ||
        pageNum < 1 ||
        pageNum > _totalPages ||
        _thumbCache.contains(pageNum) ||
        _renderingThumbs.contains(pageNum)) {
      return;
    }
    _renderingThumbs.add(pageNum);
    try {
      await for (final raster in Printing.raster(
        _pdfBytes!,
        pages: [pageNum - 1],
        dpi: 36,
      )) {
        final png = await raster.toPng();
        if (!mounted) return;
        _thumbCache.put(pageNum, png);
        setState(() {});
        break;
      }
    } catch (_) {
    } finally {
      _renderingThumbs.remove(pageNum);
    }
  }

  void _jumpToPage(int page) {
    final target = page.clamp(1, _totalPages);
    setState(() {
      _currentPage = target;
      _showGrid = false;
    });
    _ensurePageRendered(target);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_pageScrollController.hasClients) return;
      final itemExtent = (widget.height - 64).clamp(140.0, 260.0) * _zoom + 8.0;
      final dest = ((target - 1) * itemExtent)
          .clamp(0.0, _pageScrollController.position.maxScrollExtent);
      _pageScrollController.animateTo(
        dest,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pageCardHeight = (widget.height - 64).clamp(140.0, 260.0) * _zoom;

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F1E15) : const Color(0xFFF3F6F4),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? const Color(0xFF1F3829) : const Color(0xFFDDE7E0),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Top toolbar: Page count + file size + zoom + grid + fullscreen
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF13261B) : Colors.white,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
              border: Border(
                bottom: BorderSide(
                  color: isDark ? const Color(0xFF1F3829) : const Color(0xFFE2EAE4),
                ),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Page $_currentPage of $_totalPages • ${FileUtils.formatBytes(widget.fileSizeBytes)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : const Color(0xFF1E293B),
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.zoom_out_rounded, size: 17),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                  tooltip: 'Zoom out',
                  onPressed: _zoom > 0.8
                      ? () => setState(() => _zoom = (_zoom - 0.2).clamp(0.8, 2.0))
                      : null,
                ),
                Text(
                  '${(_zoom * 100).round()}%',
                  style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600),
                ),
                IconButton(
                  icon: const Icon(Icons.zoom_in_rounded, size: 17),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                  tooltip: 'Zoom in',
                  onPressed: _zoom < 2.0
                      ? () => setState(() => _zoom = (_zoom + 0.2).clamp(0.8, 2.0))
                      : null,
                ),
                IconButton(
                  icon: Icon(
                    _showGrid ? Icons.view_agenda_outlined : Icons.grid_view_rounded,
                    size: 17,
                    color: _showGrid ? AiAgentTheme.primaryGreen : null,
                  ),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                  tooltip: _showGrid ? 'Continuous scroll' : 'Thumbnail grid',
                  onPressed: () => setState(() => _showGrid = !_showGrid),
                ),
                if (widget.onOpenFullscreen != null)
                  IconButton(
                    icon: const Icon(Icons.fullscreen_rounded, size: 19),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                    tooltip: 'Full-screen preview',
                    onPressed: widget.onOpenFullscreen,
                  ),
              ],
            ),
          ),

          // Main Preview Area: Continuous Vertical Scroll OR Thumbnail Grid
          SizedBox(
            height: widget.height,
            child: _isLoadingMeta
                ? const Center(
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AiAgentTheme.primaryGreen,
                    ),
                  )
                : _pdfBytes == null
                    ? const Center(
                        child: Text(
                          'Preview unavailable for this PDF.',
                          style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                        ),
                      )
                    : _showGrid
                    ? GridView.builder(
                        padding: const EdgeInsets.all(8),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                          childAspectRatio: 0.72,
                        ),
                        itemCount: _totalPages,
                        itemBuilder: (ctx, idx) {
                          final p = idx + 1;
                          _ensureThumbRendered(p);
                          final thumb = _thumbCache.get(p);
                          final selected = p == _currentPage;
                          return InkWell(
                            onTap: () => _jumpToPage(p),
                            borderRadius: BorderRadius.circular(6),
                            child: Container(
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: selected
                                      ? AiAgentTheme.primaryGreen
                                      : const Color(0xFFCBD5E1),
                                  width: selected ? 2 : 1,
                                ),
                              ),
                              child: Column(
                                children: [
                                  Expanded(
                                    child: ClipRRect(
                                      borderRadius: const BorderRadius.vertical(
                                        top: Radius.circular(5),
                                      ),
                                      child: thumb != null
                                          ? Image.memory(thumb, fit: BoxFit.contain)
                                          : const Center(
                                              child: SizedBox(
                                                width: 14,
                                                height: 14,
                                                child: CircularProgressIndicator(strokeWidth: 1.5),
                                              ),
                                            ),
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 2),
                                    child: Text(
                                      '$p',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: selected
                                            ? AiAgentTheme.primaryGreen
                                            : const Color(0xFF475569),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      )
                    : Row(
                        children: [
                          // Scrollable Thumbnail Rail
                          if (_totalPages > 1)
                            Container(
                              width: 56,
                              decoration: BoxDecoration(
                                color: isDark
                                    ? const Color(0xFF102016)
                                    : Colors.white.withValues(alpha: 0.9),
                                border: Border(
                                  right: BorderSide(
                                    color: isDark
                                        ? const Color(0xFF1F3829)
                                        : const Color(0xFFE2EAE4),
                                  ),
                                ),
                              ),
                              child: ListView.builder(
                                controller: _thumbScrollController,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 6,
                                  horizontal: 5,
                                ),
                                itemCount: _totalPages,
                                itemBuilder: (ctx, idx) {
                                  final p = idx + 1;
                                  _ensureThumbRendered(p);
                                  final thumb = _thumbCache.get(p);
                                  final selected = p == _currentPage;
                                  return GestureDetector(
                                    onTap: () => _jumpToPage(p),
                                    child: Container(
                                      margin: const EdgeInsets.only(bottom: 6),
                                      padding: const EdgeInsets.all(2),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(5),
                                        border: Border.all(
                                          color: selected
                                              ? AiAgentTheme.primaryGreen
                                              : const Color(0xFFCBD5E1),
                                          width: selected ? 2 : 1,
                                        ),
                                      ),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          SizedBox(
                                            height: 52,
                                            child: thumb != null
                                                ? Image.memory(thumb, fit: BoxFit.contain)
                                                : const Center(
                                                    child: Icon(
                                                      Icons.description_outlined,
                                                      size: 16,
                                                      color: Color(0xFF94A3B8),
                                                    ),
                                                  ),
                                          ),
                                          Text(
                                            '$p',
                                            style: TextStyle(
                                              fontSize: 9,
                                              fontWeight: FontWeight.w700,
                                              color: selected
                                                  ? AiAgentTheme.primaryGreen
                                                  : const Color(0xFF475569),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),

                          // Continuous Vertical Page Scroller with Pinch-to-Zoom
                          Expanded(
                            child: InteractiveViewer(
                              minScale: 1.0,
                              maxScale: 3.0,
                              child: ListView.builder(
                                controller: _pageScrollController,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 8,
                                ),
                                itemCount: _totalPages,
                                itemBuilder: (ctx, idx) {
                                  final p = idx + 1;
                                  _ensurePageRendered(p);
                                  final imgBytes = _pageCache.get(p);
                                  return RepaintBoundary(
                                    child: Container(
                                      height: pageCardHeight,
                                      margin: const EdgeInsets.only(bottom: 8),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(6),
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.black.withValues(alpha: 0.06),
                                            blurRadius: 4,
                                            offset: const Offset(0, 2),
                                          ),
                                        ],
                                      ),
                                      child: Stack(
                                        children: [
                                          Positioned.fill(
                                            child: ClipRRect(
                                              borderRadius: BorderRadius.circular(6),
                                              child: imgBytes != null
                                                  ? Image.memory(
                                                      imgBytes,
                                                      fit: BoxFit.contain,
                                                      gaplessPlayback: true,
                                                    )
                                                  : const Center(
                                                      child: SizedBox(
                                                        width: 22,
                                                        height: 22,
                                                        child: CircularProgressIndicator(
                                                          strokeWidth: 2,
                                                          color: AiAgentTheme.primaryGreen,
                                                        ),
                                                      ),
                                                    ),
                                            ),
                                          ),
                                          Positioned(
                                            right: 6,
                                            bottom: 6,
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 6,
                                                vertical: 2,
                                              ),
                                              decoration: BoxDecoration(
                                                color: Colors.black.withValues(alpha: 0.55),
                                                borderRadius: BorderRadius.circular(4),
                                              ),
                                              child: Text(
                                                '$p / $_totalPages',
                                                style: const TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 9.5,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
          ),
        ],
      ),
    );
  }
}

/// Full-screen continuous vertical PDF preview with thumbnail rail, grid view,
/// pinch-to-zoom, pan, and preserved document action callbacks.
class FullscreenContinuousPdfPreviewScreen extends StatefulWidget {
  final String filePath;
  final String fileName;
  final int fileSizeBytes;
  final VoidCallback? onDownload;
  final VoidCallback? onViewFile;
  final VoidCallback? onShare;
  final VoidCallback? onSaveToVault;

  const FullscreenContinuousPdfPreviewScreen({
    super.key,
    required this.filePath,
    required this.fileName,
    required this.fileSizeBytes,
    this.onDownload,
    this.onViewFile,
    this.onShare,
    this.onSaveToVault,
  });

  @override
  State<FullscreenContinuousPdfPreviewScreen> createState() =>
      _FullscreenContinuousPdfPreviewScreenState();
}

class _FullscreenContinuousPdfPreviewScreenState
    extends State<FullscreenContinuousPdfPreviewScreen> {
  final ScrollController _pageScrollController = ScrollController();
  final _BoundedPageCache _pageCache = _BoundedPageCache(maxEntries: 10);
  final _BoundedPageCache _thumbCache = _BoundedPageCache(maxEntries: 24);
  final Set<int> _renderingPages = {};
  final Set<int> _renderingThumbs = {};

  Uint8List? _pdfBytes;
  int _totalPages = 1;
  int _currentPage = 1;
  bool _isLoadingMeta = true;
  bool _showGrid = false;
  double _zoom = 1.0;

  @override
  void initState() {
    super.initState();
    _pageScrollController.addListener(_onScroll);
    _loadPdfMetadata();
  }

  @override
  void dispose() {
    _pageScrollController.removeListener(_onScroll);
    _pageScrollController.dispose();
    _pageCache.clear();
    _thumbCache.clear();
    super.dispose();
  }

  void _onScroll() {
    if (!_pageScrollController.hasClients || _totalPages <= 1) return;
    final extent = 450.0 * _zoom + 12.0;
    final est = (_pageScrollController.offset / extent).floor() + 1;
    final clamped = est.clamp(1, _totalPages);
    if (clamped != _currentPage) {
      setState(() => _currentPage = clamped);
    }
  }

  Future<void> _loadPdfMetadata() async {
    try {
      final file = File(widget.filePath);
      if (!await file.exists()) {
        if (mounted) setState(() => _isLoadingMeta = false);
        return;
      }
      final size = await file.length();
      if (size <= 0 || size > 40 * 1024 * 1024) {
        if (mounted) setState(() => _isLoadingMeta = false);
        return;
      }
      final bytes = await file.readAsBytes();
      final count = await compute(_extractPdfPageCountIsolate, bytes);
      if (!mounted) return;
      setState(() {
        _pdfBytes = bytes;
        _totalPages = count > 0 ? count : 1;
        _isLoadingMeta = false;
      });
      _ensurePageRendered(1);
    } catch (_) {
      if (mounted) setState(() => _isLoadingMeta = false);
    }
  }

  Future<void> _ensurePageRendered(int pageNum) async {
    if (_pdfBytes == null ||
        pageNum < 1 ||
        pageNum > _totalPages ||
        _pageCache.contains(pageNum) ||
        _renderingPages.contains(pageNum)) {
      return;
    }
    _renderingPages.add(pageNum);
    try {
      await for (final raster in Printing.raster(
        _pdfBytes!,
        pages: [pageNum - 1],
        dpi: 130,
      )) {
        final png = await raster.toPng();
        if (!mounted) return;
        _pageCache.put(pageNum, png);
        setState(() {});
        break;
      }
    } catch (_) {
    } finally {
      _renderingPages.remove(pageNum);
    }
  }

  Future<void> _ensureThumbRendered(int pageNum) async {
    if (_pdfBytes == null ||
        pageNum < 1 ||
        pageNum > _totalPages ||
        _thumbCache.contains(pageNum) ||
        _renderingThumbs.contains(pageNum)) {
      return;
    }
    _renderingThumbs.add(pageNum);
    try {
      await for (final raster in Printing.raster(
        _pdfBytes!,
        pages: [pageNum - 1],
        dpi: 42,
      )) {
        final png = await raster.toPng();
        if (!mounted) return;
        _thumbCache.put(pageNum, png);
        setState(() {});
        break;
      }
    } catch (_) {
    } finally {
      _renderingThumbs.remove(pageNum);
    }
  }

  void _jumpToPage(int page) {
    final target = page.clamp(1, _totalPages);
    setState(() {
      _currentPage = target;
      _showGrid = false;
    });
    _ensurePageRendered(target);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_pageScrollController.hasClients) return;
      final extent = 450.0 * _zoom + 12.0;
      final dest = ((target - 1) * extent)
          .clamp(0.0, _pageScrollController.position.maxScrollExtent);
      _pageScrollController.animateTo(
        dest,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: AiAgentTheme.appBarGreen(context),
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.fileName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            Text(
              '$_totalPages pages • ${FileUtils.formatBytes(widget.fileSizeBytes)}',
              style: const TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(_showGrid ? Icons.view_agenda_outlined : Icons.grid_view_rounded),
            tooltip: _showGrid ? 'Continuous scroll' : 'Grid view',
            onPressed: () => setState(() => _showGrid = !_showGrid),
          ),
        ],
      ),
      body: Column(
        children: [
          // Zoom & Page Controls Bar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            color: const Color(0xFFF1F5F2),
            child: Row(
              children: [
                Text(
                  'Page $_currentPage of $_totalPages',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.remove_circle_outline, size: 20),
                  onPressed: _zoom > 0.7
                      ? () => setState(() => _zoom = (_zoom - 0.25).clamp(0.7, 2.5))
                      : null,
                ),
                Text('${(_zoom * 100).round()}%', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                IconButton(
                  icon: const Icon(Icons.add_circle_outline, size: 20),
                  onPressed: _zoom < 2.5
                      ? () => setState(() => _zoom = (_zoom + 0.25).clamp(0.7, 2.5))
                      : null,
                ),
              ],
            ),
          ),
          Expanded(
            child: _isLoadingMeta
                ? const Center(child: CircularProgressIndicator(color: AiAgentTheme.primaryGreen))
                : _pdfBytes == null
                    ? const Center(
                        child: Text(
                          'Preview unavailable for this PDF.',
                          style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                        ),
                      )
                    : _showGrid
                    ? GridView.builder(
                        padding: const EdgeInsets.all(12),
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                          childAspectRatio: 0.72,
                        ),
                        itemCount: _totalPages,
                        itemBuilder: (ctx, idx) {
                          final p = idx + 1;
                          _ensureThumbRendered(p);
                          final thumb = _thumbCache.get(p);
                          final selected = p == _currentPage;
                          return InkWell(
                            onTap: () => _jumpToPage(p),
                            child: Container(
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: selected ? AiAgentTheme.primaryGreen : const Color(0xFFCBD5E1),
                                  width: selected ? 2.5 : 1,
                                ),
                              ),
                              child: Column(
                                children: [
                                  Expanded(
                                    child: thumb != null
                                        ? Image.memory(thumb, fit: BoxFit.contain)
                                        : const Center(child: CircularProgressIndicator(strokeWidth: 1.5)),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.all(4),
                                    child: Text('Page $p', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      )
                    : Row(
                        children: [
                          if (_totalPages > 1)
                            SizedBox(
                              width: 68,
                              child: ListView.builder(
                                padding: const EdgeInsets.all(6),
                                itemCount: _totalPages,
                                itemBuilder: (ctx, idx) {
                                  final p = idx + 1;
                                  _ensureThumbRendered(p);
                                  final thumb = _thumbCache.get(p);
                                  final selected = p == _currentPage;
                                  return GestureDetector(
                                    onTap: () => _jumpToPage(p),
                                    child: Container(
                                      margin: const EdgeInsets.only(bottom: 8),
                                      padding: const EdgeInsets.all(3),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: selected ? AiAgentTheme.primaryGreen : const Color(0xFFCBD5E1),
                                          width: selected ? 2 : 1,
                                        ),
                                      ),
                                      child: Column(
                                        children: [
                                          SizedBox(
                                            height: 64,
                                            child: thumb != null
                                                ? Image.memory(thumb, fit: BoxFit.contain)
                                                : const Icon(Icons.description_outlined, size: 18),
                                          ),
                                          Text('$p', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700)),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          Expanded(
                            child: InteractiveViewer(
                              minScale: 1.0,
                              maxScale: 3.5,
                              child: ListView.builder(
                                controller: _pageScrollController,
                                padding: const EdgeInsets.all(12),
                                itemCount: _totalPages,
                                itemBuilder: (ctx, idx) {
                                  final p = idx + 1;
                                  _ensurePageRendered(p);
                                  final imgBytes = _pageCache.get(p);
                                  return RepaintBoundary(
                                    child: Container(
                                      height: 450 * _zoom,
                                      margin: const EdgeInsets.only(bottom: 12),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(8),
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.black.withValues(alpha: 0.08),
                                            blurRadius: 8,
                                            offset: const Offset(0, 3),
                                          ),
                                        ],
                                      ),
                                      child: imgBytes != null
                                          ? Image.memory(imgBytes, fit: BoxFit.contain, gaplessPlayback: true)
                                          : const Center(
                                              child: CircularProgressIndicator(color: AiAgentTheme.primaryGreen),
                                            ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
          ),
          // Bottom Action Bar preserving Download, View File, Share, Save to Vault
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    if (widget.onDownload != null)
                      ElevatedButton.icon(
                        onPressed: widget.onDownload,
                        icon: const Icon(Icons.download_rounded, size: 16),
                        label: const Text('Download PDF'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AiAgentTheme.primaryGreen,
                          foregroundColor: Colors.white,
                        ),
                      ),
                    if (widget.onViewFile != null) ...[
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: widget.onViewFile,
                        icon: const Icon(Icons.visibility_outlined, size: 16),
                        label: const Text('View File'),
                      ),
                    ],
                    if (widget.onShare != null) ...[
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: widget.onShare,
                        icon: const Icon(Icons.share_outlined, size: 16),
                        label: const Text('Share'),
                      ),
                    ],
                    if (widget.onSaveToVault != null) ...[
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: widget.onSaveToVault,
                        icon: const Icon(Icons.folder_outlined, size: 16),
                        label: const Text('Save to Vault'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
