import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../../../core/theme/ai_agent_theme.dart';
import '../../pdf_intelligence/services/ocr_service.dart';
import '../services/local_image_history_service.dart';
import '../widgets/vertex_chatbot_app_bar.dart';
import 'ai_chat_screen.dart';
import 'image_editor_screen.dart';
import 'image_preview_screen.dart';

/// Screen 6 – Image Analysis with OCR:
/// Uploaded image preview, real OCR text extraction via OcrService,
/// Summarize, Convert to PDF, Copy, and Share actions.
class ImageOcrAnalysisScreen extends StatefulWidget {
  final String imagePath;

  const ImageOcrAnalysisScreen({super.key, required this.imagePath});

  @override
  State<ImageOcrAnalysisScreen> createState() => _ImageOcrAnalysisScreenState();
}

class _ImageOcrAnalysisScreenState extends State<ImageOcrAnalysisScreen> {
  final LocalImageHistoryService _historyService = LocalImageHistoryService();

  bool _isExtracting = true;
  String _extractedText = '';
  String? _error;

  @override
  void initState() {
    super.initState();
    _runOcr();
  }

  Future<void> _runOcr() async {
    setState(() {
      _isExtracting = true;
      _error = null;
    });
    try {
      final file = File(widget.imagePath);
      if (!file.existsSync()) {
        throw Exception('Image file not found on device.');
      }
      final text = await OcrService.extractTextFromImage(file);
      final cleaned = text.trim();
      await _historyService.addItem(
        title: file.uri.pathSegments.last,
        filePath: widget.imagePath,
        category: 'analyzed',
        extractedText: cleaned,
      );
      if (!mounted) return;
      setState(() {
        _extractedText = cleaned;
        _isExtracting = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'OCR extraction could not read text: $e';
        _isExtracting = false;
      });
    }
  }

  Future<void> _convertToPdf() async {
    try {
      final doc = pw.Document();
      final file = File(widget.imagePath);
      final imageBytes = file.existsSync() ? await file.readAsBytes() : null;
      final pwImage = imageBytes != null ? pw.MemoryImage(imageBytes) : null;

      doc.addPage(
        pw.MultiPage(
          build: (ctx) => [
            if (pwImage != null)
              pw.Center(
                child: pw.Image(pwImage, height: 280, fit: pw.BoxFit.contain),
              ),
            if (pwImage != null) pw.SizedBox(height: 16),
            pw.Text(
              'Extracted Text (OCR)',
              style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 8),
            pw.Text(
              _extractedText.isNotEmpty
                  ? _extractedText
                  : 'No text detected in image.',
              style: const pw.TextStyle(fontSize: 11),
            ),
          ],
        ),
      );

      final dir = await getApplicationDocumentsDirectory();
      final outPath =
          '${dir.path}/ocr_export_${DateTime.now().millisecondsSinceEpoch}.pdf';
      await File(outPath).writeAsBytes(await doc.save());
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('PDF saved: ${outPath.split('/').last}'),
          backgroundColor: AiAgentTheme.appBarGreen(context),
          action: SnackBarAction(
            label: 'Share',
            textColor: Colors.white,
            onPressed: () => Share.shareXFiles([XFile(outPath)]),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('PDF export failed: $e')),
      );
    }
  }

  void _summarizeInChat() {
    final prompt = _extractedText.isNotEmpty
        ? 'Summarize and organize the following OCR extracted text:\n\n$_extractedText'
        : 'Analyze this image and summarize what it contains.';
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AiChatScreen(initialPrompt: prompt),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final file = File(widget.imagePath);

    return Scaffold(
      backgroundColor: isDark ? AiAgentTheme.backgroundDark : Colors.white,
      appBar: VertexChatbotAppBar(
        title: 'VertexAI',
        leadingIcon: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.18),
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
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
              decoration: const BoxDecoration(
                color: Color(0xFF4ADE80),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
            const Text(
              'Online',
              style: TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined, color: Colors.white),
            tooltip: 'Edit Image',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ImageEditorScreen(imagePath: widget.imagePath),
                ),
              );
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // User Bubble with Image Preview
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 290),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: isDark
                    ? AiAgentTheme.userBubbleDark
                    : AiAgentTheme.userBubbleLight,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isDark
                      ? AiAgentTheme.userBubbleBorderDark
                      : AiAgentTheme.userBubbleBorderLight,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GestureDetector(
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) =>
                              ImagePreviewScreen(imagePaths: [widget.imagePath]),
                        ),
                      );
                    },
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: file.existsSync()
                          ? Image.file(file, height: 150, fit: BoxFit.cover)
                          : const Icon(Icons.broken_image_outlined, size: 64),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Analyze this image and extract the text (OCR).',
                    style: AiAgentTheme.cleanText(
                      context,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // VertexAI Avatar + Label (Screen 5)
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: AiAgentTheme.primaryActionGreen(context),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.auto_awesome_rounded,
                  color: Colors.white,
                  size: 15,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'VertexAI',
                style: AiAgentTheme.cleanText(
                  context,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: AiAgentTheme.primaryActionGreen(context),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // AI OCR Result Card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AiAgentTheme.cardSurface(context),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AiAgentTheme.border(context)),
              boxShadow: AiAgentTheme.softShadow(context),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: AiAgentTheme.primaryActionGreen(context),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(
                        Icons.document_scanner_rounded,
                        color: Colors.white,
                        size: 16,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'OCR Result (Extracted Text)',
                        style: AiAgentTheme.cleanText(
                          context,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (!_isExtracting && _extractedText.isNotEmpty) ...[
                      IconButton(
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        tooltip: 'Copy',
                        onPressed: () {
                          Clipboard.setData(
                              ClipboardData(text: _extractedText));
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Extracted text copied'),
                              duration: Duration(milliseconds: 1200),
                            ),
                          );
                        },
                      ),
                      IconButton(
                        icon: const Icon(Icons.share_outlined, size: 18),
                        tooltip: 'Share',
                        onPressed: () => Share.share(_extractedText),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 12),
                if (_isExtracting)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_error != null)
                  Text(
                    _error!,
                    style: AiAgentTheme.cleanText(
                      context,
                      fontSize: 13,
                      color: Colors.red.shade600,
                    ),
                  )
                else
                  SelectableText(
                    _extractedText.isNotEmpty
                        ? _extractedText
                        : 'No readable text was detected in this image.',
                    style: AiAgentTheme.cleanText(
                      context,
                      fontSize: 13.5,
                      height: 1.5,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Action Chips: Summarize | Convert to PDF
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _isExtracting ? null : _summarizeInChat,
                style: OutlinedButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                  side: BorderSide(
                    color: AiAgentTheme.primaryActionGreen(context),
                  ),
                ),
                icon: Icon(
                  Icons.auto_awesome_rounded,
                  size: 16,
                  color: AiAgentTheme.primaryActionGreen(context),
                ),
                label: Text(
                  'Summarize',
                  style: AiAgentTheme.cleanText(
                    context,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AiAgentTheme.primaryActionGreen(context),
                  ),
                ),
              ),
              ElevatedButton.icon(
                onPressed: _isExtracting ? null : _convertToPdf,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AiAgentTheme.primaryActionGreen(context),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
                icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                label: const Text(
                  'Convert to PDF',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
