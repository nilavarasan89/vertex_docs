import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/theme/ai_agent_theme.dart';
import '../services/local_image_history_service.dart';
import '../widgets/vertex_chatbot_app_bar.dart';

class _StrokeAnnotation {
  final List<Offset> points;
  final Color color;
  final double strokeWidth;
  final bool isHighlighter;

  _StrokeAnnotation({
    required this.points,
    required this.color,
    required this.strokeWidth,
    this.isHighlighter = false,
  });
}

class _TextOverlayItem {
  final String text;
  final Offset position;
  final Color color;
  final double fontSize;

  _TextOverlayItem({
    required this.text,
    required this.position,
    required this.color,
    this.fontSize = 20,
  });
}

class _ShapeOverlayItem {
  final String type; // 'rect', 'circle', 'arrow'
  final Offset position;
  final Color color;

  _ShapeOverlayItem({
    required this.type,
    required this.position,
    required this.color,
  });
}

class _StickerOverlayItem {
  final IconData icon;
  final Offset position;
  final Color color;

  _StickerOverlayItem({
    required this.icon,
    required this.position,
    required this.color,
  });
}

class _EditorSnapshot {
  final List<_StrokeAnnotation> strokes;
  final List<_TextOverlayItem> texts;
  final List<_ShapeOverlayItem> shapes;
  final List<_StickerOverlayItem> stickers;
  final int quarterTurns;
  final double brightness;
  final String filterName;
  final double? cropAspect;

  _EditorSnapshot({
    required this.strokes,
    required this.texts,
    required this.shapes,
    required this.stickers,
    required this.quarterTurns,
    required this.brightness,
    required this.filterName,
    required this.cropAspect,
  });
}

/// Screen 7 – Image Editing and Annotation with Text, Draw, Highlight, Shape,
/// Sticker, Crop, Rotate, Adjust, Filter, Undo, Redo, and Save as new file.
class ImageEditorScreen extends StatefulWidget {
  final String imagePath;

  const ImageEditorScreen({super.key, required this.imagePath});

  @override
  State<ImageEditorScreen> createState() => _ImageEditorScreenState();
}

class _ImageEditorScreenState extends State<ImageEditorScreen> {
  final GlobalKey _canvasKey = GlobalKey();
  final LocalImageHistoryService _historyService = LocalImageHistoryService();

  String _activeTool = 'draw'; // draw, highlight, text, shape, sticker, crop, adjust, filter
  Color _selectedColor = const Color(0xFF0E8A44);
  bool _isSaving = false;

  List<_StrokeAnnotation> _strokes = [];
  _StrokeAnnotation? _currentStroke;
  List<_TextOverlayItem> _texts = [];
  List<_ShapeOverlayItem> _shapes = [];
  List<_StickerOverlayItem> _stickers = [];
  int _quarterTurns = 0;
  double _brightness = 0.0; // -0.3 to 0.3
  String _filterName = 'None'; // None, Vivid, B&W, Warm, Cool
  double? _cropAspect;

  final List<_EditorSnapshot> _undoStack = [];
  final List<_EditorSnapshot> _redoStack = [];

  void _pushUndo() {
    _undoStack.add(_EditorSnapshot(
      strokes: List.from(_strokes),
      texts: List.from(_texts),
      shapes: List.from(_shapes),
      stickers: List.from(_stickers),
      quarterTurns: _quarterTurns,
      brightness: _brightness,
      filterName: _filterName,
      cropAspect: _cropAspect,
    ));
    _redoStack.clear();
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    _redoStack.add(_EditorSnapshot(
      strokes: List.from(_strokes),
      texts: List.from(_texts),
      shapes: List.from(_shapes),
      stickers: List.from(_stickers),
      quarterTurns: _quarterTurns,
      brightness: _brightness,
      filterName: _filterName,
      cropAspect: _cropAspect,
    ));
    final prev = _undoStack.removeLast();
    setState(() {
      _strokes = prev.strokes;
      _texts = prev.texts;
      _shapes = prev.shapes;
      _stickers = prev.stickers;
      _quarterTurns = prev.quarterTurns;
      _brightness = prev.brightness;
      _filterName = prev.filterName;
      _cropAspect = prev.cropAspect;
    });
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    _undoStack.add(_EditorSnapshot(
      strokes: List.from(_strokes),
      texts: List.from(_texts),
      shapes: List.from(_shapes),
      stickers: List.from(_stickers),
      quarterTurns: _quarterTurns,
      brightness: _brightness,
      filterName: _filterName,
      cropAspect: _cropAspect,
    ));
    final next = _redoStack.removeLast();
    setState(() {
      _strokes = next.strokes;
      _texts = next.texts;
      _shapes = next.shapes;
      _stickers = next.stickers;
      _quarterTurns = next.quarterTurns;
      _brightness = next.brightness;
      _filterName = next.filterName;
      _cropAspect = next.cropAspect;
    });
  }

  ColorFilter? _buildColorFilter() {
    final b = _brightness * 255;
    if (_filterName == 'B&W') {
      return ColorFilter.matrix(<double>[
        0.2126, 0.7152, 0.0722, 0, b,
        0.2126, 0.7152, 0.0722, 0, b,
        0.2126, 0.7152, 0.0722, 0, b,
        0, 0, 0, 1, 0,
      ]);
    }
    if (_filterName == 'Warm') {
      return ColorFilter.matrix(<double>[
        1.1, 0, 0, 0, b + 10,
        0, 1.0, 0, 0, b,
        0, 0, 0.9, 0, b,
        0, 0, 0, 1, 0,
      ]);
    }
    if (_filterName == 'Cool') {
      return ColorFilter.matrix(<double>[
        0.9, 0, 0, 0, b,
        0, 1.0, 0, 0, b,
        0, 0, 1.15, 0, b + 10,
        0, 0, 0, 1, 0,
      ]);
    }
    if (_brightness != 0.0) {
      return ColorFilter.matrix(<double>[
        1, 0, 0, 0, b,
        0, 1, 0, 0, b,
        0, 0, 1, 0, b,
        0, 0, 0, 1, 0,
      ]);
    }
    return null;
  }

  Future<void> _addTextDialog() async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Text Annotation'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Enter text (e.g. Vertex Docs)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            style: ElevatedButton.styleFrom(
              backgroundColor: AiAgentTheme.actionGreen,
              foregroundColor: Colors.white,
            ),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (result != null && result.isNotEmpty) {
      _pushUndo();
      setState(() {
        _texts.add(_TextOverlayItem(
          text: result,
          position: const Offset(40, 40),
          color: _selectedColor,
        ));
      });
    }
  }

  void _addShape(String type) {
    _pushUndo();
    setState(() {
      _shapes.add(_ShapeOverlayItem(
        type: type,
        position: const Offset(90, 90),
        color: _selectedColor,
      ));
    });
  }

  void _addSticker(IconData icon) {
    _pushUndo();
    setState(() {
      _stickers.add(_StickerOverlayItem(
        icon: icon,
        position: const Offset(110, 110),
        color: _selectedColor,
      ));
    });
  }

  Future<void> _saveEditedImage() async {
    if (_isSaving) return;
    setState(() => _isSaving = true);
    try {
      final boundary =
          _canvasKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) {
        throw Exception('Canvas not ready');
      }
      final image = await boundary.toImage(pixelRatio: 2.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) throw Exception('Failed to encode image');

      final dir = await getApplicationDocumentsDirectory();
      final outDir = Directory('${dir.path}/vertex_edited_images');
      if (!outDir.existsSync()) outDir.createSync(recursive: true);
      final fileName = 'edited_${DateTime.now().millisecondsSinceEpoch}.png';
      final outPath = '${outDir.path}/$fileName';
      await File(outPath).writeAsBytes(byteData.buffer.asUint8List());

      await _historyService.addItem(
        title: fileName,
        filePath: outPath,
        category: 'edited',
      );

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Saved edited image: $fileName'),
          backgroundColor: AiAgentTheme.appBarGreen(context),
          behavior: SnackBarBehavior.floating,
        ),
      );
      Navigator.of(context).pop(outPath);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save image: $e')),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final file = File(widget.imagePath);
    final colorFilter = _buildColorFilter();

    return Scaffold(
      backgroundColor: isDark ? AiAgentTheme.backgroundDark : const Color(0xFF141E18),
      appBar: VertexChatbotAppBar(
        title: 'Edit Image',
        actions: [
          IconButton(
            icon: Icon(
              Icons.undo_rounded,
              color: _undoStack.isNotEmpty ? Colors.white : Colors.white38,
            ),
            tooltip: 'Undo',
            onPressed: _undoStack.isNotEmpty ? _undo : null,
          ),
          IconButton(
            icon: Icon(
              Icons.redo_rounded,
              color: _redoStack.isNotEmpty ? Colors.white : Colors.white38,
            ),
            tooltip: 'Redo',
            onPressed: _redoStack.isNotEmpty ? _redo : null,
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: IconButton(
              onPressed: _isSaving ? null : _saveEditedImage,
              tooltip: 'Save',
              icon: Container(
                padding: const EdgeInsets.all(6),
                decoration: const BoxDecoration(
                  color: AiAgentTheme.primaryGreen,
                  shape: BoxShape.circle,
                ),
                child: _isSaving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.check_rounded, size: 18, color: Colors.white),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          // Canvas Area
          Expanded(
            child: Center(
              child: RepaintBoundary(
                key: _canvasKey,
                child: AspectRatio(
                  aspectRatio: _cropAspect ?? 1.0,
                  child: GestureDetector(
                    onPanStart: (_activeTool == 'draw' || _activeTool == 'highlight')
                        ? (details) {
                            _pushUndo();
                            setState(() {
                              _currentStroke = _StrokeAnnotation(
                                points: [details.localPosition],
                                color: _selectedColor,
                                strokeWidth: _activeTool == 'highlight' ? 16 : 4,
                                isHighlighter: _activeTool == 'highlight',
                              );
                            });
                          }
                        : null,
                    onPanUpdate: (_activeTool == 'draw' || _activeTool == 'highlight')
                        ? (details) {
                            setState(() {
                              _currentStroke?.points.add(details.localPosition);
                            });
                          }
                        : null,
                    onPanEnd: (_activeTool == 'draw' || _activeTool == 'highlight')
                        ? (_) {
                            if (_currentStroke != null) {
                              setState(() {
                                _strokes.add(_currentStroke!);
                                _currentStroke = null;
                              });
                            }
                          }
                        : null,
                    child: ClipRect(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          RotatedBox(
                            quarterTurns: _quarterTurns,
                            child: colorFilter != null
                                ? ColorFiltered(
                                    colorFilter: colorFilter,
                                    child: file.existsSync()
                                        ? Image.file(file, fit: BoxFit.contain)
                                        : const Icon(Icons.image_not_supported,
                                            color: Colors.white54, size: 64),
                                  )
                                : (file.existsSync()
                                    ? Image.file(file, fit: BoxFit.contain)
                                    : const Icon(Icons.image_not_supported,
                                        color: Colors.white54, size: 64)),
                          ),
                          CustomPaint(
                            painter: _AnnotationPainter(
                              strokes: _strokes,
                              currentStroke: _currentStroke,
                            ),
                          ),
                          ..._shapes.asMap().entries.map((entry) {
                            final idx = entry.key;
                            final item = entry.value;
                            return Positioned(
                              left: item.position.dx,
                              top: item.position.dy,
                              child: GestureDetector(
                                onPanUpdate: (d) {
                                  setState(() {
                                    _shapes[idx] = _ShapeOverlayItem(
                                      type: item.type,
                                      position: item.position + d.delta,
                                      color: item.color,
                                    );
                                  });
                                },
                                child: item.type == 'circle'
                                    ? Container(
                                        width: 56,
                                        height: 56,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                              color: item.color, width: 3),
                                        ),
                                      )
                                    : item.type == 'arrow'
                                        ? Icon(Icons.arrow_forward_rounded,
                                            color: item.color, size: 42)
                                        : Container(
                                            width: 64,
                                            height: 44,
                                            decoration: BoxDecoration(
                                              border: Border.all(
                                                  color: item.color, width: 3),
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                          ),
                              ),
                            );
                          }),
                          ..._stickers.asMap().entries.map((entry) {
                            final idx = entry.key;
                            final item = entry.value;
                            return Positioned(
                              left: item.position.dx,
                              top: item.position.dy,
                              child: GestureDetector(
                                onPanUpdate: (d) {
                                  setState(() {
                                    _stickers[idx] = _StickerOverlayItem(
                                      icon: item.icon,
                                      position: item.position + d.delta,
                                      color: item.color,
                                    );
                                  });
                                },
                                child: Icon(item.icon,
                                    color: item.color, size: 38),
                              ),
                            );
                          }),
                          ..._texts.asMap().entries.map((entry) {
                            final idx = entry.key;
                            final item = entry.value;
                            return Positioned(
                              left: item.position.dx,
                              top: item.position.dy,
                              child: GestureDetector(
                                onPanUpdate: (d) {
                                  setState(() {
                                    _texts[idx] = _TextOverlayItem(
                                      text: item.text,
                                      position: item.position + d.delta,
                                      color: item.color,
                                      fontSize: item.fontSize,
                                    );
                                  });
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: item.color.withValues(alpha: 0.85),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    item.text,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 16,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Contextual sub-controls for Adjust / Filter / Color
          if (_activeTool == 'adjust')
            Container(
              color: AiAgentTheme.cardSurface(context),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Row(
                children: [
                  const Text('Brightness', style: TextStyle(fontSize: 12)),
                  Expanded(
                    child: Slider(
                      value: _brightness,
                      min: -0.3,
                      max: 0.3,
                      activeColor: AiAgentTheme.actionGreen,
                      onChanged: (v) => setState(() => _brightness = v),
                    ),
                  ),
                ],
              ),
            ),
          if (_activeTool == 'filter')
            Container(
              color: AiAgentTheme.cardSurface(context),
              height: 46,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                children: ['None', 'B&W', 'Warm', 'Cool'].map((f) {
                  final selected = _filterName == f;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(f),
                      selected: selected,
                      selectedColor: AiAgentTheme.actionGreen,
                      labelStyle: TextStyle(
                        color: selected ? Colors.white : AiAgentTheme.primaryText(context),
                        fontSize: 12,
                      ),
                      onSelected: (_) {
                        _pushUndo();
                        setState(() => _filterName = f);
                      },
                    ),
                  );
                }).toList(),
              ),
            ),

          // 2-row Bottom Toolbar matching Screen 7
          Container(
            color: AiAgentTheme.cardSurface(context),
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _EditorToolButton(
                        icon: Icons.text_fields_rounded,
                        label: 'Text',
                        isActive: _activeTool == 'text',
                        onTap: () {
                          setState(() => _activeTool = 'text');
                          _addTextDialog();
                        },
                      ),
                      _EditorToolButton(
                        icon: Icons.edit_rounded,
                        label: 'Draw',
                        isActive: _activeTool == 'draw',
                        onTap: () => setState(() => _activeTool = 'draw'),
                      ),
                      _EditorToolButton(
                        icon: Icons.brush_rounded,
                        label: 'Highlight',
                        isActive: _activeTool == 'highlight',
                        onTap: () => setState(() => _activeTool = 'highlight'),
                      ),
                      _EditorToolButton(
                        icon: Icons.crop_square_rounded,
                        label: 'Shape',
                        isActive: _activeTool == 'shape',
                        onTap: () {
                          setState(() => _activeTool = 'shape');
                          _addShape('circle');
                        },
                      ),
                      _EditorToolButton(
                        icon: Icons.emoji_emotions_outlined,
                        label: 'Sticker',
                        isActive: _activeTool == 'sticker',
                        onTap: () {
                          setState(() => _activeTool = 'sticker');
                          _addSticker(Icons.verified_rounded);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _EditorToolButton(
                        icon: Icons.crop_rounded,
                        label: 'Crop',
                        isActive: _activeTool == 'crop',
                        onTap: () {
                          _pushUndo();
                          setState(() {
                            _activeTool = 'crop';
                            _cropAspect = _cropAspect == null
                                ? 16 / 9
                                : (_cropAspect! > 1.5 ? 4 / 3 : null);
                          });
                        },
                      ),
                      _EditorToolButton(
                        icon: Icons.rotate_right_rounded,
                        label: 'Rotate',
                        isActive: false,
                        onTap: () {
                          _pushUndo();
                          setState(() => _quarterTurns = (_quarterTurns + 1) % 4);
                        },
                      ),
                      _EditorToolButton(
                        icon: Icons.tune_rounded,
                        label: 'Adjust',
                        isActive: _activeTool == 'adjust',
                        onTap: () => setState(() => _activeTool = 'adjust'),
                      ),
                      _EditorToolButton(
                        icon: Icons.auto_fix_high_rounded,
                        label: 'Filter',
                        isActive: _activeTool == 'filter',
                        onTap: () => setState(() => _activeTool = 'filter'),
                      ),
                      _EditorToolButton(
                        icon: Icons.palette_outlined,
                        label: 'More',
                        isActive: false,
                        onTap: () {
                          final colors = [
                            const Color(0xFF0E8A44),
                            Colors.red,
                            Colors.amber,
                            Colors.blue,
                            Colors.white,
                          ];
                          final next =
                              (colors.indexOf(_selectedColor) + 1) % colors.length;
                          setState(() => _selectedColor = colors[next]);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Annotation color updated'),
                              duration: Duration(milliseconds: 900),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EditorToolButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isActive;
  final VoidCallback onTap;

  const _EditorToolButton({
    required this.icon,
    required this.label,
    required this.isActive,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final activeColor = AiAgentTheme.primaryActionGreen(context);
    final color = isActive ? activeColor : AiAgentTheme.primaryText(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: isActive ? activeColor.withValues(alpha: 0.12) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(height: 2),
            Text(
              label,
              style: AiAgentTheme.cleanText(
                context,
                fontSize: 11,
                fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AnnotationPainter extends CustomPainter {
  final List<_StrokeAnnotation> strokes;
  final _StrokeAnnotation? currentStroke;

  _AnnotationPainter({required this.strokes, this.currentStroke});

  @override
  void paint(Canvas canvas, Size size) {
    for (final s in [...strokes, if (currentStroke != null) currentStroke!]) {
      if (s.points.length < 2) continue;
      final paint = Paint()
        ..color = s.isHighlighter ? s.color.withValues(alpha: 0.35) : s.color
        ..strokeWidth = s.strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;

      final path = Path()..moveTo(s.points.first.dx, s.points.first.dy);
      for (int i = 1; i < s.points.length; i++) {
        path.lineTo(s.points[i].dx, s.points[i].dy);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _AnnotationPainter oldDelegate) => true;
}
