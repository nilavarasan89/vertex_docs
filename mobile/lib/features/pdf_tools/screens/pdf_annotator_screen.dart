import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import '../../../core/constants/app_colors.dart';
import '../models/pdf_annotation_model.dart';
import '../services/pdf_annotator_engine.dart';
import '../widgets/document_picker_hero_card.dart';
import '../widgets/fixed_bottom_action_bar.dart';
import '../widgets/local_vault_pdf_picker_modal.dart';
import '../widgets/pdf_file_picker_header.dart';
import '../widgets/pdf_source_selection_sheet.dart';
import '../widgets/pdf_success_result_sheet.dart';
import '../widgets/processing_progress_overlay.dart';
import '../widgets/tool_app_bar.dart';

/// Screen for creating, previewing, and saving rich PDF annotations.
class PdfAnnotatorScreen extends StatefulWidget {
  final File? initialFile;
  final String? initialFileName;

  const PdfAnnotatorScreen({super.key, this.initialFile, this.initialFileName});

  @override
  State<PdfAnnotatorScreen> createState() => _PdfAnnotatorScreenState();
}

class _PdfAnnotatorScreenState extends State<PdfAnnotatorScreen> {
  File? _selectedFile;
  String? _fileName;
  int _fileSize = 0;
  int _pageCount = 1;
  String _sourceLabel = 'Phone Storage';

  // Navigation & Rendered PDF page cache
  int _currentPage = 1;
  Uint8List? _pdfBytes;
  final Map<int, Uint8List> _pageImages = {};
  final Map<int, Size> _pageSizes = {};
  bool _isRenderingPage = false;
  String? _renderError;
  bool _isEraserMode = false;
  bool _isPanMode = false;
  final TransformationController _transformCtrl = TransformationController();

  // Annotation Tool state
  PdfAnnotationType _selectedTool = PdfAnnotationType.highlight;
  Color _selectedColor = const Color(0xFFFFD54F); // Amber highlight
  double _strokeWidth = 3.0;

  // Annotations list & undo/redo stacks
  final List<PdfAnnotationItem> _annotations = [];
  final List<PdfAnnotationItem> _redoStack = [];

  // Active gesture drawing
  List<Offset> _currentDrawingPoints = [];

  // Saving state
  bool _isProcessing = false;
  double _processingProgress = 0.0;
  String _processingStep = '';

  final List<Color> _paletteColors = const [
    Color(0xFFFFD54F), // Amber
    Color(0xFF7C3AED), // Purple
    Color(0xFF06B6D4), // Cyan
    Color(0xFF10B981), // Green
    Color(0xFFEF4444), // Red
    Color(0xFF1F2937), // Dark Gray
  ];

  @override
  void initState() {
    super.initState();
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
    _transformCtrl.dispose();
    super.dispose();
  }

  Size get _currentPageSize => _pageSizes[_currentPage] ?? const Size(595.0, 842.0);

  Future<void> _loadFile(File file, String name, String source) async {
    setState(() {
      _selectedFile = file;
      _fileName = name;
      _sourceLabel = source;
      _fileSize = file.existsSync() ? file.lengthSync() : 0;
      _currentPage = 1;
      _annotations.clear();
      _redoStack.clear();
      _pdfBytes = null;
      _pageImages.clear();
      _pageSizes.clear();
      _renderError = null;
      _transformCtrl.value = Matrix4.identity();
    });

    sf.PdfDocument? doc;
    try {
      final bytes = await file.readAsBytes();
      doc = sf.PdfDocument(inputBytes: bytes);
      final count = doc.pages.count > 0 ? doc.pages.count : 1;
      final sizes = <int, Size>{};
      for (int i = 0; i < doc.pages.count; i++) {
        final s = doc.pages[i].size;
        if (s.width > 0 && s.height > 0) {
          sizes[i + 1] = Size(s.width, s.height);
        }
      }
      if (!mounted) return;
      setState(() {
        _pdfBytes = bytes;
        _pageCount = count;
        _pageSizes.addAll(sizes);
      });
      await _renderPage(_currentPage);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _pageCount = 1;
        _renderError = 'Failed to load PDF: $e';
      });
    } finally {
      doc?.dispose();
    }
  }

  Future<void> _renderPage(int pageNumber) async {
    if (_pdfBytes == null) return;
    if (_pageImages.containsKey(pageNumber)) return;
    setState(() {
      _isRenderingPage = true;
      _renderError = null;
    });
    try {
      await for (final page in Printing.raster(
        _pdfBytes!,
        pages: [pageNumber - 1],
        dpi: 150,
      ).timeout(const Duration(seconds: 12))) {
        final png = await page.toPng();
        if (!mounted) return;
        setState(() {
          _pageImages[pageNumber] = png;
          _isRenderingPage = false;
        });
        return;
      }
      if (mounted) {
        setState(() {
          _isRenderingPage = false;
          _renderError = 'Could not render page $pageNumber.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isRenderingPage = false;
          _renderError = 'PDF page render failed: $e';
        });
      }
    }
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

  void _addAnnotation(PdfAnnotationItem item) {
    setState(() {
      _annotations.add(item);
      _redoStack.clear();
    });
  }

  void _undo() {
    if (_annotations.isNotEmpty) {
      setState(() {
        final removed = _annotations.removeLast();
        _redoStack.add(removed);
      });
    }
  }

  void _redo() {
    if (_redoStack.isNotEmpty) {
      setState(() {
        final restored = _redoStack.removeLast();
        _annotations.add(restored);
      });
    }
  }

  void _deleteAnnotation(String id) {
    setState(() {
      _annotations.removeWhere((a) => a.id == id);
    });
  }

  Future<void> _promptStickyNote(Offset localPosition, Size canvasSize) async {
    final textController = TextEditingController();
    final authorController = TextEditingController(text: 'Vertex Reviewer');

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: const [
            Icon(Icons.sticky_note_2_rounded, color: AppColors.primary),
            SizedBox(width: 8),
            Text('Add Sticky Note'),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: textController,
              autofocus: true,
              maxLines: 3,
              style: TextStyle(color: AppColors.textColor(ctx)),
              decoration: const InputDecoration(
                labelText: 'Note Content',
                hintText: 'Enter comment or revision feedback...',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: authorController,
              style: TextStyle(color: AppColors.textColor(ctx)),
              decoration: const InputDecoration(
                labelText: 'Reviewer Name',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Add Note',
              style: TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true && textController.text.trim().isNotEmpty) {
      final pageSize = _currentPageSize;
      final pdfX = (localPosition.dx / canvasSize.width) * pageSize.width;
      final pdfY = (localPosition.dy / canvasSize.height) * pageSize.height;

      final item = PdfAnnotationItem(
        id: 'note_${DateTime.now().millisecondsSinceEpoch}',
        type: PdfAnnotationType.stickyNote,
        pageNumber: _currentPage,
        rect: Rect.fromLTWH(pdfX, pdfY, 32, 32),
        text: textController.text.trim(),
        author: authorController.text.trim(),
        color: _selectedColor,
        createdAt: DateTime.now(),
      );
      _addAnnotation(item);
    }
  }

  Future<void> _promptTextAnnotation(
    Offset localPosition,
    Size canvasSize,
  ) async {
    final textController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Text Annotation'),
        content: TextField(
          controller: textController,
          autofocus: true,
          maxLines: 3,
          style: TextStyle(color: AppColors.textColor(ctx)),
          decoration: const InputDecoration(
            labelText: 'Annotation Text',
            hintText: 'Enter text to place on page...',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Add Text', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmed == true && textController.text.trim().isNotEmpty) {
      final pageSize = _currentPageSize;
      final pdfX = (localPosition.dx / canvasSize.width) * pageSize.width;
      final pdfY = (localPosition.dy / canvasSize.height) * pageSize.height;
      _addAnnotation(
        PdfAnnotationItem(
          id: 'text_${DateTime.now().millisecondsSinceEpoch}',
          type: PdfAnnotationType.textBox,
          pageNumber: _currentPage,
          rect: Rect.fromLTWH(pdfX, pdfY, 160, 28),
          text: textController.text.trim(),
          color: _selectedColor,
          strokeWidth: _strokeWidth,
          createdAt: DateTime.now(),
        ),
      );
    }
  }

  void _eraseAt(Offset localPosition, Size canvasSize) {
    final pageSize = _currentPageSize;
    final pdfX = (localPosition.dx / canvasSize.width) * pageSize.width;
    final pdfY = (localPosition.dy / canvasSize.height) * pageSize.height;
    final tapPt = Offset(pdfX, pdfY);

    for (int i = _annotations.length - 1; i >= 0; i--) {
      final a = _annotations[i];
      if (a.pageNumber != _currentPage) continue;
      bool hit = a.rect != Rect.zero && a.rect.inflate(16).contains(tapPt);
      if (!hit && a.points.isNotEmpty) {
        hit = a.points.any((p) => (p - tapPt).distance <= 18);
      }
      if (hit) {
        setState(() {
          _annotations.removeAt(i);
          _redoStack.add(a);
        });
        return;
      }
    }
  }

  Future<void> _saveAnnotatedDocument() async {
    if (_selectedFile == null) return;

    setState(() {
      _isProcessing = true;
      _processingProgress = 0.0;
      _processingStep = 'Preparing annotations...';
    });

    try {
      final res = await PdfAnnotatorEngine.applyAnnotations(
        file: _selectedFile!,
        annotations: _annotations,
        onProgress: (p, s) {
          setState(() {
            _processingProgress = p;
            _processingStep = s;
          });
        },
      );

      setState(() {
        _isProcessing = false;
      });

      if (!mounted) return;

      PdfSuccessResultSheet.show(
        context,
        document: res.document,
        pageCount: res.pageCount,
        toolTitle: 'PDF Annotator',
        customNote:
            '${res.totalAnnotationsApplied} annotations embedded cleanly into new Vault copy.',
      );
    } catch (e) {
      setState(() {
        _isProcessing = false;
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Annotation error: $e'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final pageAnnotations = _annotations
        .where((a) => a.pageNumber == _currentPage)
        .toList();

    return Scaffold(
      backgroundColor: AppColors.backgroundColor(context),
      appBar: ToolAppBar(
        title: 'PDF Annotator',
        subtitle: 'Markup, draw, highlight & add sticky notes',
        actions: [
          IconButton(
            icon: const Icon(Icons.folder_open_rounded),
            tooltip: 'Select Source File',
            onPressed: _chooseFileSource,
          ),
        ],
      ),
      body: Stack(
        children: [
          if (_selectedFile == null)
            Padding(
              padding: const EdgeInsets.all(20),
              child: DocumentPickerHeroCard(
                icon: Icons.edit_note_rounded,
                title: 'Select PDF to Annotate',
                subtitle: 'Add highlights, strikethroughs, freehand sketches, geometric shapes, and sticky notes permanently to your PDF.',
                onSelectPressed: _chooseFileSource,
              ),
            )
          else
            Column(
              children: [
                PdfFilePickerHeader(
                  file: _selectedFile!,
                  fileName: _fileName ?? '',
                  fileSize: _fileSize,
                  pageCount: _pageCount,
                  sourceLabel: _sourceLabel,
                  onChangeFile: _chooseFileSource,
                ),
                _buildPageNavigator(),
                _buildToolbar(),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final pageSize = _currentPageSize;
                      final pageAspect = pageSize.width / pageSize.height;
                      double canvasW = constraints.maxWidth - 32;
                      double canvasH = canvasW / pageAspect;
                      if (canvasH > constraints.maxHeight - 20) {
                        canvasH = constraints.maxHeight - 20;
                        canvasW = canvasH * pageAspect;
                      }

                      final canvasSize = Size(canvasW, canvasH);
                      final pagePng = _pageImages[_currentPage];

                      return InteractiveViewer(
                        transformationController: _transformCtrl,
                        panEnabled: _isPanMode,
                        scaleEnabled: true,
                        minScale: 1.0,
                        maxScale: 4.0,
                        child: Center(
                          child: Container(
                            width: canvasW,
                            height: canvasH,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(8),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.08),
                                  blurRadius: 10,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                              border: Border.all(color: AppColors.border),
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (pagePng != null)
                                    Image.memory(
                                      pagePng,
                                      fit: BoxFit.fill,
                                      gaplessPlayback: true,
                                    )
                                  else if (_isRenderingPage)
                                    const Center(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          CircularProgressIndicator(strokeWidth: 2.5),
                                          SizedBox(height: 8),
                                          Text('Rendering PDF page...', style: TextStyle(fontSize: 12)),
                                        ],
                                      ),
                                    )
                                  else
                                    Center(
                                      child: Padding(
                                        padding: const EdgeInsets.all(16),
                                        child: Text(
                                          _renderError ?? 'Unable to render PDF page.',
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(color: AppColors.error, fontSize: 12),
                                        ),
                                      ),
                                    ),
                                  if (!_isPanMode)
                                    GestureDetector(
                                      behavior: HitTestBehavior.translucent,
                                      onTapUp: (details) {
                                        if (_isEraserMode) {
                                          _eraseAt(details.localPosition, canvasSize);
                                          return;
                                        }
                                        if (_selectedTool == PdfAnnotationType.stickyNote) {
                                          _promptStickyNote(details.localPosition, canvasSize);
                                        } else if (_selectedTool == PdfAnnotationType.textBox) {
                                          _promptTextAnnotation(details.localPosition, canvasSize);
                                        } else if (_selectedTool == PdfAnnotationType.rectangle ||
                                            _selectedTool == PdfAnnotationType.circle) {
                                          _addShapeAt(details.localPosition, canvasSize);
                                        } else if (_selectedTool == PdfAnnotationType.highlight ||
                                            _selectedTool == PdfAnnotationType.underline ||
                                            _selectedTool == PdfAnnotationType.strikeOut) {
                                          _addMarkupAt(details.localPosition, canvasSize);
                                        }
                                      },
                                      onPanStart: (details) {
                                        if (_isEraserMode) return;
                                        if (_selectedTool == PdfAnnotationType.pen ||
                                            _selectedTool == PdfAnnotationType.arrow ||
                                            _selectedTool == PdfAnnotationType.line) {
                                          setState(() {
                                            _currentDrawingPoints = [details.localPosition];
                                          });
                                        }
                                      },
                                      onPanUpdate: (details) {
                                        if (_isEraserMode) return;
                                        if (_selectedTool == PdfAnnotationType.pen) {
                                          setState(() {
                                            _currentDrawingPoints.add(details.localPosition);
                                          });
                                        } else if (_selectedTool == PdfAnnotationType.arrow ||
                                            _selectedTool == PdfAnnotationType.line) {
                                          setState(() {
                                            if (_currentDrawingPoints.length > 1) {
                                              _currentDrawingPoints.last = details.localPosition;
                                            } else {
                                              _currentDrawingPoints.add(details.localPosition);
                                            }
                                          });
                                        }
                                      },
                                      onPanEnd: (_) {
                                        if (_isEraserMode) return;
                                        if (_currentDrawingPoints.length >= 2) {
                                          _finalizeDrawing(canvasSize);
                                        }
                                        setState(() {
                                          _currentDrawingPoints = [];
                                        });
                                      },
                                      child: CustomPaint(
                                        painter: _AnnotationCanvasPainter(
                                          annotations: pageAnnotations,
                                          activeDrawing: _currentDrawingPoints,
                                          activeTool: _selectedTool,
                                          activeColor: _selectedColor,
                                          activeStroke: _strokeWidth,
                                          canvasSize: canvasSize,
                                          pdfPageSize: pageSize,
                                        ),
                                        child: const SizedBox.expand(),
                                      ),
                                    )
                                  else
                                    IgnorePointer(
                                      child: CustomPaint(
                                        painter: _AnnotationCanvasPainter(
                                          annotations: pageAnnotations,
                                          activeDrawing: const [],
                                          activeTool: _selectedTool,
                                          activeColor: _selectedColor,
                                          activeStroke: _strokeWidth,
                                          canvasSize: canvasSize,
                                          pdfPageSize: pageSize,
                                        ),
                                        child: const SizedBox.expand(),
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
                ),
                _buildAnnotationSummaryFooter(pageAnnotations),
                FixedBottomActionBar(
                  label: 'Save Annotated Copy (${_annotations.length})',
                  icon: Icons.save_rounded,
                  onPressed: _annotations.isNotEmpty
                      ? _saveAnnotatedDocument
                      : null,
                ),
              ],
            ),
          if (_isProcessing)
            ProcessingProgressOverlay(
              title: 'Applying Annotations',
              currentStep: _processingStep,
              progress: _processingProgress,
            ),
        ],
      ),
    );
  }

  void _addShapeAt(Offset pos, Size canvasSize) {
    final pageSize = _currentPageSize;
    final pdfX = (pos.dx / canvasSize.width) * pageSize.width;
    final pdfY = (pos.dy / canvasSize.height) * pageSize.height;

    final item = PdfAnnotationItem(
      id: 'shape_${DateTime.now().millisecondsSinceEpoch}',
      type: _selectedTool,
      pageNumber: _currentPage,
      rect: Rect.fromCenter(center: Offset(pdfX, pdfY), width: 120, height: 60),
      color: _selectedColor,
      strokeWidth: _strokeWidth,
      createdAt: DateTime.now(),
    );
    _addAnnotation(item);
  }

  void _addMarkupAt(Offset pos, Size canvasSize) {
    final pageSize = _currentPageSize;
    final pdfX = (pos.dx / canvasSize.width) * pageSize.width;
    final pdfY = (pos.dy / canvasSize.height) * pageSize.height;

    final item = PdfAnnotationItem(
      id: 'markup_${DateTime.now().millisecondsSinceEpoch}',
      type: _selectedTool,
      pageNumber: _currentPage,
      rect: Rect.fromCenter(center: Offset(pdfX, pdfY), width: 160, height: 20),
      color: _selectedColor,
      strokeWidth: _strokeWidth,
      createdAt: DateTime.now(),
    );
    _addAnnotation(item);
  }

  void _finalizeDrawing(Size canvasSize) {
    final pageSize = _currentPageSize;
    final pdfPoints = _currentDrawingPoints.map((pt) {
      final px = (pt.dx / canvasSize.width) * pageSize.width;
      final py = (pt.dy / canvasSize.height) * pageSize.height;
      return Offset(px, py);
    }).toList();

    final item = PdfAnnotationItem(
      id: 'draw_${DateTime.now().millisecondsSinceEpoch}',
      type: _selectedTool,
      pageNumber: _currentPage,
      rect: Rect.zero,
      points: pdfPoints,
      color: _selectedColor,
      strokeWidth: _strokeWidth,
      createdAt: DateTime.now(),
    );
    _addAnnotation(item);
  }

  Widget _buildPageNavigator() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      color: AppColors.surfaceColor(context),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.chevron_left_rounded),
            onPressed: _currentPage > 1
                ? () {
                    setState(() => _currentPage--);
                    _renderPage(_currentPage);
                  }
                : null,
          ),
          Expanded(
            child: Text(
              'Page $_currentPage of $_pageCount',
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.chevron_right_rounded),
            onPressed: _currentPage < _pageCount
                ? () {
                    setState(() => _currentPage++);
                    _renderPage(_currentPage);
                  }
                : null,
          ),
          IconButton(
            icon: Icon(
              _isPanMode ? Icons.pan_tool_rounded : Icons.edit_location_alt_outlined,
              size: 19,
              color: _isPanMode ? AppColors.primary : null,
            ),
            tooltip: _isPanMode ? 'Pan/Zoom Mode (tap to Draw)' : 'Draw Mode (tap to Pan/Zoom)',
            onPressed: () => setState(() => _isPanMode = !_isPanMode),
          ),
          IconButton(
            icon: const Icon(Icons.fit_screen_rounded, size: 19),
            tooltip: 'Reset Zoom',
            onPressed: () => _transformCtrl.value = Matrix4.identity(),
          ),
        ],
      ),
    );
  }

  Widget _buildToolbar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      color: Colors.grey.shade50,
      child: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildToolButton(
                  PdfAnnotationType.highlight,
                  Icons.highlight_rounded,
                  'Highlight',
                ),
                _buildToolButton(
                  PdfAnnotationType.underline,
                  Icons.format_underlined_rounded,
                  'Underline',
                ),
                _buildToolButton(
                  PdfAnnotationType.strikeOut,
                  Icons.format_strikethrough_rounded,
                  'Strikeout',
                ),
                _buildToolButton(
                  PdfAnnotationType.pen,
                  Icons.edit_rounded,
                  'Pen',
                ),
                _buildToolButton(
                  PdfAnnotationType.stickyNote,
                  Icons.sticky_note_2_rounded,
                  'Note',
                ),
                _buildToolButton(
                  PdfAnnotationType.textBox,
                  Icons.text_fields_rounded,
                  'Text',
                ),
                _buildToolButton(
                  PdfAnnotationType.rectangle,
                  Icons.crop_square_rounded,
                  'Rect',
                ),
                _buildToolButton(
                  PdfAnnotationType.circle,
                  Icons.radio_button_unchecked_rounded,
                  'Circle',
                ),
                _buildToolButton(
                  PdfAnnotationType.arrow,
                  Icons.arrow_right_alt_rounded,
                  'Arrow',
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: InkWell(
                    onTap: () => setState(() {
                      _isEraserMode = !_isEraserMode;
                      _isPanMode = false;
                    }),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: _isEraserMode ? AppColors.error : Colors.white,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: _isEraserMode ? AppColors.error : AppColors.border,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.auto_fix_off_rounded,
                            size: 16,
                            color: _isEraserMode ? Colors.white : AppColors.textPrimary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'Eraser',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: _isEraserMode ? Colors.white : AppColors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  icon: const Icon(Icons.undo_rounded, size: 20),
                  onPressed: _annotations.isNotEmpty ? _undo : null,
                  tooltip: 'Undo',
                ),
                IconButton(
                  icon: const Icon(Icons.redo_rounded, size: 20),
                  onPressed: _redoStack.isNotEmpty ? _redo : null,
                  tooltip: 'Redo',
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              ..._paletteColors.map((c) {
                final isSelected = _selectedColor == c;
                return GestureDetector(
                  onTap: () => setState(() => _selectedColor = c),
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: c,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: isSelected
                            ? AppColors.primary
                            : Colors.grey.shade400,
                        width: isSelected ? 2.5 : 1,
                      ),
                    ),
                  ),
                );
              }),
              const Spacer(),
              const Text('Stroke: ', style: TextStyle(fontSize: 12)),
              DropdownButton<double>(
                value: _strokeWidth,
                isDense: true,
                items: const [
                  DropdownMenuItem(value: 1.5, child: Text('Fine (1.5pt)')),
                  DropdownMenuItem(value: 3.0, child: Text('Medium (3pt)')),
                  DropdownMenuItem(value: 5.0, child: Text('Bold (5pt)')),
                  DropdownMenuItem(value: 8.0, child: Text('Marker (8pt)')),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _strokeWidth = v);
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildToolButton(PdfAnnotationType type, IconData icon, String label) {
    final isSelected = !_isEraserMode && _selectedTool == type;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Tooltip(
        message: label,
        child: InkWell(
          onTap: () => setState(() {
            _selectedTool = type;
            _isEraserMode = false;
            _isPanMode = false;
          }),
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: isSelected
                  ? AppColors.primary.withValues(alpha: 0.15)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isSelected ? AppColors.primary : Colors.transparent,
              ),
            ),
            child: Icon(
              icon,
              size: 20,
              color: isSelected ? AppColors.primary : Colors.grey.shade700,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAnnotationSummaryFooter(List<PdfAnnotationItem> pageItems) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: AppColors.surfaceColor(context),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            '${pageItems.length} markups on page $_currentPage (${_annotations.length} total)',
            style: TextStyle(
              color: AppColors.textSecondaryColor(context),
              fontSize: 12,
            ),
          ),
          if (pageItems.isNotEmpty)
            Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.list_alt_rounded, size: 20),
                  tooltip: 'Review annotations',
                  onPressed: () => _showAnnotationList(pageItems),
                ),
                TextButton.icon(
                  icon: const Icon(
                    Icons.delete_sweep_rounded,
                    size: 16,
                    color: AppColors.error,
                  ),
                  label: const Text(
                    'Clear Page',
                    style: TextStyle(fontSize: 12, color: AppColors.error),
                  ),
                  onPressed: () {
                    setState(() {
                      _annotations.removeWhere(
                        (a) => a.pageNumber == _currentPage,
                      );
                    });
                  },
                ),
              ],
            ),
        ],
      ),
    );
  }

  void _showAnnotationList(List<PdfAnnotationItem> items) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => Container(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Page Annotations',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  return ListTile(
                    leading: CircleAvatar(
                      backgroundColor: item.color.withValues(alpha: 0.2),
                      child: Icon(Icons.edit_note_rounded, color: item.color),
                    ),
                    title: Text(item.type.name.toUpperCase()),
                    subtitle: Text(
                      item.text ??
                          'Position: (${item.rect.left.toInt()}, ${item.rect.top.toInt()})',
                    ),
                    trailing: IconButton(
                      icon: const Icon(
                        Icons.delete_outline_rounded,
                        color: AppColors.error,
                      ),
                      onPressed: () {
                        _deleteAnnotation(item.id);
                        Navigator.pop(ctx);
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Custom painter rendering in-flight and saved annotations onto the canvas.
class _AnnotationCanvasPainter extends CustomPainter {
  final List<PdfAnnotationItem> annotations;
  final List<Offset> activeDrawing;
  final PdfAnnotationType activeTool;
  final Color activeColor;
  final double activeStroke;
  final Size canvasSize;
  final Size pdfPageSize;

  _AnnotationCanvasPainter({
    required this.annotations,
    required this.activeDrawing,
    required this.activeTool,
    required this.activeColor,
    required this.activeStroke,
    required this.canvasSize,
    this.pdfPageSize = const Size(595.0, 842.0),
  });

  @override
  void paint(Canvas canvas, Size size) {
    // Transparent overlay so the rendered PDF page behind it remains clearly visible.
    // 1. Render each saved annotation for this page
    for (final ann in annotations) {
      _drawAnnotation(canvas, ann);
    }

    // 3. Render active drawing in-flight
    if (activeDrawing.isNotEmpty) {
      final activePaint = Paint()
        ..color = activeColor
        ..strokeWidth = activeStroke
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;

      if (activeTool == PdfAnnotationType.pen) {
        for (var i = 0; i < activeDrawing.length - 1; i++) {
          canvas.drawLine(activeDrawing[i], activeDrawing[i + 1], activePaint);
        }
      } else if (activeTool == PdfAnnotationType.arrow ||
          activeTool == PdfAnnotationType.line) {
        if (activeDrawing.length >= 2) {
          canvas.drawLine(activeDrawing.first, activeDrawing.last, activePaint);
        }
      }
    }
  }

  void _drawAnnotation(Canvas canvas, PdfAnnotationItem ann) {
    // Map PDF coordinates back to screen canvasSize
    final scaleX = canvasSize.width / (pdfPageSize.width > 0 ? pdfPageSize.width : 595.0);
    final scaleY = canvasSize.height / (pdfPageSize.height > 0 ? pdfPageSize.height : 842.0);

    final screenRect = Rect.fromLTWH(
      ann.rect.left * scaleX,
      ann.rect.top * scaleY,
      ann.rect.width * scaleX,
      ann.rect.height * scaleY,
    );

    final paint = Paint()
      ..color = ann.color
      ..strokeWidth = ann.strokeWidth
      ..style = PaintingStyle.stroke;

    switch (ann.type) {
      case PdfAnnotationType.highlight:
        final hPaint = Paint()
          ..color = ann.color.withValues(alpha: 0.35)
          ..style = PaintingStyle.fill;
        canvas.drawRect(screenRect, hPaint);
        break;

      case PdfAnnotationType.underline:
        final lineY = screenRect.bottom;
        canvas.drawLine(
          Offset(screenRect.left, lineY),
          Offset(screenRect.right, lineY),
          paint,
        );
        break;

      case PdfAnnotationType.strikeOut:
        final midY = screenRect.center.dy;
        canvas.drawLine(
          Offset(screenRect.left, midY),
          Offset(screenRect.right, midY),
          paint,
        );
        break;

      case PdfAnnotationType.rectangle:
        canvas.drawRect(screenRect, paint);
        break;

      case PdfAnnotationType.circle:
        canvas.drawOval(screenRect, paint);
        break;

      case PdfAnnotationType.line:
      case PdfAnnotationType.arrow:
        final p1 = ann.points.length >= 2
            ? Offset(ann.points.first.dx * scaleX, ann.points.first.dy * scaleY)
            : screenRect.topLeft;
        final p2 = ann.points.length >= 2
            ? Offset(ann.points.last.dx * scaleX, ann.points.last.dy * scaleY)
            : screenRect.bottomRight;
        canvas.drawLine(p1, p2, paint);
        if (ann.type == PdfAnnotationType.arrow) {
          final angle = math.atan2(p2.dy - p1.dy, p2.dx - p1.dx);
          const headLen = 10.0;
          canvas.drawLine(
            p2,
            Offset(p2.dx - headLen * math.cos(angle - math.pi / 6), p2.dy - headLen * math.sin(angle - math.pi / 6)),
            paint,
          );
          canvas.drawLine(
            p2,
            Offset(p2.dx - headLen * math.cos(angle + math.pi / 6), p2.dy - headLen * math.sin(angle + math.pi / 6)),
            paint,
          );
        }
        break;

      case PdfAnnotationType.stickyNote:
        // Draw note icon badge
        final notePaint = Paint()
          ..color = const Color(0xFFFBBF24)
          ..style = PaintingStyle.fill;
        canvas.drawRRect(
          RRect.fromRectAndRadius(screenRect, const Radius.circular(6)),
          notePaint,
        );
        final borderPaint = Paint()
          ..color = Colors.amber.shade800
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5;
        canvas.drawRRect(
          RRect.fromRectAndRadius(screenRect, const Radius.circular(6)),
          borderPaint,
        );
        break;

      case PdfAnnotationType.textBox:
        final tp = TextPainter(
          text: TextSpan(
            text: ann.text ?? '',
            style: TextStyle(
              color: ann.color,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: math.max(80, screenRect.width));
        tp.paint(canvas, screenRect.topLeft);
        break;

      case PdfAnnotationType.pen:
        if (ann.points.length >= 2) {
          for (var i = 0; i < ann.points.length - 1; i++) {
            final p1 = Offset(
              ann.points[i].dx * scaleX,
              ann.points[i].dy * scaleY,
            );
            final p2 = Offset(
              ann.points[i + 1].dx * scaleX,
              ann.points[i + 1].dy * scaleY,
            );
            canvas.drawLine(p1, p2, paint);
          }
        }
        break;
    }
  }

  @override
  bool shouldRepaint(covariant _AnnotationCanvasPainter oldDelegate) => true;
}
