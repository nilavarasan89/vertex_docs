import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/ai_agent_theme.dart';
import '../services/saved_prompts_service.dart';
import '../widgets/vertex_chatbot_app_bar.dart';
import 'ai_chat_screen.dart';

/// Screen 13 – Saved Prompts and Favorites with tabs, Add New Prompt,
/// Edit, Delete, Copy, Reuse in Chat, and Favorite toggle.
class SavedPromptsScreen extends StatefulWidget {
  const SavedPromptsScreen({super.key});

  @override
  State<SavedPromptsScreen> createState() => _SavedPromptsScreenState();
}

class _SavedPromptsScreenState extends State<SavedPromptsScreen> {
  final SavedPromptsService _service = SavedPromptsService();
  List<SavedPromptItem> _prompts = [];
  bool _showFavoritesOnly = false;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _isLoading = true);
    final items = await _service.getPrompts();
    if (!mounted) return;
    setState(() {
      _prompts = items;
      _isLoading = false;
    });
  }

  Future<void> _showPromptEditor({SavedPromptItem? existing}) async {
    final titleController = TextEditingController(text: existing?.title ?? '');
    final promptController = TextEditingController(text: existing?.prompt ?? '');

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'Add New Prompt' : 'Edit Prompt'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleController,
                decoration: const InputDecoration(
                  labelText: 'Title',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: promptController,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Prompt Instruction',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AiAgentTheme.actionGreen,
              foregroundColor: Colors.white,
            ),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (saved == true &&
        titleController.text.trim().isNotEmpty &&
        promptController.text.trim().isNotEmpty) {
      if (existing == null) {
        await _service.addPrompt(
          title: titleController.text.trim(),
          prompt: promptController.text.trim(),
        );
      } else {
        await _service.updatePrompt(
          existing.copyWith(
            title: titleController.text.trim(),
            prompt: promptController.text.trim(),
          ),
        );
      }
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = _showFavoritesOnly
        ? _prompts.where((p) => p.isFavorite).toList()
        : _prompts;

    return Scaffold(
      backgroundColor: AiAgentTheme.background(context),
      appBar: const VertexChatbotAppBar(title: 'Saved Prompts'),
      body: Column(
        children: [
          // Segmented Tabs: Saved Prompts | Favorites
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: Row(
              children: [
                Expanded(
                  child: _TabPill(
                    icon: Icons.home_repair_service_outlined,
                    label: 'Saved Prompts',
                    selected: !_showFavoritesOnly,
                    onTap: () => setState(() => _showFavoritesOnly = false),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _TabPill(
                    icon: Icons.star_outline_rounded,
                    label: 'Favorites',
                    selected: _showFavoritesOnly,
                    onTap: () => setState(() => _showFavoritesOnly = true),
                  ),
                ),
              ],
            ),
          ),

          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : visible.isEmpty
                    ? Center(
                        child: Text(
                          _showFavoritesOnly
                              ? 'No favorite prompts yet.'
                              : 'No saved prompts yet.',
                          style: AiAgentTheme.cleanText(
                            context,
                            color: AiAgentTheme.secondaryText(context),
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                        itemCount: visible.length,
                        itemBuilder: (_, idx) {
                          final item = visible[idx];
                          return Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: AiAgentTheme.cardSurface(context),
                              borderRadius: BorderRadius.circular(14),
                              border:
                                  Border.all(color: AiAgentTheme.border(context)),
                              boxShadow: AiAgentTheme.softShadow(context),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: InkWell(
                                    onTap: () {
                                      Navigator.of(context).push(
                                        MaterialPageRoute(
                                          builder: (_) => AiChatScreen(
                                            initialPrompt: item.prompt,
                                          ),
                                        ),
                                      );
                                    },
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          item.title,
                                          style: AiAgentTheme.cleanText(
                                            context,
                                            fontSize: 14.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          item.prompt,
                                          style: AiAgentTheme.cleanText(
                                            context,
                                            fontSize: 12.5,
                                            color: AiAgentTheme.secondaryText(
                                                context),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                IconButton(
                                  icon: Icon(
                                    item.isFavorite
                                        ? Icons.star_rounded
                                        : Icons.star_border_rounded,
                                    color: item.isFavorite
                                        ? const Color(0xFFF59E0B)
                                        : AiAgentTheme.secondaryText(context),
                                    size: 20,
                                  ),
                                  tooltip: 'Toggle Favorite',
                                  onPressed: () async {
                                    await _service.toggleFavorite(item.id);
                                    await _load();
                                  },
                                ),
                                IconButton(
                                  icon: const Icon(Icons.copy_rounded, size: 18),
                                  tooltip: 'Copy Prompt',
                                  onPressed: () {
                                    Clipboard.setData(
                                        ClipboardData(text: item.prompt));
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text('Prompt copied'),
                                        duration: Duration(milliseconds: 1100),
                                      ),
                                    );
                                  },
                                ),
                                PopupMenuButton<String>(
                                  icon: const Icon(Icons.more_vert_rounded,
                                      size: 18),
                                  onSelected: (val) async {
                                    if (val == 'use') {
                                      Navigator.of(context).push(
                                        MaterialPageRoute(
                                          builder: (_) => AiChatScreen(
                                              initialPrompt: item.prompt),
                                        ),
                                      );
                                    } else if (val == 'edit') {
                                      await _showPromptEditor(existing: item);
                                    } else if (val == 'delete') {
                                      await _service.deletePrompt(item.id);
                                      await _load();
                                    }
                                  },
                                  itemBuilder: (_) => const [
                                    PopupMenuItem(
                                      value: 'use',
                                      child: Text('Reuse in Chat'),
                                    ),
                                    PopupMenuItem(
                                      value: 'edit',
                                      child: Text('Edit'),
                                    ),
                                    PopupMenuItem(
                                      value: 'delete',
                                      child: Text(
                                        'Delete',
                                        style: TextStyle(color: Colors.red),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      ),
          ),

          // Bottom + Add New Prompt Button
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
            child: SafeArea(
              top: false,
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: () => _showPromptEditor(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AiAgentTheme.primaryActionGreen(context),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                  ),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text(
                    'Add New Prompt',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TabPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _TabPill({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(24),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 10),
        decoration: BoxDecoration(
          color: selected
              ? AiAgentTheme.primaryActionGreen(context)
              : AiAgentTheme.cardSurface(context),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: selected
                ? Colors.transparent
                : AiAgentTheme.border(context),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 17,
              color: selected
                  ? Colors.white
                  : AiAgentTheme.primaryActionGreen(context),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AiAgentTheme.cleanText(
                  context,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color:
                      selected ? Colors.white : AiAgentTheme.primaryText(context),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
