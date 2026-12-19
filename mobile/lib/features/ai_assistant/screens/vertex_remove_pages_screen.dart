import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/utils/file_utils.dart';
import '../../pdf_tools/services/local_pdf_service.dart';
import '../providers/ai_assistant_provider.dart';
import '../widgets/vertex_tool_scaffold.dart';

class VertexRemovePagesScreen extends StatefulWidget {
  final String filePath;
  final String fileName;
  final int originalSizeBytes;
  final String messageId;

  const VertexRemovePagesScreen({
    super.key,
    required this.filePath,
    required this.fileName,
    required this.originalSizeBytes,
    required this.messageId,
  });

  @override
  State<VertexRemovePagesScreen> createState() =>
      _VertexRemovePagesScreenState();
}

class _VertexRemovePagesScreenState extends State<VertexRemovePagesScreen> {
  Uint8List? _pdfBytes;
  int _totalPages = 0;
  int _fileSizeBytes = 0;
  bool _loadingDoc = true;
  bool _isProcessing = false;
  String? _errorMessage;

  final Set<int> _selectedPages = <int>{};
  final Map<int, Future<Uint8List?>> _thumbFutures = {};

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

  Future<Uint8List?> _getThumbFuture(int pageIndexZeroBased) {
    return _thumbFutures.putIfAbsent(
      pageIndexZeroBased,
      () => VertexPdfOutputActions.renderPdfPagePng(
        _pdfBytes!,
        pageIndexZeroBased,
        dpi: 72,
      ),
    );
  }

  void _togglePage(int pageNumber) {
    if (_isProcessing) return;
    setState(() {
      if (_selectedPages.contains(pageNumber)) {
        _selectedPages.remove(pageNumber);
      } else {
        _selectedPages.add(pageNumber);
      }
      _errorMessage = null;
    });
  }

  Future<void> _removeSelectedPages() async {
    if (_isProcessing) return;
    if (_selectedPages.isEmpty) {
      setState(() {
        _errorMessage = 'Please select at least one page to remove.';
      });
      return;
    }
    if (_selectedPages.length >= _totalPages) {
      setState(() {
        _errorMessage =
            'Cannot remove all $_totalPages pages. At least one page must remain.';
      });
      return;
    }

    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });

    try {
      final sorted = _selectedPages.toList()..sort();
      final res = await LocalPdfService.removePages(
        file: File(widget.filePath),
        pagesToRemove: sorted,
      );
      if (!mounted) return;
      setState(() {
        _result = res;
        _isProcessing = false;
      });

      context.read<AiAssistantProvider>().recordWorkspaceToolResult(
            messageId: widget.messageId,
            toolId: 'pdf_remove_pages',
            toolName: 'Remove Pages',
            success: true,
            outputFilePath: res.document.storagePath,
            outputFileName: res.document.fileName,
            outputFileSize: res.sizeBytes,
            originalFileSize: _fileSizeBytes,
            outputMimeType: 'application/pdf',
            completionMessage:
                'Removed ${sorted.length} page(s). Output PDF "${res.document.fileName}" has ${res.pageCount} remaining page(s).',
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
            toolId: 'pdf_remove_pages',
            toolName: 'Remove Pages',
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
          const VertexToolHeader(subtitle: 'Remove Pages'),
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
          if (_totalPages > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              child: Row(
                children: [
                  Text(
                    'Tap checkbox to select • Tap page to preview',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: VertexToolColors.secondaryText(context),
                    ),
                  ),
                  const Spacer(),
                  if (_selectedPages.isNotEmpty)
                    GestureDetector(
                      onTap: _isProcessing
                          ? null
                          : () => setState(() => _selectedPages.clear()),
                      child: const Text(
                        'Deselect All',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: VertexToolColors.purpleLight,
                        ),
                      ),
                    )
                  else if (_totalPages > 1)
                    GestureDetector(
                      onTap: _isProcessing
                          ? null
                          : () => setState(() {
                                _selectedPages.addAll(
                                  List.generate(_totalPages - 1, (i) => i + 1),
                                );
                              }),
                      child: const Text(
                        'Select All-1',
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
          if (_errorMessage != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
              child: Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: Colors.red.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.red.withValues(alpha: 0.4)),
                ),
                child: Text(
                  _errorMessage!,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: VertexToolColors.isDark(context)
                        ? Colors.red.shade200
                        : Colors.red.shade800,
                  ),
                ),
              ),
            ),
          Expanded(
            child: _loadingDoc
                ? const Center(
                    child: CircularProgressIndicator(
                      color: VertexToolColors.purple,
                    ),
                  )
                : _pdfBytes == null || _totalPages == 0
                    ? Center(
                        child: Text(
                          'Unable to load PDF pages.',
                          style: TextStyle(
                            color: VertexToolColors.secondaryText(context),
                          ),
                        ),
                      )
                    : GridView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 10,
                          childAspectRatio: 0.72,
                        ),
                        itemCount: _totalPages,
                        itemBuilder: (context, index) {
                          final pageNum = index + 1;
                          final isSelected = _selectedPages.contains(pageNum);
                          return _buildPageTile(index, pageNum, isSelected);
                        },
                      ),
          ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              decoration: BoxDecoration(
                color: VertexToolColors.background(context),
                border: Border(
                  top: BorderSide(color: VertexToolColors.border(context)),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_result != null && hasOutput) ...[
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: VertexToolColors.successGreen
                            .withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: VertexToolColors.successGreen
                              .withValues(alpha: 0.4),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _result!.document.fileName,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: VertexToolColors.primaryText(context),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${_result!.pageCount} remaining pages • ${FileUtils.formatBytes(_result!.sizeBytes)}',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: VertexToolColors.secondaryText(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  VertexPrimaryGradientButton(
                    label:
                        'Remove Selected Pages (${_selectedPages.length})',
                    icon: Icons.delete_outline_rounded,
                    isLoading: _isProcessing,
                    onPressed: (_selectedPages.isEmpty ||
                            _selectedPages.length >= _totalPages ||
                            _isProcessing)
                        ? null
                        : _removeSelectedPages,
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: VertexSecondaryButton(
                      label: 'Download Output PDF',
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

  Widget _buildPageTile(int indexZeroBased, int pageNum, bool isSelected) {
    final borderColor = isSelected
        ? VertexToolColors.purple
        : VertexToolColors.border(context);

    return GestureDetector(
      onTap: () => _togglePage(pageNum),
      onLongPress: _pdfBytes == null
          ? null
          : () => VertexPdfOutputActions.showFullPagePreview(
                context,
                pdfBytes: _pdfBytes!,
                pageIndexZeroBased: indexZeroBased,
                totalPages: _totalPages,
              ),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        decoration: BoxDecoration(
          color: isSelected
              ? VertexToolColors.purple.withValues(alpha: 0.16)
              : VertexToolColors.cardSurface(context),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: borderColor,
            width: isSelected ? 2.0 : 1.0,
          ),
        ),
        child: Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(7),
                        child: Container(
                          color: Colors.white,
                          child: FutureBuilder<Uint8List?>(
                            future: _getThumbFuture(indexZeroBased),
                            builder: (context, snap) {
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
                                  color: Colors.grey.shade400,
                                  size: 28,
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 10,
                    right: 10,
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: isSelected
                            ? VertexToolColors.purple
                            : Colors.white.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: isSelected
                              ? VertexToolColors.purple
                              : Colors.black54,
                          width: 1.5,
                        ),
                      ),
                      child: isSelected
                          ? const Icon(
                              Icons.check_rounded,
                              color: Colors.white,
                              size: 15,
                            )
                          : null,
                    ),
                  ),
                  Positioned(
                    bottom: 10,
                    left: 10,
                    child: GestureDetector(
                      onTap: _pdfBytes == null
                          ? null
                          : () => VertexPdfOutputActions.showFullPagePreview(
                                context,
                                pdfBytes: _pdfBytes!,
                                pageIndexZeroBased: indexZeroBased,
                                totalPages: _totalPages,
                              ),
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Icon(
                          Icons.zoom_in_rounded,
                          color: Colors.white,
                          size: 14,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                '$pageNum',
                style: TextStyle(
                  fontSize: 12.5,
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
