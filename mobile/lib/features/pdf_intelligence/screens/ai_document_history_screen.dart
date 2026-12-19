import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/constants/app_colors.dart';
import '../../documents/models/document_model.dart';
import '../../preview/screens/pdf_preview_screen.dart';
import '../models/ai_document_history_model.dart';
import '../services/ai_intelligence_api_service.dart';
import '../services/local_ai_history_service.dart';

class AiDocumentHistoryScreen extends StatefulWidget {
  final String? initialFilter;

  const AiDocumentHistoryScreen({super.key, this.initialFilter});

  @override
  State<AiDocumentHistoryScreen> createState() =>
      _AiDocumentHistoryScreenState();
}

class _AiDocumentHistoryScreenState extends State<AiDocumentHistoryScreen> {
  String _selectedFilter = 'ALL';
  List<AiHistoryEntry> _historyList = [];
  bool _isLoading = true;
  String? _errorMessage;
  String _searchQuery = '';

  final TextEditingController _searchController = TextEditingController();

  final List<Map<String, String>> _filterOptions = [
    {'label': 'All Operations', 'value': 'ALL'},
    {'label': 'PDF Tools', 'value': 'PDF_TOOL'},
    {'label': 'Summaries', 'value': 'SUMMARIZATION'},
    {'label': 'Translations', 'value': 'TRANSLATION'},
    {'label': 'Questions', 'value': 'QUESTION_GENERATION'},
    {'label': 'Markdown', 'value': 'CONVERSION'},
  ];

  @override
  void initState() {
    super.initState();
    if (widget.initialFilter != null) {
      _selectedFilter = widget.initialFilter!;
    }
    _loadHistory();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    List<AiHistoryEntry> localList = [];
    try {
      localList = await LocalAiHistoryService.getHistory(
        type: _selectedFilter,
      );
    } catch (_) {}

    List<AiHistoryEntry> remoteList = [];
    String? remoteErr;
    try {
      remoteList = await AiIntelligenceApiService.getHistory(
        type: _selectedFilter,
      );
    } catch (e) {
      remoteErr = e.toString().replaceFirst('Exception: ', '');
    }

    final merged = <AiHistoryEntry>[...localList, ...remoteList]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    if (!mounted) return;
    setState(() {
      _historyList = merged;
      _isLoading = false;
      _errorMessage = merged.isEmpty ? remoteErr : null;
    });
  }

  String _formatFileSize(int? bytes) {
    if (bytes == null || bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  Future<void> _openHistoryFile(AiHistoryEntry entry) async {
    final path = entry.outputFilePath;
    if (path == null || path.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No local output file attached to this history entry.')),
      );
      return;
    }
    final file = File(path);
    if (!await file.exists()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('File "${entry.generatedFileName ?? entry.title}" was moved or deleted from storage.'),
            backgroundColor: AppColors.error,
          ),
        );
      }
      return;
    }
    if (path.toLowerCase().endsWith('.pdf') && mounted) {
      final stat = await file.stat();
      final displayName = entry.generatedFileName ?? entry.title;
      final previewDoc = DocumentModel(
        id: entry.id,
        title: displayName,
        fileName: displayName,
        mimeType: 'application/pdf',
        fileSizeBytes: entry.fileSizeBytes ?? stat.size,
        storagePath: path,
        fileExtension: 'pdf',
        createdAt: entry.createdAt,
        updatedAt: entry.createdAt,
        syncStatus: SyncStatus.localOnly,
      );
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PdfPreviewScreen(document: previewDoc),
        ),
      );
    } else if (mounted) {
      _showDetailModal(entry);
    }
  }

  Future<void> _shareHistoryFile(AiHistoryEntry entry) async {
    final path = entry.outputFilePath;
    if (path != null && path.isNotEmpty) {
      final file = File(path);
      if (await file.exists()) {
        await Share.shareXFiles([XFile(path)], text: entry.title);
        return;
      }
    }
    final text = entry.metadata['fullSummary'] ??
        entry.metadata['summary'] ??
        entry.metadata['translatedText'] ??
        entry.metadata['markdown'] ??
        entry.previewSnippet;
    await Share.share(text.toString(), subject: entry.title);
  }

  Future<void> _deleteEntry(AiHistoryEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete History Record'),
        content: Text(
          'Are you sure you want to permanently delete the AI record for "${entry.title}"?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      try {
        if (entry.id.startsWith('local_hist_')) {
          await LocalAiHistoryService.deleteEntry(entry.id);
        } else {
          await AiIntelligenceApiService.deleteHistory(entry.id);
        }
        setState(() {
          _historyList.removeWhere((item) => item.id == entry.id);
        });
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('History entry deleted.'),
              backgroundColor: AppColors.textColor(context),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Failed to delete: $e'),
              backgroundColor: AppColors.error,
            ),
          );
        }
      }
    }
  }

  void _showDetailModal(AiHistoryEntry entry) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.7,
        maxChildSize: 0.9,
        minChildSize: 0.4,
        builder: (_, scrollController) => Container(
          decoration: BoxDecoration(
            color: AppColors.surfaceCardColor(context),
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: const EdgeInsets.all(20),
          child: ListView(
            controller: scrollController,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      entry.title,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 18,
                        color: AppColors.textColor(context),
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      entry.operationLabel.toUpperCase(),
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 11,
                        color: AppColors.primary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Processed on ${DateFormat('MMM dd, yyyy • HH:mm').format(entry.createdAt)}',
                style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
              ),
              const Divider(height: 24),
              Text(
                'Full Output Content',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                  color: AppColors.textColor(context),
                ),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surfaceCardColor(context),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.grey.shade200),
                ),
                child: SelectableText(
                  entry.metadata['fullSummary'] ??
                      entry.metadata['summary'] ??
                      entry.metadata['translatedText'] ??
                      entry.metadata['markdown'] ??
                      entry.previewSnippet,
                  style: const TextStyle(
                    fontSize: 13,
                    height: 1.5,
                    color: Color(0xFF1E293B),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  if (entry.outputFilePath != null &&
                      entry.outputFilePath!.isNotEmpty) ...[
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          _openHistoryFile(entry);
                        },
                        icon: const Icon(Icons.visibility_rounded, size: 16),
                        label: const Text('Open'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          _shareHistoryFile(entry);
                        },
                        icon: const Icon(Icons.share_rounded, size: 16),
                        label: const Text('Share'),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ] else ...[
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          final content =
                              entry.metadata['fullSummary'] ??
                              entry.metadata['summary'] ??
                              entry.metadata['translatedText'] ??
                              entry.metadata['markdown'] ??
                              entry.previewSnippet;
                          Clipboard.setData(ClipboardData(text: content));
                          Navigator.of(ctx).pop();
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Content copied to clipboard!'),
                            ),
                          );
                        },
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        label: const Text('Copy Output'),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.error,
                      ),
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _deleteEntry(entry);
                      },
                      icon: const Icon(
                        Icons.delete_outline_rounded,
                        size: 16,
                        color: Colors.white,
                      ),
                      label: const Text(
                        'Delete',
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _historyList.where((item) {
      if (_searchQuery.trim().isEmpty) return true;
      return item.title.toLowerCase().contains(
        _searchQuery.trim().toLowerCase(),
      );
    }).toList();

    return Scaffold(
      backgroundColor: AppColors.backgroundColor(context),
      appBar: AppBar(
        title: const Text(
          'AI Document History',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        backgroundColor: AppColors.surfaceColor(context),
        foregroundColor: AppColors.textColor(context),
        elevation: 0.5,
      ),
      body: Column(
        children: [
          // Filter Tabs Bar
          Container(
            color: AppColors.surfaceCardColor(context),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: _filterOptions.map((f) {
                  final isSelected = _selectedFilter == f['value'];
                  return Padding(
                    padding: const EdgeInsets.only(right: 8.0),
                    child: ChoiceChip(
                      label: Text(f['label']!),
                      selected: isSelected,
                      onSelected: (selected) {
                        if (selected) {
                          setState(() {
                            _selectedFilter = f['value']!;
                          });
                          _loadHistory();
                        }
                      },
                      selectedColor: AppColors.primary,
                      backgroundColor: AppColors.secondaryCardColor(context),
                      labelStyle: TextStyle(
                        color: isSelected
                            ? Colors.white
                            : AppColors.textColor(context),
                        fontWeight: isSelected
                            ? FontWeight.bold
                            : FontWeight.w500,
                        fontSize: 12,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ),

          // Search Box
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _searchController,
              onChanged: (val) => setState(() => _searchQuery = val),
              style: TextStyle(color: AppColors.textColor(context)),
              decoration: InputDecoration(
                hintText: 'Search history by title...',
                prefixIcon: Icon(
                  Icons.search_rounded,
                  size: 20,
                  color: AppColors.textSecondaryColor(context),
                ),
                filled: true,
                fillColor: AppColors.inputFillColor(context),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: AppColors.borderColor(context)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: AppColors.borderColor(context)),
                ),
              ),
            ),
          ),

          // Body List
          Expanded(
            child: _isLoading
                ? const Center(
                    child: CircularProgressIndicator(color: AppColors.primary),
                  )
                : _errorMessage != null
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(
                          Icons.error_outline_rounded,
                          size: 40,
                          color: AppColors.error,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _errorMessage!,
                          style: const TextStyle(color: AppColors.error),
                        ),
                        const SizedBox(height: 12),
                        ElevatedButton(
                          onPressed: _loadHistory,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  )
                : filtered.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.auto_awesome_motion_rounded,
                          size: 48,
                          color: Colors.grey.shade400,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _searchQuery.isNotEmpty
                              ? 'No matches found'
                              : 'No AI tasks in history yet',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                            color: Colors.grey.shade600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Summaries, translations, and markdown files will appear here.',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.grey.shade500,
                          ),
                        ),
                      ],
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: _loadHistory,
                    child: ListView.builder(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      itemCount: filtered.length,
                      itemBuilder: (ctx, idx) {
                        final entry = filtered[idx];
                        return _buildHistoryCard(entry);
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildHistoryCard(AiHistoryEntry entry) {
    Color badgeColor = AppColors.primary;
    IconData icon = Icons.summarize_rounded;

    if (entry.jobType == 'TRANSLATION') {
      badgeColor = const Color(0xFF059669);
      icon = Icons.translate_rounded;
    } else if (entry.jobType == 'CONVERSION' ||
        entry.jobType == 'MARKDOWN_CONVERSION') {
      badgeColor = const Color(0xFF4F46E5);
      icon = Icons.code_rounded;
    } else if (entry.jobType == 'PDF_TOOL') {
      badgeColor = const Color(0xFF0F766E);
      icon = Icons.picture_as_pdf_rounded;
    }

    final sizeStr = _formatFileSize(entry.fileSizeBytes);
    final dateStr = DateFormat('MMM dd, yyyy • HH:mm').format(entry.createdAt) +
        (sizeStr.isNotEmpty ? ' • $sizeStr' : '');

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      elevation: 0.8,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _showDetailModal(entry),
        child: Padding(
          padding: const EdgeInsets.all(14.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, color: badgeColor, size: 20),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.title,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                            color: AppColors.textColor(context),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          dateStr,
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.grey.shade500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      entry.operationLabel.toUpperCase(),
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 10,
                        color: badgeColor,
                      ),
                    ),
                  ),
                  PopupMenuButton<String>(
                    icon: const Icon(Icons.more_vert_rounded, size: 18),
                    onSelected: (val) {
                      if (val == 'open') {
                        _openHistoryFile(entry);
                      } else if (val == 'share') {
                        _shareHistoryFile(entry);
                      } else if (val == 'delete') {
                        _deleteEntry(entry);
                      }
                    },
                    itemBuilder: (ctx) => [
                      if (entry.outputFilePath != null &&
                          entry.outputFilePath!.isNotEmpty)
                        const PopupMenuItem(
                          value: 'open',
                          child: Row(
                            children: [
                              Icon(Icons.visibility_rounded, size: 18),
                              SizedBox(width: 8),
                              Text('Open / Preview'),
                            ],
                          ),
                        ),
                      const PopupMenuItem(
                        value: 'share',
                        child: Row(
                          children: [
                            Icon(Icons.share_rounded, size: 18),
                            SizedBox(width: 8),
                            Text('Share'),
                          ],
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'delete',
                        child: Row(
                          children: [
                            Icon(
                              Icons.delete_outline_rounded,
                              color: AppColors.error,
                              size: 18,
                            ),
                            SizedBox(width: 8),
                            Text(
                              'Delete',
                              style: TextStyle(color: AppColors.error),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                entry.previewSnippet,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: Color(0xFF475569),
                  height: 1.4,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
