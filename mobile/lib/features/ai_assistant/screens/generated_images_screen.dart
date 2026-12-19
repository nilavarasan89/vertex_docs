import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/theme/ai_agent_theme.dart';
import '../services/local_image_history_service.dart';
import '../widgets/vertex_chatbot_app_bar.dart';
import 'image_preview_screen.dart';

/// Screen 9 – Generated Images Grid with selection, preview, Regenerate,
/// Refine Prompt, Download & Save.
class GeneratedImagesScreen extends StatefulWidget {
  final String prompt;
  final String style;
  final String aspectRatio;
  final List<String> imagePaths;

  const GeneratedImagesScreen({
    super.key,
    required this.prompt,
    this.style = 'Realistic',
    this.aspectRatio = '1:1',
    this.imagePaths = const [],
  });

  @override
  State<GeneratedImagesScreen> createState() => _GeneratedImagesScreenState();
}

class _GeneratedImagesScreenState extends State<GeneratedImagesScreen> {
  final LocalImageHistoryService _historyService = LocalImageHistoryService();
  int? _selectedIndex;

  Future<void> _downloadSelected() async {
    if (widget.imagePaths.isEmpty) return;
    final idx = _selectedIndex ?? 0;
    final path = widget.imagePaths[idx];
    final file = File(path);
    if (!file.existsSync()) return;

    final dir = await getApplicationDocumentsDirectory();
    final dest =
        '${dir.path}/generated_${DateTime.now().millisecondsSinceEpoch}.png';
    await file.copy(dest);
    await _historyService.addItem(
      title: dest.split('/').last,
      filePath: dest,
      category: 'generated',
      prompt: widget.prompt,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Saved to Image History'),
        backgroundColor: AiAgentTheme.appBarGreen(context),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasImages = widget.imagePaths.isNotEmpty;

    return Scaffold(
      backgroundColor: AiAgentTheme.background(context),
      appBar: VertexChatbotAppBar(
        title: 'Generated Images',
        actions: [
          if (hasImages)
            IconButton(
              icon: const Icon(Icons.share_outlined, color: Colors.white),
              onPressed: () {
                final idx = _selectedIndex ?? 0;
                final path = widget.imagePaths[idx];
                if (File(path).existsSync()) {
                  Share.shareXFiles([XFile(path)]);
                }
              },
            ),
        ],
      ),
      body: Column(
        children: [
          // Prompt summary pill
          if (widget.prompt.isNotEmpty)
            Container(
              margin: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: AiAgentTheme.cardSurface(context),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AiAgentTheme.border(context)),
              ),
              child: Row(
                children: [
                  Text(
                    'Prompt: ',
                    style: AiAgentTheme.cleanText(
                      context,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      widget.prompt,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AiAgentTheme.cleanText(
                        context,
                        fontSize: 12.5,
                        color: AiAgentTheme.secondaryText(context),
                      ),
                    ),
                  ),
                ],
              ),
            ),

          Expanded(
            child: !hasImages
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.image_search_rounded,
                            size: 56,
                            color: AiAgentTheme.secondaryText(context),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'No Generated Images Available',
                            style: AiAgentTheme.cleanText(
                              context,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'An authorized AI image-generation endpoint is not currently configured on the backend. Refine your prompt or check back when the service is enabled.',
                            textAlign: TextAlign.center,
                            style: AiAgentTheme.cleanText(
                              context,
                              fontSize: 13,
                              color: AiAgentTheme.secondaryText(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : GridView.builder(
                    padding: const EdgeInsets.all(16),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount:
                          MediaQuery.of(context).size.width >= 600 ? 3 : 2,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: 0.9,
                    ),
                    itemCount: widget.imagePaths.length,
                    itemBuilder: (_, idx) {
                      final path = widget.imagePaths[idx];
                      final selected = _selectedIndex == idx;
                      return GestureDetector(
                        onTap: () {
                          setState(() => _selectedIndex = idx);
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => ImagePreviewScreen(
                                imagePaths: widget.imagePaths,
                                initialIndex: idx,
                              ),
                            ),
                          );
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: selected
                                  ? AiAgentTheme.primaryActionGreen(context)
                                  : AiAgentTheme.border(context),
                              width: selected ? 2.5 : 1,
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(13),
                            child: File(path).existsSync()
                                ? Image.file(File(path), fit: BoxFit.cover)
                                : const Icon(Icons.broken_image_outlined),
                          ),
                        ),
                      );
                    },
                  ),
          ),

          // Bottom Actions
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            decoration: BoxDecoration(
              color: AiAgentTheme.cardSurface(context),
              border: Border(top: BorderSide(color: AiAgentTheme.border(context))),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => Navigator.of(context).pop(),
                          style: OutlinedButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(20),
                            ),
                          ),
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          label: const Text('Regenerate'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => Navigator.of(context).pop(),
                          style: OutlinedButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(20),
                            ),
                          ),
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          label: const Text('Refine Prompt'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: ElevatedButton.icon(
                      onPressed: hasImages ? _downloadSelected : null,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AiAgentTheme.primaryActionGreen(context),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                      ),
                      icon: const Icon(Icons.download_rounded),
                      label: const Text(
                        'Download & Save',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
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
