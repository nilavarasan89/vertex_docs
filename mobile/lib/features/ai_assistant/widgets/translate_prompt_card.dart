import 'dart:io';

import 'package:flutter/material.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import '../../../core/theme/ai_agent_theme.dart';
import '../../pdf_intelligence/models/pdf_translation_model.dart';
import '../../pdf_intelligence/services/translation/pdf_text_extraction_service.dart';

class TranslatePromptCard extends StatefulWidget {
  final String fileName;
  final String? filePath;
  final String? initialTargetLanguage;
  final String? initialPageRange;
  final String? initialExportFormat;
  final bool isProcessing;
  final void Function(String targetLanguageCode, String languageName)? onTranslate;
  final void Function(
    String targetLanguageCode,
    String languageName,
    String translationMode,
    String? pageRange,
    String exportFormat,
  )? onTranslateConfigured;
  final VoidCallback? onCancel;

  const TranslatePromptCard({
    super.key,
    required this.fileName,
    this.filePath,
    this.initialTargetLanguage,
    this.initialPageRange,
    this.initialExportFormat,
    this.isProcessing = false,
    this.onTranslate,
    this.onTranslateConfigured,
    this.onCancel,
  });

  @override
  State<TranslatePromptCard> createState() => _TranslatePromptCardState();
}

class _TranslatePromptCardState extends State<TranslatePromptCard> {
  late String _selectedCode;
  String _translationMode = 'full'; // full | selected_pages
  final TextEditingController _pageRangeController = TextEditingController();
  String _exportFormat = 'pdf'; // pdf | docx
  String _detectedSource = 'Auto-detect';
  int _totalPages = 0;

  static const List<String> _quickCodes = [
    'ta',
    'en',
    'hi',
    'te',
    'ml',
    'kn',
    'ar',
    'fr',
    'es',
    'de',
  ];

  @override
  void initState() {
    super.initState();
    _selectedCode = widget.initialTargetLanguage?.isNotEmpty == true
        ? widget.initialTargetLanguage!
        : 'ta';
    if (widget.initialPageRange != null && widget.initialPageRange!.trim().isNotEmpty) {
      _translationMode = 'selected_pages';
      _pageRangeController.text = widget.initialPageRange!.trim();
    }
    if (widget.initialExportFormat == 'docx') {
      _exportFormat = 'docx';
    }
    _inspectSourceLanguage();
  }

  @override
  void dispose() {
    _pageRangeController.dispose();
    super.dispose();
  }

  Future<void> _inspectSourceLanguage() async {
    final path = widget.filePath;
    if (path == null || !File(path).existsSync()) return;
    try {
      final bytes = await File(path).readAsBytes();
      final doc = sf.PdfDocument(inputBytes: bytes);
      final count = doc.pages.count;
      final extractor = sf.PdfTextExtractor(doc);
      final sample = count > 0
          ? extractor.extractText(startPageIndex: 0, endPageIndex: 0)
          : '';
      doc.dispose();
      String detected = 'Auto-detect (OCR if scanned)';
      if (sample.trim().isNotEmpty) {
        final lang = PdfTextExtractionService.detectLanguage(sample);
        detected = '${lang.name} (${lang.nativeName})';
      }
      if (!mounted) return;
      setState(() {
        _totalPages = count;
        _detectedSource = detected;
      });
    } catch (_) {}
  }

  void _handleConfirm() {
    final selectedLang = findLanguageByCode(_selectedCode);
    if (widget.onTranslateConfigured != null) {
      widget.onTranslateConfigured!(
        selectedLang.code,
        selectedLang.name,
        _translationMode,
        _translationMode == 'selected_pages' ? _pageRangeController.text.trim() : null,
        _exportFormat,
      );
    } else {
      widget.onTranslate?.call(selectedLang.code, selectedLang.name);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final quickLangs = _quickCodes.map((c) => findLanguageByCode(c)).toList();
    final selectedLang = findLanguageByCode(_selectedCode);
    final pageRangeInvalid = _translationMode == 'selected_pages' &&
        _pageRangeController.text.trim().isEmpty;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF09120D) : const Color(0xFFF7FAF8),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AiAgentTheme.primaryGreen.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.translate_rounded, size: 18, color: AiAgentTheme.primaryGreen),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'PDF Translator Configuration',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: isDark ? Colors.white : const Color(0xFF14231A),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Source: $_detectedSource${_totalPages > 0 ? " • $_totalPages page(s)" : ""}',
            style: TextStyle(
              fontSize: 11.5,
              color: isDark ? Colors.white70 : const Color(0xFF475569),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: quickLangs.map((lang) {
              final selected = _selectedCode == lang.code;
              return ChoiceChip(
                label: Text(
                  '${lang.name} (${lang.nativeName})',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: selected
                        ? Colors.white
                        : (isDark ? Colors.white70 : const Color(0xFF1E293B)),
                  ),
                ),
                selected: selected,
                selectedColor: AiAgentTheme.primaryGreen,
                backgroundColor: isDark ? const Color(0xFF14231A) : Colors.white,
                side: BorderSide(
                  color: selected ? AiAgentTheme.primaryGreen : const Color(0xFFCBD5E1),
                ),
                onSelected: widget.isProcessing
                    ? null
                    : (_) => setState(() => _selectedCode = lang.code),
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: _selectedCode,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: 'Target language',
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              filled: true,
              fillColor: isDark ? const Color(0xFF14231A) : Colors.white,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
            ),
            items: kSupportedLanguages.map((lang) {
              return DropdownMenuItem<String>(
                value: lang.code,
                child: Text(
                  '${lang.name} — ${lang.nativeName}',
                  overflow: TextOverflow.ellipsis,
                ),
              );
            }).toList(),
            onChanged: widget.isProcessing
                ? null
                : (val) {
                    if (val != null) setState(() => _selectedCode = val);
                  },
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: ChoiceChip(
                  label: const Text('Full Document', style: TextStyle(fontSize: 11.5)),
                  selected: _translationMode == 'full',
                  selectedColor: AiAgentTheme.primaryGreen,
                  labelStyle: TextStyle(
                    color: _translationMode == 'full' ? Colors.white : null,
                    fontWeight: FontWeight.w600,
                  ),
                  onSelected: widget.isProcessing
                      ? null
                      : (_) => setState(() => _translationMode = 'full'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ChoiceChip(
                  label: const Text('Selected Pages', style: TextStyle(fontSize: 11.5)),
                  selected: _translationMode == 'selected_pages',
                  selectedColor: AiAgentTheme.primaryGreen,
                  labelStyle: TextStyle(
                    color: _translationMode == 'selected_pages' ? Colors.white : null,
                    fontWeight: FontWeight.w600,
                  ),
                  onSelected: widget.isProcessing
                      ? null
                      : (_) => setState(() => _translationMode = 'selected_pages'),
                ),
              ),
            ],
          ),
          if (_translationMode == 'selected_pages') ...[
            const SizedBox(height: 8),
            TextField(
              controller: _pageRangeController,
              enabled: !widget.isProcessing,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Pages (e.g. 1-3, 5)',
                isDense: true,
                filled: true,
                fillColor: isDark ? const Color(0xFF14231A) : Colors.white,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              const Text('Export:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              const SizedBox(width: 8),
              ChoiceChip(
                label: const Text('PDF', style: TextStyle(fontSize: 11.5)),
                selected: _exportFormat == 'pdf',
                selectedColor: AiAgentTheme.primaryGreen,
                labelStyle: TextStyle(
                  color: _exportFormat == 'pdf' ? Colors.white : null,
                  fontWeight: FontWeight.w600,
                ),
                onSelected: widget.isProcessing
                    ? null
                    : (_) => setState(() => _exportFormat = 'pdf'),
              ),
              const SizedBox(width: 6),
              ChoiceChip(
                label: const Text('Word (.docx)', style: TextStyle(fontSize: 11.5)),
                selected: _exportFormat == 'docx',
                selectedColor: AiAgentTheme.primaryGreen,
                labelStyle: TextStyle(
                  color: _exportFormat == 'docx' ? Colors.white : null,
                  fontWeight: FontWeight.w600,
                ),
                onSelected: widget.isProcessing
                    ? null
                    : (_) => setState(() => _exportFormat = 'docx'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              if (widget.onCancel != null) ...[
                Expanded(
                  child: OutlinedButton(
                    onPressed: widget.isProcessing ? null : widget.onCancel,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AiAgentTheme.primaryGreen,
                      side: BorderSide(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.5)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                flex: 2,
                child: ElevatedButton.icon(
                  onPressed: (widget.isProcessing || pageRangeInvalid) ? null : _handleConfirm,
                  icon: const Icon(Icons.translate_rounded, size: 16),
                  label: Text(
                    'Translate to ${selectedLang.name}',
                    overflow: TextOverflow.ellipsis,
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AiAgentTheme.primaryGreen,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 10),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
