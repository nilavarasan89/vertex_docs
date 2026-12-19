import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../pdf_intelligence/models/ocr_models.dart';
import '../../pdf_intelligence/services/intelligent_ocr_engine.dart';
import '../../pdf_tools/services/extraction_format_engine.dart';
import '../../pdf_tools/services/local_pdf_service.dart';
import '../providers/ai_assistant_provider.dart';
import '../widgets/vertex_tool_scaffold.dart';

class VertexOcrPdfScreen extends StatefulWidget {
  final String filePath;
  final String fileName;
  final int originalSizeBytes;
  final String messageId;

  const VertexOcrPdfScreen({
    super.key,
    required this.filePath,
    required this.fileName,
    required this.originalSizeBytes,
    required this.messageId,
  });

  @override
  State<VertexOcrPdfScreen> createState() => _VertexOcrPdfScreenState();
}

class _VertexOcrPdfScreenState extends State<VertexOcrPdfScreen> {
  int _totalPages = 0;
  int _fileSizeBytes = 0;
  bool _isProcessing = false;
  double _progress = 0.0;
  String _stageText = '';
  String? _errorMessage;
  String? _warningMessage;

  // Options matching Reference Image 4
  bool _extractTextAndImages = false;
  String _selectedLanguage = 'Auto Detect';
  String _pageRangeMode = 'All Pages';
  final TextEditingController _customRangeCtrl =
      TextEditingController(text: '1-3');

  // Result state
  OcrProcessingResult? _ocrResult;
  String _extractedText = '';
  int _extractedImagesCount = 0;

  static const List<String> _languageOptions = [
    'Auto Detect',
    'English',
    'Hindi',
    'Tamil',
    'Telugu',
    'Malayalam',
    'Kannada',
    'Spanish',
    'French',
    'German',
    'Chinese',
    'Japanese',
    'Korean',
  ];

  // ML Kit supports Latin, Devanagari, Chinese, Japanese and Korean models for
  // scanned OCR. Tamil, Telugu, Malayalam and Kannada have no on-device model:
  // digital PDF text in those scripts is still extracted, but scanned image
  // pages cannot be recognised by ML Kit.
  static const Set<String> _scannedUnsupportedLanguages = {
    'Tamil',
    'Telugu',
    'Malayalam',
    'Kannada',
  };

  @override
  void initState() {
    super.initState();
    _fileSizeBytes = widget.originalSizeBytes;
    _probeDocument();
  }

  @override
  void dispose() {
    _customRangeCtrl.dispose();
    super.dispose();
  }

  Future<void> _probeDocument() async {
    try {
      final file = File(widget.filePath);
      if (await file.exists()) {
        final len = await file.length();
        final pages = await LocalPdfService.getPageCount(file);
        if (mounted) {
          setState(() {
            _fileSizeBytes = len;
            _totalPages = pages;
          });
        }
      }
    } catch (_) {}
  }

  List<int>? _parsePageRange(String raw, int maxPages) {
    final pages = <int>{};
    for (final part in raw.split(',')) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.contains('-')) {
        final bounds = trimmed.split('-');
        if (bounds.length != 2) return null;
        final s = int.tryParse(bounds[0].trim());
        final e = int.tryParse(bounds[1].trim());
        if (s == null || e == null || s < 1 || e > maxPages || s > e) {
          return null;
        }
        for (int p = s; p <= e; p++) {
          pages.add(p);
        }
      } else {
        final p = int.tryParse(trimmed);
        if (p == null || p < 1 || p > maxPages) return null;
        pages.add(p);
      }
    }
    if (pages.isEmpty) return null;
    final list = pages.toList()..sort();
    return list;
  }

  OcrLanguage _mapLanguage(String label) {
    switch (label) {
      case 'Hindi':
        return OcrLanguage.hindi;
      case 'Tamil':
        return OcrLanguage.tamil;
      case 'Telugu':
        return OcrLanguage.telugu;
      case 'Malayalam':
        return OcrLanguage.malayalam;
      case 'Kannada':
        return OcrLanguage.kannada;
      case 'Spanish':
        return OcrLanguage.spanish;
      case 'French':
        return OcrLanguage.french;
      case 'German':
        return OcrLanguage.german;
      default:
        return OcrLanguage.english;
    }
  }

  Future<void> _runOcr() async {
    if (_isProcessing) return;

    List<int>? selectedPages;
    if (_pageRangeMode == 'Custom Page Range') {
      final maxP = _totalPages > 0 ? _totalPages : 9999;
      selectedPages = _parsePageRange(_customRangeCtrl.text, maxP);
      if (selectedPages == null) {
        setState(() {
          _errorMessage =
              'Invalid page range. Use numbers/ranges within 1-${_totalPages > 0 ? _totalPages : 1} (e.g. 1-3, 5).';
        });
        return;
      }
    }

    setState(() {
      _isProcessing = true;
      _progress = 0.05;
      _stageText = 'Analyzing PDF document...';
      _errorMessage = null;
      _warningMessage = null;
    });

    try {
      final file = File(widget.filePath);
      if (!await file.exists()) {
        throw Exception('Attached PDF file no longer exists on device.');
      }

      // 1. Analyze document for scanned vs digital pages
      final analysis = await IntelligentOcrEngine.analyzeDocument(file);

      // 2. Check language support honestly
      final hasScanned = analysis.scannedPages.isNotEmpty;
      String? langWarning;
      if (hasScanned && _scannedUnsupportedLanguages.contains(_selectedLanguage)) {
        langWarning =
            '$_selectedLanguage script is not supported by the on-device scanned OCR engine (ML Kit supports Latin, Devanagari, Chinese, Japanese, Korean). Digital text in $_selectedLanguage will still be extracted, while scanned pages may not be recognized accurately.';
      }

      OcrLanguage lang = OcrLanguage.english;
      if (_selectedLanguage == 'Auto Detect') {
        final detected = await IntelligentOcrEngine.autoDetectLanguage(file);
        lang = detected.detectedLanguages.isNotEmpty
            ? detected.detectedLanguages.first
            : OcrLanguage.english;
      } else {
        lang = _mapLanguage(_selectedLanguage);
      }

      // 3. Run OCR
      final result = await IntelligentOcrEngine.processOcr(
        pdfFile: file,
        mode: OcrMode.standard,
        languages: [lang],
        options: OcrAdvancedOptions.standardDefault,
        onProgress: (stage, progress, current, total) {
          if (!mounted) return;
          setState(() {
            _progress = progress;
            _stageText = total > 0
                ? '${stage.displayTitle} ($current/$total)'
                : stage.displayTitle;
          });
        },
      );

      // Filter pages if custom range was requested
      String finalText = result.fullExtractedText;
      if (selectedPages != null) {
        final pageSet = selectedPages.toSet();
        final filtered = result.pages
            .where((p) => pageSet.contains(p.pageNumber))
            .map((p) => '--- Page ${p.pageNumber} ---\n${p.text}')
            .join('\n\n');
        finalText = filtered;
        if (result.txtFilePath != null) {
          await File(result.txtFilePath!).writeAsString(finalText, flush: true);
        }
      }

      // 4. Extract images if "Extract Text + Images" is enabled
      int imgCount = 0;
      if (_extractTextAndImages) {
        try {
          final imgRes = await ExtractionFormatEngine.extractImages(file: file);
          imgCount = imgRes.totalFound;
        } catch (_) {}
      }

      if (!mounted) return;
      setState(() {
        _ocrResult = result;
        _extractedText = finalText;
        _extractedImagesCount = imgCount;
        _warningMessage = langWarning ??
            (result.warnings.isNotEmpty ? result.warnings.join('\n') : null);
        _isProcessing = false;
        _progress = 1.0;
        _stageText = 'Completed';
      });

      context.read<AiAssistantProvider>().recordWorkspaceToolResult(
            messageId: widget.messageId,
            toolId: 'pdf_ocr',
            toolName: 'OCR PDF',
            success: true,
            outputFilePath: result.txtFilePath ?? result.document.storagePath,
            outputFileName: '${widget.fileName}_ocr.txt',
            outputFileSize: result.txtFilePath != null
                ? File(result.txtFilePath!).lengthSync()
                : result.document.fileSizeBytes,
            originalFileSize: _fileSizeBytes,
            outputMimeType: 'text/plain',
            textContent: finalText,
            completionMessage:
                'OCR completed: ${result.totalWords} words extracted across ${result.pages.length} page(s)${imgCount > 0 ? " + $imgCount image(s)" : ""}.',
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
            toolId: 'pdf_ocr',
            toolName: 'OCR PDF',
            success: false,
            originalFileSize: _fileSizeBytes,
            errorMessage: msg,
          );
    }
  }

  Future<void> _showViewOrEditTextModal({required bool editable}) async {
    final ctrl = TextEditingController(text: _extractedText);
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: VertexToolColors.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom,
          ),
          child: SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.78,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
                  child: Row(
                    children: [
                      Text(
                        editable ? 'Edit Extracted Text' : 'Extracted Text',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: VertexToolColors.primaryText(ctx),
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Icons.copy_rounded, size: 20),
                        tooltip: 'Copy Text',
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: ctrl.text));
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            const SnackBar(
                                content: Text('Copied text to clipboard.')),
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
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: editable
                        ? TextField(
                            controller: ctrl,
                            maxLines: null,
                            expands: true,
                            style: TextStyle(
                              fontSize: 13.5,
                              height: 1.5,
                              color: VertexToolColors.primaryText(ctx),
                            ),
                            decoration: const InputDecoration(
                              border: InputBorder.none,
                              hintText: 'No text extracted.',
                            ),
                          )
                        : SingleChildScrollView(
                            child: SelectableText(
                              _extractedText.isEmpty
                                  ? 'No text extracted.'
                                  : _extractedText,
                              style: TextStyle(
                                fontSize: 13.5,
                                height: 1.5,
                                color: VertexToolColors.primaryText(ctx),
                              ),
                            ),
                          ),
                  ),
                ),
                if (editable)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: VertexPrimaryGradientButton(
                      label: 'Save Changes',
                      icon: Icons.check_rounded,
                      onPressed: () async {
                        setState(() => _extractedText = ctrl.text);
                        if (_ocrResult?.txtFilePath != null) {
                          await File(_ocrResult!.txtFilePath!)
                              .writeAsString(ctrl.text, flush: true);
                        }
                        if (ctx.mounted) Navigator.of(ctx).pop();
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showDownloadMenu() {
    final res = _ocrResult;
    if (res == null) return;
    showModalBottomSheet(
      context: context,
      backgroundColor: VertexToolColors.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (res.txtFilePath != null &&
                  File(res.txtFilePath!).existsSync())
                ListTile(
                  leading: const Icon(Icons.description_outlined),
                  title: const Text('Download TXT'),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    VertexPdfOutputActions.downloadFile(
                      context,
                      filePath: res.txtFilePath!,
                    );
                  },
                ),
              if (res.docxFilePath != null &&
                  File(res.docxFilePath!).existsSync())
                ListTile(
                  leading: const Icon(Icons.article_outlined),
                  title: const Text('Download DOCX'),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    VertexPdfOutputActions.downloadFile(
                      context,
                      filePath: res.docxFilePath!,
                    );
                  },
                ),
              if (res.document.storagePath != null &&
                  File(res.document.storagePath!).existsSync())
                ListTile(
                  leading: const Icon(Icons.picture_as_pdf_outlined),
                  title: const Text('Download Searchable PDF'),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    VertexPdfOutputActions.downloadFile(
                      context,
                      filePath: res.document.storagePath!,
                      preferredFileName: res.document.fileName,
                    );
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasOutput = _ocrResult != null;

    return Scaffold(
      backgroundColor: VertexToolColors.background(context),
      body: Column(
        children: [
          const VertexToolHeader(subtitle: 'OCR PDF (PDF to Editable Text)'),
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
                        'OCR Options',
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
                        child: _buildModeTile(
                          title: 'Extract Text',
                          subtitle: '(Editable)',
                          icon: Icons.text_snippet_outlined,
                          selected: !_extractTextAndImages,
                          onTap: () =>
                              setState(() => _extractTextAndImages = false),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _buildModeTile(
                          title: 'Extract Text + Images',
                          subtitle: null,
                          icon: Icons.image_outlined,
                          selected: _extractTextAndImages,
                          onTap: () =>
                              setState(() => _extractTextAndImages = true),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: _buildDropdownCard(
                          label: 'Document Language',
                          icon: Icons.translate_rounded,
                          value: _selectedLanguage,
                          items: _languageOptions,
                          onChanged: (val) {
                            if (val != null) {
                              setState(() => _selectedLanguage = val);
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _buildDropdownCard(
                          label: 'Page Range',
                          icon: Icons.find_in_page_outlined,
                          value: _pageRangeMode,
                          items: const ['All Pages', 'Custom Page Range'],
                          onChanged: (val) {
                            if (val != null) {
                              setState(() => _pageRangeMode = val);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  if (_pageRangeMode == 'Custom Page Range') ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: _customRangeCtrl,
                      style: TextStyle(
                        color: VertexToolColors.primaryText(context),
                        fontSize: 13.5,
                      ),
                      decoration: InputDecoration(
                        labelText:
                            'Custom Page Range (1-${_totalPages > 0 ? _totalPages : "?"})',
                        hintText: 'e.g. 1-3, 5',
                        filled: true,
                        fillColor: VertexToolColors.cardSurface(context),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                              color: VertexToolColors.border(context)),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  _buildFeaturesCard(context),
                  if (_isProcessing) ...[
                    const SizedBox(height: 14),
                    LinearProgressIndicator(
                      value: _progress,
                      color: VertexToolColors.purple,
                      backgroundColor: VertexToolColors.border(context),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _stageText,
                      style: TextStyle(
                        fontSize: 12,
                        color: VertexToolColors.secondaryText(context),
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
                            color: Colors.amber.withValues(alpha: 0.45)),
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
                      child: Text(
                        _errorMessage!,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: VertexToolColors.isDark(context)
                              ? Colors.red.shade200
                              : Colors.red.shade800,
                        ),
                      ),
                    ),
                  ],
                  if (hasOutput) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: VertexToolColors.successGreen
                            .withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: VertexToolColors.successGreen
                              .withValues(alpha: 0.4),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'OCR Complete • ${_ocrResult!.totalWords} words • ${_ocrResult!.pages.length} page(s)${_extractedImagesCount > 0 ? " • $_extractedImagesCount image(s)" : ""}',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: VertexToolColors.primaryText(context),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              ActionChip(
                                avatar: const Icon(Icons.edit_outlined, size: 15),
                                label: const Text('Edit Text'),
                                onPressed: () =>
                                    _showViewOrEditTextModal(editable: true),
                              ),
                              ActionChip(
                                avatar: const Icon(Icons.copy_rounded, size: 15),
                                label: const Text('Copy Text'),
                                onPressed: () {
                                  Clipboard.setData(
                                      ClipboardData(text: _extractedText));
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                        content: Text('Copied OCR text.')),
                                  );
                                },
                              ),
                              ActionChip(
                                avatar: const Icon(Icons.share_outlined, size: 15),
                                label: const Text('Share Text'),
                                onPressed: () => SharePlus.instance.share(
                                  ShareParams(text: _extractedText),
                                ),
                              ),
                              if (_ocrResult!.txtFilePath != null)
                                ActionChip(
                                  avatar: const Icon(
                                      Icons.folder_copy_outlined,
                                      size: 15),
                                  label: const Text('Save to Local Vault'),
                                  onPressed: () =>
                                      VertexPdfOutputActions.saveToLocalVault(
                                    context,
                                    filePath: _ocrResult!.txtFilePath!,
                                    title: '${widget.fileName}_ocr',
                                    mimeType: 'text/plain',
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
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
                    label: 'Run OCR',
                    icon: Icons.center_focus_strong_rounded,
                    isLoading: _isProcessing,
                    onPressed: _isProcessing ? null : _runOcr,
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: VertexSecondaryButton(
                          label: 'View Text',
                          icon: Icons.description_outlined,
                          onPressed: hasOutput
                              ? () => _showViewOrEditTextModal(editable: false)
                              : null,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: VertexSecondaryButton(
                          label: 'Download (TXT)',
                          icon: Icons.download_rounded,
                          trailingIcon: Icons.keyboard_arrow_down_rounded,
                          onPressed: hasOutput ? _showDownloadMenu : null,
                        ),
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

  Widget _buildWorkflowDiagram(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        Column(
          children: [
            Container(
              width: 60,
              height: 68,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: VertexToolColors.purpleLight,
                  width: 1.5,
                ),
              ),
              child: const Icon(
                Icons.document_scanner_outlined,
                color: VertexToolColors.purple,
                size: 32,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Scanned PDF',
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
                'OCR',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 12,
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
                  width: 60,
                  height: 68,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: const Center(
                    child: Text(
                      'T',
                      style: TextStyle(
                        color: VertexToolColors.purple,
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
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
              'Editable Text',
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

  Widget _buildModeTile({
    required String title,
    required String? subtitle,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: _isProcessing ? null : onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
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
            if (selected) ...[
              Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Icon(
                  Icons.check_rounded,
                  size: 14,
                  color: VertexToolColors.purple,
                ),
              ),
              const SizedBox(width: 8),
            ],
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
                  if (subtitle != null)
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: VertexToolColors.secondaryText(context),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDropdownCard({
    required String label,
    required IconData icon,
    required String value,
    required List<String> items,
    required ValueChanged<String?> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: VertexToolColors.cardSurface(context),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: VertexToolColors.border(context)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: VertexToolColors.secondaryText(context)),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: VertexToolColors.primaryText(context),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: value,
                    isDense: true,
                    isExpanded: true,
                    dropdownColor: VertexToolColors.cardSurface(context),
                    style: TextStyle(
                      fontSize: 11.5,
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
              ],
            ),
          ),
        ],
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
              const Icon(Icons.auto_awesome_rounded,
                  size: 16, color: VertexToolColors.purpleLight),
              const SizedBox(width: 6),
              Text(
                'Features',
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
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _featureBadge(context, Icons.text_fields_rounded,
                  'Convert to\nEditable Text'),
              _featureBadge(
                  context, Icons.image_outlined, 'Preserve\nLayout'),
              _featureBadge(
                  context, Icons.layers_outlined, 'Multi-page\nOCR'),
              _featureBadge(
                  context, Icons.bolt_rounded, 'Fast &\nAccurate'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _featureBadge(BuildContext context, IconData icon, String label) {
    return Expanded(
      child: Column(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: VertexToolColors.purple.withValues(alpha: 0.25),
            ),
            child: Icon(icon, size: 18, color: VertexToolColors.purpleLight),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: VertexToolColors.primaryText(context),
            ),
          ),
        ],
      ),
    );
  }
}
