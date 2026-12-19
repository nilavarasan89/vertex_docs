import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/theme/ai_agent_theme.dart';
import '../services/local_image_history_service.dart';
import '../widgets/vertex_chatbot_app_bar.dart';
import 'image_editor_screen.dart';

/// Screen 10 – Full-screen Image Preview with pinch-to-zoom, Share, Download, Save, Edit.
class ImagePreviewScreen extends StatefulWidget {
  final List<String> imagePaths;
  final int initialIndex;
  final String? title;

  const ImagePreviewScreen({
    super.key,
    required this.imagePaths,
    this.initialIndex = 0,
    this.title,
  });

  @override
  State<ImagePreviewScreen> createState() => _ImagePreviewScreenState();
}

class _ImagePreviewScreenState extends State<ImagePreviewScreen> {
  late PageController _pageController;
  late List<String> _paths;
  late int _currentIndex;
  final LocalImageHistoryService _historyService = LocalImageHistoryService();

  @override
  void initState() {
    super.initState();
    _paths = List<String>.from(widget.imagePaths);
    _currentIndex = widget.initialIndex.clamp(0, _paths.isEmpty ? 0 : _paths.length - 1);
    _pageController = PageController(initialPage: _currentIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  String get _currentPath => _paths.isNotEmpty ? _paths[_currentIndex] : '';

  Future<void> _shareCurrent() async {
    if (_currentPath.isEmpty || !File(_currentPath).existsSync()) return;
    await Share.shareXFiles([XFile(_currentPath)]);
  }

  Future<void> _downloadOrSaveCurrent({bool addToHistory = true}) async {
    if (_currentPath.isEmpty || !File(_currentPath).existsSync()) return;
    try {
      final dir = await getApplicationDocumentsDirectory();
      final outDir = Directory('${dir.path}/vertex_images');
      if (!outDir.existsSync()) outDir.createSync(recursive: true);
      final fileName = 'vertex_${DateTime.now().millisecondsSinceEpoch}.png';
      final dest = '${outDir.path}/$fileName';
      await File(_currentPath).copy(dest);
      if (addToHistory) {
        await _historyService.addItem(
          title: fileName,
          filePath: dest,
          category: 'analyzed',
        );
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Saved to $fileName'),
          backgroundColor: AiAgentTheme.appBarGreen(context),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Save failed: $e')),
      );
    }
  }

  Future<void> _openEditor() async {
    if (_currentPath.isEmpty) return;
    final editedPath = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => ImageEditorScreen(imagePath: _currentPath),
      ),
    );
    if (editedPath != null && editedPath.isNotEmpty && mounted) {
      setState(() {
        _paths[_currentIndex] = editedPath;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final countLabel = _paths.isEmpty
        ? '0 / 0'
        : '${_currentIndex + 1} / ${_paths.length}';

    return Scaffold(
      backgroundColor: isDark ? AiAgentTheme.backgroundDark : const Color(0xFF0E1712),
      appBar: VertexChatbotAppBar(
        title: widget.title ?? countLabel,
        actions: [
          if (_paths.length > 1)
            IconButton(
              icon: const Icon(Icons.chevron_left_rounded, color: Colors.white),
              onPressed: _currentIndex > 0
                  ? () => _pageController.previousPage(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOut,
                      )
                  : null,
            ),
          if (_paths.length > 1)
            IconButton(
              icon: const Icon(Icons.chevron_right_rounded, color: Colors.white),
              onPressed: _currentIndex < _paths.length - 1
                  ? () => _pageController.nextPage(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOut,
                      )
                  : null,
            ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
            onSelected: (val) {
              if (val == 'share') _shareCurrent();
              if (val == 'save') _downloadOrSaveCurrent();
              if (val == 'edit') _openEditor();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'edit', child: Text('Edit Image')),
              PopupMenuItem(value: 'save', child: Text('Save Copy')),
              PopupMenuItem(value: 'share', child: Text('Share')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _paths.isEmpty
                ? const Center(
                    child: Text(
                      'No image available',
                      style: TextStyle(color: Colors.white70),
                    ),
                  )
                : PageView.builder(
                    controller: _pageController,
                    itemCount: _paths.length,
                    onPageChanged: (idx) => setState(() => _currentIndex = idx),
                    itemBuilder: (_, idx) {
                      final path = _paths[idx];
                      final file = File(path);
                      return Center(
                        child: InteractiveViewer(
                          minScale: 0.8,
                          maxScale: 4.5,
                          child: file.existsSync()
                              ? Image.file(file, fit: BoxFit.contain)
                              : const Icon(
                                  Icons.broken_image_rounded,
                                  size: 64,
                                  color: Colors.white54,
                                ),
                        ),
                      );
                    },
                  ),
          ),
          // Bottom action bar matching Screen 10
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            decoration: BoxDecoration(
              color: AiAgentTheme.cardSurface(context),
              border: Border(
                top: BorderSide(color: AiAgentTheme.border(context)),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _ActionIconButton(
                    icon: Icons.share_outlined,
                    label: 'Share',
                    onTap: _shareCurrent,
                  ),
                  _ActionIconButton(
                    icon: Icons.download_rounded,
                    label: 'Download',
                    onTap: () => _downloadOrSaveCurrent(addToHistory: false),
                  ),
                  _ActionIconButton(
                    icon: Icons.bookmark_border_rounded,
                    label: 'Save',
                    onTap: () => _downloadOrSaveCurrent(addToHistory: true),
                  ),
                  ElevatedButton.icon(
                    onPressed: _openEditor,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AiAgentTheme.primaryActionGreen(context),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(22),
                      ),
                    ),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text(
                      'Edit',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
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

class _ActionIconButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _ActionIconButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 22, color: AiAgentTheme.primaryText(context)),
            const SizedBox(height: 3),
            Text(
              label,
              style: AiAgentTheme.cleanText(
                context,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: AiAgentTheme.secondaryText(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
