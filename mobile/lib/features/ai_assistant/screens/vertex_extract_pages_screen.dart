import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/utils/file_utils.dart';
import '../../pdf_tools/services/local_pdf_service.dart';
import '../providers/ai_assistant_provider.dart';
import '../widgets/vertex_tool_scaffold.dart';

class VertexExtractPagesScreen extends StatefulWidget {
  final String filePath;
  final String fileName;
  final int originalSizeBytes;
  final String messageId;

  const VertexExtractPagesScreen({
    super.key,
    required this.filePath,
    required this.fileName,
    required this.originalSizeBytes,
    required this.messageId,
  });

  @override
  State<VertexExtractPagesScreen> createState() =>
      _VertexExtractPagesScreenState();
}

class _VertexExtractPagesScreenState extends State<VertexExtractPagesScreen> {
  Uint8List? _pdfBytes;
  int _totalPages = 0;
  int _fileSizeBytes = 0;
  int _currentPreviewPage = 1; // 1-based
  bool _loadingDoc = true;
  bool _isProcessing = false;
  String? _errorMessage;

  final Set<int> _selectedPages = <int>{};
  final Map<int, Future<Uint8List?>> _thumbFutures = {};
  final Map<int, Future<Uint8List?>> _previewFutures = {};

  LocalPdfResult? _result;

  @override
  void initState() {
    super.initState();
    _fileSizeBytes = widget.originalSizeBytes;
    _loadPdf();
  }

  Future<void> _loadPdf() async {
    setState(() {
      _loadingDoc = true;
      _errorMessage = null;
    });
    try {
      final file = File(widget.filePath);
      if (!await file.exists()) {
        throw Exception('Attached PDF file could not be found on device.');
      }
      final bytes = await file.readAsBytes();
      final count = await LocalPdfService.getPageCount(file);
      if (!mounted) return;
      setState(() {
        _pdfBytes = bytes;
        _fileSizeBytes = bytes.length;
        _totalPages = count;
        _currentPreviewPage = count > 0 ? 1 : 0;
        _loadingDoc = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingDoc = false;
        _errorMessage = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<Uint8List?> _getThumbFuture(int zeroIndex) {
    return _thumbFutures.putIfAbsent(
      zeroIndex,
      () => VertexPdfOutputActions.renderPdfPagePng(
        _pdfBytes!,
        zeroIndex,
        dpi: 64,
      ),
    );
  }

  Future<Uint8List?> _getPreviewFuture(int zeroIndex) {
    return _previewFutures.putIfAbsent(
      zeroIndex,
      () => VertexPdfOutputActions.renderPdfPagePng(
        _pdfBytes!,
        zeroIndex,
        dpi: 130,
      ),
    );
  }

  void _togglePage(int pageNumber) {
    if (_isProcessing) return;
    setState(() {
      _currentPreviewPage = pageNumber;
      if (_selectedPages.contains(pageNumber)) {
        _selectedPages.remove(pageNumber);
      } else {
        _selectedPages.add(pageNumber);
      }
      _errorMessage = null;
    });
  }

  void _goPrev() {
    if (_currentPreviewPage > 1) {
      setState(() => _currentPreviewPage--);
    }
  }

  void _goNext() {
    if (_currentPreviewPage < _totalPages) {
      setState(() => _currentPreviewPage++);
    }
  }

  Future<void> _extractSelectedPages() async {
    if (_isProcessing) return;
    if (_selectedPages.isEmpty) {
      setState(() {
        _errorMessage = 'Please select at least one page to extract.';
      });
      return;
    }

    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });

    try {
      // Preserve original document order
      final ordered = _selectedPages.toList()..sort();
      final res = await LocalPdfService.extractPages(
        file: File(widget.filePath),
        pagesToExtract: ordered,
      );
      if (!mounted) return;
      setState(() {
        _result = res;
        _isProcessing = false;
      });

      context.read<AiAssistantProvider>().recordWorkspaceToolResult(
            messageId: widget.messageId,
            toolId: 'pdf_extract_pages',
            toolName: 'Extract Pages',
            success: true,
            outputFilePath: res.document.storagePath,
            outputFileName: res.document.fileName,
            outputFileSize: res.sizeBytes,
            originalFileSize: _fileSizeBytes,
            outputMimeType: 'application/pdf',
            completionMessage:
                'Extracted ${res.pageCount} page(s) into "${res.document.fileName}".',
          );
    } catch (e) {
      final msg = e.toString().replaceFirst('Exception: ', '');
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _errorMessage = msg;
      });
      context.read<AiAssistantProvider>().recordWorkspaceToolResult(
            messageId: widget.messageId,
            toolId: 'pdf_extract_pages',
            toolName: 'Extract Pages',
            success: false,
            originalFileSize: _fileSizeBytes,
            errorMessage: msg,
          );
    }
  }

  @override
  Widget build(BuildContext context) {
    final outputPath = _result?.document.storagePath;
    final hasOutput = outputPath != null && File(outputPath).existsSync();

    return Scaffold(
      backgroundColor: VertexToolColors.background(context),
      body: Column(
        children: [
          const VertexToolHeader(subtitle: 'Extract Pages'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: VertexAttachedPdfCard(
              fileName: widget.fileName,
              pageCount: _totalPages > 0 ? _totalPages : null,
              sizeBytes: _fileSizeBytes,
              onView: () => VertexPdfOutputActions.viewPdf(
                context,
                filePath: widget.filePath,
                title: widget.fileName,
              ),
              onRemove: () {
                context.read<AiAssistantProvider>().detachDocument();
                Navigator.of(context).pop();
              },
            ),
          ),
          const SizedBox(height: 10),
          // Large actual PDF page preview with < > arrows and 5 / 26 indicator
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Container(
              height: 205,
              decoration: BoxDecoration(
                color: VertexToolColors.cardSurface(context),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: VertexToolColors.border(context)),
              ),
              child: _loadingDoc
                  ? const Center(
                      child: CircularProgressIndicator(
                        color: VertexToolColors.purple,
                      ),
                    )
                  : _pdfBytes == null || _totalPages == 0
                      ? Center(
                          child: Text(
                            'Preview unavailable',
                            style: TextStyle(
                              color: VertexToolColors.secondaryText(context),
                            ),
                          ),
                        )
                      : Stack(
                          alignment: Alignment.center,
                          children: [
                            GestureDetector(
                              onTap: () =>
                                  VertexPdfOutputActions.showFullPagePreview(
                                context,
                                pdfBytes: _pdfBytes!,
                                pageIndexZeroBased: _currentPreviewPage - 1,
                                totalPages: _totalPages,
                              ),
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 12),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: AspectRatio(
                                    aspectRatio: 0.72,
                                    child: Container(
                                      color: Colors.white,
                                      child: FutureBuilder<Uint8List?>(
                                        future: _getPreviewFuture(
                                            _currentPreviewPage - 1),
                                        builder: (context, snap) {
                                          if (snap.hasData &&
                                              snap.data != null) {
                                            return Image.memory(
                                              snap.data!,
                                              fit: BoxFit.contain,
                                              gaplessPlayback: true,
                                            );
                                          }
                                          return const Center(
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: VertexToolColors.purple,
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              left: 12,
                              child: _navArrowButton(
                                icon: Icons.chevron_left_rounded,
                                enabled: _currentPreviewPage > 1,
                                onTap: _goPrev,
                              ),
                            ),
                            Positioned(
                              right: 12,
                              child: _navArrowButton(
                                icon: Icons.chevron_right_rounded,
                                enabled: _currentPreviewPage < _totalPages,
                                onTap: _goNext,
                              ),
                            ),
                            Positioned(
                              bottom: 16,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.65),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Text(
                                  '$_currentPreviewPage / $_totalPages',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
            ),
          ),
          if (_errorMessage != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.red.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.red.withValues(alpha: 0.4)),
                ),
                child: Text(
                  _errorMessage!,
                  style: TextStyle(
                    fontSize: 12,
                    color: VertexToolColors.isDark(context)
                        ? Colors.red.shade200
                        : Colors.red.shade800,
                  ),
                ),
              ),
            ),
          // Scrollable selectable page thumbnail grid
          Expanded(
            child: Container(
              margin: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              decoration: BoxDecoration(
                color: VertexToolColors.cardSurface(context),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: VertexToolColors.border(context)),
              ),
              child: _loadingDoc || _pdfBytes == null
                  ? const SizedBox.shrink()
                  : GridView.builder(
                      padding: const EdgeInsets.all(10),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 5,
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                        childAspectRatio: 0.68,
                      ),
                      itemCount: _totalPages,
                      itemBuilder: (context, index) {
                        final pageNum = index + 1;
                        final isSelected = _selectedPages.contains(pageNum);
                        final isPreviewed = _currentPreviewPage == pageNum;
                        return _buildMiniThumb(
                            index, pageNum, isSelected, isPreviewed);
                      },
                    ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_result != null && hasOutput)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: VertexToolColors.successGreen
                            .withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: VertexToolColors.successGreen
                              .withValues(alpha: 0.4),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${_result!.document.fileName} • ${_result!.pageCount} pages • ${FileUtils.formatBytes(_result!.sizeBytes)}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: VertexToolColors.primaryText(context),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          GestureDetector(
                            onTap: () => setState(() {
                              _selectedPages.clear();
                              _result = null;
                            }),
                            child: const Text(
                              'Reset',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: VertexToolColors.purpleLight,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  VertexPrimaryGradientButton(
                    label: _selectedPages.isEmpty
                        ? 'Extract Selected Pages'
                        : 'Extract Selected Pages (${_selectedPages.length})',
                    icon: Icons.content_copy_rounded,
                    isLoading: _isProcessing,
                    onPressed: (_selectedPages.isEmpty || _isProcessing)
                        ? null
                        : _extractSelectedPages,
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: VertexSecondaryButton(
                      label: 'Download PDF',
                      icon: Icons.download_rounded,
                      onPressed: hasOutput
                          ? () => VertexPdfOutputActions.downloadFile(
                                context,
                                filePath: outputPath,
                                preferredFileName: _result!.document.fileName,
                              )
                          : null,
                    ),
                  ),
                  if (hasOutput) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: VertexSecondaryButton(
                            label: 'View',
                            icon: Icons.visibility_outlined,
                            onPressed: () => VertexPdfOutputActions.viewPdf(
                              context,
                              filePath: outputPath,
                              title: _result!.document.title,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: VertexSecondaryButton(
                            label: 'Share',
                            icon: Icons.share_outlined,
                            onPressed: () => VertexPdfOutputActions.shareFile(
                              context,
                              filePath: outputPath,
                              subject: _result!.document.fileName,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: VertexSecondaryButton(
                            label: 'Save',
                            icon: Icons.folder_copy_outlined,
                            onPressed: () =>
                                VertexPdfOutputActions.saveToLocalVault(
                              context,
                              filePath: outputPath,
                              title: _result!.document.title,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _navArrowButton({
    required IconData icon,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return Opacity(
      opacity: enabled ? 1.0 : 0.3,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: VertexToolColors.elevatedSurface(context),
            border: Border.all(color: VertexToolColors.border(context)),
          ),
          child: Icon(
            icon,
            color: VertexToolColors.primaryText(context),
            size: 22,
          ),
        ),
      ),
    );
  }

  Widget _buildMiniThumb(
    int zeroIndex,
    int pageNum,
    bool isSelected,
    bool isPreviewed,
  ) {
    return GestureDetector(
      onTap: () => _togglePage(pageNum),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        decoration: BoxDecoration(
          color: isSelected
              ? VertexToolColors.purple.withValues(alpha: 0.16)
              : VertexToolColors.elevatedSurface(context),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected
                ? VertexToolColors.purple
                : (isPreviewed
                    ? VertexToolColors.purpleLight.withValues(alpha: 0.6)
                    : VertexToolColors.border(context)),
            width: isSelected ? 1.8 : 1.0,
          ),
        ),
        child: Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(5),
                        child: Container(
                          color: Colors.white,
                          child: FutureBuilder<Uint8List?>(
                            future: _getThumbFuture(zeroIndex),
                            builder: (_, snap) {
                              if (snap.hasData && snap.data != null) {
                                return Image.memory(
                                  snap.data!,
                                  fit: BoxFit.cover,
                                  gaplessPlayback: true,
                                );
                              }
                              return Center(
                                child: Icon(
                                  Icons.description_outlined,
                                  size: 16,
                                  color: Colors.grey.shade400,
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (isSelected)
                    Positioned(
                      top: 2,
                      right: 2,
                      child: Container(
                        width: 16,
                        height: 16,
                        decoration: const BoxDecoration(
                          color: VertexToolColors.purple,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.check_rounded,
                          color: Colors.white,
                          size: 11,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(
                '$pageNum',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                  color: VertexToolColors.primaryText(context),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
