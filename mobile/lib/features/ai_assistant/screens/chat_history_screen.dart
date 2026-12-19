import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/ai_agent_theme.dart';
import '../../../core/utils/date_formatter.dart';
import '../models/ai_conversation_model.dart';
import '../providers/ai_assistant_provider.dart';
import '../widgets/vertex_chatbot_app_bar.dart';
import 'ai_chat_screen.dart';

/// Screen 12 – Chat History with Search, All/Documents/Images filters,
/// Today / Yesterday / This Week / Older sections, Reopen Chat, Rename, Delete.
class ChatHistoryScreen extends StatefulWidget {
  const ChatHistoryScreen({super.key});

  @override
  State<ChatHistoryScreen> createState() => _ChatHistoryScreenState();
}

class _ChatHistoryScreenState extends State<ChatHistoryScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _selectedFilter = 'All'; // All, Documents, Images
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<AiAssistantProvider>().loadConversations();
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _isImageConversation(AiConversationModel conv) {
    final t = conv.title.toLowerCase();
    final f = (conv.documentFileName ?? '').toLowerCase();
    return t.contains('image') ||
        t.contains('ocr') ||
        f.endsWith('.png') ||
        f.endsWith('.jpg') ||
        f.endsWith('.jpeg');
  }

  bool _isDocumentConversation(AiConversationModel conv) {
    return conv.documentId != null ||
        (conv.documentFileName != null && conv.documentFileName!.isNotEmpty) ||
        conv.title.toLowerCase().contains('pdf') ||
        conv.title.toLowerCase().contains('document');
  }

  List<AiConversationModel> _filter(List<AiConversationModel> all) {
    return all.where((c) {
      if (_selectedFilter == 'Documents' && !_isDocumentConversation(c)) {
        return false;
      }
      if (_selectedFilter == 'Images' && !_isImageConversation(c)) {
        return false;
      }
      if (_searchQuery.isNotEmpty) {
        final q = _searchQuery.toLowerCase();
        return c.title.toLowerCase().contains(q) ||
            (c.documentTitle?.toLowerCase().contains(q) ?? false);
      }
      return true;
    }).toList();
  }

  Map<String, List<AiConversationModel>> _groupByDate(
    List<AiConversationModel> items,
  ) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final weekAgo = today.subtract(const Duration(days: 7));

    final groups = <String, List<AiConversationModel>>{
      'Today': [],
      'Yesterday': [],
      'This Week': [],
      'Older': [],
    };

    for (final item in items) {
      final d = DateTime(
        item.updatedAt.year,
        item.updatedAt.month,
        item.updatedAt.day,
      );
      if (!d.isBefore(today)) {
        groups['Today']!.add(item);
      } else if (!d.isBefore(yesterday)) {
        groups['Yesterday']!.add(item);
      } else if (!d.isBefore(weekAgo)) {
        groups['This Week']!.add(item);
      } else {
        groups['Older']!.add(item);
      }
    }
    return groups;
  }

  Future<void> _reopenChat(AiConversationModel conv) async {
    final provider = context.read<AiAssistantProvider>();
    await provider.selectConversation(conv.id);
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const AiChatScreen()),
    );
  }

  Future<void> _renameChat(AiConversationModel conv) async {
    final controller = TextEditingController(text: conv.title);
    final newTitle = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename Conversation'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Conversation title',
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
    if (newTitle != null && newTitle.isNotEmpty && mounted) {
      await context
          .read<AiAssistantProvider>()
          .renameConversation(conv.id, newTitle);
    }
  }

  Future<void> _deleteChat(AiConversationModel conv) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Conversation?'),
        content: Text('Delete "${conv.title}"? This action cannot be undone.'),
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
    if (confirmed == true && mounted) {
      await context.read<AiAssistantProvider>().deleteConversation(conv.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AiAssistantProvider>();
    final filtered = _filter(provider.conversations);
    final grouped = _groupByDate(filtered);

    return Scaffold(
      backgroundColor: AiAgentTheme.background(context),
      appBar: const VertexChatbotAppBar(title: 'Chat History'),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _searchController,
              onChanged: (v) => setState(() => _searchQuery = v),
              decoration: InputDecoration(
                hintText: 'Search conversations...',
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

          // Filter Chips: All | Documents | Images
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                _buildFilterChip('All', null),
                const SizedBox(width: 8),
                _buildFilterChip('Documents', Icons.description_outlined),
                const SizedBox(width: 8),
                _buildFilterChip('Images', Icons.image_outlined),
              ],
            ),
          ),

          Expanded(
            child: provider.isLoading && provider.conversations.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.chat_bubble_outline_rounded,
                                size: 48,
                                color: AiAgentTheme.secondaryText(context),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'No conversations found',
                                style: AiAgentTheme.cleanText(
                                  context,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Start a new chat from the dashboard to see your history here.',
                                textAlign: TextAlign.center,
                                style: AiAgentTheme.cleanText(
                                  context,
                                  fontSize: 12.5,
                                  color: AiAgentTheme.secondaryText(context),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                        children: grouped.entries
                            .where((e) => e.value.isNotEmpty)
                            .expand((entry) => [
                                  Padding(
                                    padding: const EdgeInsets.only(
                                        top: 10, bottom: 8),
                                    child: Text(
                                      entry.key,
                                      style: AiAgentTheme.cleanText(
                                        context,
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  ...entry.value.map(_buildConversationTile),
                                ])
                            .toList(),
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChip(String label, IconData? icon) {
    final selected = _selectedFilter == label;
    return ChoiceChip(
      avatar: icon != null
          ? Icon(
              icon,
              size: 16,
              color: selected
                  ? Colors.white
                  : AiAgentTheme.primaryActionGreen(context),
            )
          : null,
      label: Text(label),
      selected: selected,
      selectedColor: AiAgentTheme.primaryActionGreen(context),
      backgroundColor: AiAgentTheme.cardSurface(context),
      labelStyle: AiAgentTheme.cleanText(
        context,
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        color: selected ? Colors.white : AiAgentTheme.primaryText(context),
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: selected ? Colors.transparent : AiAgentTheme.border(context),
        ),
      ),
      onSelected: (_) => setState(() => _selectedFilter = label),
    );
  }

  Widget _buildConversationTile(AiConversationModel conv) {
    final isImg = _isImageConversation(conv);
    final isDoc = _isDocumentConversation(conv);
    final icon = isImg
        ? Icons.image_outlined
        : (isDoc ? Icons.description_outlined : Icons.chat_bubble_outline_rounded);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AiAgentTheme.cardSurface(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AiAgentTheme.border(context)),
        boxShadow: AiAgentTheme.softShadow(context),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
        onTap: () => _reopenChat(conv),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        leading: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Theme.of(context).brightness == Brightness.dark
                ? AiAgentTheme.chipBgDark
                : AiAgentTheme.chipBgLight,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(
            icon,
            color: AiAgentTheme.primaryActionGreen(context),
            size: 20,
          ),
        ),
        title: Text(
          conv.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AiAgentTheme.cleanText(
            context,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Text(
          '${conv.documentTitle ?? '${conv.messageCount} messages'} • ${DateFormatter.getRelativeTime(conv.updatedAt)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AiAgentTheme.cleanText(
            context,
            fontSize: 12,
            color: AiAgentTheme.secondaryText(context),
          ),
        ),
        trailing: PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert_rounded),
          onSelected: (val) {
            if (val == 'reopen') _reopenChat(conv);
            if (val == 'rename') _renameChat(conv);
            if (val == 'delete') _deleteChat(conv);
          },
          itemBuilder: (_) => const [
            PopupMenuItem(
              value: 'reopen',
              child: Row(
                children: [
                  Icon(Icons.open_in_new_rounded, size: 18),
                  SizedBox(width: 8),
                  Text('Reopen Chat'),
                ],
              ),
            ),
            PopupMenuItem(
              value: 'rename',
              child: Row(
                children: [
                  Icon(Icons.edit_outlined, size: 18),
                  SizedBox(width: 8),
                  Text('Rename'),
                ],
              ),
            ),
            PopupMenuItem(
              value: 'delete',
              child: Row(
                children: [
                  Icon(Icons.delete_outline, size: 18, color: Colors.red),
                  SizedBox(width: 8),
                  Text('Delete', style: TextStyle(color: Colors.red)),
                ],
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}
