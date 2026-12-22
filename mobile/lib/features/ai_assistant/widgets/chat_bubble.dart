import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/theme/ai_agent_theme.dart';
import '../../../core/utils/date_formatter.dart';
import '../models/ai_message_model.dart';
import '../providers/ai_assistant_provider.dart';
import '../services/text_to_speech_service.dart';
import 'citation_chip.dart';
import 'completed_file_result_card.dart';
import 'compress_prompt_card.dart';
import 'split_prompt_card.dart';
import 'tool_config_prompt_card.dart';
import 'translate_prompt_card.dart';

class ChatBubble extends StatelessWidget {
  final AiMessageModel message;
  final void Function(String query)? onSuggestionTap;
  final void Function(AiMessageModel message)? onRegenerate;

  const ChatBubble({
    super.key,
    required this.message,
    this.onSuggestionTap,
    this.onRegenerate,
  });

  @override
  Widget build(BuildContext context) {
    if (message.isUser) {
      return _buildUserBubble(context);
    } else {
      return _buildAssistantBubble(context);
    }
  }

  Widget _buildUserBubble(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bubbleColor =
        isDark ? const Color(0xFF00C853) : const Color(0xFFDCFCE7);
    final borderColor = isDark
        ? const Color(0xFF39FF00).withValues(alpha: 0.35)
        : const Color(0xFFBBF7D0);
    final textColor = isDark ? Colors.white : const Color(0xFF052E16);
    final metaColor = isDark
        ? Colors.white.withValues(alpha: 0.85)
        : const Color(0xFF166534);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: bubbleColor,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(18),
                  topRight: Radius.circular(18),
                  bottomLeft: Radius.circular(18),
                  bottomRight: Radius.circular(4),
                ),
                border: Border.all(color: borderColor, width: 1.0),
                boxShadow: [
                  BoxShadow(
                    color: isDark
                        ? const Color(0xFF00C853).withValues(alpha: 0.25)
                        : const Color(0x0C003B20),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (message.attachedFiles != null &&
                      message.attachedFiles!.isNotEmpty) ...[
                    ...message.attachedFiles!.map((file) {
                      final fName = file['title']?.toString() ?? 'Document';
                      final fSize = (file['sizeBytes'] as num?)?.toInt();
                      final isPdf = fName.toLowerCase().endsWith('.pdf');
                      final ext = fName.contains('.')
                          ? fName.split('.').last.toUpperCase()
                          : 'FILE';
                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF0B1E13)
                              : Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isDark
                                ? const Color(0xFF1E3D2B)
                                : const Color(0xFFE2E8F0),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: isPdf
                                    ? const Color(0xFFDC2626)
                                    : AiAgentTheme.actionGreen,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Icon(
                                isPdf
                                    ? Icons.picture_as_pdf_rounded
                                    : Icons.description_rounded,
                                size: 16,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    fName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: isDark
                                          ? Colors.white
                                          : const Color(0xFF14231A),
                                    ),
                                  ),
                                  Text(
                                    fSize != null && fSize > 0
                                        ? '${_formatBytes(fSize)} • $ext'
                                        : ext,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: isDark
                                          ? const Color(0xFF9EABA2)
                                          : const Color(0xFF64748B),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                  if (message.content.isNotEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        message.content,
                        style: TextStyle(
                          fontFamily: 'NotoSans',
                          fontFamilyFallback: const ['NotoSansTamil', 'sans-serif'],
                          fontSize: 14,
                          height: 1.35,
                          color: textColor,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  const SizedBox(height: 3),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        DateFormatter.formatTime(message.createdAt),
                        style: TextStyle(
                          fontSize: 10,
                          color: metaColor,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.done_all_rounded,
                        size: 13,
                        color: metaColor,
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

  Widget _buildAssistantBubble(BuildContext context) {
    final bool isQuotaNotice = message.id.startsWith('quota_reached_');
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // JM AI Avatar
          Container(
            width: 34,
            height: 34,
            margin: const EdgeInsets.only(right: 10, top: 2),
            decoration: BoxDecoration(
              gradient: isQuotaNotice
                  ? const LinearGradient(
                      colors: [Color(0xFFF59E0B), Color(0xFFD97706)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    )
                  : const LinearGradient(
                      colors: [AiAgentTheme.primaryGreen, Color(0xFF00963E)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: (isQuotaNotice ? const Color(0xFFF59E0B) : AiAgentTheme.primaryGreen)
                      .withValues(alpha: 0.3),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Icon(
              isQuotaNotice
                  ? Icons.workspace_premium_rounded
                  : Icons.auto_awesome_rounded,
              size: 18,
              color: Colors.white,
            ),
          ),

          // Message Card
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
              decoration: BoxDecoration(
                color: isQuotaNotice
                    ? (isDark ? const Color(0xFF2D2005) : const Color(0xFFFFFBEB))
                    : (isDark ? const Color(0xFF102419) : AiAgentTheme.white),
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(4),
                  topRight: Radius.circular(18),
                  bottomLeft: Radius.circular(18),
                  bottomRight: Radius.circular(18),
                ),
                border: Border.all(
                  color: isQuotaNotice
                      ? const Color(0xFFFDE68A)
                      : (isDark ? const Color(0xFF1E3D2B) : const Color(0xFFE2ECE5)),
                ),
                boxShadow: [
                  BoxShadow(
                    color: isDark ? Colors.black.withValues(alpha: 0.4) : const Color(0x0C000000),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        isQuotaNotice ? 'Usage Quota Reached' : 'VertexAI',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: isQuotaNotice
                              ? const Color(0xFFB45309)
                              : AiAgentTheme.primaryActionGreen(context),
                        ),
                      ),
                      Text(
                        DateFormatter.formatTime(message.createdAt),
                        style: TextStyle(
                          fontSize: 10,
                          color: isDark ? const Color(0xFF8B9E93) : AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),

                  // Thinking Process (Reasoning)
                  if (message.thinking != null && message.thinking!.trim().isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Theme(
                      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                      child: Material(
                        color: Colors.transparent,
                        child: ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          dense: true,
                          title: Row(
                            children: [
                              Icon(
                                Icons.psychology_outlined,
                                size: 15,
                                color: isDark ? AiAgentTheme.neonGreen : AiAgentTheme.primaryGreen,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                'Thinking Process',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: isDark ? AiAgentTheme.neonGreen : AiAgentTheme.primaryGreen,
                                ),
                              ),
                            ],
                          ),
                          children: [
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(8),
                              margin: const EdgeInsets.only(bottom: 6),
                              decoration: BoxDecoration(
                                color: isDark ? const Color(0xFF09120D) : const Color(0xFFF7FAF8),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: isDark ? AiAgentTheme.deepGreen : const Color(0xFFDFE9E1),
                                ),
                              ),
                              child: Text(
                                message.thinking!.trim(),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontFamily: 'monospace',
                                  color: isDark ? const Color(0xFFCCCCCC) : AppColors.textSecondary,
                                  height: 1.35,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 6),
                  if (message.content.isNotEmpty)
                    MarkdownBody(
                      data: message.content,
                      selectable: true,
                      styleSheet: MarkdownStyleSheet(
                        p: TextStyle(
                          fontFamily: 'NotoSans',
                          fontFamilyFallback: const ['NotoSansTamil', 'sans-serif'],
                          fontSize: 14.5,
                          height: 1.45,
                          color: isQuotaNotice
                              ? const Color(0xFF78350F)
                              : (isDark ? Colors.white : AiAgentTheme.black),
                        ),
                        h1: TextStyle(
                          fontFamily: 'NotoSans',
                          fontFamilyFallback: const ['NotoSansTamil', 'sans-serif'],
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: isDark ? Colors.white : AiAgentTheme.deepGreen,
                        ),
                        h2: TextStyle(
                          fontFamily: 'NotoSans',
                          fontFamilyFallback: const ['NotoSansTamil', 'sans-serif'],
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white : AiAgentTheme.deepGreen,
                        ),
                        h3: TextStyle(
                          fontFamily: 'NotoSans',
                          fontFamilyFallback: const ['NotoSansTamil', 'sans-serif'],
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white : AiAgentTheme.black,
                        ),
                        listBullet: TextStyle(
                          color: AiAgentTheme.primaryActionGreen(context),
                          fontWeight: FontWeight.w700,
                        ),
                        code: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12.5,
                          backgroundColor: isDark
                              ? const Color(0xFF1A2A20)
                              : const Color(0xFFF1F5F2),
                          color: isDark ? const Color(0xFF86EFAC) : AiAgentTheme.deepGreen,
                        ),
                        codeblockDecoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF101F16)
                              : const Color(0xFFF4F7F5),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: AiAgentTheme.border(context),
                          ),
                        ),
                        tableBorder: TableBorder.all(
                          color: AiAgentTheme.border(context),
                          width: 1,
                        ),
                        tableHead: TextStyle(
                          fontFamily: 'NotoSans',
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          color: isDark ? Colors.white : AiAgentTheme.deepGreen,
                        ),
                        tableBody: TextStyle(
                          fontFamily: 'NotoSans',
                          fontSize: 13,
                          color: isDark ? Colors.white : AiAgentTheme.black,
                        ),
                      ),
                    ),

                  // Streaming Indicator
                  if (message.isStreaming) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const SizedBox(
                          width: 11,
                          height: 11,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AiAgentTheme.primaryGreen,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          message.content.isEmpty ? 'Thinking...' : 'Generating...',
                          style: TextStyle(
                            fontSize: 11,
                            fontStyle: FontStyle.italic,
                            color: isDark ? const Color(0xFF9EABA2) : AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ],

                  // Workflow Steps
                  if (message.workflowSteps != null &&
                      message.workflowSteps!.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF09120D) : const Color(0xFFF7FAF8),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isDark ? AiAgentTheme.deepGreen : const Color(0xFFDFE9E1),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.alt_route_rounded,
                                size: 16,
                                color: isDark ? AiAgentTheme.neonGreen : AiAgentTheme.primaryGreen,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'Recommended Multi-Step Workflow',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: isDark ? Colors.white : AppColors.textPrimary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          ...message.workflowSteps!.map((step) {
                            final stepNum = step['stepNumber'] ?? 1;
                            final stepName = step['name'] ?? 'Step';
                            final stepDesc = step['description'] ?? '';
                            final route = step['navigationRoute'] as String?;

                            return Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: InkWell(
                                onTap: route != null && route.isNotEmpty
                                    ? () =>
                                          Navigator.of(context).pushNamed(route)
                                    : null,
                                borderRadius: BorderRadius.circular(8),
                                child: Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: isDark ? const Color(0xFF14231A) : Colors.white,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: isDark ? AiAgentTheme.deepGreen : const Color(0xFFE2ECE5),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      CircleAvatar(
                                        radius: 11,
                                        backgroundColor: AiAgentTheme.primaryGreen,
                                        child: Text(
                                          '$stepNum',
                                          style: const TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.bold,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              stepName.toString(),
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                                color: isDark ? Colors.white : AppColors.textPrimary,
                                              ),
                                            ),
                                            if (stepDesc.isNotEmpty)
                                              Text(
                                                stepDesc.toString(),
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: isDark ? const Color(0xFF9EABA2) : AppColors.textSecondary,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      if (route != null && route.isNotEmpty)
                                        const Icon(
                                          Icons.chevron_right_rounded,
                                          size: 18,
                                          color: AiAgentTheme.primaryGreen,
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          }),
                        ],
                      ),
                    ),
                  ],

                  // Direct Action Navigation Route Button
                  if (message.navigationRoute != null &&
                      message.navigationRoute!.isNotEmpty &&
                      message.convertedFilePath == null) ...[
                    const SizedBox(height: 10),
                    ElevatedButton.icon(
                      onPressed: () {
                        Navigator.of(context)
                            .pushNamed(message.navigationRoute!);
                      },
                      icon: Icon(
                        message.navigationRoute == '/subscription/upgrade'
                            ? Icons.star_rounded
                            : Icons.launch_rounded,
                        size: 16,
                        color: Colors.white,
                      ),
                      label: Text(
                        message.navigationRoute == '/subscription/upgrade'
                            ? 'Upgrade to Vertex Pro (₹49/mo)'
                            : 'Open Tool & Start Processing',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor:
                            message.navigationRoute == '/subscription/upgrade'
                            ? AiAgentTheme.actionGreen
                            : AiAgentTheme.primaryGreen,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        elevation: 0,
                      ),
                    ),
                  ],

                  // Live Tool Execution Card (Multi-Stage Live Progress — hidden once COMPLETED or FAILED)
                  if (message.status == 'PROCESSING' &&
                      message.convertedFilePath == null) ...[
                    const SizedBox(height: 10),
                    _buildProcessingCard(context, isDark: isDark),
                  ],

                  // Tool Failure Card with Retry Button
                  if (message.status == 'FAILED' &&
                      message.convertedFilePath == null) ...[
                    const SizedBox(height: 10),
                    _buildFailureCard(context, isDark: isDark),
                  ],

                  // Interactive Compress PDF Prompt Card
                  if (message.status == 'AWAITING_COMPRESS_PARAMS' &&
                      message.toolCall != null) ...[
                    const SizedBox(height: 10),
                    CompressPromptCard(
                      key: ValueKey('compress_${message.id}'),
                      fileName: message.toolCall!['fileName']?.toString() ?? 'Document.pdf',
                      originalSizeBytes:
                          (message.toolCall!['originalSizeBytes'] as num?)?.toInt() ?? 0,
                      initialTargetBytes:
                          (message.toolCall!['prefillTargetSizeBytes'] as num?)?.toInt(),
                      isProcessing: message.status == 'PROCESSING',
                      onCompress: (preset, targetBytes) {
                        final path = message.toolCall!['inputFilePath']?.toString() ?? '';
                        final opId = message.toolCall!['operationId']?.toString();
                        context.read<AiAssistantProvider>().startCompressionFromCard(
                              messageId: message.id,
                              filePath: path,
                              preset: preset,
                              targetSizeBytes: targetBytes,
                              operationId: opId,
                            );
                      },
                      onCancel: () {
                        context.read<AiAssistantProvider>().cancelPendingToolMessage(message);
                      },
                    ),
                  ],

                  // Target-Size Unachievable Confirmation Card
                  if (message.status == 'AWAITING_COMPRESS_CONFIRMATION' &&
                      message.toolCall != null) ...[
                    const SizedBox(height: 10),
                    _buildCompressConfirmationCard(context, isDark: isDark),
                  ],

                  // Interactive Split PDF Prompt Card
                  if (message.status == 'AWAITING_SPLIT_PARAMS' &&
                      message.toolCall != null) ...[
                    const SizedBox(height: 10),
                    SplitPromptCard(
                      key: ValueKey('split_${message.id}'),
                      filePath: message.toolCall!['inputFilePath']?.toString() ?? '',
                      fileName: message.toolCall!['fileName']?.toString() ?? 'Document.pdf',
                      initialRange: message.toolCall!['prefillRange']?.toString(),
                      isProcessing: message.status == 'PROCESSING',
                      onSplit: (splitMode, rangeString, selectedPages) {
                        final path = message.toolCall!['inputFilePath']?.toString() ?? '';
                        final opId = message.toolCall!['operationId']?.toString();
                        context.read<AiAssistantProvider>().startSplitFromCard(
                              messageId: message.id,
                              filePath: path,
                              splitMode: splitMode,
                              rangeString: rangeString,
                              selectedPages: selectedPages,
                              operationId: opId,
                            );
                      },
                      onCancel: () {
                        context.read<AiAssistantProvider>().cancelPendingToolMessage(message);
                      },
                    ),
                  ],

                  // Interactive Translate PDF Configuration & Confirmation Card
                  if (message.status == 'AWAITING_TRANSLATE_PARAMS' &&
                      message.toolCall != null) ...[
                    const SizedBox(height: 10),
                    TranslatePromptCard(
                      key: ValueKey(message.toolCall!['operationId']?.toString() ?? message.id),
                      fileName: message.toolCall!['fileName']?.toString() ?? 'Document.pdf',
                      filePath: message.toolCall!['inputFilePath']?.toString(),
                      initialTargetLanguage: message.toolCall!['prefillTargetLanguage']?.toString(),
                      initialPageRange: message.toolCall!['prefillPageRange']?.toString(),
                      initialExportFormat: message.toolCall!['prefillExportFormat']?.toString(),
                      onTranslateConfigured: (langCode, langName, transMode, pageRange, exportFmt) {
                        final path = message.toolCall!['inputFilePath']?.toString() ?? '';
                        final opId = message.toolCall!['operationId']?.toString();
                        context.read<AiAssistantProvider>().startTranslationFromCard(
                              messageId: message.id,
                              filePath: path,
                              targetLanguageCode: langCode,
                              languageName: langName,
                              translationMode: transMode,
                              pageRange: pageRange,
                              exportFormat: exportFmt,
                              operationId: opId,
                            );
                      },
                      onCancel: () {
                        context.read<AiAssistantProvider>().cancelPendingToolMessage(message);
                      },
                    ),
                  ],

                  // Interactive Tool Configuration & Confirmation Card
                  if (message.status == 'AWAITING_TOOL_PARAMS' &&
                      message.toolCall != null) ...[
                    const SizedBox(height: 10),
                    ToolConfigPromptCard(
                      key: ValueKey(message.toolCall!['operationId']?.toString() ?? message.id),
                      toolId: message.toolCall!['toolId']?.toString() ?? '',
                      toolName: message.toolCall!['toolName']?.toString() ?? 'Tool',
                      filePath: message.toolCall!['inputFilePath']?.toString() ?? '',
                      fileName: message.toolCall!['fileName']?.toString() ?? 'Document.pdf',
                      filePaths: (message.toolCall!['inputFilePaths'] as List?)
                              ?.map((e) => e.toString())
                              .toList() ??
                          const [],
                      originalSizeBytes: (message.toolCall!['originalSizeBytes'] as num?)?.toInt() ?? 0,
                      prefillParams: message.toolCall!['prefillParams'] is Map
                          ? Map<String, dynamic>.from(message.toolCall!['prefillParams'] as Map)
                          : const {},
                      isProcessing: message.status == 'PROCESSING',
                      onConfirm: (params, orderedPaths) {
                        final path = orderedPaths.isNotEmpty
                            ? orderedPaths.first
                            : (message.toolCall!['inputFilePath']?.toString() ?? '');
                        final opId = message.toolCall!['operationId']?.toString();
                        context.read<AiAssistantProvider>().submitToolConfiguration(
                              messageId: message.id,
                              filePath: path,
                              toolId: message.toolCall!['toolId']?.toString() ?? '',
                              toolName: message.toolCall!['toolName']?.toString() ?? 'Tool',
                              params: params,
                              filePaths: orderedPaths,
                              operationId: opId,
                            );
                      },
                      onCancel: () {
                        context.read<AiAssistantProvider>().cancelPendingToolMessage(message);
                      },
                      onSwitchTool: (targetToolId) {
                        final path = message.toolCall!['inputFilePath']?.toString() ?? '';
                        context.read<AiAssistantProvider>().switchPendingTool(
                              message,
                              targetToolId,
                              path,
                            );
                      },
                    ),
                  ],

                  // Tool Call Suggestion Card (Awaiting user trigger)
                  if (message.toolCall != null &&
                      message.convertedFilePath == null &&
                      message.status != 'PROCESSING' &&
                      message.status != 'FAILED' &&
                      message.status != 'CANCELLED' &&
                      message.status != 'AWAITING_COMPRESS_PARAMS' &&
                      message.status != 'AWAITING_COMPRESS_CONFIRMATION' &&
                      message.status != 'AWAITING_SPLIT_PARAMS' &&
                      message.status != 'AWAITING_TRANSLATE_PARAMS' &&
                      message.status != 'AWAITING_TOOL_PARAMS') ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF09120D) : const Color(0xFFF7FAF8),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.4)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.build_circle_rounded,
                                size: 18,
                                color: AiAgentTheme.primaryGreen,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  message.toolCall!['label']?.toString() ?? 'Recommended Tool',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: AiAgentTheme.primaryGreen,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          ElevatedButton.icon(
                            onPressed: () {
                              final toolId = message.toolCall!['toolId']?.toString() ?? '';
                              context.read<AiAssistantProvider>().executeConversion(toolId: toolId);
                            },
                            icon: const Icon(Icons.play_arrow_rounded, size: 16, color: Colors.white),
                            label: Text(
                              message.toolCall!['toolName'] != null
                                  ? 'Execute ${message.toolCall!['toolName']}'
                                  : 'Convert Now',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AiAgentTheme.primaryGreen,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              elevation: 0,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  // Completed File Card (Screenshot 2 design for all tools)
                  if (message.convertedFilePath != null) ...[
                    const SizedBox(height: 10),
                    CompletedFileResultCard(message: message),
                  ],

                  // Clarification Questions / Suggested Prompts
                  if (message.clarificationQuestions != null &&
                      message.clarificationQuestions!.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      'Suggested options:',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: isDark ? const Color(0xFF9EABA2) : AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: message.clarificationQuestions!.map((question) {
                        return ActionChip(
                          avatar: const Icon(
                            Icons.help_outline_rounded,
                            size: 14,
                            color: AiAgentTheme.primaryGreen,
                          ),
                          label: Text(
                            question,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AiAgentTheme.primaryGreen,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          backgroundColor: isDark ? const Color(0xFF09120D) : const Color(0xFFE9F8EE),
                          side: BorderSide(
                            color: AiAgentTheme.primaryGreen.withValues(alpha: 0.3),
                          ),
                          onPressed: () {
                            onSuggestionTap?.call(question);
                          },
                        );
                      }).toList(),
                    ),
                  ],

                  // Citation Badges
                  if (message.citations.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Divider(
                      height: 1,
                      color: isDark ? AiAgentTheme.deepGreen : const Color(0xFFDFE9E1),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: message.citations.map((c) {
                        return CitationChip(citation: c);
                      }).toList(),
                    ),
                  ],

                  // Document Analysis Quick Actions (Screen 4)
                  if (onSuggestionTap != null &&
                      !message.isStreaming &&
                      message.toolCall == null &&
                      message.convertedFilePath == null &&
                      message.content.isNotEmpty &&
                      (message.citations.isNotEmpty ||
                          message.content.toLowerCase().contains('summary') ||
                          message.content.toLowerCase().contains('document analysis'))) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () => onSuggestionTap!(
                            'Provide a detailed summary of this document.',
                          ),
                          style: OutlinedButton.styleFrom(
                            backgroundColor: isDark
                                ? AiAgentTheme.chipBgDark
                                : Colors.white,
                            side: BorderSide(color: AiAgentTheme.border(context)),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: Icon(
                            Icons.article_outlined,
                            size: 14,
                            color: AiAgentTheme.primaryActionGreen(context),
                          ),
                          label: Text(
                            'Detailed Summary',
                            style: AiAgentTheme.cleanText(
                              context,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => onSuggestionTap!(
                            'Extract the key points from this document.',
                          ),
                          style: OutlinedButton.styleFrom(
                            backgroundColor: isDark
                                ? AiAgentTheme.chipBgDark
                                : Colors.white,
                            side: BorderSide(color: AiAgentTheme.border(context)),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: Icon(
                            Icons.add_rounded,
                            size: 15,
                            color: AiAgentTheme.primaryActionGreen(context),
                          ),
                          label: Text(
                            'Key Points',
                            style: AiAgentTheme.cleanText(
                              context,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],

                  // Message Actions Footer (Timestamp, Copy, Share, Read Aloud TTS)
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Text(
                        DateFormatter.formatTime(message.createdAt),
                        style: TextStyle(
                          fontSize: 10,
                          color: isDark ? const Color(0xFF718078) : AppColors.textSecondary,
                        ),
                      ),
                      const Spacer(),
                      // Copy Response
                      IconButton(
                        icon: Icon(
                          Icons.copy_rounded,
                          size: 14,
                          color: isDark ? const Color(0xFF9EABA2) : AppColors.textSecondary,
                        ),
                        tooltip: 'Copy response',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 28,
                          minHeight: 28,
                        ),
                        onPressed: () {
                          Clipboard.setData(
                            ClipboardData(text: message.content),
                          );
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Response copied to clipboard'),
                              duration: Duration(seconds: 2),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        },
                      ),
                      // Regenerate / Retry Response
                      if (onRegenerate != null)
                        IconButton(
                          icon: Icon(
                            Icons.refresh_rounded,
                            size: 15,
                            color: isDark ? const Color(0xFF9EABA2) : AppColors.textSecondary,
                          ),
                          tooltip: 'Regenerate response',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 28,
                            minHeight: 28,
                          ),
                          onPressed: () => onRegenerate!(message),
                        ),
                      // Share Response
                      IconButton(
                        icon: Icon(
                          Icons.share_outlined,
                          size: 14,
                          color: isDark ? const Color(0xFF9EABA2) : AppColors.textSecondary,
                        ),
                        tooltip: 'Share response',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 28,
                          minHeight: 28,
                        ),
                        onPressed: () {
                          SharePlus.instance.share(
                            ShareParams(
                              text: message.content,
                              subject: 'VertexAI',
                            ),
                          );
                        },
                      ),
                      // Read Aloud (TTS)
                      StreamBuilder<String?>(
                        stream: TextToSpeechService().messageIdStream,
                        builder: (context, snapshot) {
                          final isCurrent = snapshot.data == message.id;
                          final isPlaying =
                              isCurrent && TextToSpeechService().isPlaying;
                          return IconButton(
                            icon: Icon(
                              isPlaying
                                  ? Icons.pause_circle_rounded
                                  : Icons.volume_up_rounded,
                              size: 16,
                              color: isPlaying
                                  ? AiAgentTheme.primaryGreen
                                  : (isDark ? const Color(0xFF9EABA2) : AppColors.textSecondary),
                            ),
                            tooltip: isPlaying ? 'Pause reading' : 'Read aloud',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 28,
                              minHeight: 28,
                            ),
                            onPressed: () {
                              TextToSpeechService().speak(
                                message.content,
                                messageId: message.id,
                              );
                            },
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

  Widget _buildProcessingCard(BuildContext context, {bool isDark = false}) {
    final stage = message.executionStage ?? 'Preparing input file';
    final bool isPreparing = stage == 'Preparing input file';
    final bool isStructuring = stage == 'Processing document structure';
    final bool isValidating = stage == 'Validating output file';
    final bool isGenerating = !isPreparing && !isStructuring && !isValidating;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF09120D) : const Color(0xFFF7FAF8),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AiAgentTheme.primaryGreen.withValues(alpha: 0.4),
        ),
        boxShadow: [
          BoxShadow(
            color: AiAgentTheme.primaryGreen.withValues(alpha: 0.08),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF14231A) : const Color(0xFFE9F8EE),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.transform_rounded,
                  color: AiAgentTheme.primaryGreen,
                  size: 18,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message.toolCall?['toolName']?.toString() ??
                      message.toolCall?['label']?.toString() ??
                      'Processing Document',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AiAgentTheme.primaryGreen,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              backgroundColor:
                  isDark ? const Color(0xFF162E20) : const Color(0xFFE2ECE5),
              valueColor: const AlwaysStoppedAnimation<Color>(
                AiAgentTheme.primaryGreen,
              ),
              minHeight: 4,
            ),
          ),
          const SizedBox(height: 10),
          _buildStageItem(
            'Preparing file',
            isDone: !isPreparing,
            isCurrent: isPreparing,
            isDark: isDark,
          ),
          const SizedBox(height: 5),
          _buildStageItem(
            'Processing with Vertex Docs',
            isDone: isGenerating || isValidating,
            isCurrent: isStructuring,
            isDark: isDark,
          ),
          const SizedBox(height: 5),
          _buildStageItem(
            isGenerating ? stage : 'Generating output',
            isDone: isValidating,
            isCurrent: isGenerating,
            isDark: isDark,
          ),
        ],
      ),
    );
  }

  Widget _buildCompressConfirmationCard(BuildContext context, {bool isDark = false}) {
    final tc = message.toolCall!;
    final origSize = (tc['originalSize'] as num?)?.toInt() ?? 0;
    final outSize = (tc['outputSize'] as num?)?.toInt() ?? 0;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF231A09) : const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: const Color(0xFFF59E0B).withValues(alpha: 0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.warning_amber_rounded, size: 18, color: Color(0xFFD97706)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Target size not achievable without losing readability',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: isDark ? const Color(0xFFFCD34D) : const Color(0xFF92400E),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Original: ${_formatBytes(origSize)} → Smallest readable: ${_formatBytes(outSize)}. Continue with this file?',
            style: TextStyle(
              fontSize: 12,
              color: isDark ? const Color(0xFFFDE68A) : const Color(0xFF78350F),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () {
                    context.read<AiAssistantProvider>().cancelPendingToolMessage(message);
                  },
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFFD97706)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  child: const Text(
                    'Cancel',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFFD97706)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton(
                  onPressed: () {
                    context.read<AiAssistantProvider>().confirmSmallestCompression(message);
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AiAgentTheme.primaryGreen,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    elevation: 0,
                  ),
                  child: Text(
                    'Save (${_formatBytes(outSize)})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFailureCard(BuildContext context, {bool isDark = false}) {
    final errorMsg = message.toolCall?['errorMessage']?.toString() ??
        message.content.replaceFirst('❌ ', '').trim();
    final canRetry = message.toolCall?['toolId'] != null;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF231012) : const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: const Color(0xFFEF4444).withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.error_outline_rounded,
                size: 18,
                color: Color(0xFFDC2626),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${message.toolCall?['toolName'] ?? 'Operation'} failed',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFFDC2626),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            errorMsg,
            style: TextStyle(
              fontSize: 12,
              color: isDark ? const Color(0xFFFCA5A5) : const Color(0xFF7F1D1D),
            ),
          ),
          if (canRetry) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton.icon(
                  onPressed: () {
                    context.read<AiAssistantProvider>().retryToolExecution(message);
                  },
                  icon: const Icon(Icons.refresh_rounded, size: 15, color: Colors.white),
                  label: const Text(
                    'Retry',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFDC2626),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    elevation: 0,
                  ),
                ),
                if (message.toolCall?['missingOfflineLanguageCode'] != null)
                  ElevatedButton.icon(
                    onPressed: () {
                      context
                          .read<AiAssistantProvider>()
                          .downloadTranslationModelAndRetry(message);
                    },
                    icon: const Icon(Icons.download_rounded, size: 15, color: Colors.white),
                    label: Text(
                      'Download ${message.toolCall?['missingOfflineLanguageName'] ?? ''} Model',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AiAgentTheme.primaryActionGreen(context),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      elevation: 0,
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStageItem(String label, {bool isDone = false, bool isCurrent = false, bool isDark = false}) {
    return Row(
      children: [
        if (isDone)
          const Icon(Icons.check_circle_rounded, color: AiAgentTheme.primaryGreen, size: 14)
        else if (isCurrent)
          const SizedBox(
            width: 13,
            height: 13,
            child: CircularProgressIndicator(strokeWidth: 2, color: AiAgentTheme.primaryGreen),
          )
        else
          Icon(
            Icons.radio_button_unchecked_rounded,
            color: isDark ? const Color(0xFF5B6B60) : AppColors.textSecondary,
            size: 14,
          ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: isCurrent ? FontWeight.bold : FontWeight.w500,
              color: isCurrent || isDone
                  ? (isDark ? Colors.white : const Color(0xFF14231A))
                  : (isDark ? const Color(0xFF718078) : AppColors.textSecondary),
            ),
          ),
        ),
      ],
    );
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
