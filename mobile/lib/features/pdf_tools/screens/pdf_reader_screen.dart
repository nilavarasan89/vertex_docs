import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';

import '../../../core/constants/app_colors.dart';
import '../services/pdf_reader_service.dart';
import '../widgets/document_picker_hero_card.dart';
import '../widgets/local_vault_pdf_picker_modal.dart';
import '../widgets/pdf_file_picker_header.dart';
import '../widgets/pdf_source_selection_sheet.dart';
import '../widgets/tool_app_bar.dart';

/// Screen providing a comprehensive, user-friendly PDF reading experience.
class PdfReaderScreen extends StatefulWidget {
  final File? initialFile;
  final String? initialFileName;

  const PdfReaderScreen({super.key, this.initialFile, this.initialFileName});

  @override
  State<PdfReaderScreen> createState() => _PdfReaderScreenState();
}

class _PdfReaderScreenState extends State<PdfReaderScreen> {
  File? _selectedFile;
  String? _fileName;
  int _fileSize = 0;
  int _pageCount = 1;
  int _currentPage = 1;
  String _sourceLabel = 'Phone Storage';

  // Reading settings
  bool _isContinuousMode = true;
  double _zoomLevel = 1.0; // 0.8x to 2.5x

  // Search state
  bool _isSearching = false;
  final TextEditingController _searchController = TextEditingController();
  List<PdfSearchOccurrence> _searchResults = [];
  int _activeSearchIndex = 0;
  bool _isSearchInProgress = false;

  // Bookmarks / Outlines
  List<PdfBookmarkNode> _bookmarks = [];

  // Recents
  List<RecentDocumentRecord> _recents = [];

  // Current page text cache for reading/copying
  String _currentPageText = '';
  bool _isLoadingText = false;

  // Lazy PDF page rendering state & bounded cache
  Uint8List? _pdfBytes;
  final Map<int, Uint8List> _pageImages = {};
  final Set<int> _renderingPages = {};
  final Map<int, String> _renderErrors = {};
  final Map<int, Size> _pageSizes = {};
  final ScrollController _scrollController = ScrollController();
  final TransformationController _pinchZoomController = TransformationController();
  static const int _maxCachedPages = 12;

  @override
  void initState() {
    super.initState();
    _loadRecents();
    if (widget.initialFile != null) {
      _loadFile(
        widget.initialFile!,
        widget.initialFileName ?? 'Document.pdf',
        'Local Vault',
      );
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    _pinchZoomController.dispose();
    super.dispose();
  }

  Future<void> _loadRecents() async {
    final list = await PdfReaderService.getRecentDocuments();
    if (mounted) setState(() => _recents = list);
  }

  Future<void> _loadFile(
    File file,
    String name,
    String source, {
    String? password,
  }) async {
    setState(() {
      _selectedFile = file;
      _fileName = name;
      _sourceLabel = source;
      _fileSize = file.existsSync() ? file.lengthSync() : 0;
      _searchResults.clear();
      _isSearching = false;
      _pdfBytes = null;
      _pageImages.clear();
      _renderingPages.clear();
      _renderErrors.clear();
      _pageSizes.clear();
      _pinchZoomController.value = Matrix4.identity();
    });

    try {
      final bytes = await file.readAsBytes();
      final doc = await PdfReaderService.loadDocument(file, password: password);
      final count = doc.pages.count > 0 ? doc.pages.count : 1;
      final sizes = <int, Size>{};
      for (int i = 0; i < doc.pages.count; i++) {
        final s = doc.pages[i].size;
        if (s.width > 0 && s.height > 0) {
          sizes[i + 1] = Size(s.width, s.height);
        }
      }
      doc.dispose();

      // Restore reading progress
      final savedPage = await PdfReaderService.getReadingProgress(file.path);
      final initialPage = savedPage.clamp(1, count);

      // Extract bookmarks
      final bm = await PdfReaderService.extractBookmarks(
        file,
        password: password,
      );

      // Record in recent docs
      await PdfReaderService.recordRecentDocument(
        filePath: file.path,
        title: name,
        pageCount: count,
        lastPageRead: initialPage,
      );

      if (mounted) {
        setState(() {
          _pdfBytes = bytes;
          _pageCount = count;
          _currentPage = initialPage;
          _bookmarks = bm;
          _pageSizes.addAll(sizes);
        });
        _ensurePageRendered(initialPage);
        _fetchPageText(initialPage);
        _loadRecents();
      }
    } on PasswordProtectedException {
      if (mounted) _promptPassword(file, name, source);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error loading document: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  Future<void> _promptPassword(File file, String name, String source) async {
    final passwordCtrl = TextEditingController();
    final pass = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: const [
            Icon(Icons.lock_rounded, color: AppColors.primary),
            SizedBox(width: 8),
            Text('Password Protected'),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('This document is encrypted. Enter password to view:'),
            const SizedBox(height: 12),
            TextField(
              controller: passwordCtrl,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Password',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, null),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary),
            onPressed: () => Navigator.pop(ctx, passwordCtrl.text),
            child: const Text('Unlock', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (pass != null && pass.isNotEmpty) {
      _loadFile(file, name, source, password: pass);
    }
  }

  Future<void> _fetchPageText(int page) async {
    if (_selectedFile == null) return;
    setState(() => _isLoadingText = true);
    final text = await PdfReaderService.extractPageText(_selectedFile!, page);
    if (mounted) {
      setState(() {
        _currentPageText = text;
        _isLoadingText = false;
      });
    }
  }

  Future<void> _ensurePageRendered(int pageNumber) async {
    if (_pdfBytes == null || pageNumber < 1 || pageNumber > _pageCount) return;
    if (_pageImages.containsKey(pageNumber) || _renderingPages.contains(pageNumber)) {
      return;
    }
    _renderingPages.add(pageNumber);
    _renderErrors.remove(pageNumber);

    try {
      await for (final page in Printing.raster(
        _pdfBytes!,
        pages: [pageNumber - 1],
        dpi: 140,
      ).timeout(const Duration(seconds: 12))) {
        final png = await page.toPng();
        if (!mounted) return;
        setState(() {
          if (_pageImages.length >= _maxCachedPages) {
            final evictKey = _pageImages.keys.firstWhere(
              (k) => (k - _currentPage).abs() > 2,
              orElse: () => _pageImages.keys.first,
            );
            _pageImages.remove(evictKey);
          }
          _pageImages[pageNumber] = png;
          _renderingPages.remove(pageNumber);
        });
        return;
      }
      if (mounted) {
        setState(() {
          _renderingPages.remove(pageNumber);
          _renderErrors[pageNumber] = 'Unable to rasterize page $pageNumber.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _renderingPages.remove(pageNumber);
          _renderErrors[pageNumber] = 'Render failed for page $pageNumber: $e';
        });
      }
    }
  }

  void _onPageChanged(int page) {
    if (page < 1 || page > _pageCount) return;
    setState(() => _currentPage = page);
    _ensurePageRendered(page);
    if (_selectedFile != null) {
      PdfReaderService.saveReadingProgress(_selectedFile!.path, page);
      _fetchPageText(page);
    }
    if (_isContinuousMode && _scrollController.hasClients && _pageCount > 1) {
      final maxScroll = _scrollController.position.maxScrollExtent;
      final target = ((page - 1) / (_pageCount - 1)) * maxScroll;
      _scrollController.animateTo(
        target.clamp(0.0, maxScroll),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _performSearch(String query) async {
    if (_selectedFile == null || query.trim().isEmpty) return;
    setState(() {
      _isSearchInProgress = true;
      _searchResults.clear();
      _activeSearchIndex = 0;
    });

    final results = await PdfReaderService.searchText(
      file: _selectedFile!,
      query: query,
    );

    if (mounted) {
      setState(() {
        _searchResults = results;
        _isSearchInProgress = false;
      });

      if (results.isNotEmpty) {
        _onPageChanged(results.first.pageNumber);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No occurrences found for query.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  void _nextSearchResult() {
    if (_searchResults.isEmpty) return;
    setState(() {
      _activeSearchIndex = (_activeSearchIndex + 1) % _searchResults.length;
      _onPageChanged(_searchResults[_activeSearchIndex].pageNumber);
    });
  }

  void _previousSearchResult() {
    if (_searchResults.isEmpty) return;
    setState(() {
      _activeSearchIndex =
          (_activeSearchIndex - 1 + _searchResults.length) %
          _searchResults.length;
      _onPageChanged(_searchResults[_activeSearchIndex].pageNumber);
    });
  }

  void _showBookmarksModal() {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Container(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: const [
                Icon(Icons.bookmarks_rounded, color: AppColors.primary),
                SizedBox(width: 8),
                Text(
                  'Table of Contents',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: _bookmarks.isEmpty
                  ? Center(
                      child: Text(
                        'No embedded outlines or bookmarks found in this document.',
                        style: TextStyle(color: Colors.grey.shade600),
                      ),
                    )
                  : ListView.builder(
                      itemCount: _bookmarks.length,
                      itemBuilder: (context, index) {
                        final node = _bookmarks[index];
                        return ListTile(
                          title: Text(node.title),
                          trailing: Text('Page ${node.destinationPage}'),
                          onTap: () {
                            Navigator.pop(ctx);
                            _onPageChanged(node.destinationPage);
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  void _showJumpToPageDialog() {
    final ctrl = TextEditingController(text: '$_currentPage');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Jump to Page'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          autofocus: true,
          decoration: InputDecoration(
            labelText: 'Page Number (1 - $_pageCount)',
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary),
            onPressed: () {
              final target = int.tryParse(ctrl.text);
              if (target != null && target >= 1 && target <= _pageCount) {
                _onPageChanged(target);
                Navigator.pop(ctx);
              }
            },
            child: const Text('Go', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  void _showPageTextModal() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.7,
        maxChildSize: 0.95,
        minChildSize: 0.4,
        expand: false,
        builder: (context, scrollCtrl) => Container(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Page $_currentPage Text',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.copy_rounded,
                      color: AppColors.primary,
                    ),
                    tooltip: 'Copy all page text',
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: _currentPageText));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Page text copied to clipboard.'),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    },
                  ),
                ],
              ),
              const Divider(),
              Expanded(
                child: _isLoadingText
                    ? const Center(child: CircularProgressIndicator())
                    : _currentPageText.trim().isEmpty
                    ? const Center(
                        child: Text('No selectable text found on this page.'),
                      )
                    : SingleChildScrollView(
                        controller: scrollCtrl,
                        child: SelectableText(
                          _currentPageText,
                          style: const TextStyle(fontSize: 14, height: 1.5),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _chooseFileSource() async {
    final choice = await PdfSourceSelectionSheet.show(context);
    if (!mounted || choice == null) return;

    if (choice == PdfSourceChoice.localVault) {
      final docs = await LocalVaultPdfPickerModal.show(context);
      if (docs != null && docs.isNotEmpty && docs.first.storagePath != null) {
        _loadFile(File(docs.first.storagePath!), docs.first.fileName, 'Local Vault');
      }
    } else if (choice == PdfSourceChoice.deviceStorage) {
      final res = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
      );
      if (res.isNotEmpty && res.first.path != null) {
        final f = File(res.first.path!);
        _loadFile(f, res.first.name, 'Phone Storage');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surface,
      appBar: ToolAppBar(
        title: 'PDF Reader',
        subtitle: _selectedFile != null
            ? 'Page $_currentPage of $_pageCount'
            : 'Smooth viewing, text search & bookmarks',
        actions: [
          IconButton(
            icon: const Icon(Icons.folder_open_rounded),
            tooltip: 'Select Source File',
            onPressed: _chooseFileSource,
          ),
        ],
      ),
      body: _selectedFile == null
          ? _buildEmptyState()
          : Column(
              children: [
                PdfFilePickerHeader(
                  file: _selectedFile!,
                  fileName: _fileName ?? '',
                  fileSize: _fileSize,
                  pageCount: _pageCount,
                  sourceLabel: _sourceLabel,
                  onChangeFile: _chooseFileSource,
                ),
                _buildReaderToolbar(),
                if (_isSearching) _buildSearchBar(),
                Expanded(child: _buildReaderCanvas()),
                _buildReaderFooter(),
              ],
            ),
    );
  }

  Widget _buildEmptyState() {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        DocumentPickerHeroCard(
          icon: Icons.chrome_reader_mode_rounded,
          title: 'Open PDF Document',
          subtitle: 'Experience smooth page scrolling, continuous viewing, full-text search, and outline navigation.',
          onSelectPressed: _chooseFileSource,
        ),
        if (_recents.isNotEmpty) ...[
          const SizedBox(height: 24),
          const Text(
            'Recently Read Documents',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          ..._recents.map(
            (doc) => Card(
              elevation: 0,
              color: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: AppColors.border),
              ),
              child: ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFEDE9FE),
                  child: Icon(
                    Icons.picture_as_pdf_rounded,
                    color: AppColors.primary,
                  ),
                ),
                title: Text(
                  doc.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  'Last page read: ${doc.lastPageRead} of ${doc.pageCount}',
                  style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                ),
                trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 14),
                onTap: () =>
                    _loadFile(File(doc.path), doc.title, 'Recent Vault'),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildReaderToolbar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      color: Colors.white,
      child: Row(
        children: [
          IconButton(
            icon: Icon(
              Icons.search_rounded,
              color: _isSearching ? AppColors.primary : Colors.grey.shade700,
            ),
            tooltip: 'Search Document',
            onPressed: () => setState(() => _isSearching = !_isSearching),
          ),
          IconButton(
            icon: Icon(
              Icons.bookmarks_rounded,
              color: _bookmarks.isNotEmpty
                  ? AppColors.primary
                  : Colors.grey.shade700,
            ),
            tooltip: 'Table of Contents',
            onPressed: _showBookmarksModal,
          ),
          IconButton(
            icon: Icon(
              _isContinuousMode
                  ? Icons.view_stream_rounded
                  : Icons.view_carousel_rounded,
              color: Colors.grey.shade700,
            ),
            tooltip: _isContinuousMode ? 'Continuous View' : 'Single Page View',
            onPressed: () =>
                setState(() => _isContinuousMode = !_isContinuousMode),
          ),
          IconButton(
            icon: const Icon(Icons.text_fields_rounded),
            tooltip: 'View & Copy Text',
            onPressed: _showPageTextModal,
          ),
          const Spacer(),
          // Zoom level badge / actions
          IconButton(
            icon: const Icon(Icons.zoom_out_rounded, size: 20),
            onPressed: _zoomLevel > 0.8
                ? () => setState(
                    () => _zoomLevel = (_zoomLevel - 0.2).clamp(0.8, 2.5),
                  )
                : null,
          ),
          Text(
            '${(_zoomLevel * 100).toInt()}%',
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: Colors.black87,
            ),
          ),
          IconButton(
            icon: const Icon(Icons.zoom_in_rounded, size: 20),
            onPressed: _zoomLevel < 2.5
                ? () => setState(
                    () => _zoomLevel = (_zoomLevel + 0.2).clamp(0.8, 2.5),
                  )
                : null,
          ),
        ],
      ),
    );
  }

  Widget _buildSearchBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: Colors.grey.shade100,
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _searchController,
              autofocus: true,
              style: const TextStyle(color: Colors.black),
              decoration: InputDecoration(
                hintText: 'Search words in PDF...',
                hintStyle: TextStyle(color: Colors.grey.shade500),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onSubmitted: _performSearch,
            ),
          ),
          const SizedBox(width: 8),
          if (_isSearchInProgress)
            const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else if (_searchResults.isNotEmpty) ...[
            Text(
              '${_activeSearchIndex + 1}/${_searchResults.length}',
              style: TextStyle(
                fontSize: 12,
                color: Colors.grey.shade700,
              ),
            ),
            IconButton(
              icon: const Icon(Icons.arrow_upward_rounded, size: 18),
              onPressed: _previousSearchResult,
            ),
            IconButton(
              icon: const Icon(Icons.arrow_downward_rounded, size: 18),
              onPressed: _nextSearchResult,
            ),
          ] else
            IconButton(
              icon: const Icon(Icons.search_rounded),
              onPressed: () => _performSearch(_searchController.text),
            ),
        ],
      ),
    );
  }

  Widget _buildReaderCanvas() {
    return Container(
      color: const Color(0xFFF3F4F6),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final defaultSize = _pageSizes[_currentPage] ?? const Size(595.0, 842.0);
          final defaultAspect = defaultSize.width / (defaultSize.height > 0 ? defaultSize.height : 842.0);
          final baseW = constraints.maxWidth - 32;
          final baseH = baseW / defaultAspect;

          final canvasW = baseW * _zoomLevel;
          final canvasH = baseH * _zoomLevel;

          if (_isContinuousMode) {
            return InteractiveViewer(
              transformationController: _pinchZoomController,
              minScale: 0.8,
              maxScale: 3.5,
              child: ListView.builder(
                controller: _scrollController,
                padding: const EdgeInsets.symmetric(vertical: 16),
                itemCount: _pageCount,
                itemBuilder: (context, index) {
                  final pageNum = index + 1;
                  final pSize = _pageSizes[pageNum] ?? const Size(595.0, 842.0);
                  final pAspect = pSize.width / (pSize.height > 0 ? pSize.height : 842.0);
                  final itemW = canvasW;
                  final itemH = itemW / pAspect;
                  _ensurePageRendered(pageNum);

                  return Center(
                    child: GestureDetector(
                      onTap: () {
                        if (_currentPage != pageNum) {
                          setState(() => _currentPage = pageNum);
                          _fetchPageText(pageNum);
                        }
                      },
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 16),
                        width: itemW,
                        height: itemH,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.1),
                              blurRadius: 8,
                              offset: const Offset(0, 3),
                            ),
                          ],
                          border: Border.all(
                            color: _currentPage == pageNum
                                ? AppColors.primary
                                : AppColors.border,
                            width: _currentPage == pageNum ? 2 : 1,
                          ),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(7),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              _buildRenderedPageContent(pageNum),
                              Positioned(
                                top: 8,
                                right: 8,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.55),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    'Page $pageNum',
                                    style: const TextStyle(fontSize: 10.5, color: Colors.white),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            );
          } else {
            _ensurePageRendered(_currentPage);
            // Single page view with swipe gesture & pinch-to-zoom
            return GestureDetector(
              onHorizontalDragEnd: (details) {
                if (details.primaryVelocity != null) {
                  if (details.primaryVelocity! < -200 &&
                      _currentPage < _pageCount) {
                    _onPageChanged(_currentPage + 1);
                  } else if (details.primaryVelocity! > 200 &&
                      _currentPage > 1) {
                    _onPageChanged(_currentPage - 1);
                  }
                }
              },
              child: InteractiveViewer(
                transformationController: _pinchZoomController,
                minScale: 0.8,
                maxScale: 3.5,
                child: Center(
                  child: Container(
                    width: canvasW,
                    height: canvasH,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.1),
                          blurRadius: 8,
                          offset: const Offset(0, 3),
                        ),
                      ],
                      border: Border.all(color: AppColors.primary, width: 2),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          _buildRenderedPageContent(_currentPage),
                          Positioned(
                            top: 8,
                            right: 8,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.55),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                'Page $_currentPage / $_pageCount',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          }
        },
      ),
    );
  }

  Widget _buildRenderedPageContent(int pageNum) {
    final img = _pageImages[pageNum];
    if (img != null) {
      final imageWidget = Image.memory(
        img,
        fit: BoxFit.contain,
        gaplessPlayback: true,
      );
      if (Theme.of(context).brightness == Brightness.dark) {
        return ColorFiltered(
          colorFilter: const ColorFilter.matrix(<double>[
            -0.88, 0, 0, 0, 235,
            0, -0.88, 0, 0, 235,
            0, 0, -0.88, 0, 235,
            0, 0, 0, 1, 0,
          ]),
          child: imageWidget,
        );
      }
      return imageWidget;
    }

    final err = _renderErrors[pageNum];
    if (err != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded, color: AppColors.error, size: 32),
              const SizedBox(height: 8),
              Text(
                err,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, color: AppColors.error),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () {
                  _renderErrors.remove(pageNum);
                  _ensurePageRendered(pageNum);
                },
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(strokeWidth: 2.5),
          SizedBox(height: 8),
          Text('Rendering page...', style: TextStyle(fontSize: 11.5, color: Colors.black54)),
        ],
      ),
    );
  }

  Widget _buildReaderFooter() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: Colors.white,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_back_ios_rounded, size: 18),
            onPressed: _currentPage > 1
                ? () => _onPageChanged(_currentPage - 1)
                : null,
          ),
          InkWell(
            onTap: _showJumpToPageDialog,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  Text(
                    'Page $_currentPage of $_pageCount',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color: Colors.black87,
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(Icons.unfold_more_rounded, size: 16),
                ],
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.arrow_forward_ios_rounded, size: 18),
            onPressed: _currentPage < _pageCount
                ? () => _onPageChanged(_currentPage + 1)
                : null,
          ),
        ],
      ),
    );
  }
}
