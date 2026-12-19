import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/theme/ai_agent_theme.dart';
import '../../../core/utils/date_formatter.dart';
import '../services/local_image_history_service.dart';
import '../widgets/vertex_chatbot_app_bar.dart';
import 'image_preview_screen.dart';

/// Screen 11 – Image History Library with search, All/Generated/Analyzed/Edited
/// filters, folder cards, and recent images grid.
class ImageHistoryScreen extends StatefulWidget {
  final ValueChanged<ImageHistoryItem>? onSelectImage;

  const ImageHistoryScreen({super.key, this.onSelectImage});

  @override
  State<ImageHistoryScreen> createState() => _ImageHistoryScreenState();
}

class _ImageHistoryScreenState extends State<ImageHistoryScreen> {
  final LocalImageHistoryService _service = LocalImageHistoryService();
  final TextEditingController _searchController = TextEditingController();

  List<ImageHistoryItem> _allItems = [];
  String _selectedFilter = 'All'; // All, Generated, Analyzed, Edited
  String _searchQuery = '';
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _isLoading = true);
    final items = await _service.getItems();
    if (!mounted) return;
    setState(() {
      _allItems = items;
      _isLoading = false;
    });
  }

  List<ImageHistoryItem> get _filteredItems {
    return _allItems.where((item) {
      if (_selectedFilter != 'All' &&
          item.category.toLowerCase() != _selectedFilter.toLowerCase()) {
        return false;
      }
      if (_searchQuery.isNotEmpty) {
        final q = _searchQuery.toLowerCase();
        return item.title.toLowerCase().contains(q) ||
            (item.prompt?.toLowerCase().contains(q) ?? false);
      }
      return true;
    }).toList();
  }

  int _countFor(String category) =>
      _allItems.where((e) => e.category.toLowerCase() == category).length;

  Future<void> _renameItem(ImageHistoryItem item) async {
    final controller = TextEditingController(text: item.title);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename Image'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'File name',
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
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (newName != null && newName.isNotEmpty) {
      await _service.renameItem(item.id, newName);
      await _load();
    }
  }

  Future<void> _deleteItem(ImageHistoryItem item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Image?'),
        content: Text('Remove "${item.title}" from image history?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red.shade700,
              foregroundColor: Colors.white,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _service.deleteItem(item.id);
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredItems;
    final width = MediaQuery.of(context).size.width;
    final crossAxisCount = width >= 600 ? 4 : 3;

    return Scaffold(
      backgroundColor: AiAgentTheme.background(context),
      appBar: VertexChatbotAppBar(
        title: 'Image History',
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: Colors.white),
            tooltip: 'Refresh',
            onPressed: _load,
          ),
        ],
      ),
      body: Column(
        children: [
          // Search Bar
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _searchController,
              onChanged: (v) => setState(() => _searchQuery = v),
              decoration: InputDecoration(
                hintText: 'Search images...',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                filled: true,
                fillColor: AiAgentTheme.cardSurface(context),
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: AiAgentTheme.border(context)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: AiAgentTheme.border(context)),
                ),
              ),
            ),
          ),

          // Filter Chips
          SizedBox(
            height: 42,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: ['All', 'Generated', 'Analyzed', 'Edited'].map((f) {
                final selected = _selectedFilter == f;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(f),
                    selected: selected,
                    selectedColor: AiAgentTheme.primaryActionGreen(context),
                    backgroundColor: AiAgentTheme.cardSurface(context),
                    labelStyle: AiAgentTheme.cleanText(
                      context,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: selected
                          ? Colors.white
                          : AiAgentTheme.primaryText(context),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                      side: BorderSide(
                        color: selected
                            ? Colors.transparent
                            : AiAgentTheme.border(context),
                      ),
                    ),
                    onSelected: (_) => setState(() => _selectedFilter = f),
                  ),
                );
              }).toList(),
            ),
          ),

          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(
                    onRefresh: _load,
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
                      children: [
                        // Folders Row
                        Text(
                          'Folders',
                          style: AiAgentTheme.cleanText(
                            context,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: _FolderCard(
                                title: 'AI Generates',
                                count: _countFor('generated'),
                                onTap: () =>
                                    setState(() => _selectedFilter = 'Generated'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _FolderCard(
                                title: 'Edited',
                                count: _countFor('edited'),
                                onTap: () =>
                                    setState(() => _selectedFilter = 'Edited'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _FolderCard(
                                title: 'Analyzed',
                                count: _countFor('analyzed'),
                                onTap: () =>
                                    setState(() => _selectedFilter = 'Analyzed'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),

                        Text(
                          'Recent Images',
                          style: AiAgentTheme.cleanText(
                            context,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 10),

                        if (filtered.isEmpty)
                          Container(
                            padding: const EdgeInsets.all(28),
                            decoration: BoxDecoration(
                              color: AiAgentTheme.cardSurface(context),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                  color: AiAgentTheme.border(context)),
                            ),
                            child: Column(
                              children: [
                                Icon(
                                  Icons.photo_library_outlined,
                                  size: 44,
                                  color: AiAgentTheme.secondaryText(context),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  'No images in this view yet',
                                  style: AiAgentTheme.cleanText(
                                    context,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Images you analyze with OCR or edit in VertexAI will appear here.',
                                  textAlign: TextAlign.center,
                                  style: AiAgentTheme.cleanText(
                                    context,
                                    fontSize: 12,
                                    color: AiAgentTheme.secondaryText(context),
                                  ),
                                ),
                              ],
                            ),
                          )
                        else
                          GridView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: crossAxisCount,
                              mainAxisSpacing: 10,
                              crossAxisSpacing: 10,
                              childAspectRatio: 0.78,
                            ),
                            itemCount: filtered.length,
                            itemBuilder: (_, idx) {
                              final item = filtered[idx];
                              final file = File(item.filePath);
                              return InkWell(
                                onTap: () {
                                  if (widget.onSelectImage != null) {
                                    widget.onSelectImage!(item);
                                  } else {
                                    Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) => ImagePreviewScreen(
                                          imagePaths: filtered
                                              .map((e) => e.filePath)
                                              .toList(),
                                          initialIndex: idx,
                                        ),
                                      ),
                                    );
                                  }
                                },
                                onLongPress: () => _showItemMenu(item),
                                borderRadius: BorderRadius.circular(12),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: AiAgentTheme.cardSurface(context),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                        color: AiAgentTheme.border(context)),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Expanded(
                                        child: ClipRRect(
                                          borderRadius:
                                              const BorderRadius.vertical(
                                            top: Radius.circular(11),
                                          ),
                                          child: file.existsSync()
                                              ? Image.file(file,
                                                  fit: BoxFit.cover)
                                              : Container(
                                                  color: Colors.grey.shade200,
                                                  child: const Icon(
                                                    Icons.broken_image_outlined,
                                                    color: Colors.grey,
                                                  ),
                                                ),
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                            6, 5, 4, 6),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    item.title,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: AiAgentTheme.cleanText(
                                                      context,
                                                      fontSize: 11,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
                                                  Text(
                                                    DateFormatter.getRelativeTime(
                                                        item.createdAt),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: AiAgentTheme.cleanText(
                                                      context,
                                                      fontSize: 9.5,
                                                      color: AiAgentTheme
                                                          .secondaryText(
                                                              context),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            InkWell(
                                              onTap: () => _showItemMenu(item),
                                              child: const Icon(
                                                Icons.more_vert_rounded,
                                                size: 16,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  void _showItemMenu(ImageHistoryItem item) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.open_in_new_rounded),
              title: const Text('Open'),
              onTap: () {
                Navigator.of(ctx).pop();
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        ImagePreviewScreen(imagePaths: [item.filePath]),
                  ),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Rename'),
              onTap: () {
                Navigator.of(ctx).pop();
                _renameItem(item);
              },
            ),
            ListTile(
              leading: const Icon(Icons.share_outlined),
              title: const Text('Share'),
              onTap: () {
                Navigator.of(ctx).pop();
                if (File(item.filePath).existsSync()) {
                  Share.shareXFiles([XFile(item.filePath)]);
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text('Delete', style: TextStyle(color: Colors.red)),
              onTap: () {
                Navigator.of(ctx).pop();
                _deleteItem(item);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _FolderCard extends StatelessWidget {
  final String title;
  final int count;
  final VoidCallback onTap;

  const _FolderCard({
    required this.title,
    required this.count,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AiAgentTheme.cardSurface(context),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AiAgentTheme.border(context)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(
              Icons.folder_rounded,
              color: Color(0xFFF59E0B),
              size: 28,
            ),
            const SizedBox(height: 6),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AiAgentTheme.cleanText(
                context,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              '($count)',
              style: AiAgentTheme.cleanText(
                context,
                fontSize: 11,
                color: AiAgentTheme.secondaryText(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
