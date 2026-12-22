import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/file_type_registry.dart';
import '../../../core/theme/ai_agent_theme.dart';
import '../../../core/utils/date_formatter.dart';
import '../../documents/providers/document_provider.dart';
import '../../notifications/widgets/notifications_sheet.dart';
import '../../pdf_intelligence/screens/ai_document_history_screen.dart';
import '../../pdf_tools/screens/pdf_forms_screen.dart';
import '../../pdf_tools/screens/pdf_reader_screen.dart';
import '../../pdf_tools/widgets/local_vault_pdf_picker_modal.dart';
import '../models/assistant_usage_model.dart';
import '../providers/ai_assistant_provider.dart';
import '../services/text_to_speech_service.dart';
import '../widgets/attached_document_card.dart';
import '../widgets/chat_bubble.dart';
import '../../auth/providers/auth_provider.dart';
import '../../legal/widgets/cloud_ai_consent_dialog.dart';
import 'ai_image_generation_screen.dart';
import 'chat_history_screen.dart';
import 'chatbot_settings_screen.dart';
import 'image_history_screen.dart';
import 'image_upload_chooser_screen.dart';
import 'saved_prompts_screen.dart';

class AiChatScreen extends StatefulWidget {
  final String? initialDocumentId;
  final String? initialDocumentTitle;
  final bool initialIsLocal;
  final String? initialLocalPath;
  final String? initialPrompt;

  const AiChatScreen({
    super.key,
    this.initialDocumentId,
    this.initialDocumentTitle,
    this.initialIsLocal = false,
    this.initialLocalPath,
    this.initialPrompt,
  });

  @override
  State<AiChatScreen> createState() => _AiChatScreenState();
}

class _AiChatScreenState extends State<AiChatScreen>
    with SingleTickerProviderStateMixin {
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  bool _initialized = false;
  bool _isCheckingConsent = false;

  // Voice recording state
  bool _isRecording = false;
  int _recordingSeconds = 0;
  Timer? _recordingTimer;
  int _lastRecognizedVoiceDuration = 0;
  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _pulseAnimation = Tween<double>(begin: 0.85, end: 1.15).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initialize();
    });
  }

  @override
  void dispose() {
    TextToSpeechService().stop();
    _recordingTimer?.cancel();
    _pulseController.dispose();
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _initialize() {
    if (_initialized) return;
    _initialized = true;

    final provider = context.read<AiAssistantProvider>();
    provider.loadConversations();
    provider.loadUsage();

    if (widget.initialDocumentTitle != null) {
      provider.startNewConversation(
        documentId: widget.initialDocumentId,
        documentTitle: widget.initialDocumentTitle,
        isLocal: widget.initialIsLocal,
        localPath: widget.initialLocalPath,
      );
    }

    if (widget.initialPrompt != null &&
        widget.initialPrompt!.trim().isNotEmpty) {
      _inputController.text = widget.initialPrompt!.trim();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _handleSendMessage();
        }
      });
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _handleSendMessage() async {
    final text = _inputController.text.trim();
    if (text.isEmpty || _isCheckingConsent) return;

    final provider = context.read<AiAssistantProvider>();

    // Zero cloud consent required for local Ollama or local PDF tools;
    // only require Cloud AI consent when the request transmits data to Cloud AI.
    if (provider.requiresCloudAiConsentForPrompt(text)) {
      _isCheckingConsent = true;
      try {
        final auth = context.read<AuthProvider>();
        final hasValidConsent = await auth.ensureConsentStateLoaded();
        if (!mounted) return;
        if (!hasValidConsent) {
          final consented = await CloudAiConsentDialog.show(context);
          if (!mounted) return;
          if (consented) {
            final updated = await auth.updateCloudAiConsent(true);
            if (!mounted) return;
            if (!updated && auth.currentUser?.cloudAiConsent != true) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    auth.errorMessage ??
                        'Unable to enable Cloud AI consent. Please sign in and try again.',
                  ),
                  backgroundColor: AppColors.error,
                  behavior: SnackBarBehavior.floating,
                ),
              );
              return;
            }
          } else {
            return;
          }
        }
      } finally {
        _isCheckingConsent = false;
      }
    }

    final duration = _lastRecognizedVoiceDuration;
    _lastRecognizedVoiceDuration = 0;
    _inputController.clear();

    provider
        .sendMessage(
          text,
          voiceDurationSeconds: duration > 0 ? duration : null,
          inputType: duration > 0 ? 'voice' : 'text',
        )
        .then((_) {
          _scrollToBottom();
        });
  }

  // ==================== VOICE RECOGNITION ====================

  Future<void> _startRecording() async {
    final provider = context.read<AiAssistantProvider>();

    if (provider.isVoiceLimitReached) {
      _showVoiceLimitDialog();
      return;
    }

    setState(() {
      _recordingSeconds = 0;
      _isRecording = true;
    });
    _pulseController.repeat(reverse: true);

    _recordingTimer?.cancel();
    _recordingTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted) {
        setState(() {
          _recordingSeconds++;
        });
      }
    });

    final success = await provider.startVoiceRecording(
      onResult: (words, isFinal) {
        if (mounted) {
          setState(() {
            _inputController.text = words;
            _inputController.selection = TextSelection.fromPosition(
              TextPosition(offset: _inputController.text.length),
            );
          });
        }
      },
      onError: (errMsg) {
        _stopRecordingTimer();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(errMsg),
              backgroundColor: AppColors.error,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      },
    );

    if (!success) {
      _stopRecordingTimer();
    }
  }

  Future<void> _stopRecording() async {
    _stopRecordingTimer();
    final provider = context.read<AiAssistantProvider>();
    final duration = await provider.stopVoiceRecording();
    setState(() {
      _lastRecognizedVoiceDuration = duration;
      _isRecording = false;
    });
  }

  Future<void> _cancelRecording() async {
    _stopRecordingTimer();
    final provider = context.read<AiAssistantProvider>();
    await provider.cancelVoiceRecording();
    setState(() {
      _isRecording = false;
      _recordingSeconds = 0;
      _lastRecognizedVoiceDuration = 0;
      _inputController.clear();
    });
  }

  void _stopRecordingTimer() {
    _pulseController.stop();
    _recordingTimer?.cancel();
    _recordingTimer = null;
    if (mounted) {
      setState(() {
        _isRecording = false;
      });
    }
  }

  void _showVoiceLimitDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.mic_off_rounded, color: Color(0xFFF59E0B)),
            SizedBox(width: 8),
            Text('Daily Voice Limit Reached', style: TextStyle(fontSize: 16)),
          ],
        ),
        content: const Text(
          'You have reached your daily limit of 5 minutes for voice input on the Free plan. Upgrade to Vertex Pro to unlock 60 minutes of voice recognition per day.',
          style: TextStyle(fontSize: 13, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text(
              'Cancel',
              style: TextStyle(color: AppColors.textMuted),
            ),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              _navigateToUpgrade();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            child: const Text(
              'Upgrade to Pro (₹49/mo)',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _navigateToUpgrade() {
    Navigator.of(context).pushNamed('/subscription/upgrade').then((_) {
      if (mounted) {
        context.read<AiAssistantProvider>().loadUsage();
      }
    });
  }

  void _showUsageBottomSheet(BuildContext context, AssistantUsageModel? usage) {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surfaceColor(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        final provider = context.read<AiAssistantProvider>();
        final isPro = usage?.isPro ?? false;
        final msgsLimit = provider.dailyMessageLimit;
        final msgsRemaining = provider.remainingQuota;
        final msgsUsed = (msgsLimit - msgsRemaining).clamp(0, msgsLimit);
        final voiceUsed = usage?.voiceMinutesUsed ?? 0.0;
        final voiceLimit = usage?.dailyVoiceMinutes ?? 5.0;
        final voiceRemaining = usage?.voiceMinutesRemaining ?? 5.0;

        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'AI Assistant Entitlements',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: AppColors.primary,
                        ),
                      ),
                      const Text(
                        'Active: VertexAI',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: isPro
                          ? const Color(0xFFFEF3C7)
                          : AppColors.royalBlueSoft,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isPro
                            ? const Color(0xFFF59E0B)
                            : AppColors.border,
                      ),
                    ),
                    child: Text(
                      isPro ? 'PRO TIER' : 'FREE TIER',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: isPro
                            ? const Color(0xFFB45309)
                            : AppColors.primary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // Messages Quota Progress
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'VertexAI Messages (Daily)',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  Text(
                    '$msgsUsed / $msgsLimit ($msgsRemaining left)',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              LinearProgressIndicator(
                value: msgsLimit > 0
                    ? (msgsUsed / msgsLimit).clamp(0.0, 1.0)
                    : 0,
                backgroundColor: AppColors.surfaceMuted,
                color: msgsRemaining <= 2 ? AppColors.error : AppColors.primary,
                minHeight: 6,
                borderRadius: BorderRadius.circular(3),
              ),
              const SizedBox(height: 16),

              // Voice Quota Progress
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Voice Recognition (Daily)',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  Text(
                    '${voiceUsed.toStringAsFixed(1)} / ${voiceLimit.toInt()} min (${voiceRemaining.toStringAsFixed(1)} min left)',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              LinearProgressIndicator(
                value: voiceLimit > 0
                    ? (voiceUsed / voiceLimit).clamp(0.0, 1.0)
                    : 0,
                backgroundColor: AppColors.surfaceMuted,
                color: voiceRemaining <= 1.0
                    ? AppColors.error
                    : const Color(0xFF10B981),
                minHeight: 6,
                borderRadius: BorderRadius.circular(3),
              ),
              const SizedBox(height: 16),

              // Reset Notice
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.surfaceMuted,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: const Row(
                  children: [
                    Icon(
                      Icons.schedule_rounded,
                      size: 16,
                      color: AppColors.textSecondary,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Daily limits reset automatically at midnight UTC (5:30 AM IST).',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              if (!isPro)
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: ElevatedButton.icon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      _navigateToUpgrade();
                    },
                    icon: const Icon(
                      Icons.workspace_premium_rounded,
                      color: Colors.white,
                      size: 18,
                    ),
                    label: const Text(
                      'Upgrade to Vertex Pro (₹49/month)',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  void _showModelSelector(BuildContext context) {
    final provider = context.read<AiAssistantProvider>();
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surfaceColor(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: AppColors.border,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'VertexAI Engine',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: AppColors.primary,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: provider.isAiOnline
                                ? const Color(0xFFDCFCE7)
                                : const Color(0xFFFEF3C7),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: provider.isAiOnline
                                  ? const Color(0xFF86EFAC)
                                  : const Color(0xFFFCD34D),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: provider.isAiOnline
                                      ? const Color(0xFF16A34A)
                                      : const Color(0xFFD97706),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                provider.isAiOnline ? 'VertexAI Online' : 'VertexAI Offline',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: provider.isAiOnline
                                      ? const Color(0xFF15803D)
                                      : const Color(0xFFB45309),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    _buildModelOptionTile(
                      ctx,
                      provider: provider,
                      type: AiProviderType.gemini,
                      title: 'VertexAI',
                      subtitle: 'Intelligent document analysis, Q&A, and automated conversions',
                      icon: Icons.auto_awesome,
                      iconColor: AiAgentTheme.primaryGreen,
                      isOnline: provider.isAiOnline,
                    ),

                    const SizedBox(height: 12),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildModelOptionTile(
    BuildContext ctx, {
    required AiAssistantProvider provider,
    required AiProviderType type,
    required String title,
    required String subtitle,
    required IconData icon,
    required Color iconColor,
    bool? isOnline,
  }) {
    final isSelected = provider.selectedProvider == type;
    return InkWell(
      onTap: () {
        provider.setSelectedProvider(type);
        Navigator.of(ctx).pop();
      },
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.royalBlueSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: isSelected ? Border.all(color: AppColors.border) : null,
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, size: 20, color: iconColor),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      if (isOnline != null) ...[
                        const SizedBox(width: 6),
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: isOnline ? const Color(0xFF16A34A) : const Color(0xFFD97706),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
            if (isSelected)
              const Icon(Icons.check_circle_rounded, color: AppColors.primary, size: 20),
          ],
        ),
      ),
    );
  }

  void _showLanguageSelector(BuildContext context) {
    final provider = context.read<AiAssistantProvider>();
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surfaceColor(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Select Speech Language',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppColors.primary,
              ),
            ),
            const SizedBox(height: 12),
            _buildLocaleOption('en_US', 'English (United States)', provider),
            _buildLocaleOption('en_IN', 'English (India)', provider),
            _buildLocaleOption('ta_IN', 'Tamil - தமிழ் (India)', provider),
          ],
        ),
      ),
    );
  }

  Widget _buildLocaleOption(
    String localeId,
    String label,
    AiAssistantProvider provider,
  ) {
    final isSelected = provider.selectedLocale == localeId;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        label,
        style: TextStyle(
          fontSize: 14,
          fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
          color: isSelected ? AppColors.primary : AppColors.textPrimary,
        ),
      ),
      trailing: isSelected
          ? const Icon(Icons.check_circle_rounded, color: AppColors.primary)
          : null,
      onTap: () {
        provider.setLocale(localeId);
        Navigator.of(context).pop();
      },
    );
  }

  void _showAttachmentPicker(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surfaceColor(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: AppColors.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const Text(
                'Attach Document for AI Processing',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: AppColors.primary,
                ),
              ),
              const SizedBox(height: 16),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AiAgentTheme.chipBgLight,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.cloud_outlined,
                    color: AiAgentTheme.actionGreen,
                  ),
                ),
                title: const Text(
                  'From Cloud Vault',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: const Text(
                  'Select existing indexed document in Cloud Vault',
                  style: TextStyle(fontSize: 12),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _pickFromCloudVault(context);
                },
              ),
              const Divider(height: 1),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AiAgentTheme.chipBgLight,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.shield_outlined,
                    color: AiAgentTheme.actionGreen,
                  ),
                ),
                title: const Text(
                  'From Local Vault',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: const Text(
                  'Select device-only encrypted document (Index on demand)',
                  style: TextStyle(fontSize: 12),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _pickFromLocalVault(context);
                },
              ),
              const Divider(height: 1),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.upload_file_rounded,
                    color: Color(0xFF10B981),
                  ),
                ),
                title: const Text(
                  'Pick from Device Storage',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: const Text(
                  'Browse device files and attach',
                  style: TextStyle(fontSize: 12),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _pickFromDeviceStorage(context);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickFromCloudVault(BuildContext context) async {
    final docProvider = context.read<DocumentProvider>();
    await docProvider.loadDocuments();

    if (!context.mounted) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surfaceColor(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          maxChildSize: 0.9,
          builder: (_, scrollController) {
            final docs = docProvider.documents;
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.cloud_done_rounded,
                        color: AiAgentTheme.actionGreen,
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        'Select Cloud Document',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => Navigator.of(ctx).pop(),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: docs.isEmpty
                      ? const Center(child: Text('No cloud documents found.'))
                      : ListView.builder(
                          controller: scrollController,
                          itemCount: docs.length,
                          itemBuilder: (c, i) {
                            final doc = docs[i];
                            return ListTile(
                              leading: const Icon(
                                Icons.picture_as_pdf_rounded,
                                color: AppColors.primary,
                              ),
                              title: Text(
                                doc.title,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                '${doc.formattedSize} • Uploaded ${doc.formattedDate}',
                                style: const TextStyle(fontSize: 11),
                              ),
                              onTap: () {
                                Navigator.of(ctx).pop();
                                final provider = context.read<AiAssistantProvider>();
                                provider.attachDocument(
                                  title: doc.title,
                                  id: doc.id,
                                  isLocal: false,
                                  sizeBytes: doc.fileSizeBytes,
                                  mimeType: doc.mimeType,
                                  append: provider.pendingToolRequiresMultipleFiles,
                                );
                              },
                            );
                          },
                        ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _pickFromLocalVault(BuildContext context) async {
    final selectedDocs = await LocalVaultPdfPickerModal.show(
      context,
      allowAllSupportedFiles: true,
    );
    if (selectedDocs != null && selectedDocs.isNotEmpty && context.mounted) {
      final provider = context.read<AiAssistantProvider>();
      final mapped = selectedDocs
          .map(
            (doc) => <String, dynamic>{
              'title': doc.fileName.isNotEmpty ? doc.fileName : doc.title,
              'id': doc.id.isNotEmpty ? doc.id : null,
              'isLocal': true,
              'localPath': doc.storagePath,
              'sizeBytes': doc.fileSizeBytes,
              'mimeType': doc.mimeType,
            },
          )
          .toList();
      provider.attachMultipleDocuments(
        mapped,
        replace: !provider.pendingToolRequiresMultipleFiles,
      );
      if (context.mounted) {
        final label = selectedDocs.length == 1
            ? 'Attached "${selectedDocs.first.title}".'
            : 'Attached ${selectedDocs.length} documents.';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(label, style: const TextStyle(fontSize: 13)),
            backgroundColor: AiAgentTheme.primaryGreen,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _pickFromDeviceStorage(BuildContext context) async {
    try {
      // Use FileType.any so Android DocumentsUI never greys out .zip, .odt, .ods, .odp
      // due to OEM MimeTypeMap gaps; validate extension cleanly below.
      final files = await FilePicker.pickFiles(
        type: FileType.any,
      );

      const allowedExts = {
        'pdf', 'doc', 'docx', 'xlsx', 'xls', 'pptx', 'ppt',
        'jpg', 'jpeg', 'png', 'webp', 'txt', 'csv', 'epub',
        'zip', 'odt', 'ods', 'odp', 'rtf', 'html', 'htm',
        'pages', 'hwp', 'hwpx', 'md',
      };

      final picked = <Map<String, dynamic>>[];
      final rejected = <String>[];
      for (final f in files) {
        final resolvedPath = f.path;
        if (resolvedPath != null && resolvedPath.isNotEmpty) {
          final file = File(resolvedPath);
          if (file.existsSync()) {
          final len = await file.length();
          if (len > 0) {
            String ext = '';
            if (f.extension != null && f.extension!.trim().isNotEmpty) {
              ext = f.extension!.trim().toLowerCase();
            } else if (f.name.contains('.')) {
              ext = f.name.split('.').last.toLowerCase();
            } else if (resolvedPath.contains('.')) {
              ext = resolvedPath.split('.').last.toLowerCase();
            }
            if (!allowedExts.contains(ext)) {
              final detectedExt = await FileTypeRegistry.detectExtensionFromFile(file);
              if (detectedExt != null && allowedExts.contains(detectedExt)) {
                ext = detectedExt;
              }
            }
            if (!allowedExts.contains(ext)) {
              rejected.add(f.name);
              continue;
            }
            final effectiveName = f.name.toLowerCase().endsWith('.$ext')
                ? f.name
                : '${f.name}.$ext';
            final mime = FileTypeRegistry.getMimeType(effectiveName);
            picked.add({
              'title': effectiveName,
              'isLocal': true,
              'localPath': resolvedPath,
              'sizeBytes': len,
              'mimeType': mime,
            });
          }
        }
        }
      }

      if (rejected.isNotEmpty && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Unsupported file type skipped: ${rejected.join(", ")}'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }

      if (picked.isNotEmpty && context.mounted) {
        final provider = context.read<AiAssistantProvider>();
        provider.attachMultipleDocuments(
          picked,
          replace: !provider.pendingToolRequiresMultipleFiles,
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not access device file: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  void _handleWorkspaceLaunch(Map<String, dynamic> launch) {
    final toolId = launch['toolId']?.toString() ?? '';
    if (toolId == 'ai_document_history') {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => const AiDocumentHistoryScreen(),
        ),
      );
    } else if (toolId == 'pdf_forms') {
      final path = launch['filePath']?.toString();
      final name = launch['fileName']?.toString();
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PdfFormsScreen(
            initialFile: path != null && path.isNotEmpty ? File(path) : null,
            initialFileName: name,
          ),
        ),
      );
    } else if (toolId == 'pdf_reader') {
      final path = launch['filePath']?.toString();
      final name = launch['fileName']?.toString();
      if (path != null && path.isNotEmpty) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => PdfReaderScreen(
              initialFile: File(path),
              initialFileName: name,
            ),
          ),
        );
      }
    }
  }

  void _showConversationHistory(BuildContext context) {
    final provider = context.read<AiAssistantProvider>();
    provider.loadConversations();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surfaceColor(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.65,
          maxChildSize: 0.9,
          builder: (_, scrollController) {
            return Consumer<AiAssistantProvider>(
              builder: (_, activeProvider, __) {
                final convs = activeProvider.conversations;
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.history_rounded,
                            color: AppColors.primary,
                          ),
                          const SizedBox(width: 8),
                          const Text(
                            'Past Conversations',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: AppColors.primary,
                            ),
                          ),
                          const Spacer(),
                          IconButton(
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () => Navigator.of(ctx).pop(),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: activeProvider.isLoading && convs.isEmpty
                          ? const Center(child: CircularProgressIndicator())
                          : activeProvider.errorMessage != null && convs.isEmpty
                              ? Center(
                                  child: Padding(
                                    padding: const EdgeInsets.all(24),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.error_outline_rounded,
                                          color: AppColors.error,
                                          size: 32,
                                        ),
                                        const SizedBox(height: 8),
                                        Text(
                                          activeProvider.errorMessage!,
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(
                                            color: AppColors.textMuted,
                                          ),
                                        ),
                                        const SizedBox(height: 12),
                                        TextButton.icon(
                                          onPressed: () =>
                                              activeProvider.loadConversations(),
                                          icon: const Icon(Icons.refresh_rounded),
                                          label: const Text('Retry'),
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                              : convs.isEmpty
                                  ? const Center(
                                      child: Text(
                                        'No conversation history yet.',
                                        style: TextStyle(
                                          color: AppColors.textMuted,
                                        ),
                                      ),
                                    )
                                  : ListView.builder(
                                      controller: scrollController,
                                      itemCount: convs.length,
                                      itemBuilder: (c, idx) {
                                        final conv = convs[idx];
                                        final isCurrent =
                                            activeProvider.currentConversation?.id ==
                                                conv.id;
                                        final msgCount = conv.messageCount > 0
                                            ? conv.messageCount
                                            : conv.messages.length;
                                        return ListTile(
                                          selected: isCurrent,
                                          selectedTileColor:
                                              AppColors.royalBlueSoft,
                                          leading: Icon(
                                            isCurrent
                                                ? Icons.chat_bubble_rounded
                                                : Icons.chat_bubble_outline_rounded,
                                            color: isCurrent
                                                ? AppColors.primary
                                                : AppColors.textSecondary,
                                          ),
                                          title: Text(
                                            conv.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontWeight: isCurrent
                                                  ? FontWeight.w700
                                                  : FontWeight.w500,
                                            ),
                                          ),
                                          subtitle: Text(
                                            msgCount > 0
                                                ? '${DateFormatter.formatShortDate(conv.updatedAt)} • $msgCount messages'
                                                : DateFormatter.formatShortDate(
                                                    conv.updatedAt,
                                                  ),
                                            style: const TextStyle(fontSize: 11),
                                          ),
                                          trailing: IconButton(
                                            icon: const Icon(
                                              Icons.delete_outline_rounded,
                                              size: 18,
                                              color: AppColors.textMuted,
                                            ),
                                            onPressed: () {
                                              activeProvider.deleteConversation(
                                                conv.id,
                                              );
                                            },
                                          ),
                                          onTap: () {
                                            Navigator.of(ctx).pop();
                                            activeProvider.selectConversation(
                                              conv.id,
                                            );
                                          },
                                        );
                                      },
                                    ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  // ==================== BUILD UI ====================

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AiAssistantProvider>();
    final pendingLaunch = provider.pendingWorkspaceLaunch;
    if (pendingLaunch != null) {
      provider.consumePendingWorkspaceLaunch();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _handleWorkspaceLaunch(pendingLaunch);
      });
    }
    final usage = provider.usage;
    final isPro = usage?.isPro ?? false;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: isDark ? AiAgentTheme.backgroundDark : Colors.white,
      appBar: AppBar(
        backgroundColor: AiAgentTheme.appBarGreen(context),
        foregroundColor: Colors.white,
        elevation: 0,
        centerTitle: false,
        titleSpacing: 0,
        leadingWidth: 36,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_rounded,
            color: Colors.white,
          ),
          padding: EdgeInsets.zero,
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: InkWell(
          onTap: () => _showModelSelector(context),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                // VertexAI Avatar (hide at <350px to keep 320px AppBar spacious)
                if (MediaQuery.of(context).size.width >= 350) ...[
                  Container(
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
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'VertexAI',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                          letterSpacing: -0.2,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 1),
                      _buildConnectionStatus(provider),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          // Entitlement Badge
          InkWell(
            onTap: () => _showUsageBottomSheet(context, usage),
            borderRadius: BorderRadius.circular(10),
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 14, horizontal: 2),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: isPro
                    ? const Color(0xFFFEF3C7)
                    : Colors.white.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: isPro
                      ? const Color(0xFFF59E0B)
                      : Colors.white.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isPro ? Icons.star_rounded : Icons.bolt_rounded,
                    size: 11,
                    color: isPro ? const Color(0xFFB45309) : const Color(0xFF86EFAC),
                  ),
                  const SizedBox(width: 2),
                  Text(
                    MediaQuery.of(context).size.width < 350
                        ? '${provider.remainingQuota}/${provider.dailyMessageLimit}'
                        : '${provider.remainingQuota} / ${provider.dailyMessageLimit} left',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: isPro ? const Color(0xFFB45309) : Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (MediaQuery.of(context).size.width >= 350)
            IconButton(
              icon: const Icon(
                Icons.notifications_none_rounded,
                color: Colors.white,
                size: 20,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              visualDensity: VisualDensity.compact,
              tooltip: 'Notifications',
              onPressed: () => NotificationsSheet.show(context),
            ),
          if (MediaQuery.of(context).size.width >= 380)
            IconButton(
              icon: const Icon(
                Icons.history_rounded,
                color: Colors.white,
                size: 20,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              visualDensity: VisualDensity.compact,
              tooltip: 'Conversation History',
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const ChatHistoryScreen()),
                );
              },
            ),
          PopupMenuButton<String>(
            icon: const Icon(
              Icons.more_vert_rounded,
              color: Colors.white,
              size: 20,
            ),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 32),
            tooltip: 'More options',
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            color: isDark ? AiAgentTheme.darkSurface : Colors.white,
            onSelected: (value) {
              switch (value) {
                case 'new_chat':
                  provider.startNewConversation();
                  break;
                case 'saved_prompts':
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const SavedPromptsScreen(),
                    ),
                  );
                  break;
                case 'image_history':
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const ImageHistoryScreen(),
                    ),
                  );
                  break;
                case 'settings':
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const ChatbotSettingsScreen(),
                    ),
                  );
                  break;
                case 'model_select':
                  _showModelSelector(context);
                  break;
                case 'speech_lang':
                  _showLanguageSelector(context);
                  break;
                case 'clear_chat':
                  if (provider.currentConversation != null) {
                    provider.deleteConversation(provider.currentConversation!.id);
                  } else {
                    provider.startNewConversation();
                  }
                  break;
              }
            },
            itemBuilder: (ctx) => [
              PopupMenuItem(
                value: 'new_chat',
                child: Row(
                  children: [
                    Icon(Icons.add_comment_outlined, size: 18, color: isDark ? Colors.white : AiAgentTheme.black),
                    const SizedBox(width: 10),
                    Text(
                      'New Conversation',
                      style: TextStyle(fontSize: 13, color: isDark ? Colors.white : AiAgentTheme.black),
                    ),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'saved_prompts',
                child: Row(
                  children: [
                    Icon(Icons.bookmark_border_rounded, size: 18, color: isDark ? Colors.white : AiAgentTheme.black),
                    const SizedBox(width: 10),
                    Text(
                      'Saved Prompts',
                      style: TextStyle(fontSize: 13, color: isDark ? Colors.white : AiAgentTheme.black),
                    ),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'image_history',
                child: Row(
                  children: [
                    Icon(Icons.photo_library_outlined, size: 18, color: isDark ? Colors.white : AiAgentTheme.black),
                    const SizedBox(width: 10),
                    Text(
                      'Image History',
                      style: TextStyle(fontSize: 13, color: isDark ? Colors.white : AiAgentTheme.black),
                    ),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'settings',
                child: Row(
                  children: [
                    Icon(Icons.settings_outlined, size: 18, color: isDark ? Colors.white : AiAgentTheme.black),
                    const SizedBox(width: 10),
                    Text(
                      'Settings',
                      style: TextStyle(fontSize: 13, color: isDark ? Colors.white : AiAgentTheme.black),
                    ),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'model_select',
                child: Row(
                  children: [
                    Icon(Icons.tune_rounded, size: 18, color: isDark ? Colors.white : AiAgentTheme.black),
                    const SizedBox(width: 10),
                    Text(
                      'Select AI Model',
                      style: TextStyle(fontSize: 13, color: isDark ? Colors.white : AiAgentTheme.black),
                    ),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'speech_lang',
                child: Row(
                  children: [
                    Icon(Icons.language_rounded, size: 18, color: isDark ? Colors.white : AiAgentTheme.black),
                    const SizedBox(width: 10),
                    Text(
                      'Speech Language',
                      style: TextStyle(fontSize: 13, color: isDark ? Colors.white : AiAgentTheme.black),
                    ),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'clear_chat',
                child: const Row(
                  children: [
                    Icon(Icons.delete_outline_rounded, size: 18, color: Colors.redAccent),
                    SizedBox(width: 10),
                    Text('Clear Chat', style: TextStyle(fontSize: 13, color: Colors.redAccent)),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Quota Limit Warning Banner
            if (provider.isLimitReached)
              _buildQuotaExceededBanner(context, provider),

            // Error Banner
            if (provider.errorMessage != null)
              _buildErrorBanner(context, provider.errorMessage!),

            // Notice
            if (provider.pendingNotice != null)
              _buildPendingNoticeBanner(context, provider.pendingNotice!),

            // Chat Messages / Empty State
            Expanded(
              child: provider.isLoading && provider.currentConversation != null
                  ? const Center(
                      child: CircularProgressIndicator(
                        color: AiAgentTheme.primaryGreen,
                      ),
                    )
                  : provider.messages.isEmpty
                  ? _buildEmptyState(context)
                  : _buildMessageList(context, provider),
            ),

            // Sending Indicator
            if (provider.isSending) _buildTypingIndicator(),

            // Attached Document Preview (directly above message input, stays above keyboard)
            if (provider.hasAttachedDocument)
              if (provider.attachedFiles.length > 1)
                Container(
                  key: const Key('bottom_attached_document_card'),
                  constraints: const BoxConstraints(maxHeight: 140),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (int i = 0; i < provider.attachedFiles.length; i++)
                          AttachedDocumentCard(
                            key: ValueKey('attached_doc_${i}_${provider.attachedFiles[i]['title']}'),
                            title: provider.attachedFiles[i]['title']?.toString() ?? 'Document',
                            isLocal: provider.attachedFiles[i]['isLocal'] == true,
                            sizeBytes: provider.attachedFiles[i]['sizeBytes'] as int?,
                            onDetach: () => provider.detachDocument(i),
                          ),
                      ],
                    ),
                  ),
                )
              else
                AttachedDocumentCard(
                  key: const Key('bottom_attached_document_card'),
                  title: provider.attachedDocumentTitle!,
                  isLocal: provider.attachedDocumentIsLocal,
                  sizeBytes: provider.attachedDocumentSizeBytes,
                  onDetach: () => provider.detachDocument(),
                ),

            // Bottom Input Row
            _buildInputRow(context, provider),
          ],
        ),
      ),
    );
  }

  Widget _buildQuotaExceededBanner(
    BuildContext context,
    AiAssistantProvider provider,
  ) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFFDE68A)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            size: 20,
            color: Color(0xFFD97706),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Daily AI Quota Reached',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF92400E),
                  ),
                ),
                Text(
                  'You used all ${provider.usage?.dailyMessageLimit ?? 20} messages today. '
                  '${provider.usage != null ? 'Resets at ${TimeOfDay.fromDateTime(provider.usage!.resetAt.toLocal()).format(context)}. ' : ''}'
                  'Upgrade to Vertex Pro for 200/day.',
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF78350F),
                  ),
                ),
              ],
            ),
          ),
          ElevatedButton(
            onPressed: _navigateToUpgrade,
            style: ElevatedButton.styleFrom(
              backgroundColor: AiAgentTheme.actionGreen,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            child: const Text(
              'Upgrade',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(BuildContext context, String message) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.errorSoft,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.error.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.error_outline_rounded,
            size: 18,
            color: AppColors.error,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.error,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          IconButton(
            icon: const Icon(
              Icons.close_rounded,
              size: 16,
              color: AppColors.error,
            ),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            onPressed: () => context.read<AiAssistantProvider>().clearError(),
          ),
        ],
      ),
    );
  }

  Widget _buildPendingNoticeBanner(BuildContext context, String notice) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AiAgentTheme.chipBgLight,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: AiAgentTheme.actionGreen.withValues(alpha: 0.3),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.info_outline_rounded,
            size: 18,
            color: AiAgentTheme.actionGreen,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Recommendation Engine Notice',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  notice,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textPrimary,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(
              Icons.close_rounded,
              size: 16,
              color: AiAgentTheme.actionGreen,
            ),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            onPressed: () =>
                context.read<AiAssistantProvider>().clearPendingNotice(),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox(height: 16),
          SizedBox(
            width: 96,
            height: 82,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned(
                  left: 10,
                  top: 10,
                  child: Icon(
                    Icons.chat_bubble_outline_rounded,
                    size: 54,
                    color: AiAgentTheme.primaryActionGreen(context),
                  ),
                ),
                Positioned(
                  right: 12,
                  bottom: 6,
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: isDark ? AiAgentTheme.backgroundDark : Colors.white,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 38,
                      color: AiAgentTheme.primaryActionGreen(context),
                    ),
                  ),
                ),
                Positioned(
                  right: 6,
                  top: 4,
                  child: Icon(
                    Icons.auto_awesome,
                    size: 20,
                    color: AiAgentTheme.primaryActionGreen(context),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Start a new conversation',
            textAlign: TextAlign.center,
            style: AiAgentTheme.cleanText(
              context,
              fontSize: 19,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              'Ask a question, upload a document or image, or use any of the 74+ tools with AI.',
              textAlign: TextAlign.center,
              style: AiAgentTheme.cleanText(
                context,
                fontSize: 13,
                color: AiAgentTheme.secondaryText(context),
                height: 1.4,
              ),
            ),
          ),
          const SizedBox(height: 20),

          // Screen 2 – 2x2 Quick Start Action Buttons
          GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 2.75,
            children: [
              _buildEmptyActionPill(
                icon: Icons.chat_bubble_outline_rounded,
                label: 'Ask Anything',
                onTap: () {
                  _inputController.text = 'Explain what is a PDF and its main uses?';
                  _handleSendMessage();
                },
              ),
              _buildEmptyActionPill(
                icon: Icons.upload_file_outlined,
                label: 'Upload Document',
                onTap: () => _showAttachmentPicker(context),
              ),
              _buildEmptyActionPill(
                icon: Icons.image_outlined,
                label: 'Upload Image',
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const ImageUploadChooserScreen(),
                    ),
                  );
                },
              ),
              _buildEmptyActionPill(
                icon: Icons.auto_awesome_outlined,
                label: 'Generate Image',
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const AiImageGenerationScreen(),
                    ),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 20),

          // Starter Prompts
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Sample Inquiries',
              style: AiAgentTheme.cleanText(
                context,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 10),
          _buildPromptChip(
            'Summarize the primary takeaways from this document',
            isDark: isDark,
          ),
          _buildPromptChip(
            'What are the key financial numbers and tables?',
            isDark: isDark,
          ),
          _buildPromptChip(
            'Translate this document into Tamil (தமிழ் மொழியாக்கம்)',
            isDark: isDark,
          ),
          _buildPromptChip(
            'Identify all deadlines, dates, and action items',
            isDark: isDark,
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyActionPill({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        backgroundColor: AiAgentTheme.cardSurface(context),
        side: BorderSide(color: AiAgentTheme.border(context)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      ),
      child: Row(
        children: [
          Icon(
            icon,
            size: 16,
            color: AiAgentTheme.primaryActionGreen(context),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AiAgentTheme.cleanText(
                context,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPromptChip(String text, {bool isDark = false}) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          backgroundColor: isDark ? AiAgentTheme.darkSurface : Colors.white,
          side: BorderSide(
            color: isDark
                ? AiAgentTheme.deepGreen
                : AiAgentTheme.primaryGreen.withValues(alpha: 0.25),
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        onPressed: () {
          _inputController.text = text;
          _handleSendMessage();
        },
        child: Row(
          children: [
            Icon(
              Icons.chat_bubble_outline_rounded,
              size: 16,
              color: isDark ? AiAgentTheme.neonGreen : AiAgentTheme.primaryGreen,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  fontSize: 12.5,
                  color: isDark ? Colors.white : AppColors.textPrimary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildConnectionStatus(AiAssistantProvider provider) {
    Color dotColor;
    String statusText;

    if (provider.isLoading) {
      dotColor = const Color(0xFFFDE047);
      statusText = 'Connecting...';
    } else if (provider.isAiOnline) {
      dotColor = const Color(0xFF4ADE80);
      statusText = 'Online';
    } else {
      dotColor = const Color(0xFFFCA5A5);
      statusText = 'Offline';
    }

    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            margin: const EdgeInsets.only(right: 5),
            decoration: BoxDecoration(
              color: dotColor,
              shape: BoxShape.circle,
            ),
          ),
          Text(
            statusText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: Colors.white.withValues(alpha: 0.92),
            ),
          ),
        ],
      ),
    );
  }

  int _visibleMessageWindow = 50;

  Widget _buildMessageList(BuildContext context, AiAssistantProvider provider) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final allMessages = provider.messages;
    final totalCount = allMessages.length;
    final startIdx = totalCount > _visibleMessageWindow
        ? totalCount - _visibleMessageWindow
        : 0;
    final visibleMessages =
        startIdx > 0 ? allMessages.sublist(startIdx) : allMessages;
    final hasEarlier = startIdx > 0;

    return ListView.builder(
      controller: _scrollController,
      cacheExtent: 600,
      addAutomaticKeepAlives: false,
      padding: const EdgeInsets.symmetric(vertical: 12),
      itemCount: visibleMessages.length + 1,
      itemBuilder: (ctx, idx) {
        if (idx == 0) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (hasEarlier)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: TextButton.icon(
                    onPressed: () {
                      setState(() {
                        _visibleMessageWindow += 50;
                      });
                    },
                    icon: const Icon(Icons.expand_less_rounded, size: 18),
                    label: Text(
                      'Load earlier messages ($startIdx older)',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              Center(
                child: Container(
                  margin: const EdgeInsets.only(top: 4, bottom: 12),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF101A14) : const Color(0xFFE9F8EE),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: AiAgentTheme.primaryGreen.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Text(
                    'Today',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: isDark ? AiAgentTheme.neonGreen : AiAgentTheme.primaryGreen,
                    ),
                  ),
                ),
              ),
            ],
          );
        }
        final message = visibleMessages[idx - 1];
        return RepaintBoundary(
          key: ValueKey('msg_${message.id}'),
          child: ChatBubble(
            message: message,
            onSuggestionTap: (query) {
              _inputController.text = query;
              _handleSendMessage();
            },
            onRegenerate: (_) {
              provider.regenerateLastResponse();
            },
          ),
        );
      },
    );
  }

  Widget _buildTypingIndicator() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFFE9F8EE),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AiAgentTheme.primaryGreen,
              ),
            ),
          ),
          const SizedBox(width: 10),
          const Text(
            'VertexAI is analyzing your request...',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  // ==================== INPUT ROW WITH VOICE ====================

  Widget _buildInputRow(BuildContext context, AiAssistantProvider provider) {
    final isLimitBlocked = provider.isLimitReached;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 12, 10),
      decoration: BoxDecoration(
        color: isDark ? AiAgentTheme.darkSurface : Colors.white,
        border: Border(
          top: BorderSide(
            color: isDark ? AiAgentTheme.deepGreen : const Color(0xFFE2ECE5),
            width: 1,
          ),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // If recording, show live pulsing recording banner
          if (_isRecording)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFFFCA5A5)),
              ),
              child: Row(
                children: [
                  ScaleTransition(
                    scale: _pulseAnimation,
                    child: Container(
                      width: 12,
                      height: 12,
                      decoration: const BoxDecoration(
                        color: Color(0xFFEF4444),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Listening... ${(_recordingSeconds ~/ 60).toString().padLeft(2, '0')}:${(_recordingSeconds % 60).toString().padLeft(2, '0')}',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFB91C1C),
                    ),
                  ),
                  const Spacer(),
                  // Language badge
                  InkWell(
                    onTap: () => _showLanguageSelector(context),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFFCA5A5)),
                      ),
                      child: Text(
                        provider.selectedLocale == 'ta_IN' ? 'TA' : 'EN',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFFB91C1C),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Cancel button
                  IconButton(
                    icon: const Icon(
                      Icons.close_rounded,
                      color: Color(0xFFDC2626),
                      size: 18,
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    tooltip: 'Cancel Recording',
                    onPressed: _cancelRecording,
                  ),
                  const SizedBox(width: 12),
                  // Done button
                  IconButton(
                    icon: const Icon(
                      Icons.check_circle_rounded,
                      color: Color(0xFF10B981),
                      size: 22,
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    tooltip: 'Done (Review transcript)',
                    onPressed: _stopRecording,
                  ),
                ],
              ),
            ),

          Row(
            children: [
              IconButton(
                icon: Icon(
                  Icons.attach_file_rounded,
                  color: AiAgentTheme.primaryActionGreen(context),
                ),
                padding: const EdgeInsets.all(4),
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                visualDensity: VisualDensity.compact,
                tooltip: 'Attach Document',
                onPressed: () => _showAttachmentPicker(context),
              ),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.only(left: 14, right: 4),
                  decoration: BoxDecoration(
                    color: isLimitBlocked
                        ? (isDark ? const Color(0xFF1E2822) : const Color(0xFFF3F4F6))
                        : (isDark ? const Color(0xFF09120D) : const Color(0xFFF7FAF8)),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: isLimitBlocked
                          ? (isDark ? const Color(0xFF28362D) : const Color(0xFFE5E7EB))
                          : (isDark ? AiAgentTheme.deepGreen : const Color(0xFFDFE9E1)),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _inputController,
                          enabled: !isLimitBlocked,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => _handleSendMessage(),
                          maxLines: 4,
                          minLines: 1,
                          style: TextStyle(
                            fontSize: 14,
                            color: isDark ? Colors.white : AiAgentTheme.black,
                          ),
                          decoration: InputDecoration(
                            hintText: isLimitBlocked
                                ? 'Daily limit reached. Upgrade to Pro.'
                                : (_isRecording
                                      ? 'Listening... speak now'
                                      : 'Ask VertexAI anything...'),
                            hintStyle: TextStyle(
                              fontSize: 13,
                              color: isDark
                                  ? const Color(0xFF718078)
                                  : AppColors.textMuted,
                            ),
                            border: InputBorder.none,
                            isDense: true,
                            contentPadding:
                                const EdgeInsets.symmetric(vertical: 10),
                          ),
                        ),
                      ),
                      IconButton(
                        icon: Icon(
                          _isRecording
                              ? Icons.stop_rounded
                              : Icons.mic_rounded,
                          color: _isRecording
                              ? const Color(0xFFEF4444)
                              : (isLimitBlocked
                                    ? AppColors.textMuted
                                    : AiAgentTheme.primaryActionGreen(context)),
                          size: 20,
                        ),
                        padding: const EdgeInsets.all(6),
                        constraints:
                            const BoxConstraints(minWidth: 32, minHeight: 32),
                        visualDensity: VisualDensity.compact,
                        tooltip:
                            _isRecording ? 'Stop Recording' : 'Voice Input',
                        onPressed: isLimitBlocked
                            ? null
                            : (_isRecording ? _stopRecording : _startRecording),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),

              // Send Message Button
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  gradient: isLimitBlocked
                      ? null
                      : const LinearGradient(
                          colors: [AiAgentTheme.actionGreen, Color(0xFF0A6B2F)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                  color: isLimitBlocked ? const Color(0xFFE5E7EB) : null,
                  shape: BoxShape.circle,
                  boxShadow: isLimitBlocked
                      ? null
                      : [
                          BoxShadow(
                            color: AiAgentTheme.actionGreen.withValues(alpha: 0.3),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ],
                ),
                child: IconButton(
                  icon: const Icon(
                    Icons.arrow_upward_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                  tooltip: 'Send Message',
                  onPressed: (provider.isSending || isLimitBlocked)
                      ? null
                      : _handleSendMessage,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
