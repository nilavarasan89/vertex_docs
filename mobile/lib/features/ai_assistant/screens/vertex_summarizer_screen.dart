import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../pdf_intelligence/models/ai_summary_model.dart';
import '../../pdf_intelligence/services/ai_intelligence_api_service.dart';
import '../../pdf_intelligence/services/local_pdf_intelligence_service.dart';
import '../../pdf_tools/services/local_pdf_service.dart';
import '../providers/ai_assistant_provider.dart';
import '../widgets/vertex_tool_scaffold.dart';

class VertexSummarizerScreen extends StatefulWidget {
  final String filePath;
  final String fileName;
  final int originalSizeBytes;
  final String messageId;

  const VertexSummarizerScreen({
    super.key,
    required this.filePath,
    required this.fileName,
    required this.originalSizeBytes,
    required this.messageId,
  });

  @override
  State<VertexSummarizerScreen> createState() => _VertexSummarizerScreenState();
}

class _VertexSummarizerScreenState extends State<VertexSummarizerScreen> {
  int _totalPages = 0;
  int _fileSizeBytes = 0;
  bool _isProcessing = false;
  String? _errorMessage;

  // Options matching Reference Image 6
  SummaryMode _mode = SummaryMode.detailed;
  String _summaryLength = 'Medium (≈ 5–8 points)';
  String _summaryLanguage = 'Auto Detect';
  String _outputFormat = 'Text'; // 'Text' or 'PDF'
  final TextEditingController _customInstructionCtrl = TextEditingController();

  // Result state
  AiSummaryResult? _summaryResult;
  String? _txtFilePath;
  String? _pdfFilePath;

  static const List<String> _lengthOptions = [
    'Short (≈ 2–4 points)',
    'Medium (≈ 5–8 points)',
    'Long (≈ 10–15 points)',
    'Custom',
  ];

  static const List<String> _languageOptions = [
    'Auto Detect',
    'English',
    'Tamil',
    'Hindi',
    'Telugu',
    'Malayalam',
    'Kannada',
    'French',
    'German',
    'Spanish',
    'Arabic',
    'Bengali',
    'Marathi',
    'Gujarati',
    'Chinese',
    'Japanese',
  ];

  @override
  void initState() {
    super.initState();
    _fileSizeBytes = widget.originalSizeBytes;
    _probeDocument();
  }

  @override
  void dispose() {
    _customInstructionCtrl.dispose();
    super.dispose();
  }

  Future<void> _probeDocument() async {
    try {
      final file = File(widget.filePath);
      if (await file.exists()) {
        final len = await file.length();
        int pages = 0;
        try {
          pages = await LocalPdfService.getPageCount(file);
        } catch (_) {}
        if (mounted) {
          setState(() {
            _fileSizeBytes = len;
            _totalPages = pages;
          });
        }
      }
    } catch (_) {}
  }

  String _lengthApiValue() {
    if (_summaryLength.startsWith('Short')) return 'short';
    if (_summaryLength.startsWith('Long')) return 'long';
    if (_summaryLength == 'Custom') return 'custom';
    return 'medium';
  }

  String _buildFormattedSummaryText(AiSummaryResult res) {
    final sb = StringBuffer();
    sb.writeln('=== ${widget.fileName} (${_mode.label}) ===');
    sb.writeln('Summary Language: $_summaryLanguage | Pages: ${res.totalPages}');
    sb.writeln();
    sb.writeln('OVERVIEW:');
    sb.writeln(res.summary.trim());
    if (res.keyTopics.isNotEmpty) {
      sb.writeln('\nKEY POINTS:');
      for (final t in res.keyTopics) {
        sb.writeln('• $t');
      }
    }
    if (res.importantFindings.isNotEmpty) {
      sb.writeln('\nIMPORTANT FINDINGS:');
      for (final f in res.importantFindings) {
        sb.writeln('• $f');
      }
    }
    if (res.conclusion.trim().isNotEmpty) {
      sb.writeln('\nCONCLUSION:');
      sb.writeln(res.conclusion.trim());
    }
    return sb.toString();
  }

  Future<void> _generateSummary() async {
    if (_isProcessing) return;
    if (_mode == SummaryMode.custom &&
        _customInstructionCtrl.text.trim().isEmpty) {
      setState(() {
        _errorMessage =
            'Please enter custom instructions for Custom Summary mode.';
      });
      return;
    }

    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });

    try {
      final file = File(widget.filePath);
      if (!await file.exists()) {
        throw Exception('Attached PDF file no longer exists on device.');
      }
      final res = await AiIntelligenceApiService.summarizeWithOcrFallback(
        file: file,
        fileName: widget.fileName,
        mode: _mode,
        customInstruction: _mode == SummaryMode.custom
            ? _customInstructionCtrl.text.trim()
            : null,
        language: _summaryLanguage,
        summaryLength: _lengthApiValue(),
      );

      if (res.summary.trim().isEmpty) {
        throw Exception('AI provider returned an empty summary.');
      }

      final fullText = _buildFormattedSummaryText(res);
      final vaultDir = await LocalPdfService.getLocalVaultDirectory();
      final baseName = widget.fileName
          .replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '')
          .replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
      final ts = DateTime.now().millisecondsSinceEpoch % 100000;

      final txtFile = File(
        '${vaultDir.path}${Platform.pathSeparator}${baseName}_summary_$ts.txt',
      );
      await txtFile.writeAsString(fullText, flush: true);

      String? pdfPath;
      if (_outputFormat == 'PDF') {
        final pdfDoc = await LocalPdfIntelligenceService.exportTextToPdf(
          title: '${widget.fileName} — AI Summary',
          textContent: fullText,
          subtitle: 'Language: $_summaryLanguage | Pages: ${res.totalPages}',
          keyTopics: res.keyTopics,
          isRtl: _summaryLanguage == 'Arabic',
        );
        pdfPath = pdfDoc.storagePath;
      }

      if (!mounted) return;
      setState(() {
        _summaryResult = res;
        _txtFilePath = txtFile.path;
        _pdfFilePath = pdfPath;
        _isProcessing = false;
      });

      final primaryOut =
          _outputFormat == 'PDF' && pdfPath != null ? pdfPath : txtFile.path;
      context.read<AiAssistantProvider>().recordWorkspaceToolResult(
            messageId: widget.messageId,
            toolId: 'pdf_summarize',
            toolName: 'AI PDF Summarizer',
            success: true,
            outputFilePath: primaryOut,
            outputFileName: primaryOut.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(primaryOut).lengthSync(),
            originalFileSize: _fileSizeBytes,
            outputMimeType:
                _outputFormat == 'PDF' ? 'application/pdf' : 'text/plain',
            textContent: fullText,
            completionMessage:
                'Generated ${_mode.label} summary in $_summaryLanguage (${res.totalPages} page(s)).',
          );
    } catch (e) {
      final msg = e.toString().replaceFirst('Exception: ', '');
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _errorMessage = msg;
      });
      context.read<AiAssistantProvider>().recordWorkspaceToolResult(
            messageId: widget.messageId,
            toolId: 'pdf_summarize',
            toolName: 'AI PDF Summarizer',
            success: false,
            originalFileSize: _fileSizeBytes,
            errorMessage: msg,
          );
    }
  }

  Future<String> _ensurePdfExported() async {
    if (_pdfFilePath != null && File(_pdfFilePath!).existsSync()) {
      return _pdfFilePath!;
    }
    final res = _summaryResult!;
    final fullText = _buildFormattedSummaryText(res);
    final pdfDoc = await LocalPdfIntelligenceService.exportTextToPdf(
      title: '${widget.fileName} — AI Summary',
      textContent: fullText,
      subtitle: 'Language: $_summaryLanguage | Pages: ${res.totalPages}',
      keyTopics: res.keyTopics,
      isRtl: _summaryLanguage == 'Arabic',
    );
    _pdfFilePath = pdfDoc.storagePath;
    return _pdfFilePath!;
  }

  void _showFullSummaryModal() {
    if (_summaryResult == null) return;
    final fullText = _buildFormattedSummaryText(_summaryResult!);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: VertexToolColors.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.82,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 10, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Full AI Summary ($_summaryLanguage)',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: VertexToolColors.primaryText(ctx),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.copy_rounded, size: 20),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: fullText));
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(
                              content: Text('Summary copied to clipboard.')),
                        );
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: SelectableText(
                    fullText,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.55,
                      color: VertexToolColors.primaryText(ctx),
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

  @override
  Widget build(BuildContext context) {
    final res = _summaryResult;
    final hasResult = res != null;

    return Scaffold(
      backgroundColor: VertexToolColors.background(context),
      body: Column(
        children: [
          const VertexToolHeader(subtitle: 'AI PDF Summarizer'),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  VertexAttachedPdfCard(
                    fileName: widget.fileName,
                    pageCount: _totalPages > 0 ? _totalPages : null,
                    sizeBytes: _fileSizeBytes,
                    onView: () => VertexPdfOutputActions.viewPdf(
                      context,
                      filePath: widget.filePath,
                      title: widget.fileName,
                    ),
                    onRemove: () {
                      context.read<AiAssistantProvider>().detachDocument();
                      Navigator.of(context).pop();
                    },
                  ),
                  const SizedBox(height: 16),
                  _buildWorkflowDiagram(context),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Icon(Icons.tune_rounded,
                          size: 18,
                          color: VertexToolColors.secondaryText(context)),
                      const SizedBox(width: 8),
                      Text(
                        'Summarize Options',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: VertexToolColors.primaryText(context),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: _buildModeCard(
                          mode: SummaryMode.quick,
                          title: 'Quick',
                          subtitle: '(1–2 min)',
                          icon: Icons.bolt_rounded,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _buildModeCard(
                          mode: SummaryMode.detailed,
                          title: 'Detailed',
                          subtitle: '(Key points +\nsummary)',
                          icon: Icons.description_outlined,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _buildModeCard(
                          mode: SummaryMode.custom,
                          title: 'Custom',
                          subtitle: '(Choose\nlength)',
                          icon: Icons.settings_outlined,
                        ),
                      ),
                    ],
                  ),
                  if (_mode == SummaryMode.custom) ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: _customInstructionCtrl,
                      maxLines: 2,
                      style: TextStyle(
                        color: VertexToolColors.primaryText(context),
                        fontSize: 13,
                      ),
                      decoration: InputDecoration(
                        labelText: 'Custom Summary Instructions',
                        hintText: 'e.g. Focus on financial figures and risks',
                        filled: true,
                        fillColor: VertexToolColors.cardSurface(context),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  _buildRowDropdown(
                    icon: Icons.short_text_rounded,
                    label: 'Summary Length',
                    value: _summaryLength,
                    items: _lengthOptions,
                    onChanged: (val) {
                      if (val != null) setState(() => _summaryLength = val);
                    },
                  ),
                  const SizedBox(height: 10),
                  _buildRowDropdown(
                    icon: Icons.translate_rounded,
                    label: 'Summary Language',
                    value: _summaryLanguage,
                    items: _languageOptions,
                    onChanged: (val) {
                      if (val != null) setState(() => _summaryLanguage = val);
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        flex: 4,
                        child: Container(
                          height: 46,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: VertexToolColors.cardSurface(context),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                                color: VertexToolColors.border(context)),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.article_outlined,
                                  size: 17,
                                  color:
                                      VertexToolColors.secondaryText(context)),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  'Output Format',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color:
                                        VertexToolColors.primaryText(context),
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: _buildFormatChip('Text', Icons.notes_rounded),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child:
                            _buildFormatChip('PDF', Icons.picture_as_pdf_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  VertexPrimaryGradientButton(
                    label: hasResult ? 'Regenerate Summary' : 'Generate Summary',
                    icon: Icons.auto_awesome_rounded,
                    isLoading: _isProcessing,
                    onPressed: _isProcessing ? null : _generateSummary,
                  ),
                  if (_errorMessage != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.red.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: Colors.red.withValues(alpha: 0.4)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _errorMessage!,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: VertexToolColors.isDark(context)
                                  ? Colors.red.shade200
                                  : Colors.red.shade800,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              onPressed:
                                  _isProcessing ? null : _generateSummary,
                              icon: const Icon(Icons.refresh_rounded, size: 16),
                              label: const Text('Retry'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (hasResult) ...[
                    const SizedBox(height: 14),
                    _buildSummaryResultCard(context, res),
                  ],
                ],
              ),
            ),
          ),
          if (hasResult)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: VertexSecondaryButton(
                            label: 'View Full',
                            icon: Icons.visibility_outlined,
                            onPressed: _showFullSummaryModal,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: VertexSecondaryButton(
                            label: 'TXT',
                            icon: Icons.download_rounded,
                            onPressed: _txtFilePath != null
                                ? () => VertexPdfOutputActions.downloadFile(
                                      context,
                                      filePath: _txtFilePath!,
                                    )
                                : null,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: VertexSecondaryButton(
                            label: 'PDF',
                            icon: Icons.picture_as_pdf_outlined,
                            onPressed: () async {
                              final path = await _ensurePdfExported();
                              if (!context.mounted) return;
                              await VertexPdfOutputActions.downloadFile(
                                context,
                                filePath: path,
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    SizedBox(
                      width: double.infinity,
                      child: VertexSecondaryButton(
                        label: 'Save to Local Vault',
                        icon: Icons.folder_copy_outlined,
                        onPressed: () async {
                          final path = _outputFormat == 'PDF'
                              ? await _ensurePdfExported()
                              : _txtFilePath!;
                          if (!context.mounted) return;
                          await VertexPdfOutputActions.saveToLocalVault(
                            context,
                            filePath: path,
                            title: '${widget.fileName} Summary',
                            mimeType: _outputFormat == 'PDF'
                                ? 'application/pdf'
                                : 'text/plain',
                          );
                        },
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

  Widget _buildWorkflowDiagram(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        Container(
          width: 56,
          height: 64,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.grey.shade300),
          ),
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: VertexToolColors.pdfRed,
                borderRadius: BorderRadius.circular(4),
              ),
              child: const Text(
                'PDF',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ),
        Icon(Icons.arrow_forward_rounded,
            color: VertexToolColors.secondaryText(context)),
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: VertexToolColors.primaryGradient,
            boxShadow: [
              BoxShadow(
                color: VertexToolColors.purple.withValues(alpha: 0.45),
                blurRadius: 16,
              ),
            ],
          ),
          child: const Center(
            child: Text(
              'AI',
              style: TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
        Icon(Icons.arrow_forward_rounded,
            color: VertexToolColors.secondaryText(context)),
        Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: 58,
              height: 64,
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.grey.shade300),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Summary',
                    style: TextStyle(
                      fontSize: 8.5,
                      fontWeight: FontWeight.w800,
                      color: VertexToolColors.purple,
                    ),
                  ),
                  SizedBox(height: 6),
                  Divider(height: 4, thickness: 2),
                  Divider(height: 6, thickness: 2),
                  Divider(height: 6, thickness: 2),
                ],
              ),
            ),
            const Positioned(
              bottom: -4,
              right: -4,
              child: CircleAvatar(
                radius: 10,
                backgroundColor: VertexToolColors.successGreen,
                child: Icon(Icons.check_rounded, color: Colors.white, size: 13),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildModeCard({
    required SummaryMode mode,
    required String title,
    required String subtitle,
    required IconData icon,
  }) {
    final selected = _mode == mode;
    return GestureDetector(
      onTap: _isProcessing ? null : () => setState(() => _mode = mode),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        height: 64,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? VertexToolColors.purple.withValues(alpha: 0.16)
              : VertexToolColors.cardSurface(context),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? VertexToolColors.purple
                : VertexToolColors.border(context),
            width: selected ? 1.5 : 1.0,
          ),
        ),
        child: Stack(
          children: [
            Row(
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: selected
                      ? VertexToolColors.purpleLight
                      : VertexToolColors.secondaryText(context),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: VertexToolColors.primaryText(context),
                        ),
                      ),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 9.5,
                          color: VertexToolColors.secondaryText(context),
                          height: 1.15,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (selected)
              const Positioned(
                top: 0,
                right: 0,
                child: CircleAvatar(
                  radius: 8,
                  backgroundColor: Colors.white,
                  child: Icon(Icons.check_rounded,
                      size: 11, color: VertexToolColors.purple),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildRowDropdown({
    required IconData icon,
    required String label,
    required String value,
    required List<String> items,
    required ValueChanged<String?> onChanged,
  }) {
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: VertexToolColors.cardSurface(context),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: VertexToolColors.border(context)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 17, color: VertexToolColors.secondaryText(context)),
          const SizedBox(width: 8),
          Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: VertexToolColors.primaryText(context),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: value,
                isExpanded: true,
                isDense: true,
                dropdownColor: VertexToolColors.cardSurface(context),
                style: TextStyle(
                  fontSize: 12.5,
                  color: VertexToolColors.secondaryText(context),
                ),
                items: items
                    .map((e) => DropdownMenuItem(
                          value: e,
                          child: Text(e, overflow: TextOverflow.ellipsis),
                        ))
                    .toList(),
                onChanged: _isProcessing ? null : onChanged,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFormatChip(String format, IconData icon) {
    final selected = _outputFormat == format;
    return GestureDetector(
      onTap: _isProcessing ? null : () => setState(() => _outputFormat = format),
      child: Container(
        height: 46,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: selected
              ? VertexToolColors.purple.withValues(alpha: 0.16)
              : VertexToolColors.cardSurface(context),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? VertexToolColors.purple
                : VertexToolColors.border(context),
            width: selected ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon,
                size: 16,
                color: selected
                    ? VertexToolColors.purpleLight
                    : VertexToolColors.secondaryText(context)),
            const SizedBox(width: 6),
            Text(
              format,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: VertexToolColors.primaryText(context),
              ),
            ),
            if (selected) ...[
              const SizedBox(width: 4),
              const Icon(Icons.check_circle,
                  size: 14, color: VertexToolColors.purpleLight),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryResultCard(BuildContext context, AiSummaryResult res) {
    final fullText = _buildFormattedSummaryText(res);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: VertexToolColors.cardSurface(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: VertexToolColors.border(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.article_outlined,
                  size: 18, color: VertexToolColors.purpleLight),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'AI Summary • $_summaryLanguage',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: VertexToolColors.primaryText(context),
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.copy_rounded, size: 18),
                tooltip: 'Copy Summary',
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: fullText));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Copied summary.')),
                  );
                },
              ),
              IconButton(
                icon: const Icon(Icons.share_outlined, size: 18),
                tooltip: 'Share Summary',
                onPressed: () =>
                    SharePlus.instance.share(ShareParams(text: fullText)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            res.summary.trim(),
            style: TextStyle(
              fontSize: 12.5,
              height: 1.45,
              color: VertexToolColors.primaryText(context),
            ),
          ),
          if (res.keyTopics.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: VertexToolColors.elevatedSurface(context),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '📌 Key Points',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: VertexToolColors.primaryText(context),
                ),
              ),
            ),
            const SizedBox(height: 6),
            for (final topic in res.keyTopics)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '• $topic',
                  style: TextStyle(
                    fontSize: 12,
                    color: VertexToolColors.secondaryText(context),
                  ),
                ),
              ),
          ],
          if (res.importantFindings.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Important Findings',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: VertexToolColors.primaryText(context),
              ),
            ),
            const SizedBox(height: 4),
            for (final finding in res.importantFindings)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  '• $finding',
                  style: TextStyle(
                    fontSize: 12,
                    color: VertexToolColors.secondaryText(context),
                  ),
                ),
              ),
          ],
          if (res.conclusion.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Conclusion',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: VertexToolColors.primaryText(context),
              ),
            ),
            const SizedBox(height: 3),
            Text(
              res.conclusion.trim(),
              style: TextStyle(
                fontSize: 12,
                color: VertexToolColors.secondaryText(context),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
