import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/file_type_registry.dart';
import '../../../core/theme/ai_agent_theme.dart';
import '../../../core/utils/date_formatter.dart';
import '../../documents/models/document_model.dart';
import '../../notifications/widgets/notifications_sheet.dart';
import '../../pdf_intelligence/screens/ai_pdf_summarizer_screen.dart';
import '../../pdf_intelligence/screens/pdf_translator_screen.dart';
import '../../pdf_tools/screens/pdf_tools_screen.dart';
import '../../pdf_tools/widgets/local_vault_pdf_picker_modal.dart';
import '../providers/ai_assistant_provider.dart';
import '../widgets/ai_chat_input_card.dart';
import '../widgets/ai_hero_card.dart';
import '../widgets/ai_quick_suggestions.dart';
import '../widgets/ai_tool_grid_card.dart';
import '../widgets/all_tools_banner_card.dart';
import '../widgets/vertex_chatbot_app_bar.dart';
import 'ai_chat_screen.dart';
import 'ai_image_generation_screen.dart';
import 'chat_history_screen.dart';
import 'chatbot_settings_screen.dart';
import 'image_history_screen.dart';
import 'image_upload_chooser_screen.dart';
import 'saved_prompts_screen.dart';

/// Vertex Docs AI Agent Home Screen.
///
/// Production-grade AI Assistant screen adhering to the official
/// Vertex Docs green-and-white brand identity (#008F45 / #00552F / #00B956).
class VertexAiDashboardScreen extends StatefulWidget {
  final DocumentModel? initialDocument;
  final VoidCallback? onNavigateToTools;
  final VoidCallback? onBackToHome;
  final bool animateHero;

  const VertexAiDashboardScreen({
    super.key,
    this.initialDocument,
    this.onNavigateToTools,
    this.onBackToHome,
    this.animateHero = true,
  });

  @override
  State<VertexAiDashboardScreen> createState() =>
      _VertexAiDashboardScreenState();
}

class _VertexAiDashboardScreenState extends State<VertexAiDashboardScreen> {
  final TextEditingController _chatInputController = TextEditingController();

  DocumentModel? _selectedDocument;
  String? _pickedLocalPath;
  String? _pickedFileName;
  int _pickedFileSize = 0;
  bool _isProcessingChat = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<AiAssistantProvider>().loadConversations();
      if (widget.initialDocument != null) {
        _selectDocument(widget.initialDocument!);
      }
    });
  }

  @override
  void dispose() {
    _chatInputController.dispose();
    super.dispose();
  }

  void _selectDocument(DocumentModel doc) {
    setState(() {
      _selectedDocument = doc;
      _pickedLocalPath = doc.storagePath;
      _pickedFileName = doc.fileName.isNotEmpty ? doc.fileName : doc.title;
      _pickedFileSize = doc.fileSizeBytes;
    });

    // Sync with AiAssistantProvider
    context.read<AiAssistantProvider>().attachDocument(
      title: _pickedFileName ?? doc.title,
      id: doc.id,
      isLocal: doc.isLocallyAvailable,
      localPath: doc.storagePath,
      sizeBytes: doc.fileSizeBytes,
      mimeType: doc.mimeType,
    );
  }

  void _detachDocument() {
    setState(() {
      _selectedDocument = null;
      _pickedLocalPath = null;
      _pickedFileName = null;
      _pickedFileSize = 0;
    });
    context.read<AiAssistantProvider>().detachDocument();
  }

  Future<void> _pickFromLocalVault() async {
    final docs = await LocalVaultPdfPickerModal.show(context);
    if (docs != null && docs.isNotEmpty) {
      _selectDocument(docs.first);
    }
  }

  Future<void> _pickFromDevice() async {
    try {
      final pickedFiles = await FilePicker.pickFiles(
        type: FileType.any,
      );
      if (pickedFiles.isNotEmpty) {
        final platformFile = pickedFiles.first;
        final path = platformFile.path;
        if (path == null || path.isEmpty) return;

        final name = platformFile.name;
        final file = File(path);
        final size = await file.length();
        final ext = (platformFile.extension?.trim().isNotEmpty == true)
            ? platformFile.extension!.trim().toLowerCase()
            : FileTypeRegistry.extractExtension(name.contains('.') ? name : path);
        final effectiveName = name.contains('.') ? name : '$name.$ext';

        final doc = DocumentModel(
          id: 'temp_${DateTime.now().millisecondsSinceEpoch}',
          title: effectiveName.replaceAll(RegExp(r'\.[^.]+$'), ''),
          fileName: effectiveName,
          mimeType: FileTypeRegistry.getMimeType(effectiveName),
          fileSizeBytes: size,
          storagePath: path,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );

        _selectDocument(doc);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to pick document: $e'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  void _showDocumentSourceSheet({Function(DocumentModel)? onDocSelected}) {
    showModalBottomSheet(
      context: context,
      backgroundColor: AiAgentTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AiAgentTheme.border(context),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'Select PDF Document',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: AiAgentTheme.primaryText(context),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Choose a PDF to analyze with Vertex AI',
                style: TextStyle(
                  fontSize: 13,
                  color: AiAgentTheme.secondaryText(context),
                ),
              ),
              const SizedBox(height: 18),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AiAgentTheme.lightGreen,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.inventory_2_outlined,
                    color: AiAgentTheme.primaryGreen,
                    size: 22,
                  ),
                ),
                title: Text(
                  'Local Vault',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AiAgentTheme.primaryText(context),
                  ),
                ),
                subtitle: Text(
                  'Select from saved local documents',
                  style: TextStyle(
                    fontSize: 12,
                    color: AiAgentTheme.secondaryText(context),
                  ),
                ),
                trailing: const Icon(
                  Icons.arrow_forward_ios_rounded,
                  size: 15,
                  color: AiAgentTheme.primaryGreen,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await _pickFromLocalVault();
                  if (_selectedDocument != null) {
                    onDocSelected?.call(_selectedDocument!);
                  }
                },
              ),
              const SizedBox(height: 8),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AiAgentTheme.lightGreen,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.upload_file_rounded,
                    color: AiAgentTheme.primaryGreen,
                    size: 22,
                  ),
                ),
                title: Text(
                  'Browse Device Storage',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AiAgentTheme.primaryText(context),
                  ),
                ),
                subtitle: Text(
                  'Pick a file from downloads or phone memory',
                  style: TextStyle(
                    fontSize: 12,
                    color: AiAgentTheme.secondaryText(context),
                  ),
                ),
                trailing: const Icon(
                  Icons.arrow_forward_ios_rounded,
                  size: 15,
                  color: AiAgentTheme.primaryGreen,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await _pickFromDevice();
                  if (_selectedDocument != null) {
                    onDocSelected?.call(_selectedDocument!);
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showHelpDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AiAgentTheme.cardSurface(context),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: AiAgentTheme.border(context)),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                gradient: AiAgentTheme.glowGradient,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.auto_awesome,
                color: Colors.white,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Text(
              'About Vertex AI',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: AiAgentTheme.primaryText(context),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Vertex Docs AI is your intelligent document assistant powered by enterprise-grade document intelligence:',
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                color: AiAgentTheme.primaryText(context),
              ),
            ),
            const SizedBox(height: 14),
            _buildHelpBullet('Summarize large PDFs into executive key points.'),
            _buildHelpBullet(
              'Translate documents to Tamil, English, and Hindi.',
            ),
            _buildHelpBullet('Conversational Q&A with page-level citations.'),
            _buildHelpBullet('Simplifies complex legal and technical topics.'),
            _buildHelpBullet('Converts PDFs into clean, structured Markdown.'),
            _buildHelpBullet(
              'Extracts critical dates, obligations, and figures.',
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AiAgentTheme.lightGreen,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.shield_rounded,
                    color: AiAgentTheme.primaryGreen,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Your documents remain private, secure, and encrypted.',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AiAgentTheme.deepEmerald,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(),
            style: ElevatedButton.styleFrom(
              backgroundColor: AiAgentTheme.primaryGreen,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text('Got it'),
          ),
        ],
      ),
    );
  }

  Widget _buildHelpBullet(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '• ',
            style: TextStyle(
              color: AiAgentTheme.primaryGreen,
              fontWeight: FontWeight.bold,
            ),
          ),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                color: AiAgentTheme.secondaryText(context),
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ==================== WORKFLOW NAVIGATION ====================

  void _navigateToSummarize() {
    if (_selectedDocument != null) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) =>
              AiPdfSummarizerScreen(initialDocument: _selectedDocument),
        ),
      );
    } else {
      _showDocumentSourceSheet(
        onDocSelected: (doc) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => AiPdfSummarizerScreen(initialDocument: doc),
            ),
          );
        },
      );
    }
  }

  void _navigateToTranslate() {
    if (_selectedDocument != null) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) =>
              PdfTranslatorScreen(initialDocument: _selectedDocument),
        ),
      );
    } else {
      _showDocumentSourceSheet(
        onDocSelected: (doc) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => PdfTranslatorScreen(initialDocument: doc),
            ),
          );
        },
      );
    }
  }



  void _navigateToConvertPdf() {
    if (_selectedDocument != null) {
      _navigateToChat('Convert this PDF into Word.');
    } else {
      _showDocumentSourceSheet(
        onDocSelected: (_) {
          _navigateToChat('Convert this PDF into Word.');
        },
      );
    }
  }

  void _navigateToMergePdfs() {
    if (_selectedDocument != null) {
      _navigateToChat('I want to merge this PDF with another file.');
    } else {
      _showDocumentSourceSheet(
        onDocSelected: (_) {
          _navigateToChat('I want to merge this PDF with another file.');
        },
      );
    }
  }

  void _navigateToCompressPdf() {
    if (_selectedDocument != null) {
      _navigateToChat('Compress this PDF to reduce its file size.');
    } else {
      _showDocumentSourceSheet(
        onDocSelected: (_) {
          _navigateToChat('Compress this PDF to reduce its file size.');
        },
      );
    }
  }

  void _navigateToOcrExtract() {
    if (_selectedDocument != null) {
      _navigateToChat('Extract text and data from this scanned PDF using OCR.');
    } else {
      _showDocumentSourceSheet(
        onDocSelected: (_) {
          _navigateToChat('Extract text and data from this scanned PDF using OCR.');
        },
      );
    }
  }

  void _navigateToPdfSecurity() {
    if (_selectedDocument != null) {
      _navigateToChat('Protect this PDF with a password and encryption.');
    } else {
      _showDocumentSourceSheet(
        onDocSelected: (_) {
          _navigateToChat('Protect this PDF with a password and encryption.');
        },
      );
    }
  }

  void _navigateToChat([String? prompt]) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AiChatScreen(
          initialDocumentId: _selectedDocument?.id,
          initialDocumentTitle: _selectedDocument?.title ?? _pickedFileName,
          initialIsLocal: _selectedDocument?.isLocallyAvailable ?? true,
          initialLocalPath: _pickedLocalPath,
          initialPrompt: prompt,
        ),
      ),
    );
  }



  void _handleChatSubmit(String prompt) {
    final cleanPrompt = prompt.trim();
    if (cleanPrompt.isEmpty) return;

    setState(() {
      _isProcessingChat = true;
    });

    _chatInputController.clear();
    _navigateToChat(cleanPrompt);

    if (mounted) {
      setState(() {
        _isProcessingChat = false;
      });
    }
  }

  void _navigateToAllTools() {
    if (widget.onNavigateToTools != null) {
      widget.onNavigateToTools!();
    } else {
      Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const PdfToolsScreen()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final aiProvider = context.watch<AiAssistantProvider>();
    final recentChats = aiProvider.conversations.take(2).toList();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final screenWidth = MediaQuery.of(context).size.width;
    final isNarrow = screenWidth < 350;

    return Scaffold(
      backgroundColor: AiAgentTheme.background(context),
      appBar: VertexChatbotAppBar(
        title: 'VertexAI',
        showBackButton: widget.onBackToHome != null || Navigator.of(context).canPop(),
        onBack: widget.onBackToHome ?? () => Navigator.of(context).maybePop(),
        leadingIcon: isNarrow
            ? null
            : Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.18),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.35),
                  ),
                ),
                child: const Icon(
                  Icons.auto_awesome_rounded,
                  size: 16,
                  color: Colors.white,
                ),
              ),
        subtitle: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: aiProvider.isAiOnline
                    ? const Color(0xFF4ADE80)
                    : const Color(0xFFFCA5A5),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
            Text(
              aiProvider.isAiOnline ? 'Online' : 'Offline',
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: Colors.white70,
              ),
            ),
          ],
        ),
        actions: [
          Container(
            margin: const EdgeInsets.symmetric(vertical: 14, horizontal: 2),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withValues(alpha: 0.32)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.bolt_rounded,
                  size: 12,
                  color: Color(0xFF86EFAC),
                ),
                const SizedBox(width: 2),
                Text(
                  isNarrow
                      ? '${aiProvider.remainingQuota}/${aiProvider.dailyMessageLimit}'
                      : '${aiProvider.remainingQuota} / ${aiProvider.dailyMessageLimit} left',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Notifications',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 26, minHeight: 28),
            visualDensity: VisualDensity.compact,
            icon: const Icon(
              Icons.notifications_none_rounded,
              color: Colors.white,
              size: 19,
            ),
            onPressed: () => NotificationsSheet.show(context),
          ),
          PopupMenuButton<String>(
            tooltip: 'Menu',
            icon: const Icon(Icons.more_vert_rounded, color: Colors.white, size: 19),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 24, minHeight: 28),
            onSelected: (value) {
              switch (value) {
                case 'history':
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const ChatHistoryScreen()),
                  );
                  break;
                case 'prompts':
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const SavedPromptsScreen()),
                  );
                  break;
                case 'images':
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const ImageHistoryScreen()),
                  );
                  break;
                case 'settings':
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const ChatbotSettingsScreen()),
                  );
                  break;
                case 'about':
                  _showHelpDialog();
                  break;
              }
            },
            itemBuilder: (ctx) => const [
              PopupMenuItem(value: 'history', child: Text('Chat History')),
              PopupMenuItem(value: 'prompts', child: Text('Saved Prompts')),
              PopupMenuItem(value: 'images', child: Text('Image History')),
              PopupMenuItem(value: 'settings', child: Text('Settings')),
              PopupMenuItem(value: 'about', child: Text('About VertexAI')),
            ],
          ),
        ],
      ),
      bottomNavigationBar: widget.onBackToHome == null
          ? _DashboardBottomNav(
              onHome: () => Navigator.of(context).maybePop(),
              onTools: _navigateToAllTools,
              onChatbot: () => _navigateToChat(),
              onHistory: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const ChatHistoryScreen()),
                );
              },
              onSettings: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const ChatbotSettingsScreen()),
                );
              },
            )
          : null,
      body: SafeArea(
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.symmetric(
            horizontal: 16.0,
            vertical: 10.0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Green AI Chatbot Banner
              AiHeroCard(animate: widget.animateHero),
              const SizedBox(height: 12),

              // Screen 1 – 2x2 Core AI Capability Grid
              GridView.count(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: 2,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: isNarrow ? 1.22 : 1.38,
                      children: [
                        _DashboardFeatureCard(
                          icon: Icons.chat_bubble_outline_rounded,
                          title: 'Ask Anything',
                          subtitle: 'Get answers, explanations and ideas',
                          onTap: () => _navigateToChat(),
                        ),
                        _DashboardFeatureCard(
                          icon: Icons.description_outlined,
                          title: 'Analyze Documents',
                          subtitle: 'Summarize, extract and understand files',
                          onTap: () => _showDocumentSourceSheet(
                            onDocSelected: (_) => _navigateToChat(
                              'Analyze this document and give a short summary.',
                            ),
                          ),
                        ),
                        _DashboardFeatureCard(
                          icon: Icons.image_outlined,
                          title: 'Work with Images',
                          subtitle: 'Describe, read text (OCR) and get insights',
                          onTap: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) =>
                                    const ImageUploadChooserScreen(),
                              ),
                            );
                          },
                        ),
                        _DashboardFeatureCard(
                          icon: Icons.auto_awesome_outlined,
                          title: 'Generate Content',
                          subtitle: 'Write, rewrite and create with AI',
                          onTap: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const SavedPromptsScreen(),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // AI Chat Input Card
                    AiChatInputCard(
                      controller: _chatInputController,
                      attachedDocument: _selectedDocument,
                      attachedFileName: _pickedFileName,
                      attachedFileSize: _pickedFileSize,
                      isSending: _isProcessingChat,
                      onAttachTap: _showDocumentSourceSheet,
                      onDetachTap: _detachDocument,
                      onMicTap: () => _navigateToChat(),
                      onSend: _handleChatSubmit,
                    ),
                    const SizedBox(height: 12),

                    // Recent Chats Section (Screen 1)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            'Recent Chats',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AiAgentTheme.cleanText(
                              context,
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        InkWell(
                          onTap: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const ChatHistoryScreen(),
                              ),
                            );
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'View All',
                                  style: AiAgentTheme.cleanText(
                                    context,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: AiAgentTheme.primaryActionGreen(
                                        context),
                                  ),
                                ),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  size: 16,
                                  color:
                                      AiAgentTheme.primaryActionGreen(context),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    if (recentChats.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AiAgentTheme.cardSurface(context),
                          borderRadius: BorderRadius.circular(14),
                          border:
                              Border.all(color: AiAgentTheme.border(context)),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.forum_outlined,
                              color: AiAgentTheme.primaryActionGreen(context),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'No recent chats yet. Tap Start New Chat to begin.',
                                style: AiAgentTheme.cleanText(
                                  context,
                                  fontSize: 12.5,
                                  color: AiAgentTheme.secondaryText(context),
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      ...recentChats.map(
                        (conv) => Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          decoration: BoxDecoration(
                            color: AiAgentTheme.cardSurface(context),
                            borderRadius: BorderRadius.circular(14),
                            border:
                                Border.all(color: AiAgentTheme.border(context)),
                            boxShadow: AiAgentTheme.softShadow(context),
                          ),
                          child: Material(
                            type: MaterialType.transparency,
                            child: ListTile(
                            onTap: () async {
                              await aiProvider.selectConversation(conv.id);
                              if (!context.mounted) return;
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => const AiChatScreen(),
                                ),
                              );
                            },
                            leading: Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: Theme.of(context).brightness ==
                                        Brightness.dark
                                    ? AiAgentTheme.chipBgDark
                                    : AiAgentTheme.chipBgLight,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(
                                Icons.chat_bubble_outline_rounded,
                                size: 18,
                                color: AiAgentTheme.primaryActionGreen(context),
                              ),
                            ),
                            title: Text(
                              conv.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AiAgentTheme.cleanText(
                                context,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            subtitle: Text(
                              DateFormatter.getRelativeTime(conv.updatedAt),
                              style: AiAgentTheme.cleanText(
                                context,
                                fontSize: 11.5,
                                color: AiAgentTheme.secondaryText(context),
                              ),
                            ),
                            trailing: const Icon(
                              Icons.more_vert_rounded,
                              size: 18,
                            ),
                          ),
                          ),
                        ),
                      ),

                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: () {
                              aiProvider.startNewConversation();
                              _navigateToChat();
                            },
                            style: ElevatedButton.styleFrom(
                              backgroundColor:
                                  AiAgentTheme.primaryActionGreen(context),
                              foregroundColor: Colors.white,
                              minimumSize: Size.zero,
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            icon: const Icon(Icons.add_comment_outlined,
                                size: 18),
                            label: const Text(
                              'Start New Chat',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) =>
                                    const AiImageGenerationScreen(),
                              ),
                            );
                          },
                          style: OutlinedButton.styleFrom(
                            minimumSize: Size.zero,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          icon: const Icon(Icons.image_outlined, size: 18),
                          label: const Text('Generate'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Quick Prompt Suggestions
                    AiQuickSuggestions(
                      onSummarize: _navigateToSummarize,
                      onTranslateTamil: _navigateToTranslate,
                      onExplainTopic: () => _navigateToChat(
                        'Please explain the core concepts of this document clearly.',
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Section Title: Quick-access Tools
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            'Quick-Access Tools',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: AiAgentTheme.primaryText(context),
                              letterSpacing: -0.3,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: AiAgentTheme.lightGreen,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Text(
                            '6 TOOLS',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: AiAgentTheme.primaryGreen,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    // 3-Column Tool Grid
                    GridView.count(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      crossAxisCount: 3,
                      mainAxisSpacing: 8,
                      crossAxisSpacing: 8,
                      childAspectRatio: 0.94,
                      children: [
                        AiToolGridCard(
                          title: 'Convert PDF',
                          icon: Icons.transform_rounded,
                          accentColor: AiAgentTheme.primaryGreenColor(context),
                          onTap: _navigateToConvertPdf,
                        ),
                        AiToolGridCard(
                          title: 'Merge PDFs',
                          icon: Icons.call_merge_rounded,
                          accentColor: AiAgentTheme.primaryGreenColor(context),
                          onTap: _navigateToMergePdfs,
                        ),
                        AiToolGridCard(
                          title: 'Compress PDF',
                          icon: Icons.compress_rounded,
                          accentColor: AiAgentTheme.primaryGreenColor(context),
                          onTap: _navigateToCompressPdf,
                        ),
                        AiToolGridCard(
                          title: 'OCR & Extract',
                          icon: Icons.document_scanner_rounded,
                          accentColor: AiAgentTheme.primaryGreenColor(context),
                          onTap: _navigateToOcrExtract,
                        ),
                        AiToolGridCard(
                          title: 'Translate',
                          icon: Icons.translate_rounded,
                          accentColor: AiAgentTheme.primaryGreenColor(context),
                          onTap: _navigateToTranslate,
                        ),
                        AiToolGridCard(
                          title: 'PDF Security',
                          icon: Icons.security_rounded,
                          accentColor: AiAgentTheme.primaryGreenColor(context),
                          onTap: _navigateToPdfSecurity,
                        ),
                      ],
                    ),

                    const SizedBox(height: 12),

                    // All 74 Tools Integration Banner Shortcut
                    AllToolsBannerCard(
                      toolCount: 74,
                      onTap: _navigateToAllTools,
                    ),

                    const SizedBox(height: 16),
                  ],
                ),
              ),
            ),
    );
  }
}

class _DashboardFeatureCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _DashboardFeatureCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AiAgentTheme.cardSurface(context),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AiAgentTheme.border(context)),
          boxShadow: AiAgentTheme.softShadow(context),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: isDark ? AiAgentTheme.chipBgDark : AiAgentTheme.chipBgLight,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(
                    icon,
                    size: 18,
                    color: AiAgentTheme.primaryActionGreen(context),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AiAgentTheme.cleanText(
                      context,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      height: 1.15,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AiAgentTheme.cleanText(
                context,
                fontSize: 11,
                color: AiAgentTheme.secondaryText(context),
                height: 1.25,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DashboardBottomNav extends StatelessWidget {
  final VoidCallback onHome;
  final VoidCallback onTools;
  final VoidCallback onChatbot;
  final VoidCallback onHistory;
  final VoidCallback onSettings;

  const _DashboardBottomNav({
    required this.onHome,
    required this.onTools,
    required this.onChatbot,
    required this.onHistory,
    required this.onSettings,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: isDark ? AiAgentTheme.cardSurfaceDark : Colors.white,
        border: Border(
          top: BorderSide(color: AiAgentTheme.border(context)),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          child: Row(
            children: [
              Expanded(
                child: _NavItem(
                  icon: Icons.home_outlined,
                  label: 'Home',
                  onTap: onHome,
                ),
              ),
              Expanded(
                child: _NavItem(
                  icon: Icons.build_outlined,
                  label: 'Tools',
                  onTap: onTools,
                ),
              ),
              Expanded(
                child: _NavItem(
                  icon: Icons.smart_toy_outlined,
                  label: 'AI Chat',
                  isActive: true,
                  onTap: onChatbot,
                ),
              ),
              Expanded(
                child: _NavItem(
                  icon: Icons.history_rounded,
                  label: 'History',
                  onTap: onHistory,
                ),
              ),
              Expanded(
                child: _NavItem(
                  icon: Icons.settings_outlined,
                  label: 'Settings',
                  onTap: onSettings,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isActive;
  final VoidCallback onTap;

  const _NavItem({
    required this.icon,
    required this.label,
    this.isActive = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = isActive
        ? AiAgentTheme.primaryActionGreen(context)
        : AiAgentTheme.secondaryText(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: AiAgentTheme.cleanText(
                  context,
                  fontSize: 10.5,
                  fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
