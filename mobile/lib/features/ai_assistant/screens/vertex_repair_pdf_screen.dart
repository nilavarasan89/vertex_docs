import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import '../../../core/network/api_client.dart';
import '../../../core/utils/file_utils.dart';
import '../../pdf_tools/services/local_pdf_service.dart';
import '../providers/ai_assistant_provider.dart';
import '../widgets/vertex_tool_scaffold.dart';

class VertexRepairPdfScreen extends StatefulWidget {
  final String filePath;
  final String fileName;
  final int originalSizeBytes;
  final String messageId;

  const VertexRepairPdfScreen({
    super.key,
    required this.filePath,
    required this.fileName,
    required this.originalSizeBytes,
    required this.messageId,
  });

  @override
  State<VertexRepairPdfScreen> createState() => _VertexRepairPdfScreenState();
}

class _VertexRepairPdfScreenState extends State<VertexRepairPdfScreen> {
  int? _pageCount;
  int _fileSizeBytes = 0;
  bool _isProcessing = false;
  String? _errorMessage;
  String? _warningMessage;

  // Repair options (Reference Image 3)
  bool _fixFileStructure = true;
  bool _recoverPages = false;
  bool _fixContent = false;
  bool _fixFormatting = false;

  // Output state
  String? _repairedFilePath;
  String? _repairedFileName;
  int _repairedSizeBytes = 0;
  int _recoveredPages = 0;
  List<String> _repairsApplied = [];

  @override
  void initState() {
    super.initState();
    _fileSizeBytes = widget.originalSizeBytes;
    _probeFile();
  }

  Future<void> _probeFile() async {
    try {
      final file = File(widget.filePath);
      if (await file.exists()) {
        final len = await file.length();
        int? pages;
        try {
          pages = await LocalPdfService.getPageCount(file);
        } catch (_) {
          // Damaged PDFs may fail page counting; never block repair!
          pages = null;
        }
        if (mounted) {
          setState(() {
            _fileSizeBytes = len;
            _pageCount = pages;
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _runRepair() async {
    if (_isProcessing) return;
    if (!_fixFileStructure && !_recoverPages && !_fixContent && !_fixFormatting) {
      setState(() {
        _errorMessage = 'Please select at least one repair option.';
      });
      return;
    }

    setState(() {
      _isProcessing = true;
      _errorMessage = null;
      _warningMessage = null;
      _repairedFilePath = null;
      _repairsApplied = [];
    });

    try {
      final file = File(widget.filePath);
      if (!await file.exists()) {
        throw Exception('Attached PDF file no longer exists on device.');
      }
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        throw Exception('Attached PDF file is empty (0 bytes).');
      }

      String? outPath;
      String outName =
          '${widget.fileName.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '')}_repaired.pdf';
      int outSize = 0;
      int recovered = 0;
      final applied = <String>[];
      String? warning;

      // Try backend /api/pdf/repair first for full structural & cross-ref recovery
      bool backendHandled = false;
      try {
        final resp = await ApiClient.multipartPost(
          '/pdf/repair',
          files: [
            http.MultipartFile.fromBytes(
              'file',
              bytes,
              filename: widget.fileName,
            ),
          ],
          fields: {
            'saveToVault': 'false',
            'returnBase64': 'true',
            'fixFileStructure': _fixFileStructure.toString(),
            'recoverPages': _recoverPages.toString(),
            'fixContent': _fixContent.toString(),
            'fixFormatting': _fixFormatting.toString(),
          },
          requiresAuth: true,
        );
        backendHandled = true;
        final isRepaired = resp['isRepaired'] == true;
        if (!isRepaired) {
          throw Exception(
            resp['error']?.toString() ??
                resp['message']?.toString() ??
                'PDF recovery was unsuccessful.',
          );
        }
        final b64 = resp['repairedPdfBase64']?.toString();
        if (b64 == null || b64.isEmpty) {
          throw Exception('Backend did not return repaired PDF data.');
        }
        final repairedBytes = base64Decode(b64);
        // Verify resulting PDF can be opened
        final checkDoc = sf.PdfDocument(inputBytes: repairedBytes);
        recovered = checkDoc.pages.count;
        checkDoc.dispose();

        final vaultDir = await LocalPdfService.getLocalVaultDirectory();
        final ts = DateTime.now().millisecondsSinceEpoch % 100000;
        outName =
            '${widget.fileName.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '')}_repaired_$ts.pdf';
        final outFile = File('${vaultDir.path}${Platform.pathSeparator}$outName');
        await outFile.writeAsBytes(repairedBytes, flush: true);
        outPath = outFile.path;
        outSize = await outFile.length();
        if (resp['repairsApplied'] is List) {
          applied.addAll(
            (resp['repairsApplied'] as List).map((e) => e.toString()),
          );
        }
      } catch (backendErr) {
        final errStr = backendErr.toString();
        // If backend explicitly reported unrecoverable PDF (422), do not mask it
        if (backendHandled || errStr.contains('irreparably') || errStr.contains('422')) {
          rethrow;
        }
        // Offline / network fallback to on-device structural repair
        final localRes = await LocalPdfService.repairPdf(file);
        if (!localRes.isRepaired || localRes.document?.storagePath == null) {
          throw Exception(
            localRes.error ?? 'PDF is irreparably damaged and could not be recovered.',
          );
        }
        outPath = localRes.document!.storagePath!;
        outName = localRes.document!.fileName;
        outSize = localRes.document!.fileSizeBytes;
        recovered = localRes.recoveredPages;
        applied.addAll(localRes.repairsApplied);
      }

      if (_fixContent || _fixFormatting) {
        warning =
            'Structural repair and readable page recovery completed. Note: permanently deleted or overwritten binary content streams cannot be reconstructed if missing from the file.';
      }

      if (!mounted) return;
      setState(() {
        _repairedFilePath = outPath;
        _repairedFileName = outName;
        _repairedSizeBytes = outSize;
        _recoveredPages = recovered;
        _repairsApplied = applied;
        _warningMessage = warning;
        _isProcessing = false;
      });

      context.read<AiAssistantProvider>().recordWorkspaceToolResult(
            messageId: widget.messageId,
            toolId: 'pdf_repair',
            toolName: 'Repair PDF',
            success: true,
            outputFilePath: outPath,
            outputFileName: outName,
            outputFileSize: outSize,
            originalFileSize: _fileSizeBytes,
            outputMimeType: 'application/pdf',
            completionMessage:
                'Repaired "${widget.fileName}" successfully ($recovered page(s) recovered).',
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
            toolId: 'pdf_repair',
            toolName: 'Repair PDF',
            success: false,
            originalFileSize: _fileSizeBytes,
            errorMessage: msg,
          );
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasOutput =
        _repairedFilePath != null && File(_repairedFilePath!).existsSync();

    return Scaffold(
      backgroundColor: VertexToolColors.background(context),
      body: Column(
        children: [
          const VertexToolHeader(subtitle: 'Repair PDF'),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  VertexAttachedPdfCard(
                    fileName: widget.fileName,
                    pageCount: _pageCount,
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
                  const SizedBox(height: 18),
                  _buildWorkflowDiagram(context),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Icon(
                        Icons.settings_outlined,
                        size: 18,
                        color: VertexToolColors.secondaryText(context),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Repair Options',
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
                        child: _buildOptionTile(
                          title: 'Fix File Structure',
                          subtitle: 'Repair corrupted data',
                          icon: Icons.build_circle_outlined,
                          selected: _fixFileStructure,
                          onTap: () => setState(
                              () => _fixFileStructure = !_fixFileStructure),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _buildOptionTile(
                          title: 'Recover Pages',
                          subtitle: 'Restore missing pages',
                          icon: Icons.layers_outlined,
                          selected: _recoverPages,
                          onTap: () =>
                              setState(() => _recoverPages = !_recoverPages),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: _buildOptionTile(
                          title: 'Fix Content',
                          subtitle: 'Restore text & images',
                          icon: Icons.image_outlined,
                          selected: _fixContent,
                          onTap: () =>
                              setState(() => _fixContent = !_fixContent),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _buildOptionTile(
                          title: 'Fix Formatting',
                          subtitle: 'Maintain original layout',
                          icon: Icons.text_fields_rounded,
                          selected: _fixFormatting,
                          onTap: () =>
                              setState(() => _fixFormatting = !_fixFormatting),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _buildFeaturesCard(context),
                  if (_errorMessage != null) ...[
                    const SizedBox(height: 14),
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
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              onPressed: _isProcessing ? null : _runRepair,
                              icon: const Icon(Icons.refresh_rounded, size: 16),
                              label: const Text('Retry'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (_warningMessage != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.amber.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: Colors.amber.withValues(alpha: 0.4)),
                      ),
                      child: Text(
                        _warningMessage!,
                        style: TextStyle(
                          fontSize: 12,
                          color: VertexToolColors.isDark(context)
                              ? Colors.amber.shade200
                              : Colors.amber.shade900,
                        ),
                      ),
                    ),
                  ],
                  if (hasOutput) ...[
                    const SizedBox(height: 14),
                    _buildResultCard(context),
                  ],
                ],
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  VertexPrimaryGradientButton(
                    label: hasOutput ? 'Repair PDF Again' : 'Repair PDF',
                    icon: Icons.auto_awesome_rounded,
                    isLoading: _isProcessing,
                    onPressed: _isProcessing ? null : _runRepair,
                  ),
                  if (hasOutput) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: VertexSecondaryButton(
                            label: 'View Repaired PDF',
                            icon: Icons.visibility_outlined,
                            onPressed: () => VertexPdfOutputActions.viewPdf(
                              context,
                              filePath: _repairedFilePath!,
                              title: _repairedFileName ?? 'Repaired PDF',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: VertexSecondaryButton(
                            label: 'Download PDF',
                            icon: Icons.download_rounded,
                            onPressed: () =>
                                VertexPdfOutputActions.downloadFile(
                              context,
                              filePath: _repairedFilePath!,
                              preferredFileName: _repairedFileName,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: VertexSecondaryButton(
                            label: 'Share PDF',
                            icon: Icons.share_outlined,
                            onPressed: () => VertexPdfOutputActions.shareFile(
                              context,
                              filePath: _repairedFilePath!,
                              subject: _repairedFileName,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: VertexSecondaryButton(
                            label: 'Save to Local Vault',
                            icon: Icons.folder_copy_outlined,
                            onPressed: () =>
                                VertexPdfOutputActions.saveToLocalVault(
                              context,
                              filePath: _repairedFilePath!,
                              title: _repairedFileName ?? 'Repaired PDF',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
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
        Column(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 58,
                  height: 68,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: VertexToolColors.pdfRed,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Text(
                        'PDF',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ),
                const Positioned(
                  bottom: -5,
                  right: -6,
                  child: Icon(
                    Icons.warning_rounded,
                    color: VertexToolColors.pdfRed,
                    size: 24,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Corrupted /\nDamaged PDF',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: VertexToolColors.primaryText(context),
              ),
            ),
          ],
        ),
        Icon(
          Icons.arrow_forward_rounded,
          color: VertexToolColors.secondaryText(context),
        ),
        Container(
          width: 68,
          height: 68,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: VertexToolColors.primaryGradient,
            boxShadow: [
              BoxShadow(
                color: VertexToolColors.purple.withValues(alpha: 0.45),
                blurRadius: 18,
                spreadRadius: 1,
              ),
            ],
          ),
          child: const Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                'AI',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                'Repair',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        Icon(
          Icons.arrow_forward_rounded,
          color: VertexToolColors.secondaryText(context),
        ),
        Column(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 58,
                  height: 68,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: VertexToolColors.pdfRed,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Text(
                        'PDF',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ),
                const Positioned(
                  bottom: -4,
                  right: -4,
                  child: CircleAvatar(
                    radius: 10,
                    backgroundColor: VertexToolColors.successGreen,
                    child: Icon(
                      Icons.check_rounded,
                      color: Colors.white,
                      size: 13,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Repaired PDF\n(Open & Usable)',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: VertexToolColors.primaryText(context),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildOptionTile({
    required String title,
    required String subtitle,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: _isProcessing ? null : onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.all(10),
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
          children: [
            Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                color: selected ? Colors.white : Colors.transparent,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                  color: selected
                      ? Colors.white
                      : VertexToolColors.secondaryText(context),
                ),
              ),
              child: selected
                  ? const Icon(
                      Icons.check_rounded,
                      size: 14,
                      color: VertexToolColors.purple,
                    )
                  : null,
            ),
            const SizedBox(width: 8),
            Icon(
              icon,
              size: 18,
              color: selected
                  ? VertexToolColors.purpleLight
                  : VertexToolColors.secondaryText(context),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: VertexToolColors.primaryText(context),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 10,
                      color: VertexToolColors.secondaryText(context),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFeaturesCard(BuildContext context) {
    final isDark = VertexToolColors.isDark(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? [const Color(0xFF281B4B), const Color(0xFF1A1330)]
              : [const Color(0xFFF3EEFF), const Color(0xFFEDE9FE)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: VertexToolColors.purple.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.auto_awesome_rounded,
                size: 16,
                color: VertexToolColors.purpleLight,
              ),
              const SizedBox(width: 6),
              Text(
                'AI Repair Features',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: VertexToolColors.primaryText(context),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _featureItem(
                  context,
                  Icons.shield_outlined,
                  'Safe & Secure',
                  'No data loss',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _featureItem(
                  context,
                  Icons.bolt_rounded,
                  'Quick Repair',
                  'Get fixed PDF in seconds',
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _featureItem(
                  context,
                  Icons.layers_outlined,
                  'Multiple Issues',
                  'Fix format, pages & more',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _featureItem(
                  context,
                  Icons.check_circle_outline_rounded,
                  'High Compatibility',
                  'Works with most PDF files',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _featureItem(
    BuildContext context,
    IconData icon,
    String title,
    String sub,
  ) {
    return Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: VertexToolColors.purple.withValues(alpha: 0.25),
          ),
          child: Icon(icon, size: 16, color: VertexToolColors.purpleLight),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: VertexToolColors.primaryText(context),
                ),
              ),
              Text(
                sub,
                style: TextStyle(
                  fontSize: 10,
                  color: VertexToolColors.secondaryText(context),
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildResultCard(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: VertexToolColors.successGreen.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: VertexToolColors.successGreen.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.check_circle_rounded,
                color: VertexToolColors.successGreen,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Repaired PDF Ready ($_recoveredPages pages • ${FileUtils.formatBytes(_repairedSizeBytes)})',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: VertexToolColors.primaryText(context),
                  ),
                ),
              ),
            ],
          ),
          if (_repairsApplied.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final item in _repairsApplied)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  '• $item',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: VertexToolColors.secondaryText(context),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
