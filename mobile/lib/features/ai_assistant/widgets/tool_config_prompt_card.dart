import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:printing/printing.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import '../../../core/theme/ai_agent_theme.dart';
import '../../../core/utils/file_utils.dart';
import '../../../core/utils/page_range_parser.dart';
import '../../pdf_intelligence/models/ai_summary_model.dart';
import '../../pdf_intelligence/models/pdf_translation_model.dart';
import '../../pdf_tools/models/pdf_operation_models.dart';
import '../../pdf_tools/screens/edit_pdf_screen.dart';
import '../../pdf_tools/screens/scan_to_pdf_screen.dart';
import '../../pdf_tools/widgets/interactive_pdf_overlay_preview.dart';
import '../../pdf_tools/widgets/local_vault_pdf_picker_modal.dart';
import '../../pdf_tools/services/advanced_split_mix_engine.dart';
import '../../pdf_tools/services/local_pdf_service.dart';
import '../../pdf_tools/services/metadata_structure_engine.dart';
import '../../pdf_tools/services/page_layout_engine.dart';

class ToolConfigPromptCard extends StatefulWidget {
  final String toolId;
  final String toolName;
  final String filePath;
  final String fileName;
  final List<String> filePaths;
  final int originalSizeBytes;
  final Map<String, dynamic> prefillParams;
  final bool isProcessing;
  final void Function(Map<String, dynamic> params, List<String> orderedPaths) onConfirm;
  final VoidCallback onCancel;
  final void Function(String targetToolId)? onSwitchTool;

  const ToolConfigPromptCard({
    super.key,
    required this.toolId,
    required this.toolName,
    required this.filePath,
    required this.fileName,
    this.filePaths = const [],
    this.originalSizeBytes = 0,
    this.prefillParams = const {},
    this.isProcessing = false,
    required this.onConfirm,
    required this.onCancel,
    this.onSwitchTool,
  });

  @override
  State<ToolConfigPromptCard> createState() => _ToolConfigPromptCardState();
}

class _ToolConfigPromptCardState extends State<ToolConfigPromptCard> {
  bool _loadingInfo = true;
  int _pageCount = 0;

  // Split by Size
  final TextEditingController _sizeController = TextEditingController();
  String _sizeUnit = 'KB';

  // Split by Text
  final TextEditingController _textController = TextEditingController();
  bool _matchCase = false;
  List<TextMatchPage> _textMatches = [];
  bool _textSearched = false;

  // Split by Bookmarks
  List<BookmarkNode> _bookmarks = [];
  final Set<String> _selectedBookmarkTitles = {};
  int _bookmarkLevel = 1;

  // Grayscale
  int _grayscaleDpi = 150;

  // Resize
  String _resizeStandard = 'a4';
  String _resizeOrientation = 'auto';
  final TextEditingController _customWidthCtrl = TextEditingController(text: '595');
  final TextEditingController _customHeightCtrl = TextEditingController(text: '842');

  // Remove Annotations
  Map<String, int> _annotationCounts = {};
  final Set<String> _selectedAnnotationTypes = {};

  // Deskew
  double _deskewAngle = 0.0;
  bool _autoDetectSkew = true;

  // Summarizer
  SummaryMode _summaryMode = SummaryMode.detailed;
  String _summaryLength = 'Medium (≈ 5–8 points)';
  String _summaryLanguage = 'Auto Detect';
  String _summaryExportFormat = 'txt';
  final TextEditingController _customSummaryCtrl = TextEditingController();

  // Remove Pages / Extract Pages
  Uint8List? _pdfBytes;
  final Set<int> _selectedPages = <int>{};
  int _currentPreviewPage = 1;
  final Map<int, Future<Uint8List?>> _thumbFutures = {};
  final Map<int, Future<Uint8List?>> _previewFutures = {};

  // Repair PDF
  bool _fixFileStructure = true;
  bool _recoverPages = false;
  bool _fixContent = false;
  bool _fixFormatting = false;

  // OCR PDF
  bool _ocrExtractImages = false;
  String _ocrLanguage = 'English';
  String _ocrPageRangeMode = 'All Pages';
  final TextEditingController _ocrRangeCtrl = TextEditingController(text: '1-3');
  String _ocrExportFormat = 'pdf';

  // Rotate PDF
  String _rotateScope = 'All Pages';
  final TextEditingController _rotateRangeCtrl = TextEditingController(text: '1');
  int _rotateDegrees = 90;
  int _rotatePreviewPage = 1;

  // Compare PDF / Merge PDF
  final Map<String, int> _fileSizes = {};
  final Map<String, String> _fileValidationErrors = {};
  bool _isSubmitting = false;

  // Redact PDF
  final Set<String> _redactCategories = {'personal', 'email', 'id_numbers'};
  final TextEditingController _redactCustomCtrl = TextEditingController();
  List<Map<String, String>> _detectedSensitiveItems = [];
  final Set<String> _selectedRedactValues = {};
  bool _redactScanned = false;

  // Alternate & Mix
  late List<String> _orderedPaths;
  final Map<String, int> _filePageCounts = {};
  String _mixMode = 'interleave';
  String _unmatchedBehavior = 'append';
  final TextEditingController _customMixOrderCtrl = TextEditingController(text: 'A1, B1, A2, B2');

  // Automated Workflows
  final TextEditingController _workflowNameCtrl = TextEditingController(text: 'Scan & Process');
  String _workflowTemplate = 'scan_process';
  final List<Map<String, dynamic>> _workflowSteps = [];
  String _nextStepToolId = 'pdf_grayscale';

  // Organize PDF
  final List<Map<String, dynamic>> _organizePages = [];
  final Set<String> _organizeSelectedIds = {};
  final List<List<Map<String, dynamic>>> _organizeUndoStack = [];
  String? _organizeNotice;

  // Scan to PDF
  final List<String> _scanImagePaths = [];
  bool _scanFitToA4 = true;
  String? _scanStatusMessage;

  // Add Page Numbers
  final TextEditingController _pnStartCtrl = TextEditingController(text: '1');
  final TextEditingController _pnRangeCtrl = TextEditingController();
  String _pnRangeMode = 'All Pages';
  String _pnFormat = '{n}';
  String _pnPosition = 'bottomCenter';
  String _pnFontFamily = 'Helvetica';
  double _pnFontSize = 12.0;
  double _pnMargin = 24.0;
  int _pnColorValue = 0xFF16A34A;
  bool _pnHasBackground = false;
  int _pnBackgroundColorValue = 0xFFFFFFFF;

  // Add Watermark
  final TextEditingController _wmTextCtrl = TextEditingController(text: 'CONFIDENTIAL');
  final TextEditingController _wmRangeCtrl = TextEditingController(text: '1');
  String _wmRangeMode = 'All Pages';
  bool _wmIsImage = false;
  String? _wmImagePath;
  String _wmFontFamily = 'helvetica';
  double _wmFontSize = 42.0;
  double _wmImageScale = 1.0;
  double _wmOpacity = 0.40;
  double _wmRotation = -45.0;
  String _wmPosition = 'center';
  int _wmColorValue = 0xFF10B981;
  int _wmPreviewPage = 1;

  // Add Images & Stamps
  final List<Map<String, dynamic>> _imageOverlays = [];
  final List<List<Map<String, dynamic>>> _imgUndoStack = [];
  final List<List<Map<String, dynamic>>> _imgRedoStack = [];
  final ValueNotifier<({int idx, double nx, double ny})?> _imgDragNotifier =
      ValueNotifier<({int idx, double nx, double ny})?>(null);
  int _selectedImageIdx = -1;
  String _imgPageMode = 'Current Page';
  final TextEditingController _imgPageCtrl = TextEditingController(text: '1');
  int _imgPreviewPage = 1;
  Uint8List? _imgPreviewPng;

  // Add Shapes
  final List<Map<String, dynamic>> _shapeItems = [];
  final List<List<Map<String, dynamic>>> _shapeUndoStack = [];
  final List<List<Map<String, dynamic>>> _shapeRedoStack = [];
  int _selectedShapeIdx = -1;
  ShapeType _activeShapeType = ShapeType.rectangle;
  int _shapeColorVal = 0xFF0E8A44;
  int _shapeFillColorVal = 0xFFDCF4E3;
  bool _shapeFillEnabled = true;
  double _shapeStrokeWidth = 2.0;
  double _shapeOpacity = 1.0;
  double _shapeRotation = 0.0;
  double _shapeWidth = 120.0;
  double _shapeHeight = 80.0;
  String _shapePageMode = 'Current Page';
  final TextEditingController _shapePageCtrl = TextEditingController(text: '1');
  int _shapePreviewPage = 1;
  Uint8List? _shapePreviewPng;
  Size _shapePageSize = const Size(595, 842);
  List<Offset> _activeFreehandStroke = [];

  // Split by Bookmarks + Inline Create Bookmarks integration
  late String _activeBookmarkFilePath = widget.filePath;
  late String _activeBookmarkFileName = widget.fileName;
  bool _inlineCreateBookmarksMode = false;
  bool _embeddingBookmarksInline = false;

  // Crop PDF
  double _cropLeft = 20.0;
  double _cropTop = 20.0;
  double _cropRight = 20.0;
  double _cropBottom = 20.0;
  String _cropScope = 'All Pages';
  final TextEditingController _cropRangeCtrl = TextEditingController(text: '1');

  // Flip PDF
  String _flipDirection = 'horizontal';
  final TextEditingController _flipRangeCtrl = TextEditingController();

  // Header & Footer
  final TextEditingController _hfHeaderLeftCtrl = TextEditingController();
  final TextEditingController _hfHeaderCenterCtrl = TextEditingController();
  final TextEditingController _hfHeaderRightCtrl = TextEditingController(text: '{date}');
  final TextEditingController _hfFooterLeftCtrl = TextEditingController();
  final TextEditingController _hfFooterCenterCtrl = TextEditingController(text: 'Page {page} of {total}');
  final TextEditingController _hfFooterRightCtrl = TextEditingController();
  final TextEditingController _hfRangeCtrl = TextEditingController();
  double _hfFontSize = 10.0;
  double _hfMargin = 36.0;
  int _hfColorHex = 0xFF4B5563;

  // N-up PDF
  String _nupLayout = 'twoUp';
  String _nupStandard = 'a4';
  String _nupOrientation = 'auto';
  String _nupPageOrder = 'ltr_ttb';
  double _nupMargin = 24.0;
  bool _nupDrawBorders = true;
  bool _nupAddPageNumbers = false;

  // Extract Images
  final TextEditingController _extractImgRangeCtrl = TextEditingController();

  // Edit Metadata
  final TextEditingController _metaTitleCtrl = TextEditingController();
  final TextEditingController _metaAuthorCtrl = TextEditingController();
  final TextEditingController _metaSubjectCtrl = TextEditingController();
  final TextEditingController _metaKeywordsCtrl = TextEditingController();
  final TextEditingController _metaCreatorCtrl = TextEditingController();

  // Remove Annotations
  final TextEditingController _removeAnnotRangeCtrl = TextEditingController();

  // Flatten PDF
  bool _flattenForms = true;
  bool _flattenAnnotations = true;

  // Pages to PDF
  final TextEditingController _pagesOutTitleCtrl = TextEditingController();
  String _pagesRangeMode = 'All Pages';
  final TextEditingController _pagesRangeCtrl = TextEditingController();
  String _pagesQuality = 'high';

  // Rename PDF
  final TextEditingController _renameCtrl = TextEditingController();

  // Request Signatures
  final TextEditingController _sigRecipientNameCtrl = TextEditingController();
  final TextEditingController _sigRecipientEmailCtrl = TextEditingController();
  final TextEditingController _sigTitleCtrl = TextEditingController();
  final TextEditingController _sigMessageCtrl = TextEditingController();
  int _sigTargetPage = 1;
  bool _sigExplicitConfirm = false;

  // Protect & Unlock PDF
  final TextEditingController _protectPassCtrl = TextEditingController();
  final TextEditingController _protectConfirmCtrl = TextEditingController();
  bool _obscureProtectPass = true;
  final TextEditingController _unlockPassCtrl = TextEditingController();
  bool _obscureUnlockPass = true;

  // PDF Translator (8 supported languages)
  String _translateSourceLang = 'auto';
  String _translateTargetLang = 'ta';
  String _translateExportFmt = 'pdf';
  final TextEditingController _translateRangeCtrl = TextEditingController();

  // Sign PDF
  final TextEditingController _signInitialsCtrl = TextEditingController();
  final TextEditingController _signPagesRangeCtrl = TextEditingController(text: '1');
  String _signInputMode = 'type'; // 'draw' | 'type' | 'upload'
  String _signPageScope = 'current'; // 'current' | 'first' | 'last' | 'selected' | 'all'
  final List<List<Offset>> _signStrokes = [];
  final List<List<Offset>> _signRedoStrokes = [];
  List<Offset> _signCurrentStroke = [];
  int _signPenColorVal = 0xFF111827;
  double _signPenStrokeWidth = 3.0;
  String _signTypedFontStyle = 'cursive'; // 'cursive' | 'serif' | 'modern'
  double _signTypedFontSize = 22.0;
  String? _signImagePath;
  int _signPageNumber = 1;
  double _signX = 180;
  double _signY = 640;
  double _signWidth = 180;
  double _signHeight = 60;
  bool _signConfirmed = false;

  // PDF Forms
  String _formMode = 'fill'; // 'fill' | 'edit' | 'create'
  final List<PdfFormFieldModel> _existingFormFields = [];
  final Map<String, dynamic> _existingFormValues = {};
  final Set<String> _deletedFormFieldNames = {};
  final List<Map<String, dynamic>> _customFormFields = [];
  final List<List<Map<String, dynamic>>> _formUndoStack = [];
  final List<List<Map<String, dynamic>>> _formRedoStack = [];
  int? _selectedCustomFormIdx;
  bool _flattenForm = false;
  int _formPreviewPage = 1;

  // Bates Numbering
  final TextEditingController _batesPrefixCtrl = TextEditingController(text: 'CONFIDENTIAL-');
  final TextEditingController _batesSuffixCtrl = TextEditingController();
  final TextEditingController _batesStartCtrl = TextEditingController(text: '1');
  int _batesDigits = 6;
  double _batesFontSize = 10.0;
  String _batesPosition = 'bottomRight';

  // Create Bookmarks
  final TextEditingController _bmTitleCtrl = TextEditingController();
  final TextEditingController _bmPageCtrl = TextEditingController(text: '1');
  final List<Map<String, dynamic>> _customBookmarks = [];
  String _bmMode = 'auto'; // 'auto', 'toc', 'manual'
  bool _bmScanning = false;
  String? _bmScanNotice;
  String? _bmValidationError;
  int? _bmEditingIndex;

  // AI Question Generator
  int _qCount = 5;
  final TextEditingController _qCustomCountCtrl = TextEditingController();
  String _qDifficulty = 'medium';
  String _qLanguage = 'English';
  String _qExportFormat = 'txt';
  final Set<String> _qTypes = {'MCQ', 'TRUE_FALSE', 'SHORT_ANSWER'};

  static const Map<String, String> _workflowSupportedTools = {
    'pdf_grayscale': 'Grayscale PDF',
    'pdf_resize': 'Resize PDF (A4)',
    'pdf_deskew': 'Deskew PDF',
    'pdf_compress': 'Compress PDF',
    'pdf_remove_annotations': 'Remove Annotations',
    'pdf_flatten': 'Flatten PDF',
    'pdf_rotate': 'Rotate PDF',
    'pdf_page_numbers': 'Add Page Numbers',
    'pdf_watermark': 'Add Watermark',
    'pdf_summarize': 'AI PDF Summarizer',
    'pdf_to_markdown': 'PDF to Markdown',
  };

  @override
  void initState() {
    super.initState();
    _orderedPaths = widget.filePaths.isNotEmpty
        ? List<String>.from(widget.filePaths)
        : [widget.filePath];
    _applyPrefills();
    _inspectDocument();
  }

  @override
  void didUpdateWidget(covariant ToolConfigPromptCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isProcessing && !widget.isProcessing && _isSubmitting) {
      setState(() => _isSubmitting = false);
    }
  }

  void _applyPrefills() {
    final p = widget.prefillParams;
    if (widget.toolId == 'pdf_split_by_size' && p['prefillTargetSizeBytes'] is num) {
      final bytes = (p['prefillTargetSizeBytes'] as num).toInt();
      if (bytes >= 1024 * 1024) {
        _sizeUnit = 'MB';
        _sizeController.text = (bytes / (1024 * 1024)).toStringAsFixed(1);
      } else {
        _sizeUnit = 'KB';
        _sizeController.text = (bytes / 1024).round().toString();
      }
    }
    if (widget.toolId == 'pdf_resize') {
      if (p['prefillStandard'] is String) _resizeStandard = p['prefillStandard'].toString();
      if (p['prefillOrientation'] is String) _resizeOrientation = p['prefillOrientation'].toString();
    }
    if (widget.toolId == 'pdf_summarize') {
      if (p['prefillMode'] is String) {
        final k = p['prefillMode'].toString().toLowerCase();
        _summaryMode = SummaryMode.values.firstWhere(
          (m) => m.name.toLowerCase() == k,
          orElse: () => SummaryMode.executive,
        );
      }
      if (p['prefillLanguage'] is String) {
        _summaryLanguage = findLanguageByCode(p['prefillLanguage'].toString()).name;
      }
    }
    if (widget.toolId == 'automated_workflows') {
      _applyWorkflowTemplate('scan_process');
    }
    if (widget.toolId == 'pdf_watermark' && p['text'] is String && (p['text'] as String).trim().isNotEmpty) {
      _wmTextCtrl.text = p['text'].toString().trim();
    }
    if (widget.toolId == 'pdf_page_numbers') {
      if (p['startNumber'] is num) _pnStartCtrl.text = (p['startNumber'] as num).toInt().toString();
      if (p['position'] is String) _pnPosition = p['position'].toString();
      if (p['pageRange'] is String && (p['pageRange'] as String).trim().isNotEmpty) {
        _pnRangeMode = 'Custom Range';
        _pnRangeCtrl.text = p['pageRange'].toString();
      }
    }
    if (widget.toolId == 'pdf_flip' && p['direction'] is String) {
      _flipDirection = p['direction'].toString();
    }
    if (widget.toolId == 'pdf_nup' && p['layout'] is String) {
      _nupLayout = p['layout'].toString();
    }
    if (widget.toolId == 'pdf_create_bookmarks' && p['prefillPage'] is num) {
      final page = (p['prefillPage'] as num).toInt();
      if (page > 0) {
        _bmPageCtrl.text = page.toString();
        _bmMode = 'manual';
      }
    }
    if (widget.toolId == 'pdf_rename') {
      final pre = p['newName']?.toString().trim();
      if (pre != null && pre.isNotEmpty) {
        _renameCtrl.text = pre;
      } else {
        _renameCtrl.text = widget.fileName.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '');
      }
    }
    if (widget.toolId == 'request_signatures') {
      _sigTitleCtrl.text = 'Signature Request: ${widget.fileName.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '')}';
    }
    if ((widget.toolId == 'add-shapes' || widget.toolId == 'pdf_add_shapes') &&
        p['shapes'] is List) {
      for (final raw in (p['shapes'] as List)) {
        if (raw is Map) {
          _shapeItems.add(Map<String, dynamic>.from(raw));
        }
      }
      if (_shapeItems.isNotEmpty) {
        _selectedShapeIdx = _shapeItems.length - 1;
      }
    }
  }

  void _applyWorkflowTemplate(String templateId) {
    _workflowTemplate = templateId;
    _workflowSteps.clear();
    if (templateId == 'scan_process') {
      _workflowNameCtrl.text = 'Scan & Process';
      _workflowSteps.addAll([
        {'toolId': 'pdf_deskew', 'toolName': 'Deskew PDF', 'params': {'autoDetect': true}},
        {'toolId': 'pdf_grayscale', 'toolName': 'Grayscale PDF', 'params': {'dpi': 150}},
      ]);
    } else if (templateId == 'prepare_document') {
      _workflowNameCtrl.text = 'Prepare Document';
      _workflowSteps.addAll([
        {'toolId': 'pdf_resize', 'toolName': 'Resize PDF (A4)', 'params': {'standard': 'a4', 'orientation': 'auto'}},
        {'toolId': 'pdf_remove_annotations', 'toolName': 'Remove Annotations', 'params': <String, dynamic>{}},
      ]);
    } else if (templateId == 'convert_share') {
      _workflowNameCtrl.text = 'Convert & Share';
      _workflowSteps.addAll([
        {'toolId': 'pdf_to_markdown', 'toolName': 'PDF to Markdown', 'params': <String, dynamic>{}},
      ]);
    } else {
      _workflowNameCtrl.text = 'Custom Workflow';
      _workflowSteps.add({
        'toolId': 'pdf_grayscale',
        'toolName': 'Grayscale PDF',
        'params': <String, dynamic>{},
      });
    }
  }

  @override
  void dispose() {
    _sizeController.dispose();
    _textController.dispose();
    _customWidthCtrl.dispose();
    _customHeightCtrl.dispose();
    _customSummaryCtrl.dispose();
    _redactCustomCtrl.dispose();
    _customMixOrderCtrl.dispose();
    _workflowNameCtrl.dispose();
    _ocrRangeCtrl.dispose();
    _rotateRangeCtrl.dispose();
    _pnStartCtrl.dispose();
    _pnRangeCtrl.dispose();
    _wmTextCtrl.dispose();
    _wmRangeCtrl.dispose();
    _cropRangeCtrl.dispose();
    _protectPassCtrl.dispose();
    _protectConfirmCtrl.dispose();
    _unlockPassCtrl.dispose();
    _translateRangeCtrl.dispose();
    _signInitialsCtrl.dispose();
    _batesPrefixCtrl.dispose();
    _batesSuffixCtrl.dispose();
    _batesStartCtrl.dispose();
    _bmTitleCtrl.dispose();
    _bmPageCtrl.dispose();
    _hfRangeCtrl.dispose();
    _extractImgRangeCtrl.dispose();
    _metaTitleCtrl.dispose();
    _metaAuthorCtrl.dispose();
    _metaSubjectCtrl.dispose();
    _metaKeywordsCtrl.dispose();
    _metaCreatorCtrl.dispose();
    _removeAnnotRangeCtrl.dispose();
    _pagesOutTitleCtrl.dispose();
    _pagesRangeCtrl.dispose();
    _qCustomCountCtrl.dispose();
    _imgPageCtrl.dispose();
    _imgDragNotifier.dispose();
    _shapePageCtrl.dispose();
    super.dispose();
  }

  Future<void> _inspectDocument() async {
    try {
      final file = File(widget.filePath);
      if (file.existsSync()) {
        final bytes = file.readAsBytesSync();
        if (widget.toolId == 'pdf_remove_pages' ||
            widget.toolId == 'pdf_extract_pages' ||
            widget.toolId == 'pdf_organize' ||
            widget.toolId == 'pdf_rotate' ||
            widget.toolId == 'pdf_page_numbers' ||
            widget.toolId == 'pdf_watermark' ||
            widget.toolId == 'pdf_crop' ||
            widget.toolId == 'pdf_edit' ||
            widget.toolId == 'pdf_forms' ||
            widget.toolId == 'pdf_create_bookmarks' ||
            widget.toolId == 'add-images' ||
            widget.toolId == 'pdf_add_images' ||
            widget.toolId == 'add-shapes' ||
            widget.toolId == 'pdf_add_shapes') {
          _pdfBytes = bytes;
        }
        try {
          final doc = sf.PdfDocument(inputBytes: bytes);
          _pageCount = doc.pages.count;
          doc.dispose();
        } catch (_) {
          // Damaged PDFs (e.g. Repair PDF) may fail strict parsing; allow tool config to open.
          _pageCount = 0;
        }
        if (widget.toolId == 'pdf_organize' && _pageCount > 0) {
          _organizePages
            ..clear()
            ..addAll(
              List.generate(
                _pageCount,
                (i) => <String, dynamic>{
                  'id': 'p_$i',
                  'originalPageIndex': i,
                  'rotation': 0,
                  'isDeleted': false,
                },
              ),
            );
        }
      }
      if (widget.toolId == 'pdf_split_by_bookmarks') {
        _bookmarks = await SplitByBookmarkEngine.extractBookmarks(File(widget.filePath));
        for (final b in _bookmarks) {
          if (b.level == 1) _selectedBookmarkTitles.add(b.title);
        }
      } else if (widget.toolId == 'pdf_create_bookmarks') {
        try {
          final existing = await SplitByBookmarkEngine.extractBookmarks(File(widget.filePath));
          if (existing.isNotEmpty && _customBookmarks.isEmpty) {
            for (final b in existing) {
              if (b.level > 1 && _customBookmarks.isNotEmpty) {
                final children = (_customBookmarks.last['children'] as List<Map<String, dynamic>>?) ?? <Map<String, dynamic>>[];
                children.add({'title': b.title, 'pageNumber': b.pageNumber});
                _customBookmarks.last['children'] = children;
              } else {
                _customBookmarks.add({'title': b.title, 'pageNumber': b.pageNumber, 'children': <Map<String, dynamic>>[]});
              }
            }
          }
        } catch (_) {}
      } else if (widget.toolId == 'pdf_remove_annotations') {
        _annotationCounts = await RemoveAnnotationsEngine.inspectAnnotationTypes(File(widget.filePath));
        _selectedAnnotationTypes.addAll(_annotationCounts.keys);
      } else if (widget.toolId == 'pdf_deskew') {
        _deskewAngle = await DeskewPdfEngine.detectSkewAngle(File(widget.filePath));
      } else if (widget.toolId == 'pdf_edit_metadata') {
        final meta = await EditMetadataEngine.readMetadata(File(widget.filePath));
        _metaTitleCtrl.text = meta.title;
        _metaAuthorCtrl.text = meta.author;
        _metaSubjectCtrl.text = meta.subject;
        _metaKeywordsCtrl.text = meta.keywords;
        _metaCreatorCtrl.text = meta.creator;
      } else if (widget.toolId == 'pdf_forms') {
        final inspectRes = await LocalPdfService.inspectFormFields(File(widget.filePath));
        _existingFormFields
          ..clear()
          ..addAll(inspectRes.fields);
        _existingFormValues.clear();
        for (final f in inspectRes.fields) {
          _existingFormValues[f.name] = f.value;
        }
      } else if (widget.toolId == 'pdf_alternate_mix' ||
          widget.toolId == 'pdf_compare' ||
          widget.toolId == 'pdf_merge') {
        for (final p in _orderedPaths) {
          await _validateSingleMergeOrMixFile(p);
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _loadingInfo = false);
  }

  Future<void> _validateSingleMergeOrMixFile(String p) async {
    _fileValidationErrors.remove(p);
    final f = File(p);
    final name = p.split(RegExp(r'[/\\]')).last;
    if (!f.existsSync()) {
      _fileValidationErrors[p] = 'File "$name" does not exist.';
      return;
    }
    final size = f.lengthSync();
    _fileSizes[p] = size;
    if (size <= 0) {
      _fileValidationErrors[p] = 'File "$name" is empty (0 bytes).';
      return;
    }
    try {
      final headerBytes = <int>[];
      await for (final chunk in f.openRead(0, 1024)) {
        headerBytes.addAll(chunk);
        if (headerBytes.length >= 1024) break;
      }
      final headerStr = latin1.decode(headerBytes, allowInvalid: true);
      if (!headerStr.contains('%PDF-')) {
        _fileValidationErrors[p] = 'File "$name" is not a valid PDF.';
        return;
      }
      sf.PdfDocument? d;
      try {
        d = sf.PdfDocument(inputBytes: await f.readAsBytes());
        _filePageCounts[p] = d.pages.count;
      } finally {
        d?.dispose();
      }
    } catch (e) {
      _fileValidationErrors[p] = 'File "$name" is corrupted or unreadable PDF.';
    }
  }

  Future<void> _detectTextMatches() async {
    final q = _textController.text.trim();
    if (q.isEmpty) return;
    final matches = await SplitByTextEngine.findTextMatches(
      file: File(widget.filePath),
      pattern: q,
      caseSensitive: _matchCase,
    );
    if (!mounted) return;
    setState(() {
      _textMatches = matches;
      _textSearched = true;
    });
  }

  Future<void> _scanSensitiveInfo() async {
    final items = await LocalPdfService.detectSensitiveItems(
      file: File(widget.filePath),
      categories: _redactCategories,
      customKeywords: _redactCustomCtrl.text,
    );
    if (!mounted) return;
    setState(() {
      _detectedSensitiveItems = items;
      _selectedRedactValues
        ..clear()
        ..addAll(items.map((e) => e['value']!));
      _redactScanned = true;
    });
  }

  bool get _canConfirm {
    if (widget.isProcessing || _loadingInfo || _isSubmitting) return false;
    switch (widget.toolId) {
      case 'pdf_split_by_size':
        final v = double.tryParse(_sizeController.text.trim());
        return v != null && v > 0;
      case 'pdf_split_by_text':
        return _textController.text.trim().isNotEmpty && _textMatches.isNotEmpty;
      case 'pdf_split_in_half':
        return _pageCount >= 2;
      case 'pdf_split_by_bookmarks':
        return _bookmarks.isNotEmpty && _selectedBookmarkTitles.isNotEmpty;
      case 'pdf_remove_annotations':
        return _annotationCounts.isEmpty || _selectedAnnotationTypes.isNotEmpty;
      case 'pdf_remove_pages':
        return _selectedPages.isNotEmpty &&
            (_pageCount <= 0 || _selectedPages.length < _pageCount);
      case 'pdf_extract_pages':
        return _selectedPages.isNotEmpty;
      case 'pdf_repair':
        return _fixFileStructure ||
            _recoverPages ||
            _fixContent ||
            _fixFormatting;
      case 'pdf_ocr':
        if (_ocrPageRangeMode == 'Custom Range' || _ocrPageRangeMode == 'Selected Pages') {
          final maxP = _pageCount > 0 ? _pageCount : 9999;
          return PageRangeParser.parse(_ocrRangeCtrl.text.trim(), maxP)
              .isNotEmpty;
        }
        return true;
      case 'pdf_rotate':
        if (_rotateScope == 'Custom Page Range' || _rotateScope == 'Selected Pages') {
          final maxP = _pageCount > 0 ? _pageCount : 9999;
          return PageRangeParser.parse(_rotateRangeCtrl.text.trim(), maxP).isNotEmpty;
        }
        return true;
      case 'pdf_summarize':
        if (_summaryMode == SummaryMode.custom) {
          return _customSummaryCtrl.text.trim().isNotEmpty;
        }
        return true;
      case 'pdf_compare':
        return _orderedPaths.length >= 2;
      case 'pdf_redact':
        return _selectedRedactValues.isNotEmpty ||
            (_redactCategories.contains('custom') && _redactCustomCtrl.text.trim().isNotEmpty);
      case 'automated_workflows':
        return _workflowSteps.isNotEmpty;
      case 'pdf_alternate_mix':
        if (_mixMode == 'custom_order') {
          return _orderedPaths.length >= 2 && _customMixOrderCtrl.text.trim().isNotEmpty;
        }
        return _orderedPaths.length >= 2;
      case 'pdf_merge':
        return _orderedPaths.length >= 2 && _fileValidationErrors.isEmpty;
      case 'pdf_organize':
        return _organizePages.any((p) => p['isDeleted'] != true);
      case 'pdf_scan_to_pdf':
        return _scanImagePaths.isNotEmpty;
      case 'pdf_page_numbers':
        if (_pnRangeMode == 'Custom Range' || _pnRangeMode == 'Selected Pages') {
          final maxP = _pageCount > 0 ? _pageCount : 9999;
          return PageRangeParser.parse(_pnRangeCtrl.text.trim(), maxP).isNotEmpty;
        }
        return true;
      case 'pdf_watermark':
        final hasTarget = _wmIsImage
            ? (_wmImagePath != null && File(_wmImagePath!).existsSync())
            : _wmTextCtrl.text.trim().isNotEmpty;
        if (!hasTarget) return false;
        if (_wmRangeMode == 'Selected Pages' || _wmRangeMode == 'Custom Range') {
          final maxP = _pageCount > 0 ? _pageCount : 9999;
          return PageRangeParser.parse(_wmRangeCtrl.text.trim(), maxP).isNotEmpty;
        }
        return true;
      case 'pdf_forms':
        return _existingFormFields.isNotEmpty || _customFormFields.isNotEmpty;
      case 'pdf_edit':
        return false; // Launched via Open Interactive PDF Editor button
      case 'pdf_header_footer':
        return _hfHeaderLeftCtrl.text.trim().isNotEmpty ||
            _hfHeaderCenterCtrl.text.trim().isNotEmpty ||
            _hfHeaderRightCtrl.text.trim().isNotEmpty ||
            _hfFooterLeftCtrl.text.trim().isNotEmpty ||
            _hfFooterCenterCtrl.text.trim().isNotEmpty ||
            _hfFooterRightCtrl.text.trim().isNotEmpty;
      case 'pdf_rename':
        return _renameCtrl.text.trim().isNotEmpty;
      case 'request_signatures':
        final email = _sigRecipientEmailCtrl.text.trim();
        return _sigExplicitConfirm &&
            _sigRecipientNameCtrl.text.trim().isNotEmpty &&
            email.contains('@') &&
            email.contains('.');
      case 'ai_question_generator':
        return _qTypes.isNotEmpty;
      case 'pdf_protect':
        final p1 = _protectPassCtrl.text.trim();
        final p2 = _protectConfirmCtrl.text.trim();
        return p1.length >= 4 && p1 == p2;
      case 'pdf_unlock':
        return _unlockPassCtrl.text.isNotEmpty;
      case 'pdf_translate':
        return _translateTargetLang.isNotEmpty;
      case 'pdf_sign':
        if (!_signConfirmed) return false;
        if (_signInputMode == 'draw') return _signStrokes.isNotEmpty || (_signImagePath != null && File(_signImagePath!).existsSync());
        if (_signInputMode == 'upload') return _signImagePath != null && File(_signImagePath!).existsSync();
        return _signInitialsCtrl.text.trim().isNotEmpty;
      case 'pdf_bates_numbering':
        return (int.tryParse(_batesStartCtrl.text.trim()) ?? 0) >= 0;
      case 'pdf_create_bookmarks':
        return _customBookmarks.isNotEmpty;
      case 'add-images':
      case 'pdf_add_images':
        return _imageOverlays.isNotEmpty;
      case 'add-shapes':
      case 'pdf_add_shapes':
        return _shapeItems.isNotEmpty;
      default:
        return true;
    }
  }

  void _submit() {
    if (_isSubmitting || widget.isProcessing) return;
    setState(() => _isSubmitting = true);
    final params = <String, dynamic>{};
    switch (widget.toolId) {
      case 'pdf_split_by_size':
        final v = double.tryParse(_sizeController.text.trim()) ?? 0;
        final mult = _sizeUnit == 'MB' ? 1024 * 1024 : 1024;
        params['targetSizeBytes'] = (v * mult).round();
        break;
      case 'pdf_split_by_text':
        params['searchText'] = _textController.text.trim();
        params['matchCase'] = _matchCase;
        break;
      case 'pdf_split_by_bookmarks':
        params['targetLevel'] = _bookmarkLevel;
        params['selectedTitles'] = _selectedBookmarkTitles.toList();
        if (_activeBookmarkFilePath != widget.filePath &&
            _activeBookmarkFilePath.isNotEmpty) {
          params['overrideInputFilePath'] = _activeBookmarkFilePath;
        }
        break;
      case 'pdf_grayscale':
        params['dpi'] = _grayscaleDpi;
        break;
      case 'pdf_resize':
        params['standard'] = _resizeStandard;
        params['orientation'] = _resizeOrientation;
        if (_resizeStandard == 'custom') {
          params['customWidthPt'] = double.tryParse(_customWidthCtrl.text.trim()) ?? 595.0;
          params['customHeightPt'] = double.tryParse(_customHeightCtrl.text.trim()) ?? 842.0;
        }
        break;
      case 'pdf_remove_annotations':
        params['selectedTypes'] = _selectedAnnotationTypes.toList();
        if (_removeAnnotRangeCtrl.text.trim().isNotEmpty) {
          params['pageRange'] = _removeAnnotRangeCtrl.text.trim();
        }
        break;
      case 'pdf_flatten':
        params['flattenForms'] = _flattenForms;
        params['flattenAnnotations'] = _flattenAnnotations;
        break;
      case 'pages_to_pdf':
        if (_pagesOutTitleCtrl.text.trim().isNotEmpty) {
          params['outputTitle'] = _pagesOutTitleCtrl.text.trim();
        }
        if (_pagesRangeMode == 'Custom Range' && _pagesRangeCtrl.text.trim().isNotEmpty) {
          params['pageRange'] = _pagesRangeCtrl.text.trim();
        }
        params['quality'] = _pagesQuality;
        break;
      case 'pdf_deskew':
        params['angleDegrees'] = _deskewAngle;
        params['autoDetect'] = _autoDetectSkew;
        break;
      case 'pdf_flip':
        params['direction'] = _flipDirection;
        if (_flipRangeCtrl.text.trim().isNotEmpty) {
          params['pageRange'] = _flipRangeCtrl.text.trim();
        }
        break;
      case 'pdf_header_footer':
        params['headerLeft'] = _hfHeaderLeftCtrl.text.trim();
        params['headerCenter'] = _hfHeaderCenterCtrl.text.trim();
        params['headerRight'] = _hfHeaderRightCtrl.text.trim();
        params['footerLeft'] = _hfFooterLeftCtrl.text.trim();
        params['footerCenter'] = _hfFooterCenterCtrl.text.trim();
        params['footerRight'] = _hfFooterRightCtrl.text.trim();
        params['fontSize'] = _hfFontSize;
        params['margin'] = _hfMargin;
        params['colorHex'] = _hfColorHex;
        if (_hfRangeCtrl.text.trim().isNotEmpty) {
          params['pageRange'] = _hfRangeCtrl.text.trim();
        }
        break;
      case 'pdf_nup':
        params['layout'] = _nupLayout;
        params['standard'] = _nupStandard;
        params['orientation'] = _nupOrientation;
        params['pageOrder'] = _nupPageOrder;
        params['margin'] = _nupMargin;
        params['drawBorders'] = _nupDrawBorders;
        params['addPageNumbers'] = _nupAddPageNumbers;
        break;
      case 'pdf_extract_images':
        if (_extractImgRangeCtrl.text.trim().isNotEmpty) {
          params['pageRange'] = _extractImgRangeCtrl.text.trim();
        }
        break;
      case 'pdf_edit_metadata':
        params['title'] = _metaTitleCtrl.text.trim();
        params['author'] = _metaAuthorCtrl.text.trim();
        params['subject'] = _metaSubjectCtrl.text.trim();
        params['keywords'] = _metaKeywordsCtrl.text.trim();
        params['creator'] = _metaCreatorCtrl.text.trim();
        break;
      case 'pdf_rename':
        params['newName'] = _renameCtrl.text.trim();
        break;
      case 'request_signatures':
        params['recipientName'] = _sigRecipientNameCtrl.text.trim();
        params['recipientEmail'] = _sigRecipientEmailCtrl.text.trim();
        params['title'] = _sigTitleCtrl.text.trim();
        params['message'] = _sigMessageCtrl.text.trim();
        params['targetPage'] = _sigTargetPage;
        break;
      case 'ai_question_generator':
        final customQ = int.tryParse(_qCustomCountCtrl.text.trim());
        params['count'] = (customQ != null && customQ > 0) ? customQ.clamp(1, 15) : _qCount;
        params['difficulty'] = _qDifficulty;
        params['language'] = _qLanguage;
        params['exportFormat'] = _qExportFormat;
        params['questionTypes'] = _qTypes.toList();
        break;
      case 'pdf_remove_pages':
        params['pagesToRemove'] = _selectedPages.toList()..sort();
        break;
      case 'pdf_extract_pages':
        params['pagesToExtract'] = _selectedPages.toList()..sort();
        break;
      case 'pdf_repair':
        params['fixFileStructure'] = _fixFileStructure;
        params['recoverPages'] = _recoverPages;
        params['fixContent'] = _fixContent;
        params['fixFormatting'] = _fixFormatting;
        break;
      case 'pdf_ocr':
        params['language'] = _ocrLanguage;
        params['extractImages'] = _ocrExtractImages;
        params['pageRange'] = (_ocrPageRangeMode == 'Custom Range' || _ocrPageRangeMode == 'Selected Pages')
            ? _ocrRangeCtrl.text.trim()
            : 'all';
        params['exportFormat'] = _ocrExportFormat;
        break;
      case 'pdf_rotate':
        params['degrees'] = _rotateDegrees;
        params['pageRange'] = (_rotateScope == 'Custom Page Range' || _rotateScope == 'Selected Pages')
            ? _rotateRangeCtrl.text.trim()
            : 'all';
        break;
      case 'pdf_summarize':
        params['mode'] = _summaryMode.name;
        params['language'] = _summaryLanguage;
        params['summaryLength'] = _summaryLengthApiValue();
        params['exportFormat'] = _summaryExportFormat;
        if (_summaryMode == SummaryMode.custom) {
          params['customInstruction'] = _customSummaryCtrl.text.trim();
        }
        break;
      case 'pdf_redact':
        final targets = <String>{..._selectedRedactValues};
        if (_redactCategories.contains('custom') && _redactCustomCtrl.text.trim().isNotEmpty) {
          for (final kw in _redactCustomCtrl.text.split(RegExp(r'[,\n;]+'))) {
            if (kw.trim().isNotEmpty) targets.add(kw.trim());
          }
        }
        params['targets'] = targets.toList();
        break;
      case 'pdf_alternate_mix':
        params['mixMode'] = _mixMode;
        params['unmatched'] = _unmatchedBehavior;
        if (_mixMode == 'custom_order') {
          params['customOrder'] = _customMixOrderCtrl.text.trim();
        }
        break;
      case 'automated_workflows':
        params['workflowName'] = _workflowNameCtrl.text.trim();
        params['steps'] = _workflowSteps;
        break;
      case 'pdf_organize':
        params['pages'] = _organizePages;
        break;
      case 'pdf_scan_to_pdf':
        params['imagePaths'] = List<String>.from(_scanImagePaths);
        params['fitToA4'] = _scanFitToA4;
        break;
      case 'pdf_page_numbers':
        params['position'] = _pnPosition;
        params['format'] = _pnFormat;
        params['startNumber'] = int.tryParse(_pnStartCtrl.text.trim()) ?? 1;
        params['fontFamily'] = _pnFontFamily;
        params['fontSize'] = _pnFontSize;
        params['margin'] = _pnMargin;
        params['colorValue'] = _pnColorValue;
        if (_pnHasBackground) {
          params['backgroundColorValue'] = _pnBackgroundColorValue;
        }
        if ((_pnRangeMode == 'Custom Range' || _pnRangeMode == 'Selected Pages') && _pageCount > 0) {
          params['pages'] = PageRangeParser.parse(_pnRangeCtrl.text.trim(), _pageCount);
        }
        break;
      case 'pdf_forms':
        params['existingFieldValues'] = Map<String, dynamic>.from(_existingFormValues);
        params['customFields'] = _customFormFields.map((e) => Map<String, dynamic>.from(e)).toList();
        params['deletedFieldNames'] = _deletedFormFieldNames.toList();
        params['flatten'] = _flattenForm;
        break;
      case 'pdf_watermark':
        params['confirmed'] = true;
        params['isImage'] = _wmIsImage;
        params['imagePath'] = _wmImagePath;
        params['text'] = _wmTextCtrl.text.trim();
        params['fontFamily'] = _wmFontFamily;
        params['fontSize'] = _wmFontSize;
        params['scale'] = _wmImageScale;
        params['opacity'] = _wmOpacity;
        params['rotation'] = _wmRotation;
        params['position'] = _wmPosition;
        params['colorValue'] = _wmColorValue;
        if ((_wmRangeMode == 'Custom Range' || _wmRangeMode == 'Selected Pages') && _pageCount > 0) {
          params['pages'] = PageRangeParser.parse(_wmRangeCtrl.text.trim(), _pageCount);
        }
        break;
      case 'pdf_crop':
        params['left'] = _cropLeft;
        params['top'] = _cropTop;
        params['right'] = _cropRight;
        params['bottom'] = _cropBottom;
        if (_cropScope == 'Current Page') {
          params['pages'] = [_currentPreviewPage];
        } else if (_cropScope == 'Selected Pages' && _pageCount > 0) {
          params['pages'] = PageRangeParser.parse(_cropRangeCtrl.text.trim(), _pageCount);
        }
        break;
      case 'pdf_protect':
        params['password'] = _protectPassCtrl.text.trim();
        break;
      case 'pdf_unlock':
        params['password'] = _unlockPassCtrl.text;
        break;
      case 'pdf_translate':
        params['confirmed'] = true;
        params['sourceLanguage'] = _translateSourceLang;
        params['targetLanguage'] = _translateTargetLang;
        params['exportFormat'] = _translateExportFmt;
        if (_translateRangeCtrl.text.trim().isNotEmpty) {
          params['translationMode'] = 'selected_pages';
          params['pageRange'] = _translateRangeCtrl.text.trim();
        } else {
          params['translationMode'] = 'full';
        }
        break;
      case 'pdf_sign':
        if (_signInputMode == 'draw' && _signStrokes.isNotEmpty) {
          _submitDrawnSignature(params);
          return;
        }
        params['confirmed'] = _signConfirmed;
        if (_signInputMode == 'type') {
          params['initials'] = _signInitialsCtrl.text.trim();
          params['fontStyle'] = _signTypedFontStyle;
          params['fontSize'] = _signTypedFontSize;
          params['color'] = _signPenColorVal;
        } else if (_signImagePath != null) {
          params['signatureImagePath'] = _signImagePath;
        }
        final totalP = _pageCount > 0 ? _pageCount : 1;
        if (_signPageScope == 'first') {
          params['pageNumber'] = 1;
          params['applyToAllPages'] = false;
        } else if (_signPageScope == 'last') {
          params['pageNumber'] = totalP;
          params['applyToAllPages'] = false;
        } else {
          params['pageNumber'] = _signPageNumber;
          params['applyToAllPages'] = _signPageScope == 'all';
          if (_signPageScope == 'selected') {
            params['pageRange'] = _signPagesRangeCtrl.text.trim();
          }
        }
        params['x'] = _signX;
        params['y'] = _signY;
        params['width'] = _signWidth;
        params['height'] = _signHeight;
        break;
      case 'pdf_bates_numbering':
        params['prefix'] = _batesPrefixCtrl.text;
        params['suffix'] = _batesSuffixCtrl.text;
        params['startNumber'] = int.tryParse(_batesStartCtrl.text.trim()) ?? 1;
        params['digitCount'] = _batesDigits;
        params['fontSize'] = _batesFontSize;
        params['position'] = _batesPosition;
        break;
      case 'pdf_create_bookmarks':
        params['confirmed'] = true;
        params['bookmarks'] = _customBookmarks;
        break;
      case 'add-images':
      case 'pdf_add_images':
        params['confirmed'] = true;
        params['overlays'] = _imageOverlays.map((o) => Map<String, dynamic>.from(o)).toList();
        break;
      case 'add-shapes':
      case 'pdf_add_shapes':
        params['confirmed'] = true;
        params['shapes'] = _shapeItems.map((s) => Map<String, dynamic>.from(s)).toList();
        break;
    }
    widget.onConfirm(params, _orderedPaths);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF09120D) : const Color(0xFFF7FAF8),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AiAgentTheme.primaryGreen.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.tune_rounded, size: 18, color: AiAgentTheme.primaryGreen),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${widget.toolName} Configuration',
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
          if (_loadingInfo)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2, color: AiAgentTheme.primaryGreen),
                ),
              ),
            )
          else
            _buildBody(isDark),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: OutlinedButton(
                  onPressed: widget.isProcessing ? null : widget.onCancel,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AiAgentTheme.primaryGreen,
                    side: BorderSide(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.5)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 8),
                  ),
                  child: const Text(
                    'Cancel',
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 4,
                child: ElevatedButton.icon(
                  onPressed: _canConfirm ? _submit : null,
                  icon: const Icon(Icons.check_circle_outline_rounded, size: 16),
                  label: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      _confirmButtonLabel(),
                      maxLines: 1,
                      softWrap: false,
                    ),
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

  String _confirmButtonLabel() {
    switch (widget.toolId) {
      case 'pdf_remove_pages':
        return 'Remove Pages (${_selectedPages.length})';
      case 'pdf_extract_pages':
        return 'Extract Pages (${_selectedPages.length})';
      case 'pdf_repair':
        return 'Repair PDF';
      case 'pdf_ocr':
        return 'Run OCR';
      case 'pdf_summarize':
        return 'Generate Summary';
      case 'pdf_merge':
        return 'Merge ${_orderedPaths.length} PDFs';
      case 'pdf_organize':
        return 'Apply Changes';
      case 'pdf_forms':
        return 'Save Form';
      case 'pdf_rotate':
        return 'Rotate PDF';
      case 'pdf_scan_to_pdf':
        return 'Generate PDF (${_scanImagePaths.length})';
      case 'pdf_page_numbers':
        return 'Apply Page Numbers';
      case 'pdf_watermark':
        return 'Confirm & Add Watermark';
      case 'pdf_crop':
        return 'Apply Crop';
      case 'pdf_protect':
        return 'Encrypt PDF';
      case 'pdf_unlock':
        return 'Unlock PDF';
      case 'pdf_translate':
        return 'Translate PDF';
      case 'pdf_sign':
        return 'Apply Signature';
      case 'pdf_bates_numbering':
        return 'Apply Bates Numbers';
      case 'pdf_create_bookmarks':
        return 'Create Bookmarks (${_customBookmarks.length})';
      case 'add-images':
      case 'pdf_add_images':
        return 'Apply to PDF';
      case 'add-shapes':
      case 'pdf_add_shapes':
        return 'Apply to PDF';
      default:
        return 'Confirm ${widget.toolName}';
    }
  }

  String _summaryLengthApiValue() {
    if (_summaryLength.startsWith('Short')) return 'short';
    if (_summaryLength.startsWith('Long')) return 'long';
    if (_summaryLength == 'Custom') return 'custom';
    return 'medium';
  }

  Future<Uint8List?> _renderPagePng(int zeroIndex, {double dpi = 72}) async {
    if (_pdfBytes == null) return null;
    try {
      await for (final p in Printing.raster(
        _pdfBytes!,
        pages: [zeroIndex],
        dpi: dpi,
      ).timeout(const Duration(seconds: 3))) {
        return await p.toPng();
      }
    } catch (_) {}
    return null;
  }

  Future<Uint8List?> _getThumbFuture(int zeroIndex) => _thumbFutures.putIfAbsent(
        zeroIndex,
        () => _renderPagePng(zeroIndex, dpi: 68),
      );

  Future<Uint8List?> _getPreviewFuture(int zeroIndex) =>
      _previewFutures.putIfAbsent(
        zeroIndex,
        () => _renderPagePng(zeroIndex, dpi: 120),
      );

  Future<void> _showPageZoomPreview(int zeroIndex) async {
    if (_pdfBytes == null) return;
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black87,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Page ${zeroIndex + 1} / $_pageCount',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, color: Colors.white),
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
              ],
            ),
            Flexible(
              child: FutureBuilder<Uint8List?>(
                future: _renderPagePng(zeroIndex, dpi: 150),
                builder: (_, snap) {
                  if (snap.connectionState == ConnectionState.waiting) {
                    return const Padding(
                      padding: EdgeInsets.all(40),
                      child: CircularProgressIndicator(
                        color: AiAgentTheme.primaryGreen,
                      ),
                    );
                  }
                  if (snap.data == null) {
                    return const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Page preview unavailable.',
                        style: TextStyle(color: Colors.white70),
                      ),
                    );
                  }
                  return InteractiveViewer(
                    minScale: 0.8,
                    maxScale: 4.0,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.memory(snap.data!, fit: BoxFit.contain),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(bool isDark) {
    switch (widget.toolId) {
      case 'pdf_remove_pages':
        return _buildRemovePagesBody(isDark);
      case 'pdf_extract_pages':
        return _buildExtractPagesBody(isDark);
      case 'pdf_repair':
        return _buildRepairPdfBody(isDark);
      case 'pdf_ocr':
        return _buildOcrPdfBody(isDark);
      case 'pdf_merge':
        return _buildMergePdfBody(isDark);
      case 'pdf_organize':
        return _buildOrganizePdfBody(isDark);
      case 'pdf_rotate':
        return _buildRotatePdfBody(isDark);
      case 'pdf_scan_to_pdf':
        return _buildScanToPdfBody(isDark);
      case 'pdf_page_numbers':
        return _buildPageNumbersBody(isDark);
      case 'pdf_watermark':
        return _buildWatermarkBody(isDark);
      case 'pdf_crop':
        return _buildCropPdfBody(isDark);
      case 'pdf_forms':
        return _buildPdfFormsBody(isDark);
      case 'pdf_edit':
        return _buildEditPdfBody(isDark);
      case 'pdf_split_by_size':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Original size: ${FileUtils.formatBytes(widget.originalSizeBytes)} • $_pageCount pages',
              style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : const Color(0xFF475569)),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _sizeController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: 'Max size per part',
                      isDense: true,
                      filled: true,
                      fillColor: isDark ? const Color(0xFF14231A) : Colors.white,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('KB'),
                  selected: _sizeUnit == 'KB',
                  selectedColor: AiAgentTheme.primaryGreen,
                  labelStyle: TextStyle(color: _sizeUnit == 'KB' ? Colors.white : null),
                  onSelected: (_) => setState(() => _sizeUnit = 'KB'),
                ),
                const SizedBox(width: 4),
                ChoiceChip(
                  label: const Text('MB'),
                  selected: _sizeUnit == 'MB',
                  selectedColor: AiAgentTheme.primaryGreen,
                  labelStyle: TextStyle(color: _sizeUnit == 'MB' ? Colors.white : null),
                  onSelected: (_) => setState(() => _sizeUnit = 'MB'),
                ),
              ],
            ),
          ],
        );

      case 'pdf_split_by_text':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _textController,
                    onChanged: (_) => setState(() => _textSearched = false),
                    decoration: InputDecoration(
                      labelText: 'Split keyword or phrase',
                      isDense: true,
                      filled: true,
                      fillColor: isDark ? const Color(0xFF14231A) : Colors.white,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: _detectTextMatches,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AiAgentTheme.primaryGreen,
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('Detect'),
                ),
              ],
            ),
            if (_textSearched) ...[
              const SizedBox(height: 8),
              Text(
                _textMatches.isEmpty
                    ? 'Text "${_textController.text.trim()}" was not found in this PDF.'
                    : 'Found ${_textMatches.length} boundary page(s): ${_textMatches.map((m) => "p.${m.pageNumber}").join(", ")}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: _textMatches.isEmpty ? Colors.redAccent : AiAgentTheme.primaryGreen,
                ),
              ),
            ],
          ],
        );

      case 'pdf_split_in_half':
        final firstHalf = (_pageCount / 2).ceil();
        final secondHalf = _pageCount - firstHalf;
        return Text(
          _pageCount < 2
              ? 'This PDF only has $_pageCount page and cannot be split in half.'
              : 'Total pages: $_pageCount\nPart 1: Pages 1–$firstHalf ($firstHalf pages)\nPart 2: Pages ${firstHalf + 1}–$_pageCount ($secondHalf pages)',
          style: TextStyle(
            fontSize: 12.5,
            color: _pageCount < 2
                ? Colors.redAccent
                : (isDark ? Colors.white70 : const Color(0xFF1E293B)),
          ),
        );

      case 'pdf_split_by_bookmarks':
        if (_inlineCreateBookmarksMode) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Create Bookmarks for Split',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                  TextButton(
                    onPressed: _embeddingBookmarksInline
                        ? null
                        : () => setState(() => _inlineCreateBookmarksMode = false),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 28),
                    ),
                    child: const Text('Back', style: TextStyle(fontSize: 11.5)),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              _buildCreateBookmarksEditor(isDark),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: (_customBookmarks.isEmpty || _embeddingBookmarksInline)
                      ? null
                      : () async {
                          setState(() => _embeddingBookmarksInline = true);
                          try {
                            final items = _customBookmarks.map((m) {
                              final rawChildren = (m['children'] as List?) ?? const [];
                              final children = rawChildren
                                  .whereType<Map>()
                                  .map((c) => CustomBookmarkItem(
                                        title: c['title']?.toString() ?? 'Section',
                                        pageNumber: (c['pageNumber'] as num?)?.toInt() ?? 1,
                                      ))
                                  .toList();
                              return CustomBookmarkItem(
                                title: m['title']?.toString() ?? 'Chapter',
                                pageNumber: (m['pageNumber'] as num?)?.toInt() ?? 1,
                                children: children,
                              );
                            }).toList();
                            final srcPath = _activeBookmarkFilePath.isNotEmpty
                                ? _activeBookmarkFilePath
                                : widget.filePath;
                            final bmRes = await BookmarksEditorEngine.addBookmarks(
                              file: File(srcPath),
                              bookmarks: items,
                            );
                            final newPath = bmRes.document.storagePath ?? '';
                            if (newPath.isNotEmpty && File(newPath).existsSync()) {
                              final extracted =
                                  await SplitByBookmarkEngine.extractBookmarks(File(newPath));
                              if (!mounted) return;
                              setState(() {
                                _activeBookmarkFilePath = newPath;
                                _activeBookmarkFileName = bmRes.document.fileName;
                                _bookmarks = extracted;
                                _selectedBookmarkTitles
                                  ..clear()
                                  ..addAll(extracted
                                      .where((b) => b.level == 1)
                                      .map((b) => b.title));
                                _inlineCreateBookmarksMode = false;
                                _embeddingBookmarksInline = false;
                              });
                            } else {
                              if (mounted) {
                                setState(() {
                                  _embeddingBookmarksInline = false;
                                  _bmValidationError = 'Failed to save bookmarked PDF.';
                                });
                              }
                            }
                          } catch (e) {
                            if (mounted) {
                              setState(() {
                                _embeddingBookmarksInline = false;
                                _bmValidationError = 'Bookmark error: $e';
                              });
                            }
                          }
                        },
                  icon: _embeddingBookmarksInline
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.bookmark_added_rounded, size: 16),
                  label: Text(
                    _embeddingBookmarksInline
                        ? 'Embedding Bookmarks...'
                        : 'Embed Bookmarks & Return (${_customBookmarks.length})',
                    style: const TextStyle(fontSize: 12),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AiAgentTheme.primaryGreen,
                    foregroundColor: Colors.white,
                  ),
                ),
              ),
            ],
          );
        }
        if (_bookmarks.isEmpty) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'This PDF contains no embedded bookmarks or outline entries.',
                style: TextStyle(fontSize: 12.5, color: Colors.redAccent, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ElevatedButton.icon(
                    onPressed: () => setState(() {
                      _bmMode = 'manual';
                      _bmScanNotice = null;
                      _inlineCreateBookmarksMode = true;
                    }),
                    icon: const Icon(Icons.bookmark_add_rounded, size: 15),
                    label: const Text('Create Bookmarks', style: TextStyle(fontSize: 11.5)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AiAgentTheme.primaryGreen,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _bmScanning
                        ? null
                        : () async {
                            setState(() {
                              _bmScanning = true;
                              _bmScanNotice = null;
                              _bmMode = 'auto';
                            });
                            final srcPath = _activeBookmarkFilePath.isNotEmpty
                                ? _activeBookmarkFilePath
                                : widget.filePath;
                            final found = await BookmarksEditorEngine.extractHeadingsAndToc(
                              File(srcPath),
                              fromToc: false,
                            );
                            if (!mounted) return;
                            setState(() {
                              _bmScanning = false;
                              if (found.isEmpty) {
                                _bmScanNotice =
                                    'No clear headings detected. Add bookmarks manually or use Split by Pages.';
                              } else {
                                _customBookmarks
                                  ..clear()
                                  ..addAll(found.map((b) => {
                                        'title': b.title,
                                        'pageNumber': b.pageNumber,
                                        'children': <Map<String, dynamic>>[],
                                      }));
                              }
                              _inlineCreateBookmarksMode = true;
                            });
                          },
                    icon: _bmScanning
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.auto_awesome_rounded, size: 15),
                    label: const Text('Detect Headings', style: TextStyle(fontSize: 11.5)),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    ),
                  ),
                  if (widget.onSwitchTool != null)
                    OutlinedButton.icon(
                      onPressed: () => widget.onSwitchTool!('pdf_split'),
                      icon: const Icon(Icons.call_split_rounded, size: 15),
                      label: const Text('Split by Pages', style: TextStyle(fontSize: 11.5)),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      ),
                    ),
                ],
              ),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Found ${_bookmarks.length} bookmark(s). Select bookmarks to split on:',
                style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: _bookmarks.take(24).map((b) {
                final sel = _selectedBookmarkTitles.contains(b.title);
                return FilterChip(
                  label: Text('${b.title} (p.${b.pageNumber})', style: const TextStyle(fontSize: 11)),
                  selected: sel,
                  selectedColor: AiAgentTheme.primaryGreen.withValues(alpha: 0.25),
                  onSelected: (v) => setState(() {
                    if (v) {
                      _selectedBookmarkTitles.add(b.title);
                    } else {
                      _selectedBookmarkTitles.remove(b.title);
                    }
                  }),
                );
              }).toList(),
            ),
          ],
        );

      case 'pdf_extract_images':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Scan $_pageCount page(s) of "${widget.fileName}" for embedded images with individual previews and ZIP download.',
              style: const TextStyle(fontSize: 12.5),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _extractImgRangeCtrl,
              decoration: const InputDecoration(
                isDense: true,
                border: OutlineInputBorder(),
                labelText: 'Page range (optional, e.g. 1-3 or blank for all)',
              ),
              style: const TextStyle(fontSize: 12),
            ),
          ],
        );

      case 'pdf_grayscale':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Convert all $_pageCount page(s) of "${widget.fileName}" to monochrome grayscale.',
                style: const TextStyle(fontSize: 12.5)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: [100, 150, 200].map((dpi) {
                return ChoiceChip(
                  label: Text('$dpi DPI'),
                  selected: _grayscaleDpi == dpi,
                  selectedColor: AiAgentTheme.primaryGreen,
                  labelStyle: TextStyle(color: _grayscaleDpi == dpi ? Colors.white : null),
                  onSelected: (_) => setState(() => _grayscaleDpi = dpi),
                );
              }).toList(),
            ),
          ],
        );

      case 'pdf_resize':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: ['a3', 'a4', 'a5', 'letter', 'legal', 'custom'].map((std) {
                return ChoiceChip(
                  label: Text(std.toUpperCase(), style: const TextStyle(fontSize: 11.5)),
                  selected: _resizeStandard == std,
                  selectedColor: AiAgentTheme.primaryGreen,
                  labelStyle: TextStyle(color: _resizeStandard == std ? Colors.white : null),
                  onSelected: (_) => setState(() => _resizeStandard = std),
                );
              }).toList(),
            ),
            if (_resizeStandard == 'custom') ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _customWidthCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Width (pt)', isDense: true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _customHeightCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Height (pt)', isDense: true),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: ['auto', 'portrait', 'landscape'].map((o) {
                return ChoiceChip(
                  label: Text(o[0].toUpperCase() + o.substring(1), style: const TextStyle(fontSize: 11.5)),
                  selected: _resizeOrientation == o,
                  selectedColor: AiAgentTheme.primaryGreen,
                  labelStyle: TextStyle(color: _resizeOrientation == o ? Colors.white : null),
                  onSelected: (_) => setState(() => _resizeOrientation = o),
                );
              }).toList(),
            ),
          ],
        );

      case 'pdf_remove_annotations':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_annotationCounts.isEmpty)
              const Text(
                'No removable annotations were detected in this PDF (form fields and links are preserved).',
                style: TextStyle(fontSize: 12, color: Colors.orange, fontWeight: FontWeight.w600),
              )
            else
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _annotationCounts.entries.map((e) {
                  final sel = _selectedAnnotationTypes.contains(e.key);
                  return FilterChip(
                    label: Text('${e.key} (${e.value})', style: const TextStyle(fontSize: 11.5)),
                    selected: sel,
                    selectedColor: AiAgentTheme.primaryGreen.withValues(alpha: 0.25),
                    onSelected: (v) => setState(() {
                      if (v) {
                        _selectedAnnotationTypes.add(e.key);
                      } else {
                        _selectedAnnotationTypes.remove(e.key);
                      }
                    }),
                  );
                }).toList(),
              ),
            const SizedBox(height: 8),
            TextField(
              controller: _removeAnnotRangeCtrl,
              decoration: const InputDecoration(
                isDense: true,
                border: OutlineInputBorder(),
                labelText: 'Page range (optional, e.g. 1-3 or blank for all)',
              ),
              style: const TextStyle(fontSize: 12),
            ),
          ],
        );

      case 'pdf_flatten':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Flatten "${widget.fileName}" ($_pageCount page(s)) into non-editable page content:',
              style: const TextStyle(fontSize: 12),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              activeColor: AiAgentTheme.primaryGreen,
              title: const Text('Flatten Interactive Form Fields', style: TextStyle(fontSize: 12)),
              value: _flattenForms,
              onChanged: (v) => setState(() => _flattenForms = v ?? true),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              activeColor: AiAgentTheme.primaryGreen,
              title: const Text('Flatten Annotations & Markups', style: TextStyle(fontSize: 12)),
              value: _flattenAnnotations,
              onChanged: (v) => setState(() => _flattenAnnotations = v ?? true),
            ),
          ],
        );

      case 'pages_to_pdf':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'File: ${widget.fileName} (${FileUtils.formatBytes(widget.originalSizeBytes)})',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _pagesOutTitleCtrl,
              decoration: const InputDecoration(
                isDense: true,
                border: OutlineInputBorder(),
                labelText: 'Output File Name (optional)',
              ),
              style: const TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: ['All Pages', 'Custom Range'].map((m) {
                final selected = _pagesRangeMode == m;
                return ChoiceChip(
                  label: Text(m, style: const TextStyle(fontSize: 11)),
                  selected: selected,
                  selectedColor: AiAgentTheme.primaryGreen,
                  labelStyle: TextStyle(color: selected ? Colors.white : null),
                  onSelected: (_) => setState(() => _pagesRangeMode = m),
                );
              }).toList(),
            ),
            if (_pagesRangeMode == 'Custom Range') ...[
              const SizedBox(height: 6),
              TextField(
                controller: _pagesRangeCtrl,
                decoration: const InputDecoration(
                  isDense: true,
                  border: OutlineInputBorder(),
                  labelText: 'e.g. 1, 3, 5-8',
                ),
                style: const TextStyle(fontSize: 12),
              ),
            ],
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              value: _pagesQuality,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'PDF Quality', isDense: true),
              items: const [
                DropdownMenuItem(value: 'high', child: Text('High Quality (Recommended)')),
                DropdownMenuItem(value: 'standard', child: Text('Standard Quality')),
              ],
              onChanged: (v) => setState(() => _pagesQuality = v ?? 'high'),
            ),
            const SizedBox(height: 6),
            const Text(
              'Note: Uses embedded Apple QuickLook PDF/image preview inside .pages packages (Pages 2013+ with "Include Preview in Document").',
              style: TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
            ),
          ],
        );

      case 'pdf_deskew':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Detected skew angle: ${_deskewAngle.toStringAsFixed(1)}° ($_pageCount pages)',
                style: const TextStyle(fontSize: 12)),
            Slider(
              value: _deskewAngle.clamp(-10.0, 10.0),
              min: -10.0,
              max: 10.0,
              divisions: 40,
              activeColor: AiAgentTheme.primaryGreen,
              label: '${_deskewAngle.toStringAsFixed(1)}°',
              onChanged: (v) => setState(() {
                _deskewAngle = v;
                _autoDetectSkew = false;
              }),
            ),
          ],
        );

      case 'pdf_flip':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              children: [
                ('horizontal', 'Horizontal (Mirror X)'),
                ('vertical', 'Vertical (Mirror Y)'),
                ('both', 'Both Axes'),
              ].map((item) {
                final selected = _flipDirection == item.$1;
                return ChoiceChip(
                  label: Text(item.$2, style: const TextStyle(fontSize: 11)),
                  selected: selected,
                  selectedColor: AiAgentTheme.primaryGreen,
                  labelStyle: TextStyle(color: selected ? Colors.white : null),
                  onSelected: (_) => setState(() => _flipDirection = item.$1),
                );
              }).toList(),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _flipRangeCtrl,
              decoration: const InputDecoration(
                isDense: true,
                border: OutlineInputBorder(),
                labelText: 'Page range (optional, e.g. 1, 3-5)',
                hintText: 'Leave empty to flip all pages',
              ),
              style: const TextStyle(fontSize: 12),
            ),
          ],
        );

      case 'pdf_header_footer':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Macros: {page}, {total}, {date}', style: TextStyle(fontSize: 11, color: Color(0xFF4B5563))),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _hfHeaderLeftCtrl,
                    decoration: const InputDecoration(isDense: true, border: OutlineInputBorder(), labelText: 'Header Left'),
                    style: const TextStyle(fontSize: 12),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: TextField(
                    controller: _hfHeaderCenterCtrl,
                    decoration: const InputDecoration(isDense: true, border: OutlineInputBorder(), labelText: 'Header Center'),
                    style: const TextStyle(fontSize: 12),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: TextField(
                    controller: _hfHeaderRightCtrl,
                    decoration: const InputDecoration(isDense: true, border: OutlineInputBorder(), labelText: 'Header Right'),
                    style: const TextStyle(fontSize: 12),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _hfFooterLeftCtrl,
                    decoration: const InputDecoration(isDense: true, border: OutlineInputBorder(), labelText: 'Footer Left'),
                    style: const TextStyle(fontSize: 12),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: TextField(
                    controller: _hfFooterCenterCtrl,
                    decoration: const InputDecoration(isDense: true, border: OutlineInputBorder(), labelText: 'Footer Center'),
                    style: const TextStyle(fontSize: 12),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: TextField(
                    controller: _hfFooterRightCtrl,
                    decoration: const InputDecoration(isDense: true, border: OutlineInputBorder(), labelText: 'Footer Right'),
                    style: const TextStyle(fontSize: 12),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text('Font: ${_hfFontSize.round()}pt', style: const TextStyle(fontSize: 11.5)),
                ),
                Expanded(
                  flex: 2,
                  child: Slider(
                    value: _hfFontSize,
                    min: 8,
                    max: 18,
                    divisions: 10,
                    onChanged: (v) => setState(() => _hfFontSize = v),
                  ),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: Text('Margin: ${_hfMargin.round()}pt', style: const TextStyle(fontSize: 11.5)),
                ),
                Expanded(
                  flex: 2,
                  child: Slider(
                    value: _hfMargin,
                    min: 18,
                    max: 72,
                    divisions: 9,
                    onChanged: (v) => setState(() => _hfMargin = v),
                  ),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('Color:', style: TextStyle(fontSize: 11.5)),
                for (final c in [0xFF4B5563, 0xFF000000, 0xFF006B3F, 0xFF1D4ED8, 0xFFDC2626])
                  GestureDetector(
                    onTap: () => setState(() => _hfColorHex = c),
                    child: Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        color: Color(c),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _hfColorHex == c ? AiAgentTheme.primaryGreen : Colors.grey.shade400,
                          width: _hfColorHex == c ? 2.5 : 1,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _hfRangeCtrl,
              decoration: const InputDecoration(
                isDense: true,
                border: OutlineInputBorder(),
                labelText: 'Page range (optional, e.g. 1-3 or blank for all)',
              ),
              style: const TextStyle(fontSize: 12),
            ),
          ],
        );

      case 'pdf_nup':
        final nupCols = _nupLayout == 'twoUp'
            ? 2
            : _nupLayout == 'fourUp'
                ? 2
                : _nupLayout == 'sixUp'
                    ? 3
                    : _nupLayout == 'eightUp'
                        ? 4
                        : 3;
        final nupRows = _nupLayout == 'twoUp'
            ? 1
            : _nupLayout == 'fourUp'
                ? 2
                : _nupLayout == 'sixUp' || _nupLayout == 'eightUp'
                    ? 2
                    : 3;
        final perSheet = nupCols * nupRows;
        final estSheets = _pageCount > 0 ? (_pageCount / perSheet).ceil() : 1;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ('twoUp', '2-up'),
                ('fourUp', '4-up'),
                ('sixUp', '6-up'),
                ('eightUp', '8-up'),
                ('nineUp', '9-up'),
              ].map((item) {
                final selected = _nupLayout == item.$1;
                return ChoiceChip(
                  label: Text(item.$2, style: const TextStyle(fontSize: 11)),
                  selected: selected,
                  selectedColor: AiAgentTheme.primaryGreen,
                  labelStyle: TextStyle(color: selected ? Colors.white : null),
                  onSelected: (_) => setState(() => _nupLayout = item.$1),
                );
              }).toList(),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: ['a4', 'a3', 'letter', 'legal'].map((std) {
                final selected = _nupStandard == std;
                return ChoiceChip(
                  label: Text(std.toUpperCase(), style: const TextStyle(fontSize: 11)),
                  selected: selected,
                  selectedColor: AiAgentTheme.primaryGreen,
                  labelStyle: TextStyle(color: selected ? Colors.white : null),
                  onSelected: (_) => setState(() => _nupStandard = std),
                );
              }).toList(),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _nupOrientation,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Orientation', isDense: true),
                    items: const [
                      DropdownMenuItem(value: 'auto', child: Text('Auto')),
                      DropdownMenuItem(value: 'portrait', child: Text('Portrait')),
                      DropdownMenuItem(value: 'landscape', child: Text('Landscape')),
                    ],
                    onChanged: (v) => setState(() => _nupOrientation = v ?? 'auto'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _nupPageOrder,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Page Order', isDense: true),
                    items: const [
                      DropdownMenuItem(value: 'ltr_ttb', child: Text('Left → Right, Top → Bottom')),
                      DropdownMenuItem(value: 'ttb_ltr', child: Text('Top → Bottom, Left → Right')),
                      DropdownMenuItem(value: 'rtl_ttb', child: Text('Right → Left, Top → Bottom')),
                    ],
                    onChanged: (v) => setState(() => _nupPageOrder = v ?? 'ltr_ttb'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Text('Margin: ${_nupMargin.round()}pt', style: const TextStyle(fontSize: 11.5)),
                Expanded(
                  child: Slider(
                    value: _nupMargin,
                    min: 8,
                    max: 48,
                    divisions: 8,
                    onChanged: (v) => setState(() => _nupMargin = v),
                  ),
                ),
              ],
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              activeColor: AiAgentTheme.primaryGreen,
              title: const Text('Draw page cell borders', style: TextStyle(fontSize: 12)),
              value: _nupDrawBorders,
              onChanged: (v) => setState(() => _nupDrawBorders = v ?? true),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              activeColor: AiAgentTheme.primaryGreen,
              title: const Text('Add sheet page numbers', style: TextStyle(fontSize: 12)),
              value: _nupAddPageNumbers,
              onChanged: (v) => setState(() => _nupAddPageNumbers = v ?? false),
            ),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                border: Border.all(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.35)),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Layout Preview: $perSheet pages/sheet → $estSheets output sheet(s)',
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AiAgentTheme.primaryGreen),
                  ),
                  const SizedBox(height: 6),
                  GridView.count(
                    crossAxisCount: nupCols,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 4,
                    crossAxisSpacing: 4,
                    childAspectRatio: 0.85,
                    children: List.generate(perSheet, (idx) {
                      return Container(
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.grey.shade400),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text('P${idx + 1}', style: const TextStyle(fontSize: 10)),
                      );
                    }),
                  ),
                ],
              ),
            ),
          ],
        );

      case 'pdf_rename':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Current: "${widget.fileName}" (contents remain untouched)',
                style: const TextStyle(fontSize: 11, color: Color(0xFF4B5563))),
            const SizedBox(height: 8),
            TextField(
              controller: _renameCtrl,
              decoration: const InputDecoration(
                isDense: true,
                border: OutlineInputBorder(),
                labelText: 'New PDF Filename',
                suffixText: '.pdf',
              ),
              style: const TextStyle(fontSize: 13),
              onChanged: (_) => setState(() {}),
            ),
          ],
        );

      case 'request_signatures':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _sigRecipientNameCtrl,
              decoration: const InputDecoration(
                isDense: true,
                border: OutlineInputBorder(),
                labelText: 'Recipient Full Name *',
              ),
              style: const TextStyle(fontSize: 12),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _sigRecipientEmailCtrl,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                isDense: true,
                border: OutlineInputBorder(),
                labelText: 'Recipient Email(s) * (comma-separated for multiple)',
              ),
              style: const TextStyle(fontSize: 12),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<int>(
              value: _sigTargetPage.clamp(1, _pageCount > 0 ? _pageCount : 1),
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Signature Field Target Page',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              items: List.generate(_pageCount > 0 ? _pageCount : 1, (i) => i + 1)
                  .map((p) => DropdownMenuItem(value: p, child: Text('Page $p')))
                  .toList(),
              onChanged: (v) => setState(() => _sigTargetPage = v ?? 1),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _sigTitleCtrl,
              decoration: const InputDecoration(
                isDense: true,
                border: OutlineInputBorder(),
                labelText: 'Request Title',
              ),
              style: const TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _sigMessageCtrl,
              decoration: const InputDecoration(
                isDense: true,
                border: OutlineInputBorder(),
                labelText: 'Message (optional)',
              ),
              style: const TextStyle(fontSize: 12),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              activeColor: AiAgentTheme.primaryGreen,
              title: const Text(
                'I confirm sending this document for authorized electronic signature.',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
              ),
              value: _sigExplicitConfirm,
              onChanged: (v) => setState(() => _sigExplicitConfirm = v ?? false),
            ),
          ],
        );

      case 'ai_question_generator':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Number of Questions:', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [3, 5, 10].map((c) {
                final selected = _qCount == c && _qCustomCountCtrl.text.trim().isEmpty;
                return ChoiceChip(
                  label: Text('$c Questions', style: const TextStyle(fontSize: 11)),
                  selected: selected,
                  selectedColor: AiAgentTheme.primaryGreen,
                  labelStyle: TextStyle(color: selected ? Colors.white : null),
                  onSelected: (_) => setState(() {
                    _qCount = c;
                    _qCustomCountCtrl.clear();
                  }),
                );
              }).toList(),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _qCustomCountCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                isDense: true,
                border: OutlineInputBorder(),
                labelText: 'Or custom count (1-15)',
              ),
              style: const TextStyle(fontSize: 12),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 6),
            const Text('Difficulty:', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              children: ['easy', 'medium', 'hard'].map((d) {
                final selected = _qDifficulty == d;
                return ChoiceChip(
                  label: Text(d.toUpperCase(), style: const TextStyle(fontSize: 11)),
                  selected: selected,
                  selectedColor: AiAgentTheme.primaryGreen,
                  labelStyle: TextStyle(color: selected ? Colors.white : null),
                  onSelected: (_) => setState(() => _qDifficulty = d),
                );
              }).toList(),
            ),
            const SizedBox(height: 6),
            const Text('Question Types:', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ('MCQ', 'MCQ'),
                ('TRUE_FALSE', 'True/False'),
                ('SHORT_ANSWER', 'Short Answer'),
                ('LONG_ANSWER', 'Long Answer'),
              ].map((t) {
                final selected = _qTypes.contains(t.$1);
                return FilterChip(
                  label: Text(t.$2, style: const TextStyle(fontSize: 11)),
                  selected: selected,
                  selectedColor: AiAgentTheme.primaryGreen,
                  labelStyle: TextStyle(color: selected ? Colors.white : null),
                  onSelected: (v) => setState(() {
                    if (v) {
                      _qTypes.add(t.$1);
                    } else if (_qTypes.length > 1) {
                      _qTypes.remove(t.$1);
                    }
                  }),
                );
              }).toList(),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _qLanguage,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Language', isDense: true),
                    items: ['English', 'Tamil', 'Hindi', 'French', 'Spanish']
                        .map((l) => DropdownMenuItem(value: l, child: Text(l)))
                        .toList(),
                    onChanged: (v) => setState(() => _qLanguage = v ?? 'English'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _qExportFormat,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Export As', isDense: true),
                    items: const [
                      DropdownMenuItem(value: 'txt', child: Text('Text (.txt)')),
                      DropdownMenuItem(value: 'pdf', child: Text('PDF (.pdf)')),
                    ],
                    onChanged: (v) => setState(() => _qExportFormat = v ?? 'txt'),
                  ),
                ),
              ],
            ),
          ],
        );

      case 'pdf_summarize':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: SummaryMode.values.map((m) {
                return ChoiceChip(
                  label: Text(m.label, style: const TextStyle(fontSize: 11)),
                  selected: _summaryMode == m,
                  selectedColor: AiAgentTheme.primaryGreen,
                  labelStyle: TextStyle(color: _summaryMode == m ? Colors.white : null),
                  onSelected: (_) => setState(() => _summaryMode = m),
                );
              }).toList(),
            ),
            if (_summaryMode == SummaryMode.custom) ...[
              const SizedBox(height: 8),
              TextField(
                controller: _customSummaryCtrl,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Custom summary instruction',
                  isDense: true,
                ),
              ),
            ],
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _summaryLength,
              isExpanded: true,
              isDense: true,
              decoration: const InputDecoration(labelText: 'Summary length', isDense: true),
              items: const [
                'Short (≈ 2–4 points)',
                'Medium (≈ 5–8 points)',
                'Long (≈ 10–15 points)',
                'Custom',
              ].map((l) => DropdownMenuItem(value: l, child: Text(l, overflow: TextOverflow.ellipsis))).toList(),
              onChanged: (v) {
                if (v != null) setState(() => _summaryLength = v);
              },
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _summaryLanguage,
              isExpanded: true,
              isDense: true,
              decoration: const InputDecoration(labelText: 'Summary language', isDense: true),
              items: const [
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
              ].map((l) => DropdownMenuItem(value: l, child: Text(l, overflow: TextOverflow.ellipsis))).toList(),
              onChanged: (v) {
                if (v != null) setState(() => _summaryLanguage = v);
              },
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                ('txt', 'TXT'),
                ('md', 'Markdown (.md)'),
                ('pdf', 'PDF (.pdf)'),
              ].map((fmt) {
                final sel = _summaryExportFormat == fmt.$1;
                return ChoiceChip(
                  label: Text(fmt.$2, style: const TextStyle(fontSize: 11)),
                  selected: sel,
                  selectedColor: AiAgentTheme.primaryGreen,
                  labelStyle: TextStyle(color: sel ? Colors.white : null),
                  onSelected: (_) => setState(() => _summaryExportFormat = fmt.$1),
                );
              }).toList(),
            ),
          ],
        );

      case 'pdf_compare':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (int i = 0; i < _orderedPaths.length && i < 2; i++)
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: AiAgentTheme.primaryGreen.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.picture_as_pdf_rounded, size: 18, color: Colors.redAccent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'V${i + 1}: ${_orderedPaths[i].split(RegExp(r'[/\\]')).last}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                          Text(
                            '${FileUtils.formatBytes(_fileSizes[_orderedPaths[i]] ?? 0)} • ${_filePageCounts[_orderedPaths[i]] ?? "?"} pages',
                            style: TextStyle(
                              fontSize: 11,
                              color: AiAgentTheme.secondaryText(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            if (_orderedPaths.length >= 2)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => setState(() {
                    final first = _orderedPaths.removeAt(0);
                    _orderedPaths.insert(1, first);
                  }),
                  icon: const Icon(Icons.swap_vert_rounded, size: 16),
                  label: const Text('Swap V1 / V2', style: TextStyle(fontSize: 12)),
                ),
              ),
          ],
        );

      case 'pdf_redact':
        const catLabels = {
          'personal': 'Personal Information (Name, Address, Phone)',
          'email': 'Email Addresses',
          'id_numbers': 'ID Numbers (Aadhaar, PAN, SSN)',
          'bank_card': 'Bank / Card Details',
          'custom': 'Custom Text / Keywords',
        };
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Select What to Redact:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            ...catLabels.entries.map((e) {
              final checked = _redactCategories.contains(e.key);
              return CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                activeColor: AiAgentTheme.primaryGreen,
                title: Text(
                  e.value,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
                value: checked,
                onChanged: (v) => setState(() {
                  if (v == true) {
                    _redactCategories.add(e.key);
                  } else {
                    _redactCategories.remove(e.key);
                  }
                }),
              );
            }),
            if (_redactCategories.contains('custom')) ...[
              TextField(
                controller: _redactCustomCtrl,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Custom words or phrases (comma-separated)',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
            ],
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _scanSensitiveInfo,
                icon: const Icon(Icons.search_rounded, size: 16),
                label: const Text(
                  'Scan PDF for Sensitive Items',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12),
                ),
              ),
            ),
            if (_redactScanned) ...[
              const SizedBox(height: 6),
              if (_detectedSensitiveItems.isEmpty)
                const Text(
                  'No matching PII patterns detected automatically. You can still enter custom keywords above.',
                  style: TextStyle(fontSize: 11.5, color: Colors.orange),
                )
              else ...[
                Text(
                  'Detected ${_detectedSensitiveItems.length} item(s) — select to permanently redact:',
                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 200),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: _detectedSensitiveItems.map((item) {
                        final val = item['value']!;
                        final sel = _selectedRedactValues.contains(val);
                        return CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          activeColor: AiAgentTheme.primaryGreen,
                          title: Text(
                            '${item['category']}: ${item['masked']}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          value: sel,
                          onChanged: (v) => setState(() {
                            if (v == true) {
                              _selectedRedactValues.add(val);
                            } else {
                              _selectedRedactValues.remove(val);
                            }
                          }),
                        );
                      }).toList(),
                    ),
                  ),
                ),
              ],
            ],
          ],
        );

      case 'pdf_alternate_mix':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (int i = 0; i < _orderedPaths.length; i++)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '${i + 1}. ${_orderedPaths[i].split(RegExp(r'[/\\]')).last} (${_filePageCounts[_orderedPaths[i]] ?? "?"} pages)',
                  style: const TextStyle(fontSize: 12),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.arrow_upward, size: 16),
                      onPressed: i == 0
                          ? null
                          : () => setState(() {
                                final item = _orderedPaths.removeAt(i);
                                _orderedPaths.insert(i - 1, item);
                              }),
                    ),
                    IconButton(
                      icon: const Icon(Icons.arrow_downward, size: 16),
                      onPressed: i == _orderedPaths.length - 1
                          ? null
                          : () => setState(() {
                                final item = _orderedPaths.removeAt(i);
                                _orderedPaths.insert(i + 1, item);
                              }),
                    ),
                  ],
                ),
              ),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ('interleave', 'Alternate (A1, B1...)'),
                ('reverse_interleave', 'Reverse Alternate'),
                ('odd_even', 'Odd / Even'),
                ('custom_order', 'Mix / Custom Order'),
              ].map((m) {
                final sel = _mixMode == m.$1;
                return ChoiceChip(
                  label: Text(m.$2, style: const TextStyle(fontSize: 11)),
                  selected: sel,
                  selectedColor: AiAgentTheme.primaryGreen,
                  labelStyle: TextStyle(color: sel ? Colors.white : null),
                  onSelected: (_) => setState(() => _mixMode = m.$1),
                );
              }).toList(),
            ),
            if (_mixMode == 'custom_order') ...[
              const SizedBox(height: 8),
              TextField(
                controller: _customMixOrderCtrl,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Custom page order (e.g. A1, A3, B1, B2, A2)',
                  isDense: true,
                ),
              ),
            ] else if (_orderedPaths.length >= 2) ...[
              const SizedBox(height: 8),
              Text(
                'Preview: ${AlternateMixEngine.previewSequence(countA: _filePageCounts[_orderedPaths[0]] ?? 2, countB: _filePageCounts[_orderedPaths[1]] ?? 2, oddEven: _mixMode == 'odd_even').take(6).join(', ')}...',
                style: TextStyle(
                  fontSize: 11.5,
                  color: AiAgentTheme.secondaryText(context),
                ),
              ),
            ],
          ],
        );

      case 'automated_workflows':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ('scan_process', 'Scan & Process'),
                ('prepare_document', 'Prepare Document'),
                ('convert_share', 'Convert & Share'),
                ('custom', 'Custom Workflow'),
              ].map((tpl) {
                final sel = _workflowTemplate == tpl.$1;
                return ChoiceChip(
                  label: Text(tpl.$2, style: const TextStyle(fontSize: 11)),
                  selected: sel,
                  selectedColor: AiAgentTheme.primaryGreen,
                  labelStyle: TextStyle(color: sel ? Colors.white : null),
                  onSelected: (_) => setState(() => _applyWorkflowTemplate(tpl.$1)),
                );
              }).toList(),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _workflowNameCtrl,
              decoration: const InputDecoration(labelText: 'Workflow Name', isDense: true),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: ListView.separated(
                shrinkWrap: true,
                physics: const ClampingScrollPhysics(),
                itemCount: _workflowSteps.length,
                separatorBuilder: (_, __) => const SizedBox(height: 6),
                itemBuilder: (context, i) {
                  final step = _workflowSteps[i];
                  final stepId = step['toolId']?.toString() ?? '';
                  final stepParams = (step['params'] is Map<String, dynamic>)
                      ? step['params'] as Map<String, dynamic>
                      : (step['params'] = <String, dynamic>{});
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: AiAgentTheme.primaryGreen.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: AiAgentTheme.primaryGreen.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${i + 1}. ${step['toolName']}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.arrow_upward_rounded, size: 15),
                              tooltip: 'Move up',
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                              onPressed: i == 0
                                  ? null
                                  : () => setState(() {
                                        final item = _workflowSteps.removeAt(i);
                                        _workflowSteps.insert(i - 1, item);
                                      }),
                            ),
                            IconButton(
                              icon: const Icon(Icons.arrow_downward_rounded, size: 15),
                              tooltip: 'Move down',
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                              onPressed: i == _workflowSteps.length - 1
                                  ? null
                                  : () => setState(() {
                                        final item = _workflowSteps.removeAt(i);
                                        _workflowSteps.insert(i + 1, item);
                                      }),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline_rounded, size: 16, color: Colors.redAccent),
                              tooltip: 'Remove step',
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                              onPressed: () => setState(() => _workflowSteps.removeAt(i)),
                            ),
                          ],
                        ),
                        if (stepId == 'pdf_rotate') ...[
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 6,
                            children: [90, 180, 270].map((deg) {
                              final cur = (stepParams['degrees'] as num?)?.toInt() ?? 90;
                              return ChoiceChip(
                                label: Text('$deg°', style: const TextStyle(fontSize: 10.5)),
                                selected: cur == deg,
                                selectedColor: AiAgentTheme.primaryGreen,
                                labelStyle: TextStyle(color: cur == deg ? Colors.white : null),
                                visualDensity: VisualDensity.compact,
                                onSelected: (_) => setState(() => stepParams['degrees'] = deg),
                              );
                            }).toList(),
                          ),
                        ] else if (stepId == 'pdf_watermark') ...[
                          const SizedBox(height: 4),
                          TextFormField(
                            initialValue: stepParams['text']?.toString() ?? 'CONFIDENTIAL',
                            style: const TextStyle(fontSize: 11.5),
                            decoration: const InputDecoration(
                              labelText: 'Watermark text',
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                            ),
                            onChanged: (v) => stepParams['text'] = v.trim(),
                          ),
                        ] else if (stepId == 'pdf_compress') ...[
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 6,
                            children: ['low', 'medium', 'high'].map((lvl) {
                              final cur = stepParams['compressionLevel']?.toString() ?? 'medium';
                              return ChoiceChip(
                                label: Text(lvl.toUpperCase(), style: const TextStyle(fontSize: 10)),
                                selected: cur == lvl,
                                selectedColor: AiAgentTheme.primaryGreen,
                                labelStyle: TextStyle(color: cur == lvl ? Colors.white : null),
                                visualDensity: VisualDensity.compact,
                                onSelected: (_) => setState(() => stepParams['compressionLevel'] = lvl),
                              );
                            }).toList(),
                          ),
                        ] else if (stepId == 'pdf_resize') ...[
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 6,
                            children: ['a4', 'letter'].map((std) {
                              final cur = stepParams['standard']?.toString() ?? 'a4';
                              return ChoiceChip(
                                label: Text(std.toUpperCase(), style: const TextStyle(fontSize: 10)),
                                selected: cur == std,
                                selectedColor: AiAgentTheme.primaryGreen,
                                labelStyle: TextStyle(color: cur == std ? Colors.white : null),
                                visualDensity: VisualDensity.compact,
                                onSelected: (_) => setState(() => stepParams['standard'] = std),
                              );
                            }).toList(),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _workflowSupportedTools.containsKey(_nextStepToolId)
                        ? _nextStepToolId
                        : _workflowSupportedTools.keys.first,
                    isExpanded: true,
                    isDense: true,
                    decoration: const InputDecoration(labelText: 'Add operation', isDense: true),
                    items: _workflowSupportedTools.entries
                        .map((e) => DropdownMenuItem(
                              value: e.key,
                              child: Text(
                                e.value,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _nextStepToolId = v);
                    },
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: () => setState(() {
                    _workflowSteps.add({
                      'toolId': _nextStepToolId,
                      'toolName': _workflowSupportedTools[_nextStepToolId] ?? _nextStepToolId,
                      'params': <String, dynamic>{},
                    });
                  }),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AiAgentTheme.primaryGreen,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(56, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  child: const Text('Add'),
                ),
              ],
            ),
          ],
        );

      case 'pdf_protect':
        final p1 = _protectPassCtrl.text.trim();
        final p2 = _protectConfirmCtrl.text.trim();
        final mismatch = p2.isNotEmpty && p1 != p2;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _protectPassCtrl,
              obscureText: _obscureProtectPass,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Password (min 4 characters)',
                isDense: true,
                suffixIcon: IconButton(
                  icon: Icon(_obscureProtectPass ? Icons.visibility_off : Icons.visibility, size: 18),
                  onPressed: () => setState(() => _obscureProtectPass = !_obscureProtectPass),
                ),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _protectConfirmCtrl,
              obscureText: _obscureProtectPass,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Confirm Password',
                isDense: true,
                errorText: mismatch ? 'Passwords do not match' : null,
              ),
            ),
          ],
        );

      case 'pdf_unlock':
        return TextField(
          controller: _unlockPassCtrl,
          obscureText: _obscureUnlockPass,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: 'Enter PDF Password',
            isDense: true,
            suffixIcon: IconButton(
              icon: Icon(_obscureUnlockPass ? Icons.visibility_off : Icons.visibility, size: 18),
              onPressed: () => setState(() => _obscureUnlockPass = !_obscureUnlockPass),
            ),
          ),
        );

      case 'pdf_translate':
        const langs = [
          ('en', 'English'),
          ('ta', 'Tamil (தமிழ்)'),
          ('hi', 'Hindi (हिन्दी)'),
          ('te', 'Telugu (తెలుగు)'),
          ('ml', 'Malayalam (മലയാളം)'),
          ('kn', 'Kannada (ಕನ್ನಡ)'),
          ('fr', 'French (Français)'),
          ('es', 'Spanish (Español)'),
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DropdownButtonFormField<String>(
              value: _translateSourceLang,
              decoration: const InputDecoration(labelText: 'Source Language', isDense: true),
              items: [
                const DropdownMenuItem(value: 'auto', child: Text('Auto-Detect')),
                ...langs.map((l) => DropdownMenuItem(value: l.$1, child: Text(l.$2))),
              ],
              onChanged: (v) => setState(() => _translateSourceLang = v ?? 'auto'),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              value: _translateTargetLang,
              decoration: const InputDecoration(labelText: 'Target Language', isDense: true),
              items: langs
                  .map((l) => DropdownMenuItem(value: l.$1, child: Text(l.$2)))
                  .toList(),
              onChanged: (v) => setState(() => _translateTargetLang = v ?? 'ta'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _translateRangeCtrl,
              decoration: const InputDecoration(
                labelText: 'Page range (optional, e.g. 1-3 or blank for all)',
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: ['pdf', 'docx'].map((fmt) {
                return ChoiceChip(
                  label: Text(fmt.toUpperCase(), style: const TextStyle(fontSize: 11)),
                  selected: _translateExportFmt == fmt,
                  onSelected: (_) => setState(() => _translateExportFmt = fmt),
                  visualDensity: VisualDensity.compact,
                );
              }).toList(),
            ),
          ],
        );

      case 'pdf_sign':
        return _buildSignPdfEditor(isDark);

      case 'pdf_bates_numbering':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _batesPrefixCtrl,
                    decoration: const InputDecoration(labelText: 'Prefix', isDense: true),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _batesSuffixCtrl,
                    decoration: const InputDecoration(labelText: 'Suffix', isDense: true),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _batesStartCtrl,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(labelText: 'Start #', isDense: true),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<int>(
                    value: _batesDigits,
                    decoration: const InputDecoration(labelText: 'Padding', isDense: true),
                    items: [4, 5, 6, 8]
                        .map((d) => DropdownMenuItem(value: d, child: Text('$d digits')))
                        .toList(),
                    onChanged: (v) => setState(() => _batesDigits = v ?? 6),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              value: _batesPosition,
              decoration: const InputDecoration(labelText: 'Placement', isDense: true),
              items: const [
                DropdownMenuItem(value: 'bottomRight', child: Text('Bottom Right')),
                DropdownMenuItem(value: 'bottomCenter', child: Text('Bottom Center')),
                DropdownMenuItem(value: 'bottomLeft', child: Text('Bottom Left')),
                DropdownMenuItem(value: 'topRight', child: Text('Top Right')),
                DropdownMenuItem(value: 'topCenter', child: Text('Top Center')),
                DropdownMenuItem(value: 'topLeft', child: Text('Top Left')),
              ],
              onChanged: (v) => setState(() => _batesPosition = v ?? 'bottomRight'),
            ),
          ],
        );

      case 'pdf_edit_metadata':
        Widget metaField(String label, TextEditingController ctrl) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TextField(
              controller: ctrl,
              decoration: InputDecoration(
                labelText: label,
                isDense: true,
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.clear_rounded, size: 16),
                  tooltip: 'Clear $label',
                  onPressed: () => setState(() => ctrl.clear()),
                ),
              ),
              style: const TextStyle(fontSize: 12),
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            metaField('Title', _metaTitleCtrl),
            metaField('Author', _metaAuthorCtrl),
            metaField('Subject', _metaSubjectCtrl),
            metaField('Keywords', _metaKeywordsCtrl),
            metaField('Creator', _metaCreatorCtrl),
          ],
        );

      case 'pdf_create_bookmarks':
        return _buildCreateBookmarksEditor(isDark);

      case 'add-images':
      case 'pdf_add_images':
        return _buildAddImagesEditor(isDark);

      case 'add-shapes':
      case 'pdf_add_shapes':
        return _buildAddShapesEditor(isDark);

      default:
        return Text('Ready to run ${widget.toolName} on "${widget.fileName}".');
    }
  }

  Widget _buildCreateBookmarksEditor(bool isDark) {
    final activeName = _activeBookmarkFileName.isNotEmpty ? _activeBookmarkFileName : widget.fileName;
    final activePath = _activeBookmarkFilePath.isNotEmpty ? _activeBookmarkFilePath : widget.filePath;
    return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$activeName • ${FileUtils.formatBytes(widget.originalSizeBytes)}${_pageCount > 0 ? ' • $_pageCount page${_pageCount == 1 ? '' : 's'}' : ''}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white70 : const Color(0xFF475569),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ('auto', 'Auto Headings'),
                ('toc', 'From TOC'),
                ('manual', 'Manual'),
              ].map((m) {
                final selected = _bmMode == m.$1;
                return ChoiceChip(
                  label: Text(m.$2, style: const TextStyle(fontSize: 11)),
                  selected: selected,
                  selectedColor: AiAgentTheme.primaryGreen,
                  labelStyle: TextStyle(color: selected ? Colors.white : null),
                  onSelected: (_) => setState(() => _bmMode = m.$1),
                );
              }).toList(),
            ),
            if (_bmMode != 'manual') ...[
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _bmScanning
                      ? null
                      : () async {
                          setState(() {
                            _bmScanning = true;
                            _bmScanNotice = null;
                          });
                          final found = await BookmarksEditorEngine.extractHeadingsAndToc(
                            File(activePath),
                            fromToc: _bmMode == 'toc',
                          );
                          if (!mounted) return;
                          setState(() {
                            _bmScanning = false;
                            if (found.isEmpty) {
                              _bmScanNotice = _bmMode == 'toc'
                                  ? 'No Table of Contents entries found. Try Auto Headings or Manual.'
                                  : 'No clear headings detected. Add bookmarks manually below.';
                            } else {
                              _customBookmarks
                                ..clear()
                                ..addAll(found.map((b) => {
                                      'title': b.title,
                                      'pageNumber': b.pageNumber,
                                      'children': <Map<String, dynamic>>[],
                                    }));
                            }
                          });
                        },
                  icon: _bmScanning
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.auto_awesome_rounded, size: 15),
                  label: Text(
                    _bmMode == 'toc' ? 'Extract from Table of Contents' : 'Auto-Detect Headings',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
              ),
              if (_bmScanNotice != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(_bmScanNotice!, style: const TextStyle(fontSize: 11, color: Colors.orange)),
                ),
            ],
            const SizedBox(height: 6),
            for (int i = 0; i < _customBookmarks.length; i++) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 4),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF14231A) : Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: _bmEditingIndex == i
                        ? AiAgentTheme.primaryGreen
                        : Colors.grey.withValues(alpha: 0.25),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: () {
                              final p = (_customBookmarks[i]['pageNumber'] as int? ?? 1)
                                  .clamp(1, _pageCount > 0 ? _pageCount : 1);
                              setState(() => _currentPreviewPage = p);
                            },
                            child: Text(
                              '${_customBookmarks[i]['title']} (p.${_customBookmarks[i]['pageNumber']})',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                        IconButton(
                          constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                          padding: EdgeInsets.zero,
                          tooltip: 'Edit',
                          icon: const Icon(Icons.edit_outlined, size: 14),
                          onPressed: () {
                            setState(() {
                              _bmEditingIndex = i;
                              _bmTitleCtrl.text = _customBookmarks[i]['title']?.toString() ?? '';
                              _bmPageCtrl.text = (_customBookmarks[i]['pageNumber'] ?? 1).toString();
                              _bmValidationError = null;
                            });
                          },
                        ),
                        if (i > 0)
                          IconButton(
                            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                            padding: EdgeInsets.zero,
                            tooltip: 'Nest under previous',
                            icon: const Icon(Icons.subdirectory_arrow_right, size: 14),
                            onPressed: () => setState(() {
                              final item = _customBookmarks.removeAt(i);
                              final children = (_customBookmarks[i - 1]['children'] as List<Map<String, dynamic>>?) ??
                                  <Map<String, dynamic>>[];
                              children.add({
                                'title': item['title'],
                                'pageNumber': item['pageNumber'],
                              });
                              _customBookmarks[i - 1]['children'] = children;
                              _bmEditingIndex = null;
                            }),
                          ),
                        if (i > 0)
                          IconButton(
                            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                            padding: EdgeInsets.zero,
                            tooltip: 'Move up',
                            icon: const Icon(Icons.arrow_upward, size: 14),
                            onPressed: () => setState(() {
                              final item = _customBookmarks.removeAt(i);
                              _customBookmarks.insert(i - 1, item);
                              _bmEditingIndex = null;
                            }),
                          ),
                        if (i < _customBookmarks.length - 1)
                          IconButton(
                            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                            padding: EdgeInsets.zero,
                            tooltip: 'Move down',
                            icon: const Icon(Icons.arrow_downward, size: 14),
                            onPressed: () => setState(() {
                              final item = _customBookmarks.removeAt(i);
                              _customBookmarks.insert(i + 1, item);
                              _bmEditingIndex = null;
                            }),
                          ),
                        IconButton(
                          constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                          padding: EdgeInsets.zero,
                          tooltip: 'Delete',
                          icon: const Icon(Icons.close, size: 15),
                          onPressed: () => setState(() {
                            _customBookmarks.removeAt(i);
                            if (_bmEditingIndex == i) _bmEditingIndex = null;
                          }),
                        ),
                      ],
                    ),
                    if ((_customBookmarks[i]['children'] as List?)?.isNotEmpty == true)
                      for (int c = 0; c < (_customBookmarks[i]['children'] as List).length; c++)
                        Padding(
                          padding: const EdgeInsets.only(left: 14, top: 2),
                          child: Row(
                            children: [
                              const Icon(Icons.subdirectory_arrow_right, size: 12, color: Colors.grey),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  '${(_customBookmarks[i]['children'] as List)[c]['title']} (p.${(_customBookmarks[i]['children'] as List)[c]['pageNumber']})',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11),
                                ),
                              ),
                              IconButton(
                                constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
                                padding: EdgeInsets.zero,
                                icon: const Icon(Icons.close, size: 13),
                                onPressed: () => setState(() {
                                  (_customBookmarks[i]['children'] as List).removeAt(c);
                                }),
                              ),
                            ],
                          ),
                        ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _bmTitleCtrl,
                    decoration: const InputDecoration(labelText: 'Bookmark Title', isDense: true),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  flex: 1,
                  child: TextField(
                    controller: _bmPageCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Page', isDense: true),
                  ),
                ),
                const SizedBox(width: 6),
                ElevatedButton(
                  onPressed: () {
                    final t = _bmTitleCtrl.text.trim();
                    final p = int.tryParse(_bmPageCtrl.text.trim());
                    if (t.isEmpty) {
                      setState(() => _bmValidationError = 'Enter a bookmark title.');
                      return;
                    }
                    if (p == null || p < 1 || (_pageCount > 0 && p > _pageCount)) {
                      setState(() => _bmValidationError =
                          _pageCount > 0 ? 'Page must be 1–$_pageCount.' : 'Enter a valid page >= 1.');
                      return;
                    }
                    setState(() {
                      _bmValidationError = null;
                      if (_bmEditingIndex != null && _bmEditingIndex! < _customBookmarks.length) {
                        _customBookmarks[_bmEditingIndex!]['title'] = t;
                        _customBookmarks[_bmEditingIndex!]['pageNumber'] = p;
                        _bmEditingIndex = null;
                      } else {
                        _customBookmarks.add({
                          'title': t,
                          'pageNumber': p,
                          'children': <Map<String, dynamic>>[],
                        });
                      }
                      _currentPreviewPage = p.clamp(1, _pageCount > 0 ? _pageCount : 1);
                      _bmTitleCtrl.clear();
                    });
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AiAgentTheme.primaryGreen,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    minimumSize: const Size(52, 36),
                  ),
                  child: Text(_bmEditingIndex != null ? 'Save' : 'Add'),
                ),
              ],
            ),
            if (_bmValidationError != null) ...[
              const SizedBox(height: 4),
              Text(
                _bmValidationError!,
                style: const TextStyle(fontSize: 11, color: Colors.redAccent, fontWeight: FontWeight.w600),
              ),
            ],
            if (_pdfBytes != null && _pageCount > 0) ...[
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'Preview Page ${_currentPreviewPage.clamp(1, _pageCount)} / $_pageCount',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.chevron_left_rounded, size: 18),
                        onPressed: _currentPreviewPage > 1
                            ? () => setState(() => _currentPreviewPage--)
                            : null,
                      ),
                      IconButton(
                        constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.chevron_right_rounded, size: 18),
                        onPressed: _currentPreviewPage < _pageCount
                            ? () => setState(() => _currentPreviewPage++)
                            : null,
                      ),
                    ],
                  ),
                ],
              ),
              FutureBuilder<Uint8List?>(
                future: _renderPagePng((_currentPreviewPage - 1).clamp(0, _pageCount - 1)),
                builder: (ctx, snap) {
                  if (!snap.hasData || snap.data == null) {
                    return const SizedBox(
                      height: 120,
                      child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                    );
                  }
                  return Container(
                    height: 160,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.grey.shade300),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Image.memory(snap.data!, fit: BoxFit.contain),
                  );
                },
              ),
            ],
          ],
        );
  }

  Widget _buildRemovePagesBody(bool isDark) {
    final allSelected = _pageCount > 0 && _selectedPages.length >= _pageCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${widget.fileName} • $_pageCount pages • ${FileUtils.formatBytes(widget.originalSizeBytes)}',
                style: TextStyle(
                  fontSize: 11.5,
                  color: isDark ? Colors.white70 : const Color(0xFF475569),
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (_pageCount > 1)
              TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () {
                  setState(() {
                    if (_selectedPages.isNotEmpty) {
                      _selectedPages.clear();
                    } else {
                      _selectedPages.addAll(
                        List.generate(_pageCount - 1, (i) => i + 1),
                      );
                    }
                  });
                },
                child: Text(
                  _selectedPages.isNotEmpty ? 'Deselect All' : 'Select All-1',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AiAgentTheme.primaryGreen,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        if (_pageCount <= 0)
          const Text(
            'Could not read page count from this PDF.',
            style: TextStyle(fontSize: 12, color: Colors.redAccent),
          )
        else
          SizedBox(
            height: 215,
            child: GridView.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 0.76,
              ),
              itemCount: _pageCount,
              itemBuilder: (_, idx) {
                final pageNum = idx + 1;
                final sel = _selectedPages.contains(pageNum);
                return GestureDetector(
                  onTap: () => setState(() {
                    if (sel) {
                      _selectedPages.remove(pageNum);
                    } else {
                      _selectedPages.add(pageNum);
                    }
                  }),
                  onLongPress: () => _showPageZoomPreview(idx),
                  child: Container(
                    decoration: BoxDecoration(
                      color: sel
                          ? AiAgentTheme.primaryGreen.withValues(alpha: 0.14)
                          : (isDark ? const Color(0xFF101D15) : Colors.white),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: sel
                            ? AiAgentTheme.primaryGreen
                            : AiAgentTheme.border(context),
                        width: sel ? 2 : 1,
                      ),
                    ),
                    child: Column(
                      children: [
                        Expanded(
                          child: Stack(
                            children: [
                              Positioned.fill(
                                child: Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(6),
                                    child: Container(
                                      color: Colors.white,
                                      child: FutureBuilder<Uint8List?>(
                                        future: _getThumbFuture(idx),
                                        builder: (_, snap) {
                                          if (snap.hasData &&
                                              snap.data != null) {
                                            return Image.memory(
                                              snap.data!,
                                              fit: BoxFit.cover,
                                              gaplessPlayback: true,
                                            );
                                          }
                                          return const Center(
                                            child: Icon(
                                              Icons.description_outlined,
                                              size: 20,
                                              color: Colors.grey,
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              Positioned(
                                top: 6,
                                right: 6,
                                child: Container(
                                  width: 18,
                                  height: 18,
                                  decoration: BoxDecoration(
                                    color: sel
                                        ? AiAgentTheme.primaryGreen
                                        : Colors.white.withValues(alpha: 0.9),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(
                                      color: sel
                                          ? AiAgentTheme.primaryGreen
                                          : Colors.black54,
                                    ),
                                  ),
                                  child: sel
                                      ? const Icon(
                                          Icons.check_rounded,
                                          size: 13,
                                          color: Colors.white,
                                        )
                                      : null,
                                ),
                              ),
                              Positioned(
                                bottom: 6,
                                left: 6,
                                child: InkWell(
                                  onTap: () => _showPageZoomPreview(idx),
                                  child: Container(
                                    padding: const EdgeInsets.all(2),
                                    decoration: BoxDecoration(
                                      color: Colors.black54,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: const Icon(
                                      Icons.zoom_in_rounded,
                                      size: 12,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 3),
                          child: Text(
                            '$pageNum',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight:
                                  sel ? FontWeight.w800 : FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        if (allSelected)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text(
              'Cannot remove all pages. Keep at least 1 page.',
              style: TextStyle(
                fontSize: 11.5,
                color: Colors.redAccent,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildExtractPagesBody(bool isDark) {
    if (_pageCount <= 0) {
      return const Text(
        'Could not read pages from this PDF.',
        style: TextStyle(fontSize: 12, color: Colors.redAccent),
      );
    }
    final safePage = _currentPreviewPage.clamp(1, _pageCount);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${widget.fileName} • $_pageCount pages',
                style: TextStyle(
                  fontSize: 11.5,
                  color: isDark ? Colors.white70 : const Color(0xFF475569),
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (_selectedPages.isNotEmpty)
              TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => setState(() => _selectedPages.clear()),
                child: const Text(
                  'Reset',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AiAgentTheme.primaryGreen,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          height: 138,
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF101D15) : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AiAgentTheme.border(context)),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              GestureDetector(
                onTap: () => _showPageZoomPreview(safePage - 1),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: AspectRatio(
                      aspectRatio: 0.72,
                      child: Container(
                        color: Colors.white,
                        child: FutureBuilder<Uint8List?>(
                          future: _getPreviewFuture(safePage - 1),
                          builder: (_, snap) {
                            if (snap.hasData && snap.data != null) {
                              return Image.memory(
                                snap.data!,
                                fit: BoxFit.contain,
                                gaplessPlayback: true,
                              );
                            }
                            return const Center(
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AiAgentTheme.primaryGreen,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 6,
                child: IconButton(
                  icon: const Icon(Icons.chevron_left_rounded),
                  onPressed: safePage > 1
                      ? () => setState(() => _currentPreviewPage = safePage - 1)
                      : null,
                ),
              ),
              Positioned(
                right: 6,
                child: IconButton(
                  icon: const Icon(Icons.chevron_right_rounded),
                  onPressed: safePage < _pageCount
                      ? () => setState(() => _currentPreviewPage = safePage + 1)
                      : null,
                ),
              ),
              Positioned(
                bottom: 8,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$safePage / $_pageCount',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 112,
          child: GridView.builder(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 5,
              mainAxisSpacing: 6,
              crossAxisSpacing: 6,
              childAspectRatio: 0.7,
            ),
            itemCount: _pageCount,
            itemBuilder: (_, idx) {
              final pageNum = idx + 1;
              final sel = _selectedPages.contains(pageNum);
              return GestureDetector(
                onTap: () => setState(() {
                  _currentPreviewPage = pageNum;
                  if (sel) {
                    _selectedPages.remove(pageNum);
                  } else {
                    _selectedPages.add(pageNum);
                  }
                }),
                child: Container(
                  decoration: BoxDecoration(
                    color: sel
                        ? AiAgentTheme.primaryGreen.withValues(alpha: 0.14)
                        : (isDark ? const Color(0xFF101D15) : Colors.white),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: sel
                          ? AiAgentTheme.primaryGreen
                          : AiAgentTheme.border(context),
                      width: sel ? 1.8 : 1,
                    ),
                  ),
                  child: Column(
                    children: [
                      Expanded(
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: Padding(
                                padding: const EdgeInsets.all(2),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: Container(
                                    color: Colors.white,
                                    child: FutureBuilder<Uint8List?>(
                                      future: _getThumbFuture(idx),
                                      builder: (_, snap) {
                                        if (snap.hasData && snap.data != null) {
                                          return Image.memory(
                                            snap.data!,
                                            fit: BoxFit.cover,
                                            gaplessPlayback: true,
                                          );
                                        }
                                        return const Center(
                                          child: Icon(
                                            Icons.description_outlined,
                                            size: 14,
                                            color: Colors.grey,
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            if (sel)
                              const Positioned(
                                top: 2,
                                right: 2,
                                child: CircleAvatar(
                                  radius: 7,
                                  backgroundColor: AiAgentTheme.primaryGreen,
                                  child: Icon(
                                    Icons.check_rounded,
                                    size: 10,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Text(
                        '$pageNum',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: sel ? FontWeight.w800 : FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildRepairPdfBody(bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${widget.fileName} • ${FileUtils.formatBytes(widget.originalSizeBytes)}${_pageCount > 0 ? " • $_pageCount pages" : ""}',
          style: TextStyle(
            fontSize: 11.5,
            color: isDark ? Colors.white70 : const Color(0xFF475569),
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 6),
        CheckboxListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          activeColor: AiAgentTheme.primaryGreen,
          title: const Text('Fix File Structure', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
          subtitle: const Text('Repair corrupted headers, EOF & cross-refs', style: TextStyle(fontSize: 11)),
          value: _fixFileStructure,
          onChanged: (v) => setState(() => _fixFileStructure = v ?? true),
        ),
        CheckboxListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          activeColor: AiAgentTheme.primaryGreen,
          title: const Text('Recover Pages', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
          subtitle: const Text('Restore readable pages from damaged tree', style: TextStyle(fontSize: 11)),
          value: _recoverPages,
          onChanged: (v) => setState(() => _recoverPages = v ?? false),
        ),
        CheckboxListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          activeColor: AiAgentTheme.primaryGreen,
          title: const Text('Fix Content', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
          subtitle: const Text('Recover intact text & image objects where present', style: TextStyle(fontSize: 11)),
          value: _fixContent,
          onChanged: (v) => setState(() => _fixContent = v ?? false),
        ),
        CheckboxListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          activeColor: AiAgentTheme.primaryGreen,
          title: const Text('Fix Formatting', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
          subtitle: const Text('Normalize page layout during re-serialization', style: TextStyle(fontSize: 11)),
          value: _fixFormatting,
          onChanged: (v) => setState(() => _fixFormatting = v ?? false),
        ),
      ],
    );
  }

  Widget _buildOcrPdfBody(bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            ChoiceChip(
              label: const Text('Extract Text (Editable)', style: TextStyle(fontSize: 11)),
              selected: !_ocrExtractImages,
              selectedColor: AiAgentTheme.primaryGreen,
              labelStyle: TextStyle(color: !_ocrExtractImages ? Colors.white : null),
              onSelected: (_) => setState(() => _ocrExtractImages = false),
            ),
            ChoiceChip(
              label: const Text('Extract Text + Images', style: TextStyle(fontSize: 11)),
              selected: _ocrExtractImages,
              selectedColor: AiAgentTheme.primaryGreen,
              labelStyle: TextStyle(color: _ocrExtractImages ? Colors.white : null),
              onSelected: (_) => setState(() => _ocrExtractImages = true),
            ),
          ],
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: _ocrLanguage,
          isExpanded: true,
          isDense: true,
          decoration: const InputDecoration(labelText: 'OCR Language', isDense: true),
          items: const [
            'Auto Detect',
            'English',
            'Tamil',
            'Hindi',
            'Telugu',
            'Malayalam',
            'Kannada',
            'French',
          ].map((l) {
            final isDigitalOnly = l == 'Tamil' || l == 'Telugu' || l == 'Malayalam' || l == 'Kannada';
            return DropdownMenuItem(
              value: l,
              child: Text(
                isDigitalOnly ? '$l (Digital Text Only)' : l,
                overflow: TextOverflow.ellipsis,
              ),
            );
          }).toList(),
          onChanged: (v) {
            if (v != null) setState(() => _ocrLanguage = v);
          },
        ),
        if (_ocrLanguage == 'Tamil' ||
            _ocrLanguage == 'Telugu' ||
            _ocrLanguage == 'Malayalam' ||
            _ocrLanguage == 'Kannada')
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Note: On-device ML Kit has no scanned OCR model for $_ocrLanguage. Digital $_ocrLanguage Unicode text is preserved/extracted, while scanned pages require English/Hindi/French.',
              style: const TextStyle(fontSize: 11, color: Colors.orange),
            ),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: ['All Pages', 'Selected Pages', 'Custom Range'].map((mode) {
            final sel = _ocrPageRangeMode == mode;
            final labelText = mode == 'All Pages' && _pageCount > 0
                ? 'All Pages ($_pageCount)'
                : mode;
            return ChoiceChip(
              label: Text(labelText, style: const TextStyle(fontSize: 11)),
              selected: sel,
              selectedColor: AiAgentTheme.primaryGreen,
              labelStyle: TextStyle(color: sel ? Colors.white : null),
              onSelected: (_) => setState(() => _ocrPageRangeMode = mode),
            );
          }).toList(),
        ),
        if (_ocrPageRangeMode == 'Custom Range' || _ocrPageRangeMode == 'Selected Pages') ...[
          const SizedBox(height: 8),
          TextField(
            controller: _ocrRangeCtrl,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: 'Page range (1-${_pageCount > 0 ? _pageCount : "?"})',
              hintText: 'e.g. 1-3, 5',
              isDense: true,
            ),
          ),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            ('txt', 'TXT'),
            ('docx', 'DOCX'),
            ('pdf', 'Searchable PDF'),
          ].map((fmt) {
            final sel = _ocrExportFormat == fmt.$1;
            return ChoiceChip(
              label: Text(fmt.$2, style: const TextStyle(fontSize: 11)),
              selected: sel,
              selectedColor: AiAgentTheme.primaryGreen,
              labelStyle: TextStyle(color: sel ? Colors.white : null),
              onSelected: (_) => setState(() => _ocrExportFormat = fmt.$1),
            );
          }).toList(),
        ),
      ],
    );
  }

  Future<void> _replaceMergeFileAt(int index) async {
    try {
      final res = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
      );
      if (res.isEmpty || res.first.path == null) return;
      final newPath = res.first.path!;
      if (!_orderedPaths.contains(newPath)) {
        _orderedPaths[index] = newPath;
      } else {
        _orderedPaths.removeAt(index);
      }
      await _validateSingleMergeOrMixFile(newPath);
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _addMoreMergeFiles() async {
    try {
      final res = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
      );
      if (res.isEmpty) return;
      for (final f in res) {
        final p = f.path;
        if (p != null && !_orderedPaths.contains(p)) {
          _orderedPaths.add(p);
          await _validateSingleMergeOrMixFile(p);
        }
      }
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Widget _buildMergePdfBody(bool isDark) {
    final totalBytes = _orderedPaths.fold<int>(
      0,
      (sum, p) => sum + (_fileSizes[p] ?? (File(p).existsSync() ? File(p).lengthSync() : 0)),
    );
    final invalidCount = _orderedPaths.where((p) => _fileValidationErrors.containsKey(p)).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${_orderedPaths.length} file(s) • Total ${FileUtils.formatBytes(totalBytes)}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : const Color(0xFF1E293B),
                ),
              ),
            ),
            TextButton.icon(
              onPressed: widget.isProcessing ? null : _addMoreMergeFiles,
              icon: const Icon(Icons.add_circle_outline_rounded, size: 15),
              label: const Text('Add PDFs', style: TextStyle(fontSize: 11.5)),
              style: TextButton.styleFrom(
                foregroundColor: AiAgentTheme.primaryGreen,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ],
        ),
        if (invalidCount > 0) ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.red.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.redAccent.withValues(alpha: 0.5)),
            ),
            child: Row(
              children: [
                const Icon(Icons.error_outline_rounded, size: 16, color: Colors.redAccent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '$invalidCount invalid file(s) detected. Remove or replace them before merging.',
                    style: const TextStyle(fontSize: 11.5, color: Colors.redAccent, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 280),
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: _orderedPaths.length,
            itemBuilder: (_, i) {
              final path = _orderedPaths[i];
              final name = path.split(RegExp(r'[/\\]')).last;
              final size = _fileSizes[path] ?? (File(path).existsSync() ? File(path).lengthSync() : 0);
              final pages = _filePageCounts[path];
              final err = _fileValidationErrors[path];
              final isInvalid = err != null;
              return Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: isInvalid
                      ? Colors.red.withValues(alpha: 0.06)
                      : (isDark ? const Color(0xFF14231A) : Colors.white),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isInvalid
                        ? Colors.redAccent
                        : AiAgentTheme.primaryGreen.withValues(alpha: 0.3),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '${i + 1}.',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                            color: isInvalid ? Colors.redAccent : AiAgentTheme.primaryGreen,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                              Text(
                                '${FileUtils.formatBytes(size)}${pages != null ? " • $pages pages" : ""}',
                                style: TextStyle(fontSize: 10.5, color: isDark ? Colors.white54 : Colors.black54),
                              ),
                            ],
                          ),
                        ),
                        if (!isInvalid) ...[
                          IconButton(
                            icon: const Icon(Icons.arrow_upward_rounded, size: 16),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                            onPressed: i > 0 ? () => setState(() {
                              final item = _orderedPaths.removeAt(i);
                              _orderedPaths.insert(i - 1, item);
                            }) : null,
                          ),
                          IconButton(
                            icon: const Icon(Icons.arrow_downward_rounded, size: 16),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                            onPressed: i < _orderedPaths.length - 1 ? () => setState(() {
                              final item = _orderedPaths.removeAt(i);
                              _orderedPaths.insert(i + 1, item);
                            }) : null,
                          ),
                        ] else ...[
                          TextButton(
                            onPressed: () => _replaceMergeFileAt(i),
                            style: TextButton.styleFrom(
                              foregroundColor: AiAgentTheme.primaryGreen,
                              padding: const EdgeInsets.symmetric(horizontal: 6),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text('Replace', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                          ),
                        ],
                        IconButton(
                          icon: const Icon(Icons.close_rounded, size: 16, color: Colors.redAccent),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                          onPressed: () => setState(() {
                            _orderedPaths.removeAt(i);
                            _fileValidationErrors.remove(path);
                          }),
                        ),
                      ],
                    ),
                    if (isInvalid)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          err,
                          style: const TextStyle(fontSize: 10.5, color: Colors.redAccent),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  void _pushOrganizeUndo() {
    _organizeUndoStack.add(
      _organizePages.map((e) => Map<String, dynamic>.from(e)).toList(),
    );
    if (_organizeUndoStack.length > 25) {
      _organizeUndoStack.removeAt(0);
    }
  }

  void _undoOrganize() {
    if (_organizeUndoStack.isEmpty) return;
    setState(() {
      _organizePages
        ..clear()
        ..addAll(_organizeUndoStack.removeLast());
      _organizeSelectedIds.clear();
      _organizeNotice = null;
    });
  }

  void _deleteOrganizePages(Set<String> idsToDelete) {
    final active = _organizePages.where((p) => p['isDeleted'] != true).toList();
    final remainingAfterDelete = active.where((p) => !idsToDelete.contains(p['id'])).length;
    if (remainingAfterDelete <= 0) {
      setState(() {
        _organizeNotice = 'Cannot delete all pages. At least 1 page must remain.';
      });
      return;
    }
    _pushOrganizeUndo();
    setState(() {
      for (final p in _organizePages) {
        if (idsToDelete.contains(p['id'])) {
          p['isDeleted'] = true;
        }
      }
      _organizeSelectedIds.removeAll(idsToDelete);
      _organizeNotice = null;
    });
  }

  Widget _buildRotatePdfBody(bool isDark) {
    final quarterTurns = ((_rotateDegrees % 360 + 360) % 360) ~/ 90;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${widget.fileName} • ${FileUtils.formatBytes(widget.originalSizeBytes)}${_pageCount > 0 ? " • $_pageCount Pages" : ""}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: isDark ? Colors.white70 : const Color(0xFF334155)),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: _rotateScope,
          isExpanded: true,
          isDense: true,
          decoration: const InputDecoration(labelText: 'Select Pages', isDense: true),
          items: [
            DropdownMenuItem(value: 'All Pages', child: Text('All Pages (${_pageCount > 0 ? _pageCount : "All"})')),
            const DropdownMenuItem(value: 'Selected Pages', child: Text('Selected Pages')),
            const DropdownMenuItem(value: 'Custom Page Range', child: Text('Custom Page Range')),
          ],
          onChanged: (v) {
            if (v != null) setState(() => _rotateScope = v);
          },
        ),
        if (_rotateScope == 'Selected Pages' || _rotateScope == 'Custom Page Range') ...[
          const SizedBox(height: 6),
          TextField(
            controller: _rotateRangeCtrl,
            decoration: const InputDecoration(
              labelText: 'Page range (e.g. 1-3, 5)',
              isDense: true,
            ),
            onChanged: (_) => setState(() {}),
          ),
        ],
        const SizedBox(height: 8),
        DropdownButtonFormField<int>(
          initialValue: _rotateDegrees,
          isExpanded: true,
          isDense: true,
          decoration: const InputDecoration(labelText: 'Rotate Angle', isDense: true),
          items: const [
            DropdownMenuItem(value: 90, child: Text('90° Clockwise')),
            DropdownMenuItem(value: -90, child: Text('90° Counterclockwise')),
            DropdownMenuItem(value: 180, child: Text('180°')),
            DropdownMenuItem(value: 270, child: Text('270° Clockwise')),
          ],
          onChanged: (v) {
            if (v != null) setState(() => _rotateDegrees = v);
          },
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF14231A) : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.3)),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      children: [
                        Container(
                          height: 120,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: isDark ? Colors.black26 : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: FutureBuilder<Uint8List?>(
                            future: _getPreviewFuture(_rotatePreviewPage - 1),
                            builder: (_, snap) {
                              if (snap.hasData && snap.data != null) {
                                return Image.memory(snap.data!, fit: BoxFit.contain);
                              }
                              return const Icon(Icons.picture_as_pdf_rounded, size: 32, color: AiAgentTheme.primaryGreen);
                            },
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text('Original (Page $_rotatePreviewPage)', style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6),
                    child: Icon(Icons.arrow_forward_rounded, size: 18, color: AiAgentTheme.primaryGreen),
                  ),
                  Expanded(
                    child: Column(
                      children: [
                        Container(
                          height: 120,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: isDark ? Colors.black26 : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: RotatedBox(
                            quarterTurns: quarterTurns,
                            child: FutureBuilder<Uint8List?>(
                              future: _getPreviewFuture(_rotatePreviewPage - 1),
                              builder: (_, snap) {
                                if (snap.hasData && snap.data != null) {
                                  return Image.memory(snap.data!, fit: BoxFit.contain);
                                }
                                return const Icon(Icons.picture_as_pdf_rounded, size: 32, color: AiAgentTheme.primaryGreen);
                              },
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text('Rotated (Page $_rotatePreviewPage)', style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: AiAgentTheme.primaryGreen)),
                      ],
                    ),
                  ),
                ],
              ),
              if (_pageCount > 1)
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.chevron_left_rounded, size: 20),
                      onPressed: _rotatePreviewPage > 1
                          ? () => setState(() => _rotatePreviewPage--)
                          : null,
                    ),
                    Text('$_rotatePreviewPage / $_pageCount', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                    IconButton(
                      icon: const Icon(Icons.chevron_right_rounded, size: 20),
                      onPressed: _rotatePreviewPage < _pageCount
                          ? () => setState(() => _rotatePreviewPage++)
                          : null,
                    ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildOrganizePdfBody(bool isDark) {
    final activePages = _organizePages.where((p) => p['isDeleted'] != true).toList();
    final totalOriginal = _organizePages.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${widget.fileName} • ${activePages.length} of $totalOriginal page(s) remaining',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: isDark ? Colors.white70 : const Color(0xFF334155)),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            if (_organizeSelectedIds.isNotEmpty)
              ElevatedButton.icon(
                onPressed: () => _deleteOrganizePages(Set<String>.from(_organizeSelectedIds)),
                icon: const Icon(Icons.delete_outline_rounded, size: 14),
                label: Text('Delete Selected (${_organizeSelectedIds.length})', style: const TextStyle(fontSize: 11)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.redAccent,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            OutlinedButton.icon(
              onPressed: _organizeUndoStack.isNotEmpty ? _undoOrganize : null,
              icon: const Icon(Icons.undo_rounded, size: 14),
              label: const Text('Undo', style: TextStyle(fontSize: 11)),
              style: OutlinedButton.styleFrom(
                foregroundColor: AiAgentTheme.primaryGreen,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ],
        ),
        if (_organizeNotice != null) ...[
          const SizedBox(height: 4),
          Text(
            _organizeNotice!,
            style: const TextStyle(fontSize: 11, color: Colors.redAccent, fontWeight: FontWeight.w600),
          ),
        ],
        const SizedBox(height: 8),
        SizedBox(
          height: 195,
          child: ReorderableListView.builder(
            scrollDirection: Axis.horizontal,
            itemCount: activePages.length,
            onReorder: (oldIndex, newIndex) {
              _pushOrganizeUndo();
              setState(() {
                if (newIndex > oldIndex) newIndex -= 1;
                final movedItem = activePages[oldIndex];
                final targetItem = activePages[newIndex];
                final rawOld = _organizePages.indexOf(movedItem);
                final rawNew = _organizePages.indexOf(targetItem);
                if (rawOld != -1 && rawNew != -1) {
                  final removed = _organizePages.removeAt(rawOld);
                  _organizePages.insert(rawNew, removed);
                }
                _organizeNotice = null;
              });
            },
            itemBuilder: (_, idx) {
              final item = activePages[idx];
              final id = item['id'].toString();
              final origIdx = (item['originalPageIndex'] as num).toInt();
              final rot = (item['rotation'] as num?)?.toInt() ?? 0;
              final isSelected = _organizeSelectedIds.contains(id);
              return Container(
                key: ValueKey(id),
                width: 116,
                margin: const EdgeInsets.only(right: 8),
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: isSelected
                      ? AiAgentTheme.primaryGreen.withValues(alpha: 0.12)
                      : (isDark ? const Color(0xFF14231A) : Colors.white),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    width: isSelected ? 2 : 1,
                    color: isSelected
                        ? AiAgentTheme.primaryGreen
                        : AiAgentTheme.primaryGreen.withValues(alpha: 0.45),
                  ),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        InkWell(
                          onTap: () {
                            setState(() {
                              if (isSelected) {
                                _organizeSelectedIds.remove(id);
                              } else {
                                _organizeSelectedIds.add(id);
                              }
                              _organizeNotice = null;
                            });
                          },
                          child: Icon(
                            isSelected ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                            size: 16,
                            color: AiAgentTheme.primaryGreen,
                          ),
                        ),
                        Text(
                          '#${idx + 1}',
                          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AiAgentTheme.primaryGreen),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Expanded(
                      child: GestureDetector(
                        onTap: () {
                          setState(() {
                            if (isSelected) {
                              _organizeSelectedIds.remove(id);
                            } else {
                              _organizeSelectedIds.add(id);
                            }
                            _organizeNotice = null;
                          });
                        },
                        onDoubleTap: () => _showPageZoomPreview(origIdx),
                        child: RotatedBox(
                          quarterTurns: (rot ~/ 90) % 4,
                          child: FutureBuilder<Uint8List?>(
                            future: _getThumbFuture(origIdx),
                            builder: (_, snap) {
                              if (snap.hasData && snap.data != null) {
                                return Image.memory(snap.data!, fit: BoxFit.contain);
                              }
                              return const Center(child: Icon(Icons.picture_as_pdf_rounded, size: 28, color: AiAgentTheme.primaryGreen));
                            },
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text('Orig p.${origIdx + 1}', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600)),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        InkWell(
                          onTap: () {
                            _pushOrganizeUndo();
                            setState(() {
                              item['rotation'] = (rot + 90) % 360;
                              _organizeNotice = null;
                            });
                          },
                          child: const Padding(
                            padding: EdgeInsets.all(4),
                            child: Icon(Icons.rotate_right_rounded, size: 16, color: AiAgentTheme.primaryGreen),
                          ),
                        ),
                        InkWell(
                          onTap: () => _deleteOrganizePages({id}),
                          child: const Padding(
                            padding: EdgeInsets.all(4),
                            child: Icon(Icons.delete_outline_rounded, size: 16, color: Colors.redAccent),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Tap to select pages, drag to reorder, rotate or delete.',
          style: TextStyle(fontSize: 10.5, color: isDark ? Colors.white54 : Colors.black54),
        ),
      ],
    );
  }

  Future<void> _pickScanImage(ImageSource source) async {
    try {
      final picker = ImagePicker();
      if (source == ImageSource.camera) {
        final photo = await picker.pickImage(source: ImageSource.camera, imageQuality: 85);
        if (photo != null && mounted) {
          setState(() {
            _scanImagePaths.add(photo.path);
            _scanStatusMessage = null;
          });
        }
      } else {
        final imgs = await picker.pickMultiImage(imageQuality: 85);
        if (imgs.isNotEmpty && mounted) {
          setState(() {
            _scanImagePaths.addAll(imgs.map((e) => e.path));
            _scanStatusMessage = null;
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _scanStatusMessage = 'Camera/gallery access denied or unavailable: $e';
        });
      }
    }
  }

  Future<void> _openFullScanner() async {
    final resultPath = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => const ScanToPdfScreen(returnResultToChat: true),
      ),
    );
    if (resultPath != null && resultPath.isNotEmpty && File(resultPath).existsSync()) {
      widget.onConfirm({'generatedFilePath': resultPath}, [resultPath]);
    }
  }

  Widget _buildScanToPdfBody(bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            ElevatedButton.icon(
              onPressed: () => _pickScanImage(ImageSource.camera),
              icon: const Icon(Icons.camera_alt_rounded, size: 15),
              label: const Text('Camera Scan', style: TextStyle(fontSize: 11.5)),
              style: ElevatedButton.styleFrom(
                backgroundColor: AiAgentTheme.primaryGreen,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              ),
            ),
            OutlinedButton.icon(
              onPressed: () => _pickScanImage(ImageSource.gallery),
              icon: const Icon(Icons.photo_library_outlined, size: 15),
              label: const Text('Gallery', style: TextStyle(fontSize: 11.5)),
              style: OutlinedButton.styleFrom(
                foregroundColor: AiAgentTheme.primaryGreen,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              ),
            ),
            OutlinedButton.icon(
              onPressed: _openFullScanner,
              icon: const Icon(Icons.document_scanner_rounded, size: 15),
              label: const Text('Full Scanner', style: TextStyle(fontSize: 11.5)),
              style: OutlinedButton.styleFrom(
                foregroundColor: AiAgentTheme.primaryGreen,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              ),
            ),
          ],
        ),
        if (_scanStatusMessage != null) ...[
          const SizedBox(height: 6),
          Text(_scanStatusMessage!, style: const TextStyle(fontSize: 11, color: Colors.redAccent)),
        ],
        if (_scanImagePaths.isNotEmpty) ...[
          const SizedBox(height: 8),
          SizedBox(
            height: 110,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: _scanImagePaths.length,
              itemBuilder: (_, idx) {
                final p = _scanImagePaths[idx];
                return Container(
                  width: 84,
                  margin: const EdgeInsets.only(right: 6),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.4)),
                  ),
                  child: Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(7),
                        child: Image.file(File(p), fit: BoxFit.cover, width: 84, height: 110),
                      ),
                      Positioned(
                        top: 2,
                        right: 2,
                        child: InkWell(
                          onTap: () => setState(() => _scanImagePaths.removeAt(idx)),
                          child: Container(
                            decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                            padding: const EdgeInsets.all(3),
                            child: const Icon(Icons.close_rounded, size: 12, color: Colors.white),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          CheckboxListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            activeColor: AiAgentTheme.primaryGreen,
            title: const Text('Fit scanned pages to A4', style: TextStyle(fontSize: 11.5)),
            value: _scanFitToA4,
            onChanged: (v) => setState(() => _scanFitToA4 = v ?? true),
          ),
        ],
      ],
    );
  }

  Widget _buildPageNumbersBody(bool isDark) {
    final startNum = int.tryParse(_pnStartCtrl.text.trim()) ?? 1;
    final previewNum = PageNumberConfig.formatNumber(
      startNum,
      _pageCount > 0 ? _pageCount : 1,
      _pnFormat,
    );
    const pnColors = [
      0xFF16A34A,
      0xFF0F172A,
      0xFF1D4ED8,
      0xFFDC2626,
      0xFF7C3AED,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${widget.fileName} • ${FileUtils.formatBytes(widget.originalSizeBytes)} • $_pageCount pages',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11.5, color: isDark ? Colors.white70 : const Color(0xFF475569)),
        ),
        const SizedBox(height: 8),
        if (_pdfBytes != null && _pageCount > 0)
          FutureBuilder<Uint8List?>(
            future: _getPreviewFuture(_currentPreviewPage - 1),
            builder: (_, snap) {
              if (snap.hasData && snap.data != null) {
                return Row(
                  children: [
                    Expanded(
                      child: Column(
                        children: [
                          const Text('Original (Page 1)', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 4),
                          SizedBox(
                            height: 120,
                            child: Image.memory(snap.data!, fit: BoxFit.contain),
                          ),
                        ],
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4),
                      child: Icon(Icons.arrow_forward_rounded, size: 18, color: AiAgentTheme.primaryGreen),
                    ),
                    Expanded(
                      child: Column(
                        children: [
                          const Text('Output (Page 1)', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 4),
                          SizedBox(
                            height: 120,
                            child: Stack(
                              children: [
                                Center(child: Image.memory(snap.data!, fit: BoxFit.contain)),
                                Positioned.fill(
                                  child: Align(
                                    alignment: _pnPosition == 'topLeft'
                                        ? Alignment.topLeft
                                        : _pnPosition == 'topCenter'
                                            ? Alignment.topCenter
                                            : _pnPosition == 'topRight'
                                                ? Alignment.topRight
                                                : _pnPosition == 'bottomLeft'
                                                    ? Alignment.bottomLeft
                                                    : _pnPosition == 'bottomRight'
                                                        ? Alignment.bottomRight
                                                        : Alignment.bottomCenter,
                                    child: Container(
                                      margin: EdgeInsets.all((_pnMargin * 0.25).clamp(4, 16)),
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: _pnHasBackground
                                            ? Color(_pnBackgroundColorValue)
                                            : Colors.white.withValues(alpha: 0.78),
                                        borderRadius: BorderRadius.circular(3),
                                      ),
                                      child: Text(
                                        previewNum,
                                        style: TextStyle(
                                          fontSize: (_pnFontSize * 0.7).clamp(8, 15),
                                          fontFamily: _pnFontFamily == 'Courier'
                                              ? 'monospace'
                                              : (_pnFontFamily == 'TimesRoman' ? 'serif' : null),
                                          fontWeight: FontWeight.w700,
                                          color: Color(_pnColorValue),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              }
              return const Center(child: Icon(Icons.picture_as_pdf_rounded, size: 40, color: AiAgentTheme.primaryGreen));
            },
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _pnStartCtrl,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Start From', isDense: true),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: DropdownButtonFormField<String>(
                value: _pnFormat,
                isDense: true,
                decoration: const InputDecoration(labelText: 'Number Format', isDense: true),
                items: const [
                  DropdownMenuItem(value: '{n}', child: Text('1, 2, 3')),
                  DropdownMenuItem(value: '{n:02}', child: Text('01, 02, 03')),
                  DropdownMenuItem(value: '{roman}', child: Text('i, ii, iii')),
                  DropdownMenuItem(value: '{ROMAN}', child: Text('I, II, III')),
                  DropdownMenuItem(value: 'Page {n}', child: Text('Page 1')),
                  DropdownMenuItem(value: 'Page {n} of {total}', child: Text('Page 1 of N')),
                  DropdownMenuItem(value: '{n}/{total}', child: Text('1/N')),
                ],
                onChanged: (v) => setState(() => _pnFormat = v ?? _pnFormat),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                value: _pnFontFamily,
                isDense: true,
                decoration: const InputDecoration(labelText: 'Font', isDense: true),
                items: const [
                  DropdownMenuItem(value: 'Helvetica', child: Text('Helvetica (Sans)')),
                  DropdownMenuItem(value: 'TimesRoman', child: Text('Times Roman (Serif)')),
                  DropdownMenuItem(value: 'Courier', child: Text('Courier (Mono)')),
                ],
                onChanged: (v) => setState(() => _pnFontFamily = v ?? _pnFontFamily),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: DropdownButtonFormField<double>(
                value: [8.0, 10.0, 12.0, 14.0, 16.0, 18.0, 20.0, 24.0].contains(_pnFontSize)
                    ? _pnFontSize
                    : 12.0,
                isDense: true,
                decoration: const InputDecoration(labelText: 'Font Size', isDense: true),
                items: const [8.0, 10.0, 12.0, 14.0, 16.0, 18.0, 20.0, 24.0]
                    .map((s) => DropdownMenuItem(value: s, child: Text('${s.round()} pt')))
                    .toList(),
                onChanged: (v) => setState(() => _pnFontSize = v ?? _pnFontSize),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            ('topLeft', 'Top Left'),
            ('topCenter', 'Top Center'),
            ('topRight', 'Top Right'),
            ('bottomLeft', 'Bottom Left'),
            ('bottomCenter', 'Bottom Center'),
            ('bottomRight', 'Bottom Right'),
          ].map((pos) {
            final sel = _pnPosition == pos.$1;
            return ChoiceChip(
              label: Text(pos.$2, style: const TextStyle(fontSize: 10.5)),
              selected: sel,
              selectedColor: AiAgentTheme.primaryGreen,
              labelStyle: TextStyle(color: sel ? Colors.white : null),
              onSelected: (_) => setState(() => _pnPosition = pos.$1),
            );
          }).toList(),
        ),
        const SizedBox(height: 8),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [
            const Text('Text Color:', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
            for (final c in pnColors)
              GestureDetector(
                onTap: () => setState(() => _pnColorValue = c),
                child: Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: Color(c),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: _pnColorValue == c ? AiAgentTheme.primaryGreen : Colors.grey.shade400,
                      width: _pnColorValue == c ? 2.5 : 1,
                    ),
                  ),
                ),
              ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Checkbox(
                  value: _pnHasBackground,
                  activeColor: AiAgentTheme.primaryGreen,
                  visualDensity: VisualDensity.compact,
                  onChanged: (v) => setState(() => _pnHasBackground = v ?? false),
                ),
                const Text('Add Background', style: TextStyle(fontSize: 11)),
              ],
            ),
          ],
        ),
        Row(
          children: [
            Text('Margin ${_pnMargin.round()}pt', style: const TextStyle(fontSize: 11.5)),
            Expanded(
              child: Slider(
                value: _pnMargin,
                min: 10,
                max: 56,
                divisions: 23,
                activeColor: AiAgentTheme.primaryGreen,
                onChanged: (v) => setState(() => _pnMargin = v),
              ),
            ),
          ],
        ),
        Wrap(
          spacing: 6,
          children: [
            ('All Pages', 'All Pages (${_pageCount > 0 ? _pageCount : "?"})'),
            ('Selected Pages', 'Selected Pages'),
            ('Custom Range', 'Custom Range'),
          ].map((m) {
            final sel = _pnRangeMode == m.$1;
            return ChoiceChip(
              label: Text(m.$2, style: const TextStyle(fontSize: 11)),
              selected: sel,
              selectedColor: AiAgentTheme.primaryGreen,
              labelStyle: TextStyle(color: sel ? Colors.white : null),
              onSelected: (_) => setState(() => _pnRangeMode = m.$1),
            );
          }).toList(),
        ),
        if (_pnRangeMode == 'Custom Range' || _pnRangeMode == 'Selected Pages') ...[
          const SizedBox(height: 6),
          TextField(
            controller: _pnRangeCtrl,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Page range (e.g. 1-3, 5)', isDense: true),
          ),
        ],
      ],
    );
  }

  Alignment _wmPreviewAlignment() {
    switch (_wmPosition) {
      case 'topLeft':
        return Alignment.topLeft;
      case 'topCenter':
        return Alignment.topCenter;
      case 'topRight':
        return Alignment.topRight;
      case 'middleLeft':
        return Alignment.centerLeft;
      case 'middleRight':
        return Alignment.centerRight;
      case 'bottomLeft':
        return Alignment.bottomLeft;
      case 'bottomCenter':
        return Alignment.bottomCenter;
      case 'bottomRight':
        return Alignment.bottomRight;
      default:
        return Alignment.center;
    }
  }

  void _pushFormUndo() {
    _formUndoStack.add(
      _customFormFields.map((e) => Map<String, dynamic>.from(e)).toList(),
    );
    _formRedoStack.clear();
  }

  void _addCustomFormField(String type) {
    _pushFormUndo();
    final idx = _customFormFields.length + 1;
    final defaultOpts = (type == 'dropdown' || type == 'radio')
        ? ['Option 1', 'Option 2', 'Option 3']
        : null;
    setState(() {
      _customFormFields.add({
        'type': type,
        'name': '${type}_$idx',
        'page': _formPreviewPage,
        'nx': 0.12,
        'ny': (0.14 + (_customFormFields.length % 6) * 0.11).clamp(0.1, 0.8),
        'nw': type == 'checkbox' ? 0.08 : 0.42,
        'nh': type == 'multiline_text' ? 0.10 : (type == 'signature' || type == 'image' ? 0.09 : 0.055),
        'defaultValue': type == 'date' ? DateTime.now().toIso8601String().split('T').first : '',
        'placeholder': type == 'checkbox' ? 'I agree' : 'Enter $type',
        'required': false,
        'readOnly': false,
        'multiline': type == 'multiline_text',
        'alignment': 'left',
        'fontFamily': 'helvetica',
        'fontSize': 11.0,
        'textColor': 0xFF0F172A,
        'backgroundColor': 0xFFF8FCF9,
        'borderColor': 0xFF006B3F,
        if (defaultOpts != null) 'options': defaultOpts,
        'checked': false,
        'signatureConfirmed': false,
      });
      _selectedCustomFormIdx = _customFormFields.length - 1;
    });
  }

  Future<void> _openFullScreenFormsEditor(BuildContext context) async {
    await showDialog<void>(
      context: context,
      useSafeArea: false,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final isDark = Theme.of(ctx).brightness == Brightness.dark;
            return Scaffold(
              backgroundColor: isDark ? const Color(0xFF07110C) : const Color(0xFFF6FAF7),
              appBar: AppBar(
                backgroundColor: AiAgentTheme.primaryGreen,
                foregroundColor: Colors.white,
                title: Text(
                  'PDF Forms Editor (${_formMode.toUpperCase()})',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                actions: [
                  TextButton.icon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      _submit();
                    },
                    icon: const Icon(Icons.save_rounded, color: Colors.white, size: 18),
                    label: const Text('Save PDF', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
              body: SafeArea(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(14),
                  child: _buildPdfFormsBody(
                    isDark,
                    inFullScreen: true,
                    onRefresh: () => setModalState(() {}),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
    if (mounted) setState(() {});
  }

  Widget _buildPdfFormsBody(
    bool isDark, {
    bool inFullScreen = false,
    VoidCallback? onRefresh,
  }) {
    void updateState(VoidCallback fn) {
      setState(fn);
      onRefresh?.call();
    }

    final activeExisting = _existingFormFields
        .where((f) => !_deletedFormFieldNames.contains(f.name))
        .toList();
    final pageFields = <int>[
      for (int i = 0; i < _customFormFields.length; i++)
        if ((_customFormFields[i]['page'] as int?) == _formPreviewPage) i,
    ];

    const formTypes = [
      ('text_field', 'Text'),
      ('multiline_text', 'Multiline'),
      ('checkbox', 'Checkbox'),
      ('radio', 'Radio'),
      ('dropdown', 'Dropdown'),
      ('date', 'Date'),
      ('signature', 'Signature'),
      ('image', 'Image'),
    ];

    const paletteColors = [
      0xFF0F172A,
      0xFF006B3F,
      0xFF1D4ED8,
      0xFFDC2626,
      0xFFF8FCF9,
      0xFFFFFFFF,
    ];

    final selField = (_selectedCustomFormIdx != null &&
            _selectedCustomFormIdx! >= 0 &&
            _selectedCustomFormIdx! < _customFormFields.length)
        ? _customFormFields[_selectedCustomFormIdx!]
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${widget.fileName} • $_pageCount Page(s) • ${activeExisting.length} existing, ${_customFormFields.length} added',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: isDark ? Colors.white70 : const Color(0xFF334155)),
              ),
            ),
            if (!inFullScreen)
              TextButton.icon(
                onPressed: () => _openFullScreenFormsEditor(context),
                icon: const Icon(Icons.fullscreen_rounded, size: 16, color: AiAgentTheme.primaryGreen),
                label: const Text('Full Screen', style: TextStyle(fontSize: 11, color: AiAgentTheme.primaryGreen, fontWeight: FontWeight.w700)),
                style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6), minimumSize: const Size(0, 28)),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ChoiceChip(
              label: const Text('Fill Form', style: TextStyle(fontSize: 11)),
              selected: _formMode == 'fill',
              selectedColor: AiAgentTheme.primaryGreen,
              labelStyle: TextStyle(color: _formMode == 'fill' ? Colors.white : null),
              onSelected: (_) => updateState(() => _formMode = 'fill'),
            ),
            ChoiceChip(
              label: const Text('Edit Form', style: TextStyle(fontSize: 11)),
              selected: _formMode == 'edit',
              selectedColor: AiAgentTheme.primaryGreen,
              labelStyle: TextStyle(color: _formMode == 'edit' ? Colors.white : null),
              onSelected: (_) => updateState(() => _formMode = 'edit'),
            ),
            ChoiceChip(
              label: const Text('Create Form', style: TextStyle(fontSize: 11)),
              selected: _formMode == 'create',
              selectedColor: AiAgentTheme.primaryGreen,
              labelStyle: TextStyle(color: _formMode == 'create' ? Colors.white : null),
              onSelected: (_) => updateState(() => _formMode = 'create'),
            ),
            IconButton(
              tooltip: 'Undo',
              icon: const Icon(Icons.undo_rounded, size: 18),
              onPressed: _formUndoStack.isEmpty
                  ? null
                  : () => updateState(() {
                        _formRedoStack.add(
                          _customFormFields.map((e) => Map<String, dynamic>.from(e)).toList(),
                        );
                        _customFormFields
                          ..clear()
                          ..addAll(_formUndoStack.removeLast());
                        _selectedCustomFormIdx = _customFormFields.isEmpty ? null : _customFormFields.length - 1;
                      }),
            ),
            IconButton(
              tooltip: 'Redo',
              icon: const Icon(Icons.redo_rounded, size: 18),
              onPressed: _formRedoStack.isEmpty
                  ? null
                  : () => updateState(() {
                        _formUndoStack.add(
                          _customFormFields.map((e) => Map<String, dynamic>.from(e)).toList(),
                        );
                        _customFormFields
                          ..clear()
                          ..addAll(_formRedoStack.removeLast());
                        _selectedCustomFormIdx = _customFormFields.isEmpty ? null : _customFormFields.length - 1;
                      }),
            ),
          ],
        ),
        if (_formMode != 'fill') ...[
          const SizedBox(height: 8),
          const Text('Add Form Field:', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Wrap(
            spacing: 5,
            runSpacing: 4,
            children: formTypes.map((ft) {
              return ActionChip(
                avatar: const Icon(Icons.add_rounded, size: 14, color: AiAgentTheme.primaryGreen),
                label: Text(ft.$2, style: const TextStyle(fontSize: 10.5)),
                padding: const EdgeInsets.symmetric(horizontal: 4),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onPressed: () {
                  _addCustomFormField(ft.$1);
                  onRefresh?.call();
                },
              );
            }).toList(),
          ),
        ],
        if (_pdfBytes != null && _pageCount > 0) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF14231A) : Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.3)),
            ),
            child: Column(
              children: [
                SizedBox(
                  height: inFullScreen ? 360 : 190,
                  width: double.infinity,
                  child: InteractiveViewer(
                    minScale: 1.0,
                    maxScale: 3.5,
                    child: LayoutBuilder(
                      builder: (_, box) {
                        return Stack(
                          children: [
                            Positioned.fill(
                              child: FutureBuilder<Uint8List?>(
                                future: _getPreviewFuture(_formPreviewPage - 1),
                                builder: (_, snap) {
                                  if (snap.hasData && snap.data != null) {
                                    return Image.memory(snap.data!, fit: BoxFit.contain);
                                  }
                                  return const Center(child: Icon(Icons.dynamic_form_rounded, size: 36, color: AiAgentTheme.primaryGreen));
                                },
                              ),
                            ),
                            for (final idx in pageFields)
                              Builder(builder: (_) {
                                final f = _customFormFields[idx];
                                final nx = (f['nx'] as num).toDouble();
                                final ny = (f['ny'] as num).toDouble();
                                final nw = (f['nw'] as num).toDouble();
                                final nh = (f['nh'] as num).toDouble();
                                final isSel = _selectedCustomFormIdx == idx;
                                final wPx = (nw * box.maxWidth).clamp(26.0, box.maxWidth);
                                final hPx = (nh * box.maxHeight).clamp(18.0, box.maxHeight);
                                return Positioned(
                                  left: nx * box.maxWidth,
                                  top: ny * box.maxHeight,
                                  width: wPx,
                                  height: hPx,
                                  child: GestureDetector(
                                    onTap: () => updateState(() => _selectedCustomFormIdx = idx),
                                    onPanUpdate: _formMode == 'fill'
                                        ? null
                                        : (d) {
                                            updateState(() {
                                              _selectedCustomFormIdx = idx;
                                              f['nx'] = (nx + d.delta.dx / box.maxWidth).clamp(0.02, 0.9);
                                              f['ny'] = (ny + d.delta.dy / box.maxHeight).clamp(0.02, 0.9);
                                            });
                                          },
                                    child: Stack(
                                      clipBehavior: Clip.none,
                                      children: [
                                        Container(
                                          width: wPx,
                                          height: hPx,
                                          padding: const EdgeInsets.symmetric(horizontal: 4),
                                          alignment: Alignment.centerLeft,
                                          decoration: BoxDecoration(
                                            color: Color(f['backgroundColor'] as int).withValues(alpha: 0.85),
                                            border: Border.all(
                                              width: isSel ? 2 : 1,
                                              color: isSel ? Colors.orange : Color(f['borderColor'] as int),
                                            ),
                                            borderRadius: BorderRadius.circular(3),
                                          ),
                                          child: Text(
                                            f['defaultValue'].toString().isNotEmpty
                                                ? f['defaultValue'].toString()
                                                : f['name'].toString(),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 9,
                                              color: Color(f['textColor'] as int),
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        if (isSel && _formMode != 'fill')
                                          Positioned(
                                            right: -6,
                                            bottom: -6,
                                            child: GestureDetector(
                                              onPanUpdate: (d) {
                                                updateState(() {
                                                  f['nw'] = (nw + d.delta.dx / box.maxWidth).clamp(0.06, 0.92);
                                                  f['nh'] = (nh + d.delta.dy / box.maxHeight).clamp(0.035, 0.45);
                                                });
                                              },
                                              child: Container(
                                                width: 14,
                                                height: 14,
                                                decoration: BoxDecoration(
                                                  color: AiAgentTheme.primaryGreen,
                                                  shape: BoxShape.circle,
                                                  border: Border.all(color: Colors.white, width: 1.5),
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                );
                              }),
                          ],
                        );
                      },
                    ),
                  ),
                ),
                if (_pageCount > 1)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.chevron_left_rounded, size: 18),
                        onPressed: _formPreviewPage > 1
                            ? () => updateState(() => _formPreviewPage--)
                            : null,
                      ),
                      Text('Page $_formPreviewPage / $_pageCount', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                      IconButton(
                        icon: const Icon(Icons.chevron_right_rounded, size: 18),
                        onPressed: _formPreviewPage < _pageCount
                            ? () => updateState(() => _formPreviewPage++)
                            : null,
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 8),
        if (_formMode == 'fill') ...[
          if (activeExisting.isEmpty && _customFormFields.isEmpty)
            const Text(
              'No interactive fields detected yet. Use "Add Form Field" above to add fields.',
              style: TextStyle(fontSize: 11.5, color: Colors.black54),
            ),
          for (final ef in activeExisting)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(
                    child: ef.type == PdfFormFieldType.checkbox
                        ? CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            activeColor: AiAgentTheme.primaryGreen,
                            title: Text(ef.name, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                            value: _existingFormValues[ef.name] == true || _existingFormValues[ef.name] == 'true',
                            onChanged: ef.isReadOnly ? null : (v) => setState(() => _existingFormValues[ef.name] = v ?? false),
                          )
                        : ((ef.type == PdfFormFieldType.dropdown || ef.type == PdfFormFieldType.radio) &&
                                ef.options != null &&
                                ef.options!.isNotEmpty)
                            ? DropdownButtonFormField<String>(
                                initialValue: ef.options!.contains(_existingFormValues[ef.name]?.toString())
                                    ? _existingFormValues[ef.name].toString()
                                    : ef.options!.first,
                                isExpanded: true,
                                isDense: true,
                                decoration: InputDecoration(labelText: ef.name, isDense: true),
                                items: ef.options!
                                    .map((o) => DropdownMenuItem(value: o, child: Text(o)))
                                    .toList(),
                                onChanged: ef.isReadOnly ? null : (v) => setState(() => _existingFormValues[ef.name] = v),
                              )
                            : TextFormField(
                                initialValue: _existingFormValues[ef.name]?.toString() ?? '',
                                readOnly: ef.isReadOnly,
                                decoration: InputDecoration(labelText: ef.name, isDense: true),
                                onChanged: (v) => _existingFormValues[ef.name] = v,
                              ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, size: 16, color: Colors.redAccent),
                    onPressed: () => setState(() => _deletedFormFieldNames.add(ef.name)),
                  ),
                ],
              ),
            ),
          for (int i = 0; i < _customFormFields.length; i++)
            Builder(builder: (_) {
              final f = _customFormFields[i];
              final fType = f['type'].toString();
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF14231A) : Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${f['name']} ($fType • p.${f['page']})',
                            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.edit_outlined, size: 16, color: AiAgentTheme.primaryGreen),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                          onPressed: () => setState(() {
                            _selectedCustomFormIdx = i;
                            _formMode = 'edit';
                          }),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline_rounded, size: 16, color: Colors.redAccent),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                          onPressed: () => setState(() {
                            _customFormFields.removeAt(i);
                            if (_selectedCustomFormIdx == i) _selectedCustomFormIdx = null;
                          }),
                        ),
                      ],
                    ),
                    if (fType == 'checkbox')
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        activeColor: AiAgentTheme.primaryGreen,
                        title: Text(f['placeholder'].toString(), style: const TextStyle(fontSize: 12)),
                        value: f['checked'] == true,
                        onChanged: f['readOnly'] == true
                            ? null
                            : (v) => setState(() => f['checked'] = v ?? false),
                      )
                    else if (fType == 'dropdown' || fType == 'radio')
                      DropdownButtonFormField<String>(
                        initialValue: (f['options'] as List).contains(f['defaultValue'])
                            ? f['defaultValue'].toString()
                            : (f['options'] as List).first.toString(),
                        isExpanded: true,
                        isDense: true,
                        items: (f['options'] as List)
                            .map((o) => DropdownMenuItem(value: o.toString(), child: Text(o.toString())))
                            .toList(),
                        onChanged: f['readOnly'] == true
                            ? null
                            : (v) => setState(() => f['defaultValue'] = v ?? ''),
                      )
                    else if (fType == 'signature') ...[
                      TextFormField(
                        initialValue: f['defaultValue'].toString(),
                        decoration: const InputDecoration(labelText: 'Signer name / initials', isDense: true),
                        onChanged: (v) => setState(() => f['defaultValue'] = v),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          OutlinedButton.icon(
                            onPressed: () async {
                              final img = await ImagePicker().pickImage(source: ImageSource.gallery);
                              if (img != null && mounted) {
                                setState(() => f['signatureImagePath'] = img.path);
                              }
                            },
                            icon: const Icon(Icons.image_outlined, size: 14),
                            label: Text(
                              f['signatureImagePath'] != null ? 'Signature Image Selected' : 'Upload Signature Image',
                              style: const TextStyle(fontSize: 11),
                            ),
                          ),
                        ],
                      ),
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        activeColor: AiAgentTheme.primaryGreen,
                        title: const Text('Confirm applying this signature', style: TextStyle(fontSize: 11.5)),
                        value: f['signatureConfirmed'] == true,
                        onChanged: (v) => setState(() => f['signatureConfirmed'] = v ?? false),
                      ),
                    ] else
                      TextFormField(
                        initialValue: f['defaultValue'].toString(),
                        maxLines: f['multiline'] == true ? 3 : 1,
                        readOnly: f['readOnly'] == true,
                        decoration: InputDecoration(
                          labelText: f['placeholder'].toString(),
                          isDense: true,
                        ),
                        onChanged: (v) => setState(() => f['defaultValue'] = v),
                      ),
                  ],
                ),
              );
            }),
        ] else ...[
          if (selField == null)
            const Text(
              'Tap a field in the preview or add a new field to edit its properties.',
              style: TextStyle(fontSize: 11.5, color: Colors.black54),
            )
          else
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF14231A) : Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.4)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Edit Field: ${selField['name']}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      TextButton.icon(
                        onPressed: () => setState(() {
                          _customFormFields.removeAt(_selectedCustomFormIdx!);
                          _selectedCustomFormIdx = null;
                        }),
                        icon: const Icon(Icons.delete_outline_rounded, size: 15, color: Colors.redAccent),
                        label: const Text('Delete', style: TextStyle(fontSize: 11, color: Colors.redAccent)),
                      ),
                    ],
                  ),
                  TextFormField(
                    key: ValueKey('fn_$_selectedCustomFormIdx'),
                    initialValue: selField['name'].toString(),
                    decoration: const InputDecoration(labelText: 'Field Name', isDense: true),
                    onChanged: (v) => setState(() => selField['name'] = v),
                  ),
                  const SizedBox(height: 6),
                  TextFormField(
                    key: ValueKey('fdv_$_selectedCustomFormIdx'),
                    initialValue: selField['defaultValue'].toString(),
                    decoration: const InputDecoration(labelText: 'Default Value', isDense: true),
                    onChanged: (v) => setState(() => selField['defaultValue'] = v),
                  ),
                  const SizedBox(height: 6),
                  TextFormField(
                    key: ValueKey('fph_$_selectedCustomFormIdx'),
                    initialValue: selField['placeholder'].toString(),
                    decoration: const InputDecoration(labelText: 'Placeholder', isDense: true),
                    onChanged: (v) => setState(() => selField['placeholder'] = v),
                  ),
                  if (selField['type'] == 'dropdown' || selField['type'] == 'radio') ...[
                    const SizedBox(height: 6),
                    TextFormField(
                      key: ValueKey('fopt_$_selectedCustomFormIdx'),
                      initialValue: (selField['options'] as List?)?.join(', ') ?? '',
                      decoration: const InputDecoration(labelText: 'Choices (comma-separated)', isDense: true),
                      onChanged: (v) => setState(() {
                        selField['options'] = v.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
                      }),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: selField['fontFamily'].toString(),
                          isExpanded: true,
                          isDense: true,
                          decoration: const InputDecoration(labelText: 'Font', isDense: true),
                          items: const [
                            DropdownMenuItem(value: 'helvetica', child: Text('Helvetica')),
                            DropdownMenuItem(value: 'timesRoman', child: Text('Times Roman')),
                            DropdownMenuItem(value: 'courier', child: Text('Courier')),
                          ],
                          onChanged: (v) {
                            if (v != null) setState(() => selField['fontFamily'] = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<double>(
                          initialValue: (selField['fontSize'] as num).toDouble(),
                          isExpanded: true,
                          isDense: true,
                          decoration: const InputDecoration(labelText: 'Size', isDense: true),
                          items: const [9.0, 11.0, 13.0, 16.0, 20.0]
                              .map((s) => DropdownMenuItem(value: s, child: Text('${s.round()}')))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setState(() => selField['fontSize'] = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          activeColor: AiAgentTheme.primaryGreen,
                          title: const Text('Required', style: TextStyle(fontSize: 11)),
                          value: selField['required'] == true,
                          onChanged: (v) => setState(() => selField['required'] = v ?? false),
                        ),
                      ),
                      Expanded(
                        child: CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          activeColor: AiAgentTheme.primaryGreen,
                          title: const Text('Read-only', style: TextStyle(fontSize: 11)),
                          value: selField['readOnly'] == true,
                          onChanged: (v) => setState(() => selField['readOnly'] = v ?? false),
                        ),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      const Text('Width:', style: TextStyle(fontSize: 11)),
                      Expanded(
                        child: Slider(
                          value: (selField['nw'] as num).toDouble().clamp(0.08, 0.85),
                          min: 0.08,
                          max: 0.85,
                          activeColor: AiAgentTheme.primaryGreen,
                          onChanged: (v) => setState(() => selField['nw'] = v),
                        ),
                      ),
                      const Text('Height:', style: TextStyle(fontSize: 11)),
                      Expanded(
                        child: Slider(
                          value: (selField['nh'] as num).toDouble().clamp(0.04, 0.35),
                          min: 0.04,
                          max: 0.35,
                          activeColor: AiAgentTheme.primaryGreen,
                          onChanged: (v) => setState(() => selField['nh'] = v),
                        ),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text('Border:', style: TextStyle(fontSize: 11)),
                      for (final c in paletteColors)
                        GestureDetector(
                          onTap: () => setState(() => selField['borderColor'] = c),
                          child: Container(
                            width: 18,
                            height: 18,
                            decoration: BoxDecoration(
                              color: Color(c),
                              shape: BoxShape.circle,
                              border: Border.all(
                                width: selField['borderColor'] == c ? 2 : 1,
                                color: selField['borderColor'] == c ? Colors.orange : Colors.grey,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
        ],
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          activeTrackColor: AiAgentTheme.primaryGreen,
          title: const Text('Flatten form fields (make read-only)', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
          value: _flattenForm,
          onChanged: (v) => setState(() => _flattenForm = v),
        ),
      ],
    );
  }

  Widget _buildWatermarkBody(bool isDark) {
    const posGrid = [
      ['topLeft', 'topCenter', 'topRight'],
      ['middleLeft', 'center', 'middleRight'],
      ['bottomLeft', 'bottomCenter', 'bottomRight'],
    ];
    const wmColors = [
      0xFF10B981,
      0xFF1E293B,
      0xFFEF4444,
      0xFF3B82F6,
      0xFF9E9E9E,
      0xFFF59E0B,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_pdfBytes != null && _pageCount > 0) ...[
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF14231A) : Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.3)),
            ),
            child: Column(
              children: [
                SizedBox(
                  height: 145,
                  child: Center(
                    child: FutureBuilder<Uint8List?>(
                      future: _getPreviewFuture(_wmPreviewPage - 1),
                      builder: (_, snap) {
                        if (snap.hasData && snap.data != null) {
                          return ClipRect(
                            child: Stack(
                              children: [
                                Image.memory(snap.data!, fit: BoxFit.contain),
                                Positioned.fill(
                                  child: Align(
                                    alignment: _wmPreviewAlignment(),
                                    child: Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Opacity(
                                        opacity: _wmOpacity.clamp(0.05, 1.0),
                                        child: Transform.rotate(
                                          angle: _wmRotation * 3.14159 / 180.0,
                                          child: _wmIsImage && _wmImagePath != null
                                              ? Image.file(
                                                  File(_wmImagePath!),
                                                  width: 56 * _wmImageScale,
                                                  height: 56 * _wmImageScale,
                                                  fit: BoxFit.contain,
                                                )
                                              : Text(
                                                  _wmTextCtrl.text.trim().isEmpty
                                                      ? 'WATERMARK'
                                                      : _wmTextCtrl.text.trim(),
                                                  maxLines: 2,
                                                  overflow: TextOverflow.ellipsis,
                                                  textAlign: TextAlign.center,
                                                  style: TextStyle(
                                                    fontSize: (_wmFontSize * 0.36).clamp(9, 26),
                                                    fontWeight: FontWeight.w800,
                                                    fontFamily: _wmFontFamily == 'courier'
                                                        ? 'monospace'
                                                        : (_wmFontFamily == 'timesRoman' ? 'serif' : null),
                                                    color: Color(_wmColorValue),
                                                  ),
                                                ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }
                        return const Icon(Icons.picture_as_pdf_rounded, size: 40, color: AiAgentTheme.primaryGreen);
                      },
                    ),
                  ),
                ),
                if (_pageCount > 1)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.chevron_left_rounded, size: 18),
                        onPressed: _wmPreviewPage > 1
                            ? () => setState(() => _wmPreviewPage--)
                            : null,
                      ),
                      Text('$_wmPreviewPage / $_pageCount', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                      IconButton(
                        icon: const Icon(Icons.chevron_right_rounded, size: 18),
                        onPressed: _wmPreviewPage < _pageCount
                            ? () => setState(() => _wmPreviewPage++)
                            : null,
                      ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
        Wrap(
          spacing: 6,
          children: [
            ChoiceChip(
              label: const Text('Text Watermark', style: TextStyle(fontSize: 11)),
              selected: !_wmIsImage,
              selectedColor: AiAgentTheme.primaryGreen,
              labelStyle: TextStyle(color: !_wmIsImage ? Colors.white : null),
              onSelected: (_) => setState(() => _wmIsImage = false),
            ),
            ChoiceChip(
              label: const Text('Image Watermark', style: TextStyle(fontSize: 11)),
              selected: _wmIsImage,
              selectedColor: AiAgentTheme.primaryGreen,
              labelStyle: TextStyle(color: _wmIsImage ? Colors.white : null),
              onSelected: (_) => setState(() => _wmIsImage = true),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (!_wmIsImage) ...[
          TextField(
            controller: _wmTextCtrl,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Watermark Text', isDense: true),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: DropdownButtonFormField<String>(
                  initialValue: _wmFontFamily,
                  isExpanded: true,
                  isDense: true,
                  decoration: const InputDecoration(labelText: 'Font', isDense: true),
                  items: const [
                    DropdownMenuItem(value: 'helvetica', child: Text('Helvetica')),
                    DropdownMenuItem(value: 'timesRoman', child: Text('Times Roman')),
                    DropdownMenuItem(value: 'courier', child: Text('Courier')),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _wmFontFamily = v);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: DropdownButtonFormField<double>(
                  initialValue: _wmFontSize,
                  isExpanded: true,
                  isDense: true,
                  decoration: const InputDecoration(labelText: 'Size', isDense: true),
                  items: const [24.0, 32.0, 42.0, 56.0, 72.0]
                      .map((s) => DropdownMenuItem(value: s, child: Text('${s.round()}')))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _wmFontSize = v);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('Color:', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
              for (final c in wmColors)
                GestureDetector(
                  onTap: () => setState(() => _wmColorValue = c),
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: Color(c),
                      shape: BoxShape.circle,
                      border: Border.all(
                        width: _wmColorValue == c ? 2.5 : 1,
                        color: _wmColorValue == c ? Colors.white : Colors.black26,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ] else ...[
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () async {
                final img = await ImagePicker().pickImage(source: ImageSource.gallery);
                if (img != null && mounted) setState(() => _wmImagePath = img.path);
              },
              icon: const Icon(Icons.image_outlined, size: 16),
              label: Text(
                _wmImagePath != null
                    ? _wmImagePath!.split(RegExp(r'[/\\]')).last
                    : 'Select Watermark Image',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          Row(
            children: [
              SizedBox(
                width: 76,
                child: Text(
                  'Scale ${(_wmImageScale * 100).round()}%',
                  style: const TextStyle(fontSize: 11),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Expanded(
                child: Slider(
                  value: _wmImageScale,
                  min: 0.3,
                  max: 1.5,
                  divisions: 12,
                  activeColor: AiAgentTheme.primaryGreen,
                  onChanged: (v) => setState(() => _wmImageScale = v),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 4),
        Row(
          children: [
            SizedBox(
              width: 76,
              child: Text(
                'Opacity ${(_wmOpacity * 100).round()}%',
                style: const TextStyle(fontSize: 11),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Expanded(
              child: Slider(
                value: _wmOpacity,
                min: 0.05,
                max: 1.0,
                divisions: 19,
                activeColor: AiAgentTheme.primaryGreen,
                onChanged: (v) => setState(() => _wmOpacity = v),
              ),
            ),
          ],
        ),
        Row(
          children: [
            SizedBox(
              width: 76,
              child: Text(
                'Rotate ${_wmRotation.round()}°',
                style: const TextStyle(fontSize: 11),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Expanded(
              child: Slider(
                value: _wmRotation,
                min: -180,
                max: 180,
                divisions: 24,
                activeColor: AiAgentTheme.primaryGreen,
                onChanged: (v) => setState(() => _wmRotation = v),
              ),
            ),
          ],
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Page Range:', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: ['All Pages', 'Selected Pages', 'Custom Range'].map((mode) {
                      final sel = _wmRangeMode == mode;
                      return ChoiceChip(
                        label: Text(mode, style: const TextStyle(fontSize: 10.5)),
                        selected: sel,
                        selectedColor: AiAgentTheme.primaryGreen,
                        labelStyle: TextStyle(color: sel ? Colors.white : null),
                        onSelected: (_) => setState(() => _wmRangeMode = mode),
                      );
                    }).toList(),
                  ),
                  if (_wmRangeMode == 'Selected Pages' || _wmRangeMode == 'Custom Range') ...[
                    const SizedBox(height: 6),
                    TextField(
                      controller: _wmRangeCtrl,
                      decoration: const InputDecoration(labelText: 'Pages (e.g. 1-3, 5)', isDense: true),
                      onChanged: (_) => setState(() {}),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                const Text('Position', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                for (final row in posGrid)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final pos in row)
                        GestureDetector(
                          onTap: () => setState(() => _wmPosition = pos),
                          child: Container(
                            width: 18,
                            height: 18,
                            margin: const EdgeInsets.all(2),
                            decoration: BoxDecoration(
                              color: _wmPosition == pos
                                  ? AiAgentTheme.primaryGreen
                                  : (isDark ? Colors.white12 : Colors.grey.shade200),
                              borderRadius: BorderRadius.circular(3),
                              border: Border.all(
                                color: _wmPosition == pos ? AiAgentTheme.primaryGreen : Colors.grey.shade400,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildCropPdfBody(bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_pdfBytes != null && _pageCount > 0) ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Page $_currentPreviewPage of $_pageCount', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left_rounded, size: 18),
                    onPressed: _currentPreviewPage > 1 ? () => setState(() => _currentPreviewPage--) : null,
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right_rounded, size: 18),
                    onPressed: _currentPreviewPage < _pageCount ? () => setState(() => _currentPreviewPage++) : null,
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      _cropLeft = 0;
                      _cropTop = 0;
                      _cropRight = 0;
                      _cropBottom = 0;
                    }),
                    child: const Text('Reset', style: TextStyle(fontSize: 11)),
                  ),
                ],
              ),
            ],
          ),
          SizedBox(
            height: 130,
            child: Center(
              child: FutureBuilder<Uint8List?>(
                future: _getPreviewFuture(_currentPreviewPage - 1),
                builder: (_, snap) {
                  if (snap.hasData && snap.data != null) {
                    return Container(
                      decoration: BoxDecoration(border: Border.all(color: AiAgentTheme.primaryGreen, width: 1.5)),
                      padding: EdgeInsets.fromLTRB(
                        (_cropLeft * 0.12).clamp(0, 24),
                        (_cropTop * 0.12).clamp(0, 24),
                        (_cropRight * 0.12).clamp(0, 24),
                        (_cropBottom * 0.12).clamp(0, 24),
                      ),
                      child: Image.memory(snap.data!, fit: BoxFit.contain),
                    );
                  }
                  return const Icon(Icons.crop_rounded, size: 40, color: AiAgentTheme.primaryGreen);
                },
              ),
            ),
          ),
        ],
        for (final entry in [
          ('Left', _cropLeft, (double v) => setState(() => _cropLeft = v)),
          ('Top', _cropTop, (double v) => setState(() => _cropTop = v)),
          ('Right', _cropRight, (double v) => setState(() => _cropRight = v)),
          ('Bottom', _cropBottom, (double v) => setState(() => _cropBottom = v)),
        ])
          Row(
            children: [
              SizedBox(width: 56, child: Text('${entry.$1}: ${entry.$2.round()}', style: const TextStyle(fontSize: 11))),
              Expanded(
                child: Slider(
                  value: entry.$2,
                  min: 0,
                  max: 150,
                  activeColor: AiAgentTheme.primaryGreen,
                  onChanged: entry.$3,
                ),
              ),
            ],
          ),
        Wrap(
          spacing: 6,
          children: ['All Pages', 'Current Page', 'Selected Pages'].map((scope) {
            final sel = _cropScope == scope;
            return ChoiceChip(
              label: Text(scope, style: const TextStyle(fontSize: 10.5)),
              selected: sel,
              selectedColor: AiAgentTheme.primaryGreen,
              labelStyle: TextStyle(color: sel ? Colors.white : null),
              onSelected: (_) => setState(() => _cropScope = scope),
            );
          }).toList(),
        ),
        if (_cropScope == 'Selected Pages') ...[
          const SizedBox(height: 6),
          TextField(
            controller: _cropRangeCtrl,
            decoration: const InputDecoration(labelText: 'Pages (e.g. 1-3, 5)', isDense: true),
          ),
        ],
      ],
    );
  }

  Widget _buildEditPdfBody(bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${widget.fileName} • $_pageCount pages. Add text, images, highlights, and annotations.',
          style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : const Color(0xFF475569)),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: () async {
              final resultPath = await Navigator.of(context).push<String>(
                MaterialPageRoute(
                  builder: (_) => EditPdfScreen(
                    initialFile: File(widget.filePath),
                    initialFileName: widget.fileName,
                    returnResultToChat: true,
                  ),
                ),
              );
              if (resultPath != null && resultPath.isNotEmpty && File(resultPath).existsSync()) {
                widget.onConfirm({'generatedFilePath': resultPath}, [resultPath]);
              }
            },
            icon: const Icon(Icons.edit_document, size: 17),
            label: const Text('Open Interactive PDF Editor'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AiAgentTheme.primaryGreen,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _loadImgPreviewPage(int page) async {
    if (_pdfBytes == null || page < 1) return;
    try {
      await for (final r in Printing.raster(_pdfBytes!, pages: [page - 1], dpi: 72)) {
        final png = await r.toPng();
        if (!mounted) return;
        setState(() {
          _imgPreviewPage = page;
          _imgPreviewPng = png;
        });
        break;
      }
    } catch (_) {}
  }

  Future<void> _loadShapePreviewPage(int page) async {
    if (_pdfBytes == null || page < 1) return;
    try {
      Size pageSize = const Size(595, 842);
      try {
        final d = sf.PdfDocument(inputBytes: _pdfBytes!);
        if (page <= d.pages.count) {
          pageSize = d.pages[page - 1].getClientSize();
        }
        d.dispose();
      } catch (_) {}
      await for (final r in Printing.raster(_pdfBytes!, pages: [page - 1], dpi: 72)) {
        final png = await r.toPng();
        if (!mounted) return;
        setState(() {
          _shapePreviewPage = page;
          _shapePreviewPng = png;
          _shapePageSize = pageSize;
        });
        break;
      }
    } catch (_) {}
  }

  void _pushImgUndo() {
    _imgUndoStack.add(_imageOverlays.map((e) => Map<String, dynamic>.from(e)).toList());
    _imgRedoStack.clear();
  }

  void _undoImg() {
    if (_imgUndoStack.isEmpty) return;
    _imgRedoStack.add(_imageOverlays.map((e) => Map<String, dynamic>.from(e)).toList());
    setState(() {
      _imageOverlays
        ..clear()
        ..addAll(_imgUndoStack.removeLast());
      if (_selectedImageIdx >= _imageOverlays.length) {
        _selectedImageIdx = _imageOverlays.length - 1;
      }
    });
  }

  void _redoImg() {
    if (_imgRedoStack.isEmpty) return;
    _imgUndoStack.add(_imageOverlays.map((e) => Map<String, dynamic>.from(e)).toList());
    setState(() {
      _imageOverlays
        ..clear()
        ..addAll(_imgRedoStack.removeLast());
      if (_selectedImageIdx >= _imageOverlays.length) {
        _selectedImageIdx = _imageOverlays.length - 1;
      }
    });
  }

  Future<void> _pickImageFromLocalVault() async {
    try {
      final docs = await LocalVaultPdfPickerModal.show(
        context,
        allowAllSupportedFiles: true,
      );
      if (docs == null || docs.isEmpty || !mounted) return;
      final imgDocs = docs.where((d) {
        final p = (d.storagePath ?? d.fileName).toLowerCase();
        return p.endsWith('.png') || p.endsWith('.jpg') || p.endsWith('.jpeg');
      }).toList();
      if (imgDocs.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please select a PNG or JPG image from Local Vault.')),
        );
        return;
      }
      _pushImgUndo();
      for (final d in imgDocs) {
        final path = d.storagePath;
        if (path == null || !File(path).existsSync()) continue;
        final bytes = await File(path).readAsBytes();
        if (bytes.isEmpty || !mounted) continue;
        setState(() {
          _imageOverlays.add({
            'id': 'img_${DateTime.now().millisecondsSinceEpoch}_${_imageOverlays.length}',
            'name': d.fileName,
            'path': path,
            'bytes': bytes,
            'sizeBytes': bytes.length,
            'position': 'Top Left',
            'normX': 0.08,
            'normY': 0.08,
            'width': 110.0,
            'height': 80.0,
            'opacity': 1.0,
            'rotation': 0.0,
            'pageNumber': _imgPreviewPage,
            'applyToAllPages': _imgPageMode == 'All Pages',
            'pageRange': (_imgPageMode == 'Custom Range' || _imgPageMode == 'Selected Pages')
                ? _imgPageCtrl.text.trim()
                : null,
            'isStamp': false,
          });
          _selectedImageIdx = _imageOverlays.length - 1;
        });
      }
    } catch (_) {}
  }

  Future<void> _pickImageForOverlay({bool fromGallery = false}) async {
    try {
      String? pickedPath;
      String? pickedName;
      Uint8List? pickedBytes;
      if (fromGallery) {
        final xfile = await ImagePicker().pickImage(source: ImageSource.gallery);
        if (xfile != null) {
          pickedPath = xfile.path;
          pickedName = xfile.name;
          pickedBytes = await xfile.readAsBytes();
        }
      } else {
        final result = await FilePicker.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['png', 'jpg', 'jpeg'],
        );
        if (result.isNotEmpty) {
          final f = result.first;
          pickedPath = f.path;
          pickedName = f.name;
          pickedBytes = (pickedPath != null && File(pickedPath).existsSync())
              ? await File(pickedPath).readAsBytes()
              : null;
        }
      }
      if (pickedBytes == null || pickedBytes.isEmpty) return;
      if (!mounted) return;
      _pushImgUndo();
      setState(() {
        _imageOverlays.add({
          'id': 'img_${DateTime.now().millisecondsSinceEpoch}',
          'name': pickedName ?? 'image.png',
          'path': pickedPath,
          'bytes': pickedBytes,
          'sizeBytes': pickedBytes!.length,
          'position': 'Top Left',
          'normX': 0.08,
          'normY': 0.08,
          'width': 110.0,
          'height': 80.0,
          'opacity': 1.0,
          'rotation': 0.0,
          'pageNumber': _imgPreviewPage,
          'applyToAllPages': _imgPageMode == 'All Pages',
          'pageRange': (_imgPageMode == 'Custom Range' || _imgPageMode == 'Selected Pages')
              ? _imgPageCtrl.text.trim()
              : null,
          'isStamp': false,
        });
        _selectedImageIdx = _imageOverlays.length - 1;
      });
    } catch (_) {}
  }

  Future<void> _addStampOverlay(
    String label,
    Color color, {
    String fontFamily = 'Sans',
    double fontSize = 28.0,
  }) async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    const w = 260.0;
    const h = 90.0;
    final rrect = ui.RRect.fromRectAndRadius(
      const ui.Rect.fromLTWH(4, 4, w - 8, h - 8),
      const ui.Radius.circular(12),
    );
    final borderPaint = ui.Paint()
      ..color = color
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = 5.0;
    canvas.drawRRect(rrect, borderPaint);

    final resolvedFamily = fontFamily == 'Serif'
        ? 'serif'
        : (fontFamily == 'Mono' ? 'monospace' : null);
    final pb = ui.ParagraphBuilder(
      ui.ParagraphStyle(textAlign: ui.TextAlign.center, fontWeight: ui.FontWeight.w800),
    )
      ..pushStyle(ui.TextStyle(
        color: color,
        fontSize: fontSize.clamp(16.0, 36.0),
        fontFamily: resolvedFamily,
        fontWeight: ui.FontWeight.w800,
      ))
      ..addText(label);
    final paragraph = pb.build()..layout(const ui.ParagraphConstraints(width: w - 16));
    canvas.drawParagraph(paragraph, ui.Offset(8, (h - paragraph.height) / 2));

    final picture = recorder.endRecording();
    final image = await picture.toImage(w.toInt(), h.toInt());
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null || !mounted) return;
    final pngBytes = byteData.buffer.asUint8List();

    _pushImgUndo();
    setState(() {
      _imageOverlays.add({
        'id': 'stamp_${DateTime.now().millisecondsSinceEpoch}',
        'name': '${label.toLowerCase().replaceAll(' ', '_')}_stamp.png',
        'bytes': pngBytes,
        'sizeBytes': pngBytes.length,
        'position': 'Top Right',
        'normX': 0.54,
        'normY': 0.08,
        'width': 130.0,
        'height': 46.0,
        'opacity': 0.9,
        'rotation': -12.0,
        'pageNumber': _imgPreviewPage,
        'applyToAllPages': _imgPageMode == 'All Pages',
        'pageRange': (_imgPageMode == 'Custom Range' || _imgPageMode == 'Selected Pages')
            ? _imgPageCtrl.text.trim()
            : null,
        'isStamp': true,
      });
      _selectedImageIdx = _imageOverlays.length - 1;
    });
  }

  Future<void> _showCustomStampDialog() async {
    final textCtrl = TextEditingController(text: 'APPROVED');
    String fontFam = 'Sans';
    double fSize = 26.0;
    int colVal = 0xFF0E8A44;
    const palette = [0xFF0E8A44, 0xFFDC2626, 0xFF1D4ED8, 0xFFD97706, 0xFF7C3AED, 0xFF0F172A];

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Custom Text Stamp', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: textCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Stamp Text',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  children: ['Sans', 'Serif', 'Mono'].map((f) {
                    return ChoiceChip(
                      label: Text(f, style: const TextStyle(fontSize: 11.5)),
                      selected: fontFam == f,
                      onSelected: (_) => setDlg(() => fontFam = f),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text('Size ${fSize.round()}', style: const TextStyle(fontSize: 11.5)),
                    Expanded(
                      child: Slider(
                        value: fSize,
                        min: 16,
                        max: 36,
                        onChanged: (v) => setDlg(() => fSize = v),
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  children: palette.map((c) {
                    return GestureDetector(
                      onTap: () => setDlg(() => colVal = c),
                      child: Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: Color(c),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: colVal == c ? Colors.black : Colors.grey.shade300,
                            width: colVal == c ? 2.5 : 1,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: ElevatedButton.styleFrom(backgroundColor: AiAgentTheme.primaryGreen, foregroundColor: Colors.white),
              child: const Text('Add Stamp'),
            ),
          ],
        ),
      ),
    );
    final label = textCtrl.text.trim();
    textCtrl.dispose();
    if (confirmed == true && label.isNotEmpty) {
      await _addStampOverlay(label, Color(colVal), fontFamily: fontFam, fontSize: fSize);
    }
  }

  Widget _buildAddImagesEditor(bool isDark) {
    final hasSelection =
        _selectedImageIdx >= 0 && _selectedImageIdx < _imageOverlays.length;
    final selected = hasSelection ? _imageOverlays[_selectedImageIdx] : null;
    if (_imgPreviewPng == null && _pdfBytes != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _imgPreviewPng == null) _loadImgPreviewPage(_imgPreviewPage);
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: () => _pickImageForOverlay(fromGallery: false),
              icon: Icon(Icons.add_photo_alternate_outlined,
                  size: 16, color: AiAgentTheme.primaryActionGreen(context)),
              label: const Text('Device File', style: TextStyle(fontSize: 12)),
            ),
            OutlinedButton.icon(
              onPressed: () => _pickImageForOverlay(fromGallery: true),
              icon: Icon(Icons.photo_library_outlined,
                  size: 16, color: AiAgentTheme.primaryActionGreen(context)),
              label: const Text('Gallery', style: TextStyle(fontSize: 12)),
            ),
            OutlinedButton.icon(
              onPressed: _pickImageFromLocalVault,
              icon: Icon(Icons.folder_outlined,
                  size: 16, color: AiAgentTheme.primaryActionGreen(context)),
              label: const Text('Vault', style: TextStyle(fontSize: 12)),
            ),
            PopupMenuButton<String>(
              onSelected: (stamp) {
                if (stamp == 'CUSTOM') {
                  _showCustomStampDialog();
                  return;
                }
                final color = stamp == 'APPROVED' || stamp == 'COMPLETED'
                    ? const Color(0xFF0E8A44)
                    : (stamp == 'CONFIDENTIAL'
                        ? const Color(0xFFDC2626)
                        : (stamp == 'REVIEWED'
                            ? const Color(0xFF1D4ED8)
                            : const Color(0xFFD97706)));
                _addStampOverlay(stamp, color);
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'APPROVED', child: Text('APPROVED Stamp')),
                PopupMenuItem(value: 'DRAFT', child: Text('DRAFT Stamp')),
                PopupMenuItem(value: 'REVIEWED', child: Text('REVIEWED Stamp')),
                PopupMenuItem(value: 'COMPLETED', child: Text('COMPLETED Stamp')),
                PopupMenuItem(value: 'CONFIDENTIAL', child: Text('CONFIDENTIAL Stamp')),
                PopupMenuItem(value: 'CUSTOM', child: Text('Custom Text Stamp...')),
              ],
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: isDark ? AiAgentTheme.chipBgDark : AiAgentTheme.chipBgLight,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AiAgentTheme.primaryActionGreen(context)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.approval_outlined,
                        size: 16, color: AiAgentTheme.primaryActionGreen(context)),
                    const SizedBox(width: 6),
                    Text(
                      'Add Stamp',
                      style: AiAgentTheme.cleanText(
                        context,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AiAgentTheme.primaryActionGreen(context),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.undo_rounded, size: 18),
              tooltip: 'Undo',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              onPressed: _imgUndoStack.isNotEmpty ? _undoImg : null,
            ),
            IconButton(
              icon: const Icon(Icons.redo_rounded, size: 18),
              tooltip: 'Redo',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              onPressed: _imgRedoStack.isNotEmpty ? _redoImg : null,
            ),
          ],
        ),
        if (_imageOverlays.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: List.generate(_imageOverlays.length, (i) {
              final item = _imageOverlays[i];
              final isSel = i == _selectedImageIdx;
              final bytes = item['bytes'] as Uint8List?;
              return InputChip(
                selected: isSel,
                selectedColor: AiAgentTheme.chipBgLight,
                avatar: bytes != null
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: Image.memory(bytes, width: 20, height: 20, fit: BoxFit.cover),
                      )
                    : const Icon(Icons.image_outlined, size: 16),
                label: Text(
                  '${item['name']} (${FileUtils.formatBytes((item['sizeBytes'] as int?) ?? 0)})',
                  style: const TextStyle(fontSize: 11),
                ),
                onPressed: () => setState(() => _selectedImageIdx = i),
                onDeleted: () {
                  _pushImgUndo();
                  setState(() {
                    _imageOverlays.removeAt(i);
                    if (_selectedImageIdx >= _imageOverlays.length) {
                      _selectedImageIdx = _imageOverlays.length - 1;
                    }
                  });
                },
              );
            }),
          ),
        ],
        if (_pageCount > 1) ...[
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                icon: const Icon(Icons.chevron_left_rounded, size: 20),
                onPressed: _imgPreviewPage > 1
                    ? () => _loadImgPreviewPage(_imgPreviewPage - 1)
                    : null,
              ),
              Text(
                'Page $_imgPreviewPage / $_pageCount',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
              IconButton(
                icon: const Icon(Icons.chevron_right_rounded, size: 20),
                onPressed: _imgPreviewPage < _pageCount
                    ? () => _loadImgPreviewPage(_imgPreviewPage + 1)
                    : null,
              ),
            ],
          ),
        ],
        const SizedBox(height: 6),
        // Interactive PDF Page Preview with Smooth Drag Placement
        LayoutBuilder(
          builder: (context, constraints) {
            final boxW = constraints.maxWidth.clamp(180.0, 320.0);
            final boxH = boxW * 1.25;
            return Center(
              child: Container(
                width: boxW,
                height: boxH,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AiAgentTheme.border(context)),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Stack(
                    children: [
                      if (_imgPreviewPng != null)
                        Positioned.fill(
                          child: RepaintBoundary(
                            child: Image.memory(_imgPreviewPng!, fit: BoxFit.contain, gaplessPlayback: true),
                          ),
                        )
                      else
                        Center(
                          child: Text(
                            'Page $_imgPreviewPage Preview\n(Drag overlays to position)',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                          ),
                        ),
                      for (int i = 0; i < _imageOverlays.length; i++)
                        ValueListenableBuilder<({int idx, double nx, double ny})?>(
                          valueListenable: _imgDragNotifier,
                          builder: (ctx, drag, child) {
                            final active = drag != null && drag.idx == i;
                            final nx = active ? drag.nx : ((_imageOverlays[i]['normX'] as double?) ?? 0.08);
                            final ny = active ? drag.ny : ((_imageOverlays[i]['normY'] as double?) ?? 0.08);
                            return Positioned(
                              left: nx * boxW,
                              top: ny * boxH,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => setState(() => _selectedImageIdx = i),
                                onPanStart: (_) {
                                  _pushImgUndo();
                                  _imgDragNotifier.value = (
                                    idx: i,
                                    nx: (_imageOverlays[i]['normX'] as double?) ?? 0.08,
                                    ny: (_imageOverlays[i]['normY'] as double?) ?? 0.08,
                                  );
                                },
                                onPanUpdate: (d) {
                                  final cur = _imgDragNotifier.value;
                                  final curX = (cur != null && cur.idx == i)
                                      ? cur.nx
                                      : ((_imageOverlays[i]['normX'] as double?) ?? 0.08);
                                  final curY = (cur != null && cur.idx == i)
                                      ? cur.ny
                                      : ((_imageOverlays[i]['normY'] as double?) ?? 0.08);
                                  _imgDragNotifier.value = (
                                    idx: i,
                                    nx: (curX + d.delta.dx / boxW).clamp(0.0, 0.85),
                                    ny: (curY + d.delta.dy / boxH).clamp(0.0, 0.85),
                                  );
                                },
                                onPanEnd: (_) {
                                  final cur = _imgDragNotifier.value;
                                  _imgDragNotifier.value = null;
                                  if (cur != null && cur.idx == i) {
                                    setState(() {
                                      _selectedImageIdx = i;
                                      _imageOverlays[i]['normX'] = cur.nx;
                                      _imageOverlays[i]['normY'] = cur.ny;
                                      _imageOverlays[i]['position'] = 'Custom';
                                    });
                                  }
                                },
                                onPanCancel: () => _imgDragNotifier.value = null,
                                child: child!,
                              ),
                            );
                          },
                          child: RepaintBoundary(
                            child: Opacity(
                              opacity: (_imageOverlays[i]['opacity'] as double?) ?? 1.0,
                              child: Transform.rotate(
                                angle: (((_imageOverlays[i]['rotation'] as double?) ?? 0.0) *
                                    math.pi /
                                    180.0),
                                child: Container(
                                  width: (((_imageOverlays[i]['width'] as double?) ?? 110.0) /
                                          595.0 *
                                          boxW)
                                      .clamp(28.0, boxW * 0.7),
                                  height: (((_imageOverlays[i]['height'] as double?) ?? 80.0) /
                                          842.0 *
                                          boxH)
                                      .clamp(22.0, boxH * 0.7),
                                  decoration: BoxDecoration(
                                    border: Border.all(
                                      color: i == _selectedImageIdx
                                          ? AiAgentTheme.primaryActionGreen(context)
                                          : Colors.transparent,
                                      width: 1.5,
                                    ),
                                  ),
                                  child: _imageOverlays[i]['bytes'] != null
                                      ? Image.memory(
                                          _imageOverlays[i]['bytes'] as Uint8List,
                                          fit: BoxFit.contain,
                                        )
                                      : const SizedBox.shrink(),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
        if (selected != null) ...[
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: const [
              'Top Left',
              'Top Right',
              'Center',
              'Bottom Left',
              'Bottom Right',
              'Custom',
            ].contains(selected['position'])
                ? selected['position'] as String
                : 'Top Left',
            decoration: const InputDecoration(
              labelText: 'Position',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            items: const [
              'Top Left',
              'Top Right',
              'Center',
              'Bottom Left',
              'Bottom Right',
              'Custom',
            ]
                .map((p) => DropdownMenuItem(value: p, child: Text(p, style: const TextStyle(fontSize: 12))))
                .toList(),
            onChanged: (v) {
              if (v == null) return;
              setState(() {
                selected['position'] = v;
                switch (v) {
                  case 'Top Right':
                    selected['normX'] = 0.65;
                    selected['normY'] = 0.06;
                    break;
                  case 'Center':
                    selected['normX'] = 0.38;
                    selected['normY'] = 0.42;
                    break;
                  case 'Bottom Left':
                    selected['normX'] = 0.06;
                    selected['normY'] = 0.78;
                    break;
                  case 'Bottom Right':
                    selected['normX'] = 0.65;
                    selected['normY'] = 0.78;
                    break;
                  case 'Top Left':
                    selected['normX'] = 0.06;
                    selected['normY'] = 0.06;
                    break;
                }
              });
            },
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              const Text('Width', style: TextStyle(fontSize: 11)),
              Expanded(
                child: Slider(
                  value: ((selected['width'] as double?) ?? 110.0).clamp(40.0, 300.0),
                  min: 40,
                  max: 300,
                  activeColor: AiAgentTheme.primaryActionGreen(context),
                  onChanged: (v) => setState(() => selected['width'] = v),
                ),
              ),
              const Text('Opacity', style: TextStyle(fontSize: 11)),
              Expanded(
                child: Slider(
                  value: ((selected['opacity'] as double?) ?? 1.0).clamp(0.1, 1.0),
                  min: 0.1,
                  max: 1.0,
                  activeColor: AiAgentTheme.primaryActionGreen(context),
                  onChanged: (v) => setState(() => selected['opacity'] = v),
                ),
              ),
            ],
          ),
          Row(
            children: [
              const Text('Height', style: TextStyle(fontSize: 11)),
              Expanded(
                child: Slider(
                  value: ((selected['height'] as double?) ?? 80.0).clamp(30.0, 260.0),
                  min: 30,
                  max: 260,
                  activeColor: AiAgentTheme.primaryActionGreen(context),
                  onChanged: (v) => setState(() => selected['height'] = v),
                ),
              ),
              const Text('Rotate', style: TextStyle(fontSize: 11)),
              Expanded(
                child: Slider(
                  value: ((selected['rotation'] as double?) ?? 0.0).clamp(-180.0, 180.0),
                  min: -180,
                  max: 180,
                  activeColor: AiAgentTheme.primaryActionGreen(context),
                  onChanged: (v) => setState(() => selected['rotation'] = v),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          children: ['Current Page', 'All Pages', 'Selected Pages', 'Custom Range'].map((mode) {
            return ChoiceChip(
              label: Text(mode, style: const TextStyle(fontSize: 11)),
              selected: _imgPageMode == mode,
              selectedColor: AiAgentTheme.chipBgLight,
              onSelected: (_) => setState(() {
                _imgPageMode = mode;
                for (final o in _imageOverlays) {
                  o['applyToAllPages'] = mode == 'All Pages';
                  o['pageRange'] = (mode == 'Custom Range' || mode == 'Selected Pages')
                      ? _imgPageCtrl.text.trim()
                      : null;
                }
              }),
            );
          }).toList(),
        ),
        if (_imgPageMode == 'Custom Range' || _imgPageMode == 'Selected Pages') ...[
          const SizedBox(height: 6),
          TextField(
            controller: _imgPageCtrl,
            decoration: const InputDecoration(
              labelText: 'Pages (e.g. 1-3, 5)',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            onChanged: (v) {
              for (final o in _imageOverlays) {
                o['pageRange'] = v.trim();
              }
            },
          ),
        ],
      ],
    );
  }

  void _pushShapeUndo() {
    _shapeUndoStack.add(_shapeItems.map((e) => Map<String, dynamic>.from(e)).toList());
    _shapeRedoStack.clear();
  }

  void _addShapeToCanvas() {
    _pushShapeUndo();
    final isSquareOrCircle = _activeShapeType == ShapeType.square || _activeShapeType == ShapeType.circle;
    final effectiveW = _shapeWidth;
    final effectiveH = isSquareOrCircle ? _shapeWidth : _shapeHeight;
    setState(() {
      _shapeItems.add({
        'id': 'shape_${DateTime.now().millisecondsSinceEpoch}',
        'type': _activeShapeType.name,
        'normX': 0.18 + (_shapeItems.length % 4) * 0.06,
        'normY': 0.18 + (_shapeItems.length % 4) * 0.06,
        'width': effectiveW,
        'height': effectiveH,
        'normW': (effectiveW / _shapePageSize.width).clamp(0.05, 0.9),
        'normH': (effectiveH / _shapePageSize.height).clamp(0.04, 0.9),
        'strokeColor': _shapeColorVal,
        'fillColor': _shapeFillColorVal,
        'fillMode': _shapeFillEnabled ? 'lightTint' : 'transparent',
        'strokeWidth': _shapeStrokeWidth,
        'opacity': _shapeOpacity,
        'rotation': _shapeRotation,
        'pageNumber': _shapePreviewPage,
        'applyToAllPages': _shapePageMode == 'All Pages',
        'pageRange': _shapePageMode == 'Custom Range' ? _shapePageCtrl.text.trim() : null,
      });
      _selectedShapeIdx = _shapeItems.length - 1;
    });
  }

  Widget _buildAddShapesEditor(bool isDark) {
    if (_shapePreviewPng == null && _pdfBytes != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _shapePreviewPng == null) _loadShapePreviewPage(_shapePreviewPage);
      });
    }

    const palette = [
      0xFF0E8A44,
      0xFF2563EB,
      0xFFDC2626,
      0xFFD97706,
      0xFF7C3AED,
      0xFF111827,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Select Shape',
          style: AiAgentTheme.cleanText(context, fontSize: 12.5, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: ShapeType.values.map((t) {
            final isSel = _activeShapeType == t;
            return ChoiceChip(
              avatar: Icon(t.icon, size: 15, color: AiAgentTheme.primaryActionGreen(context)),
              label: Text(t.label, style: const TextStyle(fontSize: 11)),
              selected: isSel,
              selectedColor: AiAgentTheme.chipBgLight,
              onSelected: (_) => setState(() => _activeShapeType = t),
            );
          }).toList(),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            const Text('Color:', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
            const SizedBox(width: 6),
            Expanded(
              child: Wrap(
                spacing: 6,
                children: palette.map((c) {
                  return GestureDetector(
                    onTap: () => setState(() {
                      _shapeColorVal = c;
                      if (_selectedShapeIdx >= 0 && _selectedShapeIdx < _shapeItems.length) {
                        _shapeItems[_selectedShapeIdx]['strokeColor'] = c;
                      }
                    }),
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: Color(c),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _shapeColorVal == c ? Colors.black : Colors.white,
                          width: _shapeColorVal == c ? 2.5 : 1,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
            const Text('Fill', style: TextStyle(fontSize: 11.5)),
            Switch(
              value: _shapeFillEnabled,
              activeThumbColor: AiAgentTheme.primaryActionGreen(context),
              onChanged: (v) => setState(() {
                _shapeFillEnabled = v;
                if (_selectedShapeIdx >= 0 && _selectedShapeIdx < _shapeItems.length) {
                  _shapeItems[_selectedShapeIdx]['fillMode'] =
                      v ? 'lightTint' : 'transparent';
                }
              }),
            ),
          ],
        ),
        if (_shapeFillEnabled) ...[
          const SizedBox(height: 4),
          Row(
            children: [
              const Text('Fill Color:', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
              const SizedBox(width: 6),
              Expanded(
                child: Wrap(
                  spacing: 6,
                  children: const [
                    0xFFDCF4E3,
                    0xFFDBEAFE,
                    0xFFFEE2E2,
                    0xFFFEF3C7,
                    0xFFEDE9FE,
                    0xFFE5E7EB,
                  ].map((fc) {
                    return GestureDetector(
                      onTap: () => setState(() {
                        _shapeFillColorVal = fc;
                        if (_selectedShapeIdx >= 0 && _selectedShapeIdx < _shapeItems.length) {
                          _shapeItems[_selectedShapeIdx]['fillColor'] = fc;
                        }
                      }),
                      child: Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          color: Color(fc),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _shapeFillColorVal == fc ? Colors.black : Colors.grey.shade400,
                            width: _shapeFillColorVal == fc ? 2 : 1,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ],
        Row(
          children: [
            const Text('Border', style: TextStyle(fontSize: 11)),
            Expanded(
              child: Slider(
                value: _shapeStrokeWidth,
                min: 1,
                max: 8,
                divisions: 7,
                label: '${_shapeStrokeWidth.round()} px',
                activeColor: AiAgentTheme.primaryActionGreen(context),
                onChanged: (v) => setState(() {
                  _shapeStrokeWidth = v;
                  if (_selectedShapeIdx >= 0 && _selectedShapeIdx < _shapeItems.length) {
                    _shapeItems[_selectedShapeIdx]['strokeWidth'] = v;
                  }
                }),
              ),
            ),
            const Text('Size', style: TextStyle(fontSize: 11)),
            Expanded(
              child: Slider(
                value: _shapeWidth,
                min: 40,
                max: 260,
                activeColor: AiAgentTheme.primaryActionGreen(context),
                onChanged: (v) => setState(() {
                  _shapeWidth = v;
                  _shapeHeight = (v * 0.68).clamp(30.0, 220.0);
                  if (_selectedShapeIdx >= 0 && _selectedShapeIdx < _shapeItems.length) {
                    _shapeItems[_selectedShapeIdx]['width'] = _shapeWidth;
                    _shapeItems[_selectedShapeIdx]['height'] = _shapeHeight;
                  }
                }),
              ),
            ),
          ],
        ),
        Row(
          children: [
            const Text('Opacity', style: TextStyle(fontSize: 11)),
            Expanded(
              child: Slider(
                value: _shapeOpacity,
                min: 0.1,
                max: 1.0,
                activeColor: AiAgentTheme.primaryActionGreen(context),
                onChanged: (v) => setState(() {
                  _shapeOpacity = v;
                  if (_selectedShapeIdx >= 0 && _selectedShapeIdx < _shapeItems.length) {
                    _shapeItems[_selectedShapeIdx]['opacity'] = v;
                  }
                }),
              ),
            ),
            const Text('Rotate', style: TextStyle(fontSize: 11)),
            Expanded(
              child: Slider(
                value: _shapeRotation,
                min: -180,
                max: 180,
                activeColor: AiAgentTheme.primaryActionGreen(context),
                onChanged: (v) => setState(() {
                  _shapeRotation = v;
                  if (_selectedShapeIdx >= 0 && _selectedShapeIdx < _shapeItems.length) {
                    _shapeItems[_selectedShapeIdx]['rotation'] = v;
                  }
                }),
              ),
            ),
          ],
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            ElevatedButton.icon(
              onPressed: _addShapeToCanvas,
              style: ElevatedButton.styleFrom(
                backgroundColor: AiAgentTheme.primaryActionGreen(context),
                foregroundColor: Colors.white,
                minimumSize: Size.zero,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              ),
              icon: const Icon(Icons.add_rounded, size: 15),
              label: Text('Place ${_activeShapeType.label}', style: const TextStyle(fontSize: 11.5)),
            ),
            IconButton(
              tooltip: 'Undo',
              icon: const Icon(Icons.undo_rounded, size: 18),
              onPressed: _shapeUndoStack.isEmpty
                  ? null
                  : () => setState(() {
                        _shapeRedoStack.add(
                          _shapeItems.map((e) => Map<String, dynamic>.from(e)).toList(),
                        );
                        _shapeItems
                          ..clear()
                          ..addAll(_shapeUndoStack.removeLast());
                        _selectedShapeIdx = _shapeItems.length - 1;
                      }),
            ),
            IconButton(
              tooltip: 'Redo',
              icon: const Icon(Icons.redo_rounded, size: 18),
              onPressed: _shapeRedoStack.isEmpty
                  ? null
                  : () => setState(() {
                        _shapeUndoStack.add(
                          _shapeItems.map((e) => Map<String, dynamic>.from(e)).toList(),
                        );
                        _shapeItems
                          ..clear()
                          ..addAll(_shapeRedoStack.removeLast());
                        _selectedShapeIdx = _shapeItems.length - 1;
                      }),
            ),
            if (_selectedShapeIdx >= 0 && _selectedShapeIdx < _shapeItems.length)
              IconButton(
                tooltip: 'Delete Selected',
                icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Colors.redAccent),
                onPressed: () {
                  _pushShapeUndo();
                  setState(() {
                    _shapeItems.removeAt(_selectedShapeIdx);
                    _selectedShapeIdx = _shapeItems.length - 1;
                  });
                },
              ),
            if (_shapeItems.isNotEmpty)
              TextButton(
                onPressed: () {
                  _pushShapeUndo();
                  setState(() {
                    _shapeItems.clear();
                    _selectedShapeIdx = -1;
                  });
                },
                child: const Text('Clear', style: TextStyle(fontSize: 11.5, color: Colors.redAccent)),
              ),
          ],
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, constraints) {
            final boxW = constraints.maxWidth.clamp(180.0, 320.0);
            final aspect = (_shapePageSize.height / (_shapePageSize.width <= 0 ? 595.0 : _shapePageSize.width))
                .clamp(0.5, 2.0);
            final boxH = boxW * aspect;
            return Center(
              child: GestureDetector(
                onPanStart: _activeShapeType == ShapeType.freehand
                    ? (d) {
                        setState(() {
                          _activeFreehandStroke = [d.localPosition];
                        });
                      }
                    : null,
                onPanUpdate: _activeShapeType == ShapeType.freehand
                    ? (d) {
                        setState(() {
                          _activeFreehandStroke.add(Offset(
                            d.localPosition.dx.clamp(0.0, boxW),
                            d.localPosition.dy.clamp(0.0, boxH),
                          ));
                        });
                      }
                    : null,
                onPanEnd: _activeShapeType == ShapeType.freehand
                    ? (_) {
                        if (_activeFreehandStroke.length >= 2) {
                          double minX = boxW, minY = boxH, maxX = 0, maxY = 0;
                          for (final p in _activeFreehandStroke) {
                            if (p.dx < minX) minX = p.dx;
                            if (p.dy < minY) minY = p.dy;
                            if (p.dx > maxX) maxX = p.dx;
                            if (p.dy > maxY) maxY = p.dy;
                          }
                          final wPx = (maxX - minX).clamp(16.0, boxW);
                          final hPx = (maxY - minY).clamp(16.0, boxH);
                          final normPts = _activeFreehandStroke
                              .map((p) => {
                                    'x': ((p.dx - minX) / wPx).clamp(0.0, 1.0),
                                    'y': ((p.dy - minY) / hPx).clamp(0.0, 1.0),
                                  })
                              .toList();
                          _pushShapeUndo();
                          setState(() {
                            _shapeItems.add({
                              'id': 'shape_${DateTime.now().millisecondsSinceEpoch}',
                              'type': ShapeType.freehand.name,
                              'normX': (minX / boxW).clamp(0.0, 0.95),
                              'normY': (minY / boxH).clamp(0.0, 0.95),
                              'normW': (wPx / boxW).clamp(0.03, 1.0),
                              'normH': (hPx / boxH).clamp(0.03, 1.0),
                              'width': (wPx / boxW) * _shapePageSize.width,
                              'height': (hPx / boxH) * _shapePageSize.height,
                              'strokeColor': _shapeColorVal,
                              'fillColor': _shapeFillColorVal,
                              'fillMode': 'transparent',
                              'strokeWidth': _shapeStrokeWidth,
                              'opacity': _shapeOpacity,
                              'rotation': 0.0,
                              'pageNumber': _shapePreviewPage,
                              'applyToAllPages': _shapePageMode == 'All Pages',
                              'pageRange': _shapePageMode == 'Custom Range' ? _shapePageCtrl.text.trim() : null,
                              'freehandPoints': normPts,
                            });
                            _selectedShapeIdx = _shapeItems.length - 1;
                            _activeFreehandStroke = [];
                          });
                        } else {
                          setState(() => _activeFreehandStroke = []);
                        }
                      }
                    : null,
                child: Container(
                  width: boxW,
                  height: boxH,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AiAgentTheme.border(context)),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Stack(
                      children: [
                        if (_shapePreviewPng != null)
                          Positioned.fill(
                            child: Image.memory(_shapePreviewPng!, fit: BoxFit.fill),
                          )
                        else
                          Center(
                            child: Text(
                              'Page $_shapePreviewPage Preview\n(Tap Place Shape, drag to move)',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                            ),
                          ),
                        for (int i = 0; i < _shapeItems.length; i++)
                          if ((_shapeItems[i]['applyToAllPages'] == true) ||
                              ((_shapeItems[i]['pageNumber'] as int?) ?? 1) == _shapePreviewPage)
                            Builder(builder: (context) {
                              final item = _shapeItems[i];
                              final itemW = ((item['normW'] as double?) ??
                                      (((item['width'] as double?) ?? 120.0) / _shapePageSize.width)) *
                                  boxW;
                              final itemH = ((item['normH'] as double?) ??
                                      (((item['height'] as double?) ?? 80.0) / _shapePageSize.height)) *
                                  boxH;
                              final clampedW = itemW.clamp(20.0, boxW * 0.9);
                              final clampedH = itemH.clamp(18.0, boxH * 0.9);
                              return Positioned(
                                left: ((item['normX'] as double?) ?? 0.2) * boxW,
                                top: ((item['normY'] as double?) ?? 0.2) * boxH,
                                child: GestureDetector(
                                  onTap: () => setState(() => _selectedShapeIdx = i),
                                  onPanUpdate: (d) {
                                    setState(() {
                                      _selectedShapeIdx = i;
                                      final nx = (((item['normX'] as double?) ?? 0.2) +
                                              d.delta.dx / boxW)
                                          .clamp(0.0, (1.0 - clampedW / boxW).clamp(0.0, 0.95));
                                      final ny = (((item['normY'] as double?) ?? 0.2) +
                                              d.delta.dy / boxH)
                                          .clamp(0.0, (1.0 - clampedH / boxH).clamp(0.0, 0.95));
                                      item['normX'] = nx;
                                      item['normY'] = ny;
                                    });
                                  },
                                  child: Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      Opacity(
                                        opacity: ((item['opacity'] as double?) ?? 1.0).clamp(0.1, 1.0),
                                        child: Transform.rotate(
                                          angle: (((item['rotation'] as double?) ?? 0.0) *
                                              math.pi /
                                              180.0),
                                          child: CustomPaint(
                                            size: Size(clampedW, clampedH),
                                            painter: _ShapePreviewPainter(
                                              shape: item,
                                              isSelected: i == _selectedShapeIdx,
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (i == _selectedShapeIdx)
                                        Positioned(
                                          right: -8,
                                          bottom: -8,
                                          child: GestureDetector(
                                            onPanUpdate: (d) {
                                              setState(() {
                                                final newW = (clampedW + d.delta.dx).clamp(24.0, boxW * 0.9);
                                                final newH = (clampedH + d.delta.dy).clamp(20.0, boxH * 0.9);
                                                item['normW'] = newW / boxW;
                                                item['normH'] = newH / boxH;
                                                item['width'] = (newW / boxW) * _shapePageSize.width;
                                                item['height'] = (newH / boxH) * _shapePageSize.height;
                                              });
                                            },
                                            child: Container(
                                              width: 16,
                                              height: 16,
                                              decoration: BoxDecoration(
                                                color: AiAgentTheme.primaryActionGreen(context),
                                                shape: BoxShape.circle,
                                                border: Border.all(color: Colors.white, width: 1.5),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              );
                            }),
                        if (_activeFreehandStroke.length >= 2)
                          Positioned.fill(
                            child: IgnorePointer(
                              child: CustomPaint(
                                painter: _SignatureStrokePainter(
                                  strokes: [_activeFreehandStroke],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
        if (_pageCount > 1) ...[
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                icon: const Icon(Icons.chevron_left_rounded, size: 18),
                onPressed: _shapePreviewPage > 1
                    ? () {
                        final next = _shapePreviewPage - 1;
                        setState(() => _shapePreviewPage = next);
                        _loadShapePreviewPage(next);
                      }
                    : null,
              ),
              Text(
                'Page $_shapePreviewPage of $_pageCount',
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
              ),
              IconButton(
                icon: const Icon(Icons.chevron_right_rounded, size: 18),
                onPressed: _shapePreviewPage < _pageCount
                    ? () {
                        final next = _shapePreviewPage + 1;
                        setState(() => _shapePreviewPage = next);
                        _loadShapePreviewPage(next);
                      }
                    : null,
              ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          children: ['Current Page', 'All Pages', 'Custom Range'].map((mode) {
            return ChoiceChip(
              label: Text(mode, style: const TextStyle(fontSize: 11)),
              selected: _shapePageMode == mode,
              selectedColor: AiAgentTheme.chipBgLight,
              onSelected: (_) => setState(() {
                _shapePageMode = mode;
                for (final s in _shapeItems) {
                  s['applyToAllPages'] = mode == 'All Pages';
                  s['pageRange'] = mode == 'Custom Range' ? _shapePageCtrl.text.trim() : null;
                }
              }),
            );
          }).toList(),
        ),
        if (_shapePageMode == 'Custom Range') ...[
          const SizedBox(height: 6),
          TextField(
            controller: _shapePageCtrl,
            decoration: const InputDecoration(
              labelText: 'Pages (e.g. 1-3, 5)',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            onChanged: (v) {
              for (final s in _shapeItems) {
                s['pageRange'] = v.trim();
              }
            },
          ),
        ],
      ],
    );
  }

  Future<void> _submitDrawnSignature(Map<String, dynamic> params) async {
    try {
      // Compute tight bounding box across all strokes so drawn signatures are never clipped
      double minX = double.infinity, minY = double.infinity;
      double maxX = double.negativeInfinity, maxY = double.negativeInfinity;
      for (final stroke in _signStrokes) {
        for (final pt in stroke) {
          if (pt.dx < minX) minX = pt.dx;
          if (pt.dy < minY) minY = pt.dy;
          if (pt.dx > maxX) maxX = pt.dx;
          if (pt.dy > maxY) maxY = pt.dy;
        }
      }
      final double pad = (_signPenStrokeWidth * 2).clamp(8.0, 20.0);
      final double rawW = (minX.isFinite && maxX > minX) ? (maxX - minX + pad * 2) : 360.0;
      final double rawH = (minY.isFinite && maxY > minY) ? (maxY - minY + pad * 2) : 140.0;
      final double w = rawW.clamp(80.0, 720.0);
      final double h = rawH.clamp(48.0, 400.0);
      final double offsetX = minX.isFinite ? (pad - minX) : 0.0;
      final double offsetY = minY.isFinite ? (pad - minY) : 0.0;

      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder, Rect.fromLTWH(0, 0, w, h));
      final paint = Paint()
        ..color = Color(_signPenColorVal)
        ..strokeWidth = _signPenStrokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;

      for (final stroke in _signStrokes) {
        if (stroke.length < 2) {
          if (stroke.isNotEmpty) {
            final p = stroke.first.translate(offsetX, offsetY);
            canvas.drawCircle(p, _signPenStrokeWidth / 2, paint..style = PaintingStyle.fill);
            paint.style = PaintingStyle.stroke;
          }
          continue;
        }
        final first = stroke.first.translate(offsetX, offsetY);
        final path = Path()..moveTo(first.dx, first.dy);
        for (int i = 1; i < stroke.length; i++) {
          final p = stroke[i].translate(offsetX, offsetY);
          path.lineTo(p.dx, p.dy);
        }
        canvas.drawPath(path, paint);
      }

      final picture = recorder.endRecording();
      final image = await picture.toImage(w.round(), h.round());
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      picture.dispose();

      if (byteData != null) {
        final tempFile = File(
          '${Directory.systemTemp.path}${Platform.pathSeparator}vertex_sig_${DateTime.now().millisecondsSinceEpoch}.png',
        );
        await tempFile.writeAsBytes(byteData.buffer.asUint8List(), flush: true);
        _signImagePath = tempFile.path;
        params['signatureImagePath'] = tempFile.path;
      }
    } catch (_) {}

    params['confirmed'] = _signConfirmed;
    final totalP = _pageCount > 0 ? _pageCount : 1;
    if (_signPageScope == 'first') {
      params['pageNumber'] = 1;
      params['applyToAllPages'] = false;
    } else if (_signPageScope == 'last') {
      params['pageNumber'] = totalP;
      params['applyToAllPages'] = false;
    } else {
      params['pageNumber'] = _signPageNumber;
      params['applyToAllPages'] = _signPageScope == 'all';
      if (_signPageScope == 'selected') {
        params['pageRange'] = _signPagesRangeCtrl.text.trim();
      }
    }
    params['x'] = _signX;
    params['y'] = _signY;
    params['width'] = _signWidth;
    params['height'] = _signHeight;

    final orderedPaths = widget.filePaths.isNotEmpty
        ? List<String>.from(widget.filePaths)
        : [widget.filePath];
    widget.onConfirm(params, orderedPaths);
  }

  Widget _buildSignPdfEditor(bool isDark) {
    final hasFile = widget.filePath.isNotEmpty && File(widget.filePath).existsSync();
    final pageCount = _pageCount > 0 ? _pageCount : 1;

    Widget sigOverlayChild() {
      if (_signInputMode == 'draw') {
        if (_signStrokes.isEmpty) {
          return const Center(
            child: Text('Draw Signature', style: TextStyle(fontSize: 10, color: Color(0xFF111827))),
          );
        }
        return CustomPaint(
          painter: _SignatureStrokePainter(
            strokes: _signStrokes,
            scaleToFit: true,
            color: Color(_signPenColorVal),
            strokeWidth: _signPenStrokeWidth,
          ),
        );
      }
      if (_signInputMode == 'upload' && _signImagePath != null && File(_signImagePath!).existsSync()) {
        return Image.file(File(_signImagePath!), fit: BoxFit.contain);
      }
      final label = _signInitialsCtrl.text.trim().isEmpty
          ? 'Your Signature'
          : _signInitialsCtrl.text.trim();
      return Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            style: TextStyle(
              fontSize: _signTypedFontSize,
              fontStyle: _signTypedFontStyle == 'modern' ? FontStyle.normal : FontStyle.italic,
              fontFamily: _signTypedFontStyle == 'serif' ? 'serif' : null,
              fontWeight: FontWeight.w600,
              color: Color(_signPenColorVal),
            ),
          ),
        ),
      );
    }

    const signPalette = [0xFF111827, 0xFF0E8A44, 0xFF1D4ED8, 0xFF7C3AED, 0xFFB91C1C];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF111F17) : const Color(0xFFECFDF5),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AiAgentTheme.primaryGreen.withValues(alpha: 0.35)),
          ),
          child: const Text(
            'Visual Electronic Signature — embeds a visible signature on the PDF (not a PKCS#12 cryptographic certificate).',
            style: TextStyle(fontSize: 10.5, fontStyle: FontStyle.italic),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          children: [
            ChoiceChip(
              label: const Text('Draw', style: TextStyle(fontSize: 11.5)),
              selected: _signInputMode == 'draw',
              onSelected: (_) => setState(() => _signInputMode = 'draw'),
            ),
            ChoiceChip(
              label: const Text('Type', style: TextStyle(fontSize: 11.5)),
              selected: _signInputMode == 'type',
              onSelected: (_) => setState(() => _signInputMode = 'type'),
            ),
            ChoiceChip(
              label: const Text('Upload', style: TextStyle(fontSize: 11.5)),
              selected: _signInputMode == 'upload',
              onSelected: (_) => setState(() => _signInputMode = 'upload'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_signInputMode == 'draw') ...[
          Row(
            children: [
              const Text('Pen:', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
              const SizedBox(width: 6),
              for (final c in signPalette)
                GestureDetector(
                  onTap: () => setState(() => _signPenColorVal = c),
                  child: Container(
                    margin: const EdgeInsets.only(right: 6),
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: Color(c),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _signPenColorVal == c ? AiAgentTheme.primaryGreen : Colors.grey.shade400,
                        width: _signPenColorVal == c ? 2.5 : 1,
                      ),
                    ),
                  ),
                ),
              Expanded(
                child: Slider(
                  value: _signPenStrokeWidth,
                  min: 1.5,
                  max: 6.5,
                  divisions: 5,
                  label: '${_signPenStrokeWidth.toStringAsFixed(1)}px',
                  activeColor: AiAgentTheme.primaryActionGreen(context),
                  onChanged: (v) => setState(() => _signPenStrokeWidth = v),
                ),
              ),
            ],
          ),
          Container(
            height: 150,
            width: double.infinity,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFCBD5E1)),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: GestureDetector(
                onPanStart: (d) => setState(() {
                  _signRedoStrokes.clear();
                  _signCurrentStroke = [d.localPosition];
                  _signStrokes.add(_signCurrentStroke);
                }),
                onPanUpdate: (d) => setState(() {
                  _signCurrentStroke.add(d.localPosition);
                }),
                onPanEnd: (_) => setState(() => _signCurrentStroke = []),
                child: CustomPaint(
                  painter: _SignatureStrokePainter(
                    strokes: _signStrokes,
                    color: Color(_signPenColorVal),
                    strokeWidth: _signPenStrokeWidth,
                  ),
                  child: _signStrokes.isEmpty
                      ? const Center(
                          child: Text(
                            'Draw your signature here',
                            style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                          ),
                        )
                      : null,
                ),
              ),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              IconButton(
                tooltip: 'Undo',
                icon: const Icon(Icons.undo_rounded, size: 18),
                onPressed: _signStrokes.isEmpty
                    ? null
                    : () => setState(() => _signRedoStrokes.add(_signStrokes.removeLast())),
              ),
              IconButton(
                tooltip: 'Redo',
                icon: const Icon(Icons.redo_rounded, size: 18),
                onPressed: _signRedoStrokes.isEmpty
                    ? null
                    : () => setState(() => _signStrokes.add(_signRedoStrokes.removeLast())),
              ),
              TextButton.icon(
                onPressed: () => setState(() {
                  _signStrokes.clear();
                  _signRedoStrokes.clear();
                  _signImagePath = null;
                }),
                icon: const Icon(Icons.clear_rounded, size: 14),
                label: const Text('Clear', style: TextStyle(fontSize: 11.5)),
              ),
            ],
          ),
        ] else if (_signInputMode == 'type') ...[
          TextField(
            controller: _signInitialsCtrl,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Typed Signature / Full Name',
              isDense: true,
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            children: [
              ChoiceChip(
                label: const Text('Cursive', style: TextStyle(fontSize: 11)),
                selected: _signTypedFontStyle == 'cursive',
                onSelected: (_) => setState(() => _signTypedFontStyle = 'cursive'),
              ),
              ChoiceChip(
                label: const Text('Serif', style: TextStyle(fontSize: 11)),
                selected: _signTypedFontStyle == 'serif',
                onSelected: (_) => setState(() => _signTypedFontStyle = 'serif'),
              ),
              ChoiceChip(
                label: const Text('Modern', style: TextStyle(fontSize: 11)),
                selected: _signTypedFontStyle == 'modern',
                onSelected: (_) => setState(() => _signTypedFontStyle = 'modern'),
              ),
            ],
          ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 4,
            children: [
              const Text('Color:', style: TextStyle(fontSize: 11)),
              for (final c in signPalette)
                GestureDetector(
                  onTap: () => setState(() => _signPenColorVal = c),
                  child: Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      color: Color(c),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _signPenColorVal == c ? AiAgentTheme.primaryGreen : Colors.grey.shade400,
                        width: _signPenColorVal == c ? 2.5 : 1,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          Row(
            children: [
              const Text('Size:', style: TextStyle(fontSize: 11)),
              Expanded(
                child: Slider(
                  value: _signTypedFontSize,
                  min: 14.0,
                  max: 34.0,
                  activeColor: AiAgentTheme.primaryActionGreen(context),
                  onChanged: (v) => setState(() => _signTypedFontSize = v),
                ),
              ),
              Text(
                '${_signTypedFontSize.round()}pt',
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          Container(
            height: 64,
            width: double.infinity,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFCBD5E1)),
            ),
            child: sigOverlayChild(),
          ),
        ] else ...[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                onPressed: () async {
                  final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
                  if (picked != null && mounted) {
                    setState(() => _signImagePath = picked.path);
                  }
                },
                icon: const Icon(Icons.photo_library_outlined, size: 16),
                label: const Text('Gallery', style: TextStyle(fontSize: 11.5)),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  final res = await FilePicker.pickFiles(
                    type: FileType.custom,
                    allowedExtensions: ['png', 'jpg', 'jpeg'],
                  );
                  if (res.isNotEmpty && res.first.path != null && mounted) {
                    setState(() => _signImagePath = res.first.path);
                  }
                },
                icon: const Icon(Icons.folder_open_rounded, size: 16),
                label: const Text('PNG / JPG File', style: TextStyle(fontSize: 11.5)),
              ),
            ],
          ),
          if (_signImagePath != null && File(_signImagePath!).existsSync()) ...[
            const SizedBox(height: 6),
            Container(
              height: 76,
              width: double.infinity,
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFCBD5E1)),
              ),
              child: Image.file(File(_signImagePath!), fit: BoxFit.contain),
            ),
          ],
        ],
        const SizedBox(height: 8),
        if (hasFile)
          InteractivePdfOverlayPreview(
            pdfFile: File(widget.filePath),
            currentPage: _signPageNumber.clamp(1, pageCount),
            totalPages: pageCount,
            elementX: _signX,
            elementY: _signY,
            elementWidth: _signWidth,
            elementHeight: _signHeight,
            overlayChild: sigOverlayChild(),
            label: 'Signature Preview',
            onPageChanged: (p) => setState(() => _signPageNumber = p),
            onElementChanged: (rect) => setState(() {
              _signX = rect.left;
              _signY = rect.top;
              _signWidth = rect.width;
              _signHeight = rect.height;
            }),
          ),
        const SizedBox(height: 8),
        const Text('Apply to pages:', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            ChoiceChip(
              label: Text('Current Page ($_signPageNumber)', style: const TextStyle(fontSize: 11)),
              selected: _signPageScope == 'current',
              onSelected: (_) => setState(() => _signPageScope = 'current'),
            ),
            ChoiceChip(
              label: const Text('First Page', style: const TextStyle(fontSize: 11)),
              selected: _signPageScope == 'first',
              onSelected: (_) => setState(() {
                _signPageScope = 'first';
                _signPageNumber = 1;
              }),
            ),
            ChoiceChip(
              label: Text('Last Page ($pageCount)', style: const TextStyle(fontSize: 11)),
              selected: _signPageScope == 'last',
              onSelected: (_) => setState(() {
                _signPageScope = 'last';
                _signPageNumber = pageCount;
              }),
            ),
            ChoiceChip(
              label: const Text('Selected Pages', style: TextStyle(fontSize: 11)),
              selected: _signPageScope == 'selected',
              onSelected: (_) => setState(() => _signPageScope = 'selected'),
            ),
            ChoiceChip(
              label: Text('All Pages ($pageCount)', style: const TextStyle(fontSize: 11)),
              selected: _signPageScope == 'all',
              onSelected: (_) => setState(() => _signPageScope = 'all'),
            ),
          ],
        ),
        if (_signPageScope == 'selected') ...[
          const SizedBox(height: 6),
          TextField(
            controller: _signPagesRangeCtrl,
            decoration: InputDecoration(
              labelText: 'Pages (e.g. 1, 3-5 of $pageCount)',
              isDense: true,
              border: const OutlineInputBorder(),
            ),
          ),
        ],
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: _signConfirmed,
          onChanged: (v) => setState(() => _signConfirmed = v == true),
          title: Text(
            _signPageScope == 'all'
                ? 'I confirm applying my authorized electronic signature to ALL $pageCount pages.'
                : 'I confirm placing this visual electronic signature on the PDF.',
            style: const TextStyle(fontSize: 11.5),
          ),
        ),
      ],
    );
  }
}

class _ShapePreviewPainter extends CustomPainter {
  final Map<String, dynamic> shape;
  final bool isSelected;

  _ShapePreviewPainter({required this.shape, required this.isSelected});

  @override
  void paint(Canvas canvas, Size size) {
    final strokeColor = Color((shape['strokeColor'] as int?) ?? 0xFF0E8A44);
    final fillColorVal = shape['fillColor'] as int?;
    final fillColor = fillColorVal != null ? Color(fillColorVal) : strokeColor;
    final fillEnabled = shape['fillMode'] != 'transparent';
    final strokePaint = Paint()
      ..color = strokeColor
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = ((shape['strokeWidth'] as double?) ?? 2.0).clamp(1.0, 6.0);
    final fillPaint = Paint()
      ..color = fillColor.withValues(alpha: 0.25)
      ..style = PaintingStyle.fill;

    final rect = Offset.zero & size;
    final type = shape['type']?.toString() ?? 'rectangle';
    switch (type) {
      case 'square':
        final side = math.min(size.width, size.height);
        final sqRect = Rect.fromCenter(
          center: Offset(size.width / 2, size.height / 2),
          width: side,
          height: side,
        );
        if (fillEnabled) canvas.drawRect(sqRect, fillPaint);
        canvas.drawRect(sqRect, strokePaint);
        break;
      case 'freehand':
        final pts = shape['freehandPoints'];
        if (pts is List && pts.length >= 2) {
          final fp = Path();
          for (int k = 0; k < pts.length; k++) {
            final m = pts[k] as Map;
            final px = ((m['x'] as num?)?.toDouble() ?? 0.0) * size.width;
            final py = ((m['y'] as num?)?.toDouble() ?? 0.0) * size.height;
            if (k == 0) {
              fp.moveTo(px, py);
            } else {
              fp.lineTo(px, py);
            }
          }
          canvas.drawPath(fp, strokePaint);
        }
        break;
      case 'circle':
        final d = math.min(size.width, size.height);
        final cRect = Rect.fromCenter(
          center: Offset(size.width / 2, size.height / 2),
          width: d,
          height: d,
        );
        if (fillEnabled) canvas.drawOval(cRect, fillPaint);
        canvas.drawOval(cRect, strokePaint);
        break;
      case 'oval':
        if (fillEnabled) canvas.drawOval(rect, fillPaint);
        canvas.drawOval(rect, strokePaint);
        break;
      case 'line':
        canvas.drawLine(Offset.zero, Offset(size.width, size.height), strokePaint);
        break;
      case 'arrow':
        final start = Offset(0, size.height / 2);
        final end = Offset(size.width, size.height / 2);
        canvas.drawLine(start, end, strokePaint);
        final path = Path()
          ..moveTo(end.dx, end.dy)
          ..lineTo(end.dx - 8, end.dy - 5)
          ..lineTo(end.dx - 8, end.dy + 5)
          ..close();
        canvas.drawPath(path, Paint()..color = strokeColor);
        break;
      case 'triangle':
        final tri = Path()
          ..moveTo(size.width / 2, 0)
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close();
        if (fillEnabled) canvas.drawPath(tri, fillPaint);
        canvas.drawPath(tri, strokePaint);
        break;
      case 'polygon':
        final hex = Path();
        final cx = size.width / 2;
        final cy = size.height / 2;
        for (int i = 0; i < 6; i++) {
          final a = (math.pi / 3) * i - math.pi / 2;
          final pt = Offset(cx + cx * math.cos(a), cy + cy * math.sin(a));
          if (i == 0) {
            hex.moveTo(pt.dx, pt.dy);
          } else {
            hex.lineTo(pt.dx, pt.dy);
          }
        }
        hex.close();
        if (fillEnabled) canvas.drawPath(hex, fillPaint);
        canvas.drawPath(hex, strokePaint);
        break;
      default:
        if (fillEnabled) canvas.drawRect(rect, fillPaint);
        canvas.drawRect(rect, strokePaint);
    }

    if (isSelected) {
      canvas.drawRect(
        rect.inflate(2),
        Paint()
          ..color = const Color(0xFF0E8A44)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ShapePreviewPainter oldDelegate) => true;
}

class _SignatureStrokePainter extends CustomPainter {
  final List<List<Offset>> strokes;
  final bool scaleToFit;
  final Color color;
  final double strokeWidth;

  _SignatureStrokePainter({
    required this.strokes,
    this.scaleToFit = false,
    this.color = const Color(0xFF111827),
    this.strokeWidth = 3.0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = scaleToFit ? (strokeWidth * 0.7).clamp(1.5, 4.0) : strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    if (scaleToFit && strokes.isNotEmpty) {
      double minX = double.infinity, minY = double.infinity;
      double maxX = double.negativeInfinity, maxY = double.negativeInfinity;
      for (final stroke in strokes) {
        for (final pt in stroke) {
          if (pt.dx < minX) minX = pt.dx;
          if (pt.dy < minY) minY = pt.dy;
          if (pt.dx > maxX) maxX = pt.dx;
          if (pt.dy > maxY) maxY = pt.dy;
        }
      }
      final bw = (maxX - minX).clamp(24.0, 1000.0);
      final bh = (maxY - minY).clamp(24.0, 1000.0);
      final scale = math.min((size.width - 8) / bw, (size.height - 8) / bh);
      canvas.save();
      canvas.translate(
        (size.width - bw * scale) / 2 - minX * scale,
        (size.height - bh * scale) / 2 - minY * scale,
      );
      canvas.scale(scale, scale);
    }

    for (final stroke in strokes) {
      if (stroke.isEmpty) continue;
      if (stroke.length == 1) {
        canvas.drawCircle(stroke.first, 1.5, paint..style = PaintingStyle.fill);
        paint.style = PaintingStyle.stroke;
        continue;
      }
      final path = Path()..moveTo(stroke.first.dx, stroke.first.dy);
      for (int i = 1; i < stroke.length; i++) {
        path.lineTo(stroke[i].dx, stroke[i].dy);
      }
      canvas.drawPath(path, paint);
    }

    if (scaleToFit && strokes.isNotEmpty) {
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _SignatureStrokePainter oldDelegate) => true;
}
