import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../../documents/providers/document_provider.dart';
import '../../pdf_intelligence/services/local_ai_history_service.dart';
import '../../preview/screens/pdf_preview_screen.dart';
import '../services/local_pdf_service.dart';
import '../widgets/document_picker_hero_card.dart';
import '../widgets/fixed_bottom_action_bar.dart';
import '../widgets/local_vault_pdf_picker_modal.dart';
import '../widgets/operation_insight_card.dart';
import '../widgets/pdf_file_picker_header.dart';
import '../widgets/pdf_source_selection_sheet.dart';
import '../widgets/pdf_success_result_sheet.dart';
import '../widgets/processing_progress_overlay.dart';
import '../widgets/tool_app_bar.dart';

class PdfFormsScreen extends StatefulWidget {
  final File? initialFile;
  final String? initialFileName;

  const PdfFormsScreen({super.key, this.initialFile, this.initialFileName});

  @override
  State<PdfFormsScreen> createState() => _PdfFormsScreenState();
}

class _PdfFormsScreenState extends State<PdfFormsScreen> {
  File? _selectedFile;
  String? _fileName;
  int _fileSize = 0;
  int _pageCount = 0;
  String _sourceLabel = 'Phone Storage';

  final List<PdfFormFieldModel> _fields = [];
  final Map<String, TextEditingController> _textControllers = {};
  final Map<String, dynamic> _formValues = {};
  final List<Map<String, dynamic>> _customFields = [];
  int? _selectedCustomIndex;
  bool _flatten = false;
  bool _designerMode = false;
  int _designerPage = 1;

  Uint8List? _pdfBytes;
  int _currentPreviewPage = 1;
  double _previewZoom = 1.0;
  final Map<int, Uint8List> _pagePngCache = {};

  bool _isLoadingFields = false;
  bool _isProcessing = false;
  String _processingStep = 'Inspecting interactive form fields...';
  double _processingProgress = 0.0;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    if (widget.initialFile != null) {
      _loadFile(
        widget.initialFile!,
        widget.initialFileName ?? 'Document.pdf',
        'Local Vault',
      );
    }
  }

  @override
  void dispose() {
    for (final c in _textControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadFile(File file, String name, String source) async {
    setState(() {
      _selectedFile = file;
      _fileName = name;
      _sourceLabel = source;
      _errorMessage = null;
      _fields.clear();
      _formValues.clear();
      for (final c in _textControllers.values) {
        c.dispose();
      }
      _textControllers.clear();
      _isLoadingFields = true;
    });

    final size = file.existsSync() ? file.lengthSync() : await file.length();
    final bytes = await file.readAsBytes();
    final pages = await LocalPdfService.getPageCount(file);
    _pagePngCache.clear();

    try {
      final inspectResult = await LocalPdfService.inspectFormFields(file);
      if (mounted) {
        setState(() {
          _pdfBytes = bytes;
          _currentPreviewPage = 1;
          _previewZoom = 1.0;
          _customFields.clear();
          _selectedCustomIndex = null;
          _fileSize = size;
          _pageCount = pages;
          _fields.addAll(inspectResult.fields);
          for (final f in inspectResult.fields) {
            _formValues[f.name] = f.value;
            if (f.type == PdfFormFieldType.text ||
                f.type == PdfFormFieldType.multilineText ||
                f.type == PdfFormFieldType.date) {
              _textControllers[f.name] = TextEditingController(
                text: f.value?.toString() ?? '',
              );
            }
          }
          _designerPage = 1;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () =>
              _errorMessage = 'Failed to inspect form fields: ${e.toString()}',
        );
      }
    } finally {
      if (mounted) setState(() => _isLoadingFields = false);
    }
  }

  Future<void> _pickFile() async {
    final choice = await PdfSourceSelectionSheet.show(
      context,
      title: 'Select PDF Document',
    );
    if (choice == null || !mounted) return;

    if (choice == PdfSourceChoice.localVault) {
      final docs = await LocalVaultPdfPickerModal.show(context);
      if (docs != null && docs.isNotEmpty && docs.first.storagePath != null) {
        final f = File(docs.first.storagePath!);
        if (await f.exists()) {
          await _loadFile(f, docs.first.fileName, 'Local Vault');
        }
      }
    } else {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
      );
      if (files.isNotEmpty && files.first.path != null) {
        final f = File(files.first.path!);
        await _loadFile(f, files.first.name, 'Phone Storage');
      }
    }
  }

  Future<Uint8List?> _renderPreviewPage(int pageNum) async {
    if (_pdfBytes == null) return null;
    if (_pagePngCache.containsKey(pageNum)) return _pagePngCache[pageNum];
    try {
      await for (final page in Printing.raster(
        _pdfBytes!,
        pages: [pageNum - 1],
        dpi: 110,
      )) {
        final png = await page.toPng();
        _pagePngCache[pageNum] = png;
        return png;
      }
    } catch (_) {}
    return null;
  }

  Future<void> _addCustomField(String type) async {
    if (_selectedFile == null) return;
    if (type == 'signature') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.surfaceCardColor(context),
          title: const Text('Add Signature Field'),
          content: const Text(
            'This adds an interactive PDF signature field (electronic signature) to the selected page. Continue?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Confirm'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    String? imagePath;
    if (type == 'image') {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (picked == null) return;
      imagePath = picked.path;
    }

    final idx = _customFields.length + 1;
    final defaultName = '${type}_$idx';
    setState(() {
      _customFields.add({
        'type': type,
        'name': defaultName,
        'defaultValue': type == 'date' ? 'DD/MM/YYYY' : '',
        'placeholder': type == 'text'
            ? 'Label Text'
            : type == 'text_field'
                ? 'Enter value...'
                : type == 'checkbox'
                    ? 'Option'
                    : '',
        'page': _currentPreviewPage,
        'nx': 0.12,
        'ny': (0.14 + (_customFields.length % 6) * 0.11).clamp(0.1, 0.8),
        'nw': type == 'checkbox' ? 0.25 : 0.42,
        'nh': type == 'signature' || type == 'image' ? 0.1 : 0.06,
        'required': false,
        'readOnly': false,
        'multiline': false,
        'fontSize': 11.0,
        'options': ['Option 1', 'Option 2'],
        if (imagePath != null) 'imagePath': imagePath,
      });
      _selectedCustomIndex = _customFields.length - 1;
    });
  }

  Future<void> _previewFormPdf() async {
    if (_selectedFile == null) return;
    for (final entry in _textControllers.entries) {
      _formValues[entry.key] = entry.value.text;
    }
    setState(() {
      _isProcessing = true;
      _processingStep = 'Generating form preview...';
      _processingProgress = 0.5;
    });
    try {
      final result = await LocalPdfService.saveCustomPdfForm(
        file: _selectedFile!,
        existingFieldValues: _formValues,
        customFields: _customFields,
        flatten: false,
        outputTitle: 'Preview_Form_${DateTime.now().millisecondsSinceEpoch % 10000}',
      );
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PdfPreviewScreen(document: result.document),
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _errorMessage = e.toString().replaceAll('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _executeFillForm({bool? forceFlatten}) async {
    if (_selectedFile == null) return;

    // Collect values from text controllers
    for (final entry in _textControllers.entries) {
      _formValues[entry.key] = entry.value.text;
    }

    final shouldFlatten = forceFlatten ?? _flatten;

    setState(() {
      _isProcessing = true;
      _processingStep = 'Saving ${_fields.length + _customFields.length} form field(s)...';
      _processingProgress = 0.35;
      _errorMessage = null;
    });

    try {
      if (shouldFlatten) {
        setState(() {
          _processingStep =
              'Flattening form into non-editable graphics stream...';
          _processingProgress = 0.7;
        });
      }

      final newFields = _fields.where((f) => f.isNewlyAdded).toList();
      final result = (_designerMode && _customFields.isEmpty && newFields.isNotEmpty)
          ? await LocalPdfService.fillPdfForm(
              file: _selectedFile!,
              fieldValues: _formValues,
              newFields: newFields,
              flatten: shouldFlatten,
              outputTitle: '${_fileName?.replaceAll('.pdf', '')}_Filled',
            )
          : await LocalPdfService.saveCustomPdfForm(
              file: _selectedFile!,
              existingFieldValues: _formValues,
              customFields: _customFields,
              flatten: shouldFlatten,
              outputTitle: '${_fileName?.replaceAll('.pdf', '')}_Form_${DateTime.now().millisecondsSinceEpoch % 10000}',
            );

      setState(() {
        _processingStep = 'Saving to Local Vault...';
        _processingProgress = 0.95;
      });

      await LocalAiHistoryService.recordOperation(
        toolId: 'pdf_forms',
        toolName: 'PDF Forms',
        originalFileName: _fileName ?? 'Document.pdf',
        generatedFileName: result.document.fileName,
        outputFilePath: result.document.storagePath ?? '',
        fileSizeBytes: result.sizeBytes,
        textPreview:
            '${_fields.length} existing + ${_customFields.length} added fields (${shouldFlatten ? "Flattened PDF" : "Interactive AcroForm"})',
        storageTarget: 'Local Vault',
      );

      if (!mounted) return;
      context.read<DocumentProvider>().addDocument(result.document);

      await PdfSuccessResultSheet.show(
        context,
        document: result.document,
        pageCount: result.pageCount,
        toolTitle: shouldFlatten ? 'Saved as PDF' : 'Interactive Form Saved',
        customNote: shouldFlatten
            ? 'Form values and added fields saved and flattened into permanent PDF content.'
            : 'Interactive AcroForm fields saved; reopen in any compatible PDF reader to edit.',
      );
    } catch (e) {
      if (mounted) {
        setState(
          () => _errorMessage = e.toString().replaceAll('Exception: ', ''),
        );
      }
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.backgroundColor(context),
      appBar: const ToolAppBar(
        title: 'PDF Forms',
        subtitle: 'Fill, complete, and flatten interactive AcroForms',
      ),
      bottomNavigationBar: (_selectedFile != null && (_fields.isNotEmpty || _customFields.isNotEmpty || _designerMode))
          ? SafeArea(
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                decoration: BoxDecoration(
                  color: AppColors.surfaceCardColor(context),
                  border: Border(top: BorderSide(color: AppColors.borderColor(context))),
                ),
                child: Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: _isProcessing ? null : _previewFormPdf,
                      icon: const Icon(Icons.visibility_outlined, size: 16),
                      label: const Text('Preview', style: TextStyle(fontSize: 12)),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _isProcessing ? null : () => _executeFillForm(forceFlatten: false),
                        child: const Text(
                          'Save Form',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: _isProcessing ? null : () => _executeFillForm(forceFlatten: _flatten),
                        child: const Text(
                          'Save as PDF',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            )
          : null,
      body: Stack(
        children: [
          SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_selectedFile == null)
                  DocumentPickerHeroCard(
                    icon: Icons.assignment_turned_in_rounded,
                    title: 'Fill PDF Forms',
                    subtitle: 'Auto-detect interactive AcroForm fields, checkboxes, text boxes, and dropdown menus with one-touch flattening.',
                    primaryButtonLabel: 'Select PDF Form to Fill',
                    onSelectPressed: _pickFile,
                    highlightPills: const [
                      'AcroForm Auto-Detection',
                      'Flatten to Non-Editable',
                      '100% On-Device',
                    ],
                  ),
                  if (_selectedFile != null) ...[
                  PdfFilePickerHeader(
                    file: _selectedFile!,
                    fileName: _fileName ?? 'Document.pdf',
                    fileSize: _fileSize,
                    pageCount: _pageCount,
                    sourceLabel: _sourceLabel,
                    onChangeFile: _pickFile,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text('Fill Form')),
                          selected: !_designerMode,
                          onSelected: (_) =>
                              setState(() => _designerMode = false),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text('Form Designer')),
                          selected: _designerMode,
                          onSelected: (_) =>
                              setState(() => _designerMode = true),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (_isLoadingFields)
                    Container(
                      padding: const EdgeInsets.all(32),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceCardColor(context),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: AppColors.borderColor(context),
                        ),
                        boxShadow: AppColors.subtleShadow,
                      ),
                      child: Column(
                        children: [
                          CircularProgressIndicator(color: AppColors.primary),
                          SizedBox(height: 16),
                          Text(
                            'Inspecting AcroForm fields...',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondaryColor(context),
                            ),
                          ),
                        ],
                      ),
                    )
                  else if (_designerMode)
                    _buildDesignerPanel()
                  else ...[
                    if (_fields.isEmpty)
                      _buildNoFieldsNotice(),
                    const SizedBox(height: 12),
                    OperationInsightCard(
                      title: 'Form Structure Profile',
                      metrics: [
                        InsightMetricItem(
                          icon: Icons.pages_rounded,
                          label: 'Total Pages',
                          value: '$_pageCount',
                        ),
                        InsightMetricItem(
                          icon: Icons.assignment_turned_in_rounded,
                          label: 'Fields',
                          value: '${_fields.length + _customFields.length}',
                        ),
                        InsightMetricItem(
                          icon: Icons.layers_clear_rounded,
                          label: 'Flattening',
                          value: _flatten ? 'Enabled' : 'Interactive',
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _buildFormToolbox(),
                    const SizedBox(height: 12),
                    _buildInteractivePreview(),
                    if (_selectedCustomIndex != null &&
                        _selectedCustomIndex! >= 0 &&
                        _selectedCustomIndex! < _customFields.length) ...[
                      const SizedBox(height: 12),
                      _buildFieldPropertiesCard(_selectedCustomIndex!),
                    ],
                    if (_fields.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      _buildFormFieldsList(),
                    ],
                    const SizedBox(height: 16),
                    _buildFlattenOptionCard(),
                  ],
                  const SizedBox(height: 16),
                  if (_errorMessage != null)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.error.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.error),
                      ),
                      child: Text(
                        _errorMessage!,
                        style: const TextStyle(
                          color: AppColors.error,
                          fontSize: 13,
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
          if (_isProcessing)
            ProcessingProgressOverlay(
              title: 'Saving Form',
              currentStep: _processingStep,
              progress: _processingProgress,
            ),
        ],
      ),
    );
  }

  Widget _buildNoFieldsNotice() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceCardColor(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.borderColor(context)),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, color: AppColors.primary, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'No existing AcroForm fields found. Use the Form Tools below to add interactive fields.',
              style: TextStyle(
                fontSize: 12.5,
                color: AppColors.textSecondaryColor(context),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFormToolbox() {
    const tools = [
      ('text', 'Add Text', Icons.title_rounded),
      ('text_field', 'Text Field', Icons.text_fields_rounded),
      ('checkbox', 'Checkbox', Icons.check_box_outlined),
      ('radio', 'Radio', Icons.radio_button_checked_rounded),
      ('dropdown', 'Dropdown', Icons.arrow_drop_down_circle_outlined),
      ('signature', 'Signature', Icons.draw_rounded),
      ('image', 'Image', Icons.image_outlined),
      ('date', 'Date Field', Icons.calendar_today_rounded),
    ];
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceCardColor(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.borderColor(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Form Tools',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 13.5,
              color: AppColors.textColor(context),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: tools.map((t) {
              return ActionChip(
                avatar: Icon(t.$3, size: 16, color: AppColors.primary),
                label: Text(t.$2, style: const TextStyle(fontSize: 11.5)),
                onPressed: () => _addCustomField(t.$1),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildInteractivePreview() {
    final pageFields = <int>[];
    for (int i = 0; i < _customFields.length; i++) {
      if ((_customFields[i]['page'] as int? ?? 1) == _currentPreviewPage) {
        pageFields.add(i);
      }
    }
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceCardColor(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.borderColor(context)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                icon: const Icon(Icons.chevron_left_rounded, size: 20),
                onPressed: _currentPreviewPage > 1
                    ? () => setState(() => _currentPreviewPage--)
                    : null,
              ),
              Text(
                'Page $_currentPreviewPage / ${_pageCount > 0 ? _pageCount : 1}',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
              IconButton(
                icon: const Icon(Icons.chevron_right_rounded, size: 20),
                onPressed: _currentPreviewPage < _pageCount
                    ? () => setState(() => _currentPreviewPage++)
                    : null,
              ),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.zoom_out_rounded, size: 18),
                onPressed: _previewZoom > 0.7
                    ? () => setState(() => _previewZoom = (_previewZoom - 0.15).clamp(0.7, 2.0))
                    : null,
              ),
              Text(
                '${(_previewZoom * 100).round()}%',
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
              ),
              IconButton(
                icon: const Icon(Icons.zoom_in_rounded, size: 18),
                onPressed: _previewZoom < 2.0
                    ? () => setState(() => _previewZoom = (_previewZoom + 0.15).clamp(0.7, 2.0))
                    : null,
              ),
            ],
          ),
          const SizedBox(height: 8),
          FutureBuilder<Uint8List?>(
            future: _renderPreviewPage(_currentPreviewPage),
            builder: (ctx, snap) {
              if (!snap.hasData || snap.data == null) {
                return const SizedBox(
                  height: 200,
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: 300 * _previewZoom,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final w = constraints.maxWidth;
                      final h = w * 1.414;
                      return SizedBox(
                        width: w,
                        height: h,
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: Image.memory(
                                snap.data!,
                                fit: BoxFit.contain,
                              ),
                            ),
                            ...pageFields.map((idx) {
                              final f = _customFields[idx];
                              final isSel = _selectedCustomIndex == idx;
                              final nx = (f['nx'] as num).toDouble();
                              final ny = (f['ny'] as num).toDouble();
                              final nw = (f['nw'] as num).toDouble();
                              final nh = (f['nh'] as num).toDouble();
                              return Positioned(
                                left: nx * w,
                                top: ny * h,
                                width: (nw * w).clamp(36.0, w),
                                height: (nh * h).clamp(24.0, h),
                                child: GestureDetector(
                                  onTap: () => setState(() => _selectedCustomIndex = idx),
                                  onPanUpdate: (d) {
                                    setState(() {
                                      _selectedCustomIndex = idx;
                                      f['nx'] = (nx + d.delta.dx / w).clamp(0.0, 0.9);
                                      f['ny'] = (ny + d.delta.dy / h).clamp(0.0, 0.9);
                                    });
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: AppColors.primary.withValues(alpha: isSel ? 0.22 : 0.12),
                                      border: Border.all(
                                        color: isSel ? AppColors.forestGreen : AppColors.primary,
                                        width: isSel ? 2 : 1,
                                      ),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      '${f['name']} (${f['type']})',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.forestGreen,
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            }),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildFieldPropertiesCard(int idx) {
    final f = _customFields[idx];
    final type = f['type']?.toString() ?? 'text_field';
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceCardColor(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.tune_rounded, size: 18, color: AppColors.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Field Properties (${f['name']})',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline_rounded, color: AppColors.error, size: 20),
                onPressed: () {
                  setState(() {
                    _customFields.removeAt(idx);
                    _selectedCustomIndex = null;
                  });
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextFormField(
            key: ValueKey('name_$idx'),
            initialValue: f['name']?.toString() ?? '',
            decoration: const InputDecoration(labelText: 'Field Name', isDense: true),
            onChanged: (v) => f['name'] = v,
          ),
          const SizedBox(height: 8),
          TextFormField(
            key: ValueKey('def_$idx'),
            initialValue: f['defaultValue']?.toString() ?? '',
            decoration: const InputDecoration(labelText: 'Default Value / Text', isDense: true),
            onChanged: (v) => f['defaultValue'] = v,
          ),
          const SizedBox(height: 8),
          TextFormField(
            key: ValueKey('ph_$idx'),
            initialValue: f['placeholder']?.toString() ?? '',
            decoration: const InputDecoration(labelText: 'Placeholder / Label', isDense: true),
            onChanged: (v) => f['placeholder'] = v,
          ),
          if (type == 'dropdown' || type == 'radio') ...[
            const SizedBox(height: 8),
            TextFormField(
              key: ValueKey('opts_$idx'),
              initialValue: ((f['options'] as List?) ?? []).join(', '),
              decoration: const InputDecoration(
                labelText: 'Options (comma-separated)',
                isDense: true,
              ),
              onChanged: (v) {
                f['options'] = v.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
              },
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<int>(
                  value: (f['page'] as int? ?? 1).clamp(1, _pageCount > 0 ? _pageCount : 1),
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Target Page', isDense: true),
                  items: List.generate(_pageCount > 0 ? _pageCount : 1, (p) => p + 1)
                      .map((p) => DropdownMenuItem(value: p, child: Text('Page $p')))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) {
                      setState(() {
                        f['page'] = v;
                        _currentPreviewPage = v;
                      });
                    }
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField<double>(
                  value: (f['fontSize'] as num?)?.toDouble() ?? 11.0,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Font Size', isDense: true),
                  items: [9.0, 10.0, 11.0, 12.0, 14.0, 16.0, 18.0]
                      .map((s) => DropdownMenuItem(value: s, child: Text('${s.toInt()} pt')))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => f['fontSize'] = v);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Width: ${((f['nw'] as num) * 100).round()}%', style: const TextStyle(fontSize: 11)),
                    Slider(
                      value: (f['nw'] as num).toDouble(),
                      min: 0.1,
                      max: 0.9,
                      onChanged: (v) => setState(() => f['nw'] = v),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Height: ${((f['nh'] as num) * 100).round()}%', style: const TextStyle(fontSize: 11)),
                    Slider(
                      value: (f['nh'] as num).toDouble(),
                      min: 0.03,
                      max: 0.35,
                      onChanged: (v) => setState(() => f['nh'] = v),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            children: [
              FilterChip(
                label: const Text('Required', style: TextStyle(fontSize: 11)),
                selected: f['required'] == true,
                onSelected: (v) => setState(() => f['required'] = v),
              ),
              FilterChip(
                label: const Text('Read Only', style: TextStyle(fontSize: 11)),
                selected: f['readOnly'] == true,
                onSelected: (v) => setState(() => f['readOnly'] = v),
              ),
              if (type == 'text_field')
                FilterChip(
                  label: const Text('Multiline', style: TextStyle(fontSize: 11)),
                  selected: f['multiline'] == true,
                  onSelected: (v) => setState(() => f['multiline'] = v),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _selectedFile != null
                      ? () => _loadFile(
                            _selectedFile!,
                            _fileName ?? 'Document.pdf',
                            _sourceLabel,
                          )
                      : null,
                  child: const Text('Fill Existing Form'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(120, 44),
                  ),
                  onPressed: () => setState(() => _designerMode = true),
                  child: const Text('Create New Form Fields'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _addDesignerField(PdfFormFieldType type, String prefix) {
    final samePrefixCount =
        _fields.where((f) => f.name.startsWith(prefix)).length + 1;
    final name = '${prefix}_$samePrefixCount';
    final yOffset = 80.0 + ((_fields.length % 8) * 42.0);
    final bounds = type == PdfFormFieldType.checkbox
        ? Rect.fromLTWH(60, yOffset, 24, 24)
        : type == PdfFormFieldType.multilineText
            ? Rect.fromLTWH(60, yOffset, 240, 56)
            : Rect.fromLTWH(60, yOffset, 200, 28);
    final initialValue = type == PdfFormFieldType.checkbox
        ? false
        : type == PdfFormFieldType.dropdown
            ? 'Option 1'
            : '';
    final model = PdfFormFieldModel(
      name: name,
      type: type,
      value: initialValue,
      options: type == PdfFormFieldType.dropdown
          ? const ['Option 1', 'Option 2', 'Option 3']
          : null,
      pageNumber: _designerPage,
      bounds: bounds,
      isNewlyAdded: true,
    );
    setState(() {
      _fields.add(model);
      _formValues[name] = initialValue;
      if (type == PdfFormFieldType.text ||
          type == PdfFormFieldType.multilineText ||
          type == PdfFormFieldType.date) {
        _textControllers[name] = TextEditingController(text: '');
      }
    });
  }

  Widget _buildDesignerPanel() {
    final safeTotalPages = _pageCount > 0 ? _pageCount : 1;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surfaceCardColor(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderColor(context)),
        boxShadow: AppColors.subtleShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Page $_designerPage of $safeTotalPages',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: AppColors.textColor(context),
                ),
              ),
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left_rounded),
                    onPressed: _designerPage > 1
                        ? () => setState(() => _designerPage--)
                        : null,
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right_rounded),
                    onPressed: _designerPage < safeTotalPages
                        ? () => setState(() => _designerPage++)
                        : null,
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ActionChip(
                label: const Text('Text'),
                onPressed: () =>
                    _addDesignerField(PdfFormFieldType.text, 'text_field'),
              ),
              ActionChip(
                label: const Text('Multiline'),
                onPressed: () => _addDesignerField(
                  PdfFormFieldType.multilineText,
                  'multiline_field',
                ),
              ),
              ActionChip(
                label: const Text('Checkbox'),
                onPressed: () => _addDesignerField(
                  PdfFormFieldType.checkbox,
                  'checkbox_field',
                ),
              ),
              ActionChip(
                label: const Text('Dropdown'),
                onPressed: () => _addDesignerField(
                  PdfFormFieldType.dropdown,
                  'dropdown_field',
                ),
              ),
              ActionChip(
                label: const Text('Date'),
                onPressed: () =>
                    _addDesignerField(PdfFormFieldType.date, 'date_field'),
              ),
              ActionChip(
                label: const Text('Signature'),
                onPressed: () => _addDesignerField(
                  PdfFormFieldType.signature,
                  'signature_field',
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (_fields.isEmpty)
            Text(
              'Tap any field type above to add interactive AcroForm fields to this page.',
              style: TextStyle(
                fontSize: 12.5,
                color: AppColors.textSecondaryColor(context),
              ),
            )
          else
            ..._fields.map(
              (f) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(f.name),
                subtitle: Text('${f.type.name} • Page ${f.pageNumber}'),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  onPressed: () {
                    setState(() {
                      _fields.remove(f);
                      _formValues.remove(f.name);
                      _textControllers.remove(f.name)?.dispose();
                    });
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFormFieldsList() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surfaceCardColor(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderColor(context)),
        boxShadow: AppColors.subtleShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.dynamic_form_rounded,
                    size: 18,
                    color: AppColors.primary,
                  ),
                  SizedBox(width: 8),
                  Text(
                    'Form Fields to Complete',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 14.5,
                      color: AppColors.textColor(context),
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.lightPurple,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${_fields.length} detected',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _fields.length,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (ctx, i) => _buildFieldInput(_fields[i]),
          ),
        ],
      ),
    );
  }

  Widget _buildFieldInput(PdfFormFieldModel field) {
    switch (field.type) {
      case PdfFormFieldType.text:
      case PdfFormFieldType.date:
        return TextField(
          style: TextStyle(color: AppColors.textColor(context)),
          controller: _textControllers[field.name],
          decoration: InputDecoration(
            labelText: field.name,
            hintText: field.type == PdfFormFieldType.date ? 'YYYY-MM-DD' : null,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 12,
            ),
          ),
        );

      case PdfFormFieldType.multilineText:
        return TextField(
          style: TextStyle(color: AppColors.textColor(context)),
          controller: _textControllers[field.name],
          maxLines: 3,
          decoration: InputDecoration(
            labelText: field.name,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 12,
            ),
          ),
        );

      case PdfFormFieldType.checkbox:
        return Material(
          color: Colors.transparent,
          child: CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              field.name,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: AppColors.textColor(context),
              ),
            ),
            value: _formValues[field.name] == true,
            activeColor: AppColors.primary,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(4),
            ),
            onChanged: (val) {
              setState(() => _formValues[field.name] = val ?? false);
            },
          ),
        );

      case PdfFormFieldType.dropdown:
        final options = field.options ?? [];
        final currentVal = _formValues[field.name]?.toString();
        final selectedVal = options.contains(currentVal)
            ? currentVal
            : (options.isNotEmpty ? options.first : null);

        return DropdownButtonFormField<String>(
          initialValue: selectedVal,
          decoration: InputDecoration(
            labelText: field.name,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 12,
            ),
          ),
          items: options
              .map((opt) => DropdownMenuItem(value: opt, child: Text(opt)))
              .toList(),
          onChanged: (val) {
            if (val != null) setState(() => _formValues[field.name] = val);
          },
        );

      case PdfFormFieldType.radio:
        final options = field.options ?? [];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              field.name,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 13,
                color: AppColors.textColor(context),
              ),
            ),
            ...options.map((opt) {
              final isSelected = _formValues[field.name]?.toString() == opt;
              return InkWell(
                onTap: () => setState(() => _formValues[field.name] = opt),
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 6,
                    horizontal: 4,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        isSelected
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                        size: 20,
                        color: isSelected
                            ? AppColors.primary
                            : AppColors.textSecondaryColor(context),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        opt,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ],
        );

      default:
        return Text(
          '${field.name} (${field.type.name})',
          style: TextStyle(
            fontSize: 13,
            color: AppColors.textSecondaryColor(context),
          ),
        );
    }
  }

  Widget _buildFlattenOptionCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surfaceCardColor(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderColor(context)),
        boxShadow: AppColors.subtleShadow,
      ),
      child: Material(
        color: Colors.transparent,
        child: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            'Flatten Form Fields',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 14.5,
              color: AppColors.textColor(context),
            ),
          ),
          subtitle: Text(
            'Makes entered form values permanent and non-editable for official submission & archiving.',
            style: TextStyle(
              fontSize: 12,
              color: AppColors.textSecondaryColor(context),
            ),
          ),
          value: _flatten,
          activeThumbColor: AppColors.primary,
          onChanged: (val) => setState(() => _flatten = val),
        ),
      ),
    );
  }
}
