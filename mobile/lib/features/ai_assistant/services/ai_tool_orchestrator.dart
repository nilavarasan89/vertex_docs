import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Rect, Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Color, Offset;
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:http/http.dart' as http;
import 'package:share_plus/share_plus.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import '../../../core/network/api_client.dart';
import '../../../core/storage/local_storage_service.dart';
import '../../../core/utils/docx_builder.dart';
import '../../../core/utils/file_utils.dart';
import '../../../core/utils/page_range_parser.dart';
import '../../pdf_intelligence/models/ai_question_model.dart';
import '../../pdf_intelligence/models/ai_summary_model.dart';
import '../../pdf_intelligence/models/ocr_models.dart';
import '../../pdf_intelligence/models/pdf_translation_model.dart';
import '../../pdf_intelligence/services/ai_intelligence_api_service.dart';
import '../../pdf_intelligence/services/ai_question_service.dart';
import '../../pdf_intelligence/services/intelligent_ocr_engine.dart';
import '../../pdf_intelligence/services/local_pdf_intelligence_service.dart';
import '../../pdf_intelligence/services/translation/pdf_translation_service.dart';
import '../../pdf_intelligence/services/translation/translation_provider.dart';
import '../../pdf_tools/models/compress_pdf_config.dart';
import '../../pdf_tools/models/pdf_annotation_model.dart';
import '../../pdf_tools/models/pdf_operation_models.dart';
import '../../pdf_tools/models/signature_request_models.dart';
import '../../pdf_tools/services/advanced_split_mix_engine.dart';
import '../../pdf_tools/services/compress_pdf_engine.dart';
import '../../pdf_tools/services/document_conversion_engine.dart';
import '../../pdf_tools/services/extraction_format_engine.dart';
import '../../pdf_tools/services/local_pdf_service.dart';
import '../../pdf_tools/services/metadata_structure_engine.dart';
import '../../pdf_tools/services/page_layout_engine.dart';
import '../../pdf_tools/services/pdf_annotator_engine.dart';
import '../../pdf_tools/services/pdf_conversion_api_service.dart';
import '../../pdf_tools/services/pdf_reader_service.dart';
import '../../pdf_tools/services/pdf_share_engine.dart';
import '../../pdf_tools/services/signature_request_service.dart';

/// Structured outcome of a verified, real tool execution.
class ToolExecutionResult {
  final bool success;
  final String toolId;
  final String toolName;
  final String? outputFilePath;
  final String? outputFileName;
  final int? outputFileSize;
  final int? originalFileSize;
  final double? reductionPercentage;
  final String? outputMimeType;
  final String completionMessage;
  final String? errorMessage;
  final bool targetMet;
  final String? targetExplanation;
  final int? requestedTargetSizeBytes;
  final List<Map<String, dynamic>>? generatedFiles;
  final String? textContent;
  final String? detectedSourceLanguage;
  final List<Map<String, dynamic>>? stepResults;
  final String? zipFilePath;
  final Map<String, dynamic>? extraData;

  const ToolExecutionResult({
    required this.success,
    required this.toolId,
    required this.toolName,
    this.outputFilePath,
    this.outputFileName,
    this.outputFileSize,
    this.originalFileSize,
    this.reductionPercentage,
    this.outputMimeType,
    required this.completionMessage,
    this.errorMessage,
    this.targetMet = true,
    this.targetExplanation,
    this.requestedTargetSizeBytes,
    this.generatedFiles,
    this.textContent,
    this.detectedSourceLanguage,
    this.stepResults,
    this.zipFilePath,
    this.extraData,
  });

  factory ToolExecutionResult.failure({
    required String toolId,
    required String toolName,
    required String errorMessage,
    Map<String, dynamic>? extraData,
  }) {
    return ToolExecutionResult(
      success: false,
      toolId: toolId,
      toolName: toolName,
      completionMessage: 'Operation could not be completed.',
      errorMessage: errorMessage,
      extraData: extraData,
    );
  }
}

/// Discovered tool call intent extracted from natural language.
class DiscoveredToolIntent {
  final String toolId;
  final String toolName;
  final String label;
  final String category;
  final Map<String, dynamic> params;
  final bool requiresFile;
  final String? targetFormat;
  final String acknowledgment;

  const DiscoveredToolIntent({
    required this.toolId,
    required this.toolName,
    required this.label,
    required this.category,
    this.params = const {},
    this.requiresFile = true,
    this.targetFormat,
    required this.acknowledgment,
  });
}

/// Orchestration Engine for all 74 Vertex Docs Tools.
///
/// Discovers intent from natural language instructions, asks for missing
/// parameters, sequences multi-step workflows, and executes the actual
/// production PDF processing engines on device or via backend API.
class AiToolOrchestrator {
  static const Set<String> _cloudAiToolIds = {
    'pdf_summarize',
    'ai_pdf_summarizer',
    'summarize_pdf',
    'ai-summarizer',
    'pdf_translate',
    'pdf_translator',
    'ai_question_generator',
  };

  /// Returns true only for tools that transmit document content to Cloud AI
  /// (e.g. summarization, translation). Local PDF tools return false.
  static bool isCloudAiTool(String toolId) {
    return _cloudAiToolIds.contains(toolId.trim().toLowerCase());
  }

  /// Detects natural language intentions across all 74 Vertex Docs tools.
  static DiscoveredToolIntent? detectIntent(String prompt) {
    final lower = prompt.toLowerCase().trim();

    // Guard: Informational, definitional, and 'how-to' questions must be answered
    // conversationally by VertexAI (Gemini), rather than intercepted as execution commands.
    final isExploratoryOrExplanation = lower.startsWith('explain') ||
        lower.startsWith('what is') ||
        lower.startsWith('what are') ||
        lower.startsWith('how do i') ||
        lower.startsWith('how can i') ||
        lower.startsWith('how does') ||
        lower.startsWith('how to') ||
        lower.startsWith('tell me about') ||
        lower.startsWith('why ') ||
        lower.startsWith('help') ||
        lower.contains('can you explain') ||
        lower.contains('meaning of') ||
        lower.contains('definition of');

    if (isExploratoryOrExplanation) {
      return null;
    }

    // -------------------------------------------------------------------------
    // 0. AI DOCUMENT HISTORY (DIRECT SCREEN LAUNCH, NO ATTACHMENT REQUIRED)
    // -------------------------------------------------------------------------
    if (lower.contains('ai document history') ||
        lower.contains('document history') ||
        lower.contains('operation history') ||
        lower.contains('doc history') ||
        lower.contains('document log') ||
        lower.contains('ai history') ||
        lower.contains('history open') ||
        lower.contains('open history') ||
        lower.contains('show history') ||
        lower.contains('history kaattu') ||
        lower.contains('history kattu') ||
        prompt.contains('ஆவண வரலாறு') ||
        prompt.contains('வரலாறு')) {
      return const DiscoveredToolIntent(
        toolId: 'ai_document_history',
        toolName: 'AI Document History',
        label: 'Open AI Document History',
        category: 'intelligence',
        targetFormat: 'screen',
        acknowledgment: 'Opening AI Document History...',
      );
    }

    // -------------------------------------------------------------------------
    // 1. CONVERT FROM PDF (AND IMAGE-TO-WORD VIA OCR)
    // -------------------------------------------------------------------------
    if (lower.contains('pdf to word') ||
        lower.contains('jpg to word') ||
        lower.contains('jpeg to word') ||
        lower.contains('png to word') ||
        lower.contains('image to word') ||
        lower.contains('photo to word') ||
        lower.contains('picture to word') ||
        lower.contains('scan to word') ||
        lower.contains('convert to docx') ||
        lower.contains('convert into docx') ||
        lower.contains('convert to word') ||
        lower.contains('convert into word') ||
        lower.contains('into word') ||
        lower.contains('into a word') ||
        lower.contains('into docx') ||
        lower.contains('make it a word') ||
        lower.contains('convert pdf to word') ||
        (lower.contains('convert') && lower.contains('word'))) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_to_word',
        toolName: 'PDF / Image to Word',
        label: 'Convert to Word (DOCX)',
        category: 'convert_from',
        targetFormat: 'docx',
        acknowledgment: "I'll convert your document into an editable Word (DOCX) file.",
      );
    }

    if (lower.contains('pdf to excel') ||
        lower.contains('convert to excel') ||
        lower.contains('convert into excel') ||
        lower.contains('convert to xlsx') ||
        lower.contains('convert into xlsx') ||
        (lower.contains('convert') && lower.contains('spreadsheet'))) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_to_excel',
        toolName: 'PDF to Excel',
        label: 'Convert PDF to Excel (XLSX)',
        category: 'convert_from',
        targetFormat: 'xlsx',
        acknowledgment: "I'll convert your PDF tables into an Excel spreadsheet.",
      );
    }

    if (lower.contains('pdf to powerpoint') ||
        lower.contains('pdf to ppt') ||
        lower.contains('convert to ppt') ||
        lower.contains('convert into ppt') ||
        lower.contains('convert into powerpoint') ||
        lower.contains('convert to slides') ||
        lower.contains('convert into slides') ||
        lower.contains('presentation')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_to_powerpoint',
        toolName: 'PDF to PowerPoint',
        label: 'Convert PDF to PowerPoint (PPTX)',
        category: 'convert_from',
        targetFormat: 'pptx',
        acknowledgment: "I'll convert your PDF pages into PowerPoint presentation slides.",
      );
    }

    if (lower.contains('pdf to jpg') ||
        lower.contains('convert to jpg') ||
        lower.contains('convert into jpg') ||
        lower.contains('convert to images') ||
        lower.contains('convert into images') ||
        lower.contains('extract to jpg')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_to_jpg',
        toolName: 'PDF to JPG',
        label: 'Convert PDF to JPG Images',
        category: 'convert_from',
        targetFormat: 'jpg',
        acknowledgment: "I'll convert your PDF pages into high-resolution JPG images.",
      );
    }

    if (lower.contains('pdf to pdf/a') ||
        lower.contains('pdf to pdfa') ||
        lower.contains('convert to pdf/a') ||
        lower.contains('convert to pdfa') ||
        lower.contains('archival pdf') ||
        lower.contains('iso 19005')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_to_pdfa',
        toolName: 'PDF to PDF/A',
        label: 'Convert PDF to PDF/A',
        category: 'convert_from',
        targetFormat: 'pdf',
        acknowledgment: "I'll convert your PDF into ISO-archival PDF/A format.",
      );
    }

    if (lower.contains('pdf to png') ||
        lower.contains('convert to png') ||
        lower.contains('convert into png')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_to_png',
        toolName: 'PDF to PNG',
        label: 'Convert PDF to PNG Images',
        category: 'convert_from',
        targetFormat: 'png',
        acknowledgment: "I'll render your PDF pages as transparent PNG images.",
      );
    }

    if (lower.contains('pdf to text') ||
        lower.contains('extract text') ||
        lower.contains('convert to txt') ||
        lower.contains('convert into txt') ||
        lower.contains('convert into text')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_to_text',
        toolName: 'PDF to Text',
        label: 'Extract Plain Text (TXT)',
        category: 'convert_from',
        targetFormat: 'txt',
        acknowledgment: "I'll extract the plain text content from your PDF document.",
      );
    }

    if (lower.contains('pdf to markdown') ||
        lower.contains('convert to markdown') ||
        lower.contains('convert into markdown') ||
        lower.contains('export markdown')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_to_markdown',
        toolName: 'PDF to Markdown',
        label: 'Convert to Structured Markdown (MD)',
        category: 'convert_from',
        targetFormat: 'md',
        acknowledgment: "I'll convert your PDF structure and headings into clean Markdown.",
      );
    }

    if (lower.contains('extract images') || lower.contains('get all images')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_extract_images',
        toolName: 'Extract Images',
        label: 'Extract Embedded Images from PDF',
        category: 'convert_from',
        targetFormat: 'zip',
        acknowledgment: "I'll extract all embedded image assets from your PDF.",
      );
    }

    // -------------------------------------------------------------------------
    // 2. CONVERT TO PDF
    // -------------------------------------------------------------------------
    if (lower.contains('word to pdf') || lower.contains('convert docx to pdf')) {
      return const DiscoveredToolIntent(
        toolId: 'word_to_pdf',
        toolName: 'Word to PDF',
        label: 'Convert Word to PDF',
        category: 'convert_to',
        targetFormat: 'pdf',
        acknowledgment: "I'll convert your Word document into a formatted PDF.",
      );
    }

    if (lower.contains('excel to pdf') || lower.contains('convert xlsx to pdf')) {
      return const DiscoveredToolIntent(
        toolId: 'excel_to_pdf',
        toolName: 'Excel to PDF',
        label: 'Convert Excel to PDF',
        category: 'convert_to',
        targetFormat: 'pdf',
        acknowledgment: "I'll convert your spreadsheet table into a PDF document.",
      );
    }

    if (lower.contains('powerpoint to pdf') ||
        lower.contains('ppt to pdf') ||
        lower.contains('slides to pdf')) {
      return const DiscoveredToolIntent(
        toolId: 'powerpoint_to_pdf',
        toolName: 'PowerPoint to PDF',
        label: 'Convert PowerPoint to PDF',
        category: 'convert_to',
        targetFormat: 'pdf',
        acknowledgment: "I'll convert your PowerPoint presentation into a PDF document.",
      );
    }

    if (lower.contains('image to pdf') ||
        lower.contains('jpg to pdf') ||
        lower.contains('png to pdf') ||
        lower.contains('photos to pdf')) {
      return const DiscoveredToolIntent(
        toolId: 'jpg_to_pdf',
        toolName: 'Image to PDF',
        label: 'Convert Image to PDF',
        category: 'convert_to',
        targetFormat: 'pdf',
        acknowledgment: "I'll assemble your images into a PDF document.",
      );
    }

    if (lower.contains('html to pdf') ||
        lower.contains('webpage to pdf') ||
        lower.contains('web page to pdf') ||
        lower.contains('convert html to pdf')) {
      return const DiscoveredToolIntent(
        toolId: 'html_to_pdf',
        toolName: 'HTML to PDF',
        label: 'Convert HTML to PDF',
        category: 'convert_to',
        targetFormat: 'pdf',
        acknowledgment: "I'll convert your HTML document into a PDF file.",
      );
    }

    if (lower.contains('csv to pdf')) {
      return const DiscoveredToolIntent(
        toolId: 'csv_to_pdf',
        toolName: 'CSV to PDF',
        label: 'Convert CSV to PDF Table',
        category: 'convert_to',
        targetFormat: 'pdf',
        acknowledgment: "I'll format your CSV data into a styled PDF table.",
      );
    }

    if (lower.contains('txt to pdf') || lower.contains('text to pdf')) {
      String? inlineText;
      final colonIdx = prompt.indexOf(':');
      final nlIdx = prompt.indexOf('\n');
      if (colonIdx != -1 && colonIdx + 1 < prompt.length) {
        final candidate = prompt.substring(colonIdx + 1).trim();
        if (candidate.isNotEmpty) inlineText = candidate;
      } else if (nlIdx != -1 && nlIdx + 1 < prompt.length) {
        final candidate = prompt.substring(nlIdx + 1).trim();
        if (candidate.isNotEmpty) inlineText = candidate;
      }
      return DiscoveredToolIntent(
        toolId: 'txt_to_pdf',
        toolName: 'Text to PDF',
        label: 'Convert Text to PDF',
        category: 'convert_to',
        params: inlineText != null ? {'inlineText': inlineText} : const {},
        targetFormat: 'pdf',
        acknowledgment: "I'll format your plain text into a PDF document.",
      );
    }

    if (lower.contains('epub to pdf')) {
      return const DiscoveredToolIntent(
        toolId: 'epub_to_pdf',
        toolName: 'EPUB to PDF',
        label: 'Convert EPUB eBook to PDF',
        category: 'convert_to',
        targetFormat: 'pdf',
        acknowledgment: "I'll convert your EPUB book pages into a PDF.",
      );
    }

    // -------------------------------------------------------------------------
    // 3. OPTIMIZE PDF
    // -------------------------------------------------------------------------
    if (lower.contains('compress') ||
        lower.contains('reduce size') ||
        lower.contains('make smaller') ||
        lower.contains('shrink')) {
      String level = 'medium';
      if (lower.contains('extreme') || lower.contains('ultra') || lower.contains('minimum')) {
        level = 'extreme';
      } else if (lower.contains('high') || lower.contains('maximum')) {
        level = 'high';
      } else if (lower.contains('low') || lower.contains('light')) {
        level = 'low';
      }
      final compressParams = <String, dynamic>{
        'level': level,
        if (lower.contains('grayscale') || lower.contains('black and white'))
          'grayscale': true,
      };
      final sizeMatch = RegExp(r'(\d+(?:\.\d+)?)\s*(kb|mb)\b').firstMatch(lower);
      if (sizeMatch != null) {
        final numVal = double.tryParse(sizeMatch.group(1) ?? '');
        final unit = sizeMatch.group(2);
        if (numVal != null && numVal > 0) {
          final bytes = (numVal * (unit == 'mb' ? 1024 * 1024 : 1024)).round();
          compressParams['prefillTargetSizeBytes'] = bytes;
        }
      }
      return DiscoveredToolIntent(
        toolId: 'pdf_compress',
        toolName: 'Compress PDF',
        label: 'Compress PDF Document',
        category: 'optimize',
        params: compressParams,
        targetFormat: 'pdf',
        acknowledgment: "I'll compress your PDF document to significantly reduce its size.",
      );
    }

    if (lower.contains('grayscale') || lower.contains('black and white')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_grayscale',
        toolName: 'Grayscale PDF',
        label: 'Convert PDF to Grayscale',
        category: 'optimize',
        targetFormat: 'pdf',
        acknowledgment: "I'll convert all color pages and graphics to clean monochrome grayscale.",
      );
    }

    if (lower.contains('flatten') ||
        lower.contains('make non-editable') ||
        lower.contains('flat pannu') ||
        prompt.contains('பிளாட்டன்')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_flatten',
        toolName: 'Flatten PDF',
        label: 'Flatten Form Fields and Annotations',
        category: 'optimize',
        targetFormat: 'pdf',
        acknowledgment: 'Configure flattening options for form fields and annotations.',
      );
    }

    if (lower.contains('repair') ||
        lower.contains('fix pdf') ||
        lower.contains('fix this pdf') ||
        lower.contains('corrupt') ||
        lower.contains('damaged') ||
        lower.contains('recover pdf')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_repair',
        toolName: 'Repair PDF',
        label: 'Repair Corrupted PDF',
        category: 'optimize',
        targetFormat: 'pdf',
        acknowledgment: 'Inspecting your PDF structure and opening Repair PDF options.',
      );
    }

    // -------------------------------------------------------------------------
    // 4. ORGANIZE PDF & ADVANCED SPLIT / MIX
    // -------------------------------------------------------------------------
    if (lower.contains('remove page') ||
        lower.contains('delete page') ||
        lower.contains('drop page') ||
        lower.contains('remove_pages')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_remove_pages',
        toolName: 'Remove Pages',
        label: 'Remove Selected Pages from PDF',
        category: 'organize',
        targetFormat: 'pdf',
        acknowledgment: 'Opening Remove Pages so you can select which pages to remove.',
      );
    }

    if (lower.contains('extract page') ||
        lower.contains('pull page') ||
        lower.contains('extract_pages')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_extract_pages',
        toolName: 'Extract Pages',
        label: 'Extract Selected Pages into New PDF',
        category: 'organize',
        targetFormat: 'pdf',
        acknowledgment: 'Opening Extract Pages so you can preview and select pages to extract.',
      );
    }

    if (lower.contains('organize') ||
        lower.contains('organise') ||
        lower.contains('oranganize') ||
        lower.contains('organiz') ||
        lower.contains('reorganize') ||
        lower.contains('reorganise') ||
        lower.contains('reorder') ||
        lower.contains('re-order') ||
        lower.contains('rearrange') ||
        lower.contains('re-arrange') ||
        lower.contains('arrange page') ||
        lower.contains('sort page') ||
        lower.contains('organize-pdf') ||
        lower.contains('pdf_organize')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_organize',
        toolName: 'Organize PDF',
        label: 'Reorder, Rotate & Delete PDF Pages',
        category: 'organize',
        targetFormat: 'pdf',
        acknowledgment: 'Opening Organize PDF so you can reorder, rotate, or delete pages.',
      );
    }

    if (lower.contains('scan to pdf') ||
        lower.contains('scan pdf') ||
        lower.contains('scan document') ||
        lower.contains('camera scan') ||
        lower.contains('scan page') ||
        lower.contains('document scanner') ||
        lower.contains('scan-to-pdf') ||
        lower.contains('pdf_scan_to_pdf')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_scan_to_pdf',
        toolName: 'Scan to PDF',
        label: 'Scan Physical Pages to PDF',
        category: 'organize',
        targetFormat: 'pdf',
        acknowledgment: 'Opening Scan to PDF so you can capture pages and generate a PDF.',
      );
    }
    if ((lower.contains('alternate') && lower.contains('mix')) ||
        lower.contains('interleave') ||
        lower.contains('alternate_mix')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_alternate_mix',
        toolName: 'Alternate & Mix',
        label: 'Alternate & Mix PDFs',
        category: 'organize',
        targetFormat: 'pdf',
        acknowledgment: 'Configure the file order and alternating page sequence for your PDFs.',
      );
    }

    if (lower.contains('merge') ||
        lower.contains('combine') ||
        lower.contains('join pdf')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_merge',
        toolName: 'Merge PDFs',
        label: 'Merge Multiple PDFs',
        category: 'organize',
        targetFormat: 'pdf',
        acknowledgment: "I'll merge your PDF documents into a single consolidated file.",
      );
    }

    if (lower.contains('split by size') ||
        lower.contains('split pdf by size') ||
        lower.contains('divide by size') ||
        lower.contains('chunk by size')) {
      final params = <String, dynamic>{};
      final sizeMatch = RegExp(r'(\d+(?:\.\d+)?)\s*(kb|mb)\b').firstMatch(lower);
      if (sizeMatch != null) {
        final numVal = double.tryParse(sizeMatch.group(1) ?? '');
        final unit = sizeMatch.group(2);
        if (numVal != null && numVal > 0) {
          params['prefillTargetSizeBytes'] =
              (numVal * (unit == 'mb' ? 1024 * 1024 : 1024)).round();
        }
      }
      return DiscoveredToolIntent(
        toolId: 'pdf_split_by_size',
        toolName: 'Split by Size',
        label: 'Split PDF by Target Size',
        category: 'organize',
        params: params,
        targetFormat: 'pdf',
        acknowledgment: 'Choose the maximum target size (KB/MB) for each split PDF part.',
      );
    }

    if (lower.contains('split by text') ||
        lower.contains('split by keyword') ||
        lower.contains('split on text') ||
        lower.contains('split by phrase')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_split_by_text',
        toolName: 'Split by Text',
        label: 'Split PDF by Text Keyword',
        category: 'organize',
        targetFormat: 'pdf',
        acknowledgment: 'Enter the keyword or text phrase to detect split boundaries.',
      );
    }

    if (lower.contains('split in half') ||
        lower.contains('split pdf in half') ||
        lower.contains('divide in half') ||
        lower.contains('two halves')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_split_in_half',
        toolName: 'Split in Half',
        label: 'Split PDF in Half',
        category: 'organize',
        targetFormat: 'pdf',
        acknowledgment: 'Review the page count and confirm splitting the PDF into two halves.',
      );
    }

    if (lower.contains('split by bookmark') ||
        lower.contains('split bookmark') ||
        lower.contains('split by outline') ||
        lower.contains('split by chapter')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_split_by_bookmarks',
        toolName: 'Split by Bookmarks',
        label: 'Split PDF by Bookmarks',
        category: 'organize',
        targetFormat: 'pdf',
        acknowledgment: 'Select the bookmarks or outline level to split your PDF.',
      );
    }

    if (lower.contains('split') ||
        lower.contains('separate pages') ||
        lower.contains('divide pdf')) {
      final splitParams = <String, dynamic>{};
      final rangeMatch = RegExp(r'(?:pages?\s*)?(\d+(?:\s*-\s*\d+)?(?:\s*,\s*\d+(?:\s*-\s*\d+)?)*)').firstMatch(lower);
      if (rangeMatch != null && rangeMatch.group(1) != null) {
        splitParams['prefillRange'] = rangeMatch.group(1)!.replaceAll(' ', '');
      }
      return DiscoveredToolIntent(
        toolId: 'pdf_split',
        toolName: 'Split PDF',
        label: 'Split PDF by Pages or Ranges',
        category: 'organize',
        params: splitParams,
        targetFormat: 'pdf',
        acknowledgment: "I'll split your PDF into separate documents.",
      );
    }

    if (lower.contains('rotate') ||
        lower.contains('turn 90') ||
        lower.contains('turn 180') ||
        lower.contains('turn 270')) {
      int degrees = 90;
      if (lower.contains('180')) degrees = 180;
      if (lower.contains('270')) degrees = 270;
      return DiscoveredToolIntent(
        toolId: 'pdf_rotate',
        toolName: 'Rotate PDF',
        label: 'Rotate PDF Pages',
        category: 'organize',
        params: {'degrees': degrees},
        targetFormat: 'pdf',
        acknowledgment: "I'll rotate your PDF pages by $degrees degrees.",
      );
    }

    if (lower.contains('reverse pages') || lower.contains('reverse order')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_reverse_pages',
        toolName: 'Reverse Pages',
        label: 'Reverse PDF Page Order',
        category: 'organize',
        targetFormat: 'pdf',
        acknowledgment: "I'll invert the page sequence of your document from last to first.",
      );
    }

    if (lower.contains('resize') ||
        lower.contains('page size') ||
        lower.contains('paper size')) {
      final params = <String, dynamic>{};
      if (lower.contains('a3')) params['prefillStandard'] = 'a3';
      if (lower.contains('a4')) params['prefillStandard'] = 'a4';
      if (lower.contains('a5')) params['prefillStandard'] = 'a5';
      if (lower.contains('letter')) params['prefillStandard'] = 'letter';
      if (lower.contains('legal')) params['prefillStandard'] = 'legal';
      if (lower.contains('landscape')) params['prefillOrientation'] = 'landscape';
      if (lower.contains('portrait')) params['prefillOrientation'] = 'portrait';
      return DiscoveredToolIntent(
        toolId: 'pdf_resize',
        toolName: 'Resize PDF',
        label: 'Resize PDF Pages',
        category: 'organize',
        params: params,
        targetFormat: 'pdf',
        acknowledgment: 'Select target page size, orientation, and scaling options.',
      );
    }

    if (lower.contains('remove annotation') ||
        lower.contains('delete annotation') ||
        lower.contains('clear annotation') ||
        lower.contains('remove comment') ||
        lower.contains('strip highlight')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_remove_annotations',
        toolName: 'Remove Annotations',
        label: 'Remove PDF Annotations',
        category: 'edit',
        targetFormat: 'pdf',
        acknowledgment: 'Inspecting annotations in your PDF so you can choose what to remove.',
      );
    }

    if (lower.contains('deskew') ||
        lower.contains('straighten') ||
        lower.contains('tilted') ||
        lower.contains('fix skew') ||
        lower.contains('நேராக்கு') ||
        lower.contains('deskew pannu') ||
        lower.contains('straighten pannu')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_deskew',
        toolName: 'Deskew PDF',
        label: 'Deskew & Straighten Pages',
        category: 'optimize',
        targetFormat: 'pdf',
        acknowledgment: 'Configure or auto-detect page skew correction.',
      );
    }

    // 49. FLIP PDF
    if (lower.contains('flip pdf') ||
        lower.contains('flip page') ||
        lower.contains('flip horizontal') ||
        lower.contains('flip vertical') ||
        lower.contains('mirror pdf') ||
        lower.contains('mirror page') ||
        lower.contains('திருப்பு') ||
        lower.contains('flip pannu') ||
        lower.contains('mirror pannu')) {
      String dir = 'horizontal';
      if (lower.contains('vertical') && lower.contains('horizontal')) {
        dir = 'both';
      } else if (lower.contains('vertical')) {
        dir = 'vertical';
      } else if (lower.contains('both')) {
        dir = 'both';
      }
      return DiscoveredToolIntent(
        toolId: 'pdf_flip',
        toolName: 'Flip PDF',
        label: 'Flip PDF Pages ($dir)',
        category: 'edit',
        params: {'direction': dir},
        targetFormat: 'pdf',
        acknowledgment: 'Choose horizontal, vertical, or both-axis page flipping.',
      );
    }

    // 51. HEADER & FOOTER
    if (lower.contains('header and footer') ||
        lower.contains('header & footer') ||
        lower.contains('header footer') ||
        lower.contains('add header') ||
        lower.contains('add footer') ||
        lower.contains('தலைப்பு') ||
        lower.contains('அடிக்குறிப்பு') ||
        lower.contains('header podu') ||
        lower.contains('footer podu')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_header_footer',
        toolName: 'Header & Footer',
        label: 'Add Headers & Footers',
        category: 'edit',
        targetFormat: 'pdf',
        acknowledgment: 'Configure your header and footer text, dates, and page macros.',
      );
    }

    // 52. N-UP PDF
    if (lower.contains('n-up') ||
        lower.contains('nup') ||
        lower.contains('2-up') ||
        lower.contains('4-up') ||
        lower.contains('6-up') ||
        lower.contains('9-up') ||
        lower.contains('multiple pages per sheet') ||
        lower.contains('pages per sheet') ||
        lower.contains('pages on one sheet') ||
        lower.contains('pages on a single sheet') ||
        lower.contains('oru sheet la') ||
        lower.contains('page ah onna')) {
      String layout = 'twoUp';
      if (lower.contains('9-up') || lower.contains('9 up') || lower.contains('nine')) {
        layout = 'nineUp';
      } else if (lower.contains('6-up') || lower.contains('6 up') || lower.contains('six')) {
        layout = 'sixUp';
      } else if (lower.contains('4-up') || lower.contains('4 up') || lower.contains('four')) {
        layout = 'fourUp';
      }
      return DiscoveredToolIntent(
        toolId: 'pdf_nup',
        toolName: 'N-up PDF',
        label: 'Arrange Multiple Pages Per Sheet',
        category: 'organize',
        params: {'layout': layout},
        targetFormat: 'pdf',
        acknowledgment: 'Configure N-up grid layout and sheet size.',
      );
    }

    // 53. RENAME PDF
    if (lower.contains('rename pdf') ||
        lower.contains('rename file') ||
        lower.contains('rename document') ||
        lower.contains('rename this') ||
        lower.contains('change file name') ||
        lower.contains('change filename') ||
        lower.contains('பெயர் மாற்று') ||
        lower.contains('rename pannu') ||
        lower.contains('peru mathu')) {
      final nameMatch = RegExp(r'(?:rename(?:\s+this)?(?:\s+pdf|\s+file|\s+document)?\s+to|new name\s*(?:is|:))\s+([^\n]+)', caseSensitive: false).firstMatch(prompt);
      final extractedName = nameMatch?.group(1)?.trim();
      return DiscoveredToolIntent(
        toolId: 'pdf_rename',
        toolName: 'Rename PDF',
        label: 'Rename PDF Document',
        category: 'organize',
        params: extractedName != null && extractedName.isNotEmpty
            ? {'newName': extractedName}
            : const {},
        targetFormat: 'pdf',
        acknowledgment: 'Enter the new filename for your PDF without modifying its contents.',
      );
    }

    // 59. RTF TO PDF
    if (lower.contains('rtf to pdf') ||
        lower.contains('convert rtf') ||
        lower.contains('rtf into pdf') ||
        lower.contains('rtf ah pdf')) {
      return const DiscoveredToolIntent(
        toolId: 'rtf_to_pdf',
        toolName: 'RTF to PDF',
        label: 'Convert RTF to PDF',
        category: 'convert_to',
        targetFormat: 'pdf',
        acknowledgment: "I'll convert your Rich Text Format (.rtf) document into a PDF.",
      );
    }

    // 60. HWP TO PDF
    if (lower.contains('hwp to pdf') ||
        lower.contains('hwpx to pdf') ||
        lower.contains('convert hwp') ||
        lower.contains('hangul to pdf') ||
        lower.contains('hwp into pdf')) {
      return const DiscoveredToolIntent(
        toolId: 'hwp_to_pdf',
        toolName: 'HWP to PDF',
        label: 'Convert HWP/HWPX to PDF',
        category: 'convert_to',
        targetFormat: 'pdf',
        acknowledgment: "I'll convert your Hangul Word Processor (.hwp/.hwpx) document to PDF.",
      );
    }

    // 62. ZIP TO PDF
    if (lower.contains('zip to pdf') ||
        lower.contains('convert zip') ||
        lower.contains('extract zip to pdf') ||
        lower.contains('zip into pdf') ||
        lower.contains('zip ah pdf')) {
      return const DiscoveredToolIntent(
        toolId: 'zip_to_pdf',
        toolName: 'ZIP to PDF',
        label: 'Convert ZIP Archive to PDF',
        category: 'convert_to',
        targetFormat: 'pdf',
        acknowledgment: "I'll safely extract supported documents from your ZIP archive and convert them to PDF.",
      );
    }

    // 64. PAGES TO PDF
    if (lower.contains('pages to pdf') ||
        lower.contains('apple pages to pdf') ||
        lower.contains('.pages to pdf') ||
        lower.contains('convert apple pages') ||
        lower.contains('convert .pages')) {
      return const DiscoveredToolIntent(
        toolId: 'pages_to_pdf',
        toolName: 'Pages to PDF',
        label: 'Convert Apple Pages to PDF',
        category: 'convert_to',
        targetFormat: 'pdf',
        acknowledgment: "I'll convert your Apple Pages (.pages) document into a PDF.",
      );
    }

    // 65. ODT TO PDF
    if (lower.contains('odt to pdf') ||
        lower.contains('convert odt') ||
        lower.contains('opendocument text to pdf') ||
        lower.contains('odt into pdf')) {
      return const DiscoveredToolIntent(
        toolId: 'odt_to_pdf',
        toolName: 'ODT to PDF',
        label: 'Convert ODT to PDF',
        category: 'convert_to',
        targetFormat: 'pdf',
        acknowledgment: "I'll convert your OpenDocument Text (.odt) file into a PDF.",
      );
    }

    // 66. ODS TO PDF
    if (lower.contains('ods to pdf') ||
        lower.contains('convert ods') ||
        lower.contains('opendocument spreadsheet to pdf') ||
        lower.contains('ods into pdf')) {
      return const DiscoveredToolIntent(
        toolId: 'ods_to_pdf',
        toolName: 'ODS to PDF',
        label: 'Convert ODS to PDF',
        category: 'convert_to',
        targetFormat: 'pdf',
        acknowledgment: "I'll convert your OpenDocument Spreadsheet (.ods) into a PDF.",
      );
    }

    // 67. ODP TO PDF
    if (lower.contains('odp to pdf') ||
        lower.contains('convert odp') ||
        lower.contains('opendocument presentation to pdf') ||
        lower.contains('odp into pdf')) {
      return const DiscoveredToolIntent(
        toolId: 'odp_to_pdf',
        toolName: 'ODP to PDF',
        label: 'Convert ODP to PDF',
        category: 'convert_to',
        targetFormat: 'pdf',
        acknowledgment: "I'll convert your OpenDocument Presentation (.odp) slides into a PDF.",
      );
    }

    // 68. PDF ANNOTATOR
    if (lower.contains('annotat') ||
        lower.contains('highlight pdf') ||
        lower.contains('draw on pdf') ||
        lower.contains('add comment') ||
        lower.contains('markup pdf') ||
        lower.contains('குறிப்பு சேர்') ||
        lower.contains('annotate pannu') ||
        lower.contains('highlight pannu')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_annotator',
        toolName: 'PDF Annotator',
        label: 'Annotate & Markup PDF',
        category: 'edit',
        targetFormat: 'pdf',
        acknowledgment: 'Opening PDF Annotator so you can add highlights, comments, and drawings.',
      );
    }

    // 69. PDF READER
    if (lower.contains('pdf reader') ||
        lower.contains('read pdf') ||
        lower.contains('open pdf') ||
        lower.contains('view pdf') ||
        lower.contains('search in pdf') ||
        lower.contains('read this') ||
        lower.contains('open this pdf') ||
        lower.contains('படி') ||
        lower.contains('read pannu') ||
        lower.contains('open pannu')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_reader',
        toolName: 'PDF Reader',
        label: 'Open in PDF Reader',
        category: 'view',
        targetFormat: 'pdf',
        acknowledgment: 'Preparing your PDF for reading, search, zoom, and navigation.',
      );
    }

    // 70. SHARE PDF
    if (lower.contains('share pdf') ||
        lower.contains('share document') ||
        lower.contains('share this') ||
        lower.contains('send pdf') ||
        lower.contains('பகிர்') ||
        lower.contains('share pannu')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_share',
        toolName: 'Share PDF',
        label: 'Share PDF via Android Share Sheet',
        category: 'share',
        targetFormat: 'pdf',
        acknowledgment: 'Opening the native Android share sheet for your PDF.',
      );
    }

    // 71. REQUEST SIGNATURES
    if (lower.contains('request signature') ||
        lower.contains('request signatures') ||
        lower.contains('send for signature') ||
        lower.contains('get signed') ||
        lower.contains('கையொப்பம் கேள்') ||
        lower.contains('signature request pannu') ||
        lower.contains('sign vaangu')) {
      return const DiscoveredToolIntent(
        toolId: 'request_signatures',
        toolName: 'Request Signatures',
        label: 'Send Electronic Signature Request',
        category: 'security',
        targetFormat: 'pdf',
        acknowledgment: 'Enter recipient details and confirm before sending the signature request.',
      );
    }

    // 73. SIGN PDF
    if (lower.contains('sign pdf') ||
        lower.contains('sign this') ||
        lower.contains('add signature') ||
        lower.contains('put signature') ||
        lower.contains('e-sign') ||
        lower.contains('electronic signature') ||
        lower.contains('கையொப்பம் இடு') ||
        lower.contains('sign pannu') ||
        lower.contains('signature podu')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_sign',
        toolName: 'Sign PDF',
        label: 'Sign PDF Document',
        category: 'security',
        targetFormat: 'pdf',
        acknowledgment: 'Configure or draw your electronic signature and confirm before signing.',
      );
    }

    // 74. BATES NUMBERING
    if (lower.contains('bates') ||
        lower.contains('bates number') ||
        lower.contains('bates numbering') ||
        lower.contains('bates stamp') ||
        lower.contains('பேட்ஸ் எண்') ||
        lower.contains('bates podu')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_bates_numbering',
        toolName: 'Bates Numbering',
        label: 'Apply Sequential Bates Numbers',
        category: 'organize',
        targetFormat: 'pdf',
        acknowledgment: 'Configure Bates prefix, starting number, padding, and placement.',
      );
    }

    // 74B. ADD IMAGES & STAMPS
    if (lower.contains('add image') ||
        lower.contains('add images') ||
        lower.contains('add stamp') ||
        lower.contains('add stamps') ||
        lower.contains('images and stamps') ||
        lower.contains('image and stamp') ||
        lower.contains('insert image') ||
        lower.contains('insert logo') ||
        lower.contains('place stamp') ||
        lower.contains('stamp pdf')) {
      return const DiscoveredToolIntent(
        toolId: 'add-images',
        toolName: 'Add Images & Stamps',
        label: 'Add Images & Stamps to PDF',
        category: 'edit',
        targetFormat: 'pdf',
        acknowledgment:
            'Attach or choose images and stamps, configure placement and size, and apply to your PDF.',
      );
    }

    // 74C. ADD SHAPES
    if (lower.contains('add shape') ||
        lower.contains('add shapes') ||
        lower.contains('draw shape') ||
        lower.contains('draw shapes') ||
        lower.contains('draw rectangle') ||
        lower.contains('draw circle') ||
        lower.contains('draw arrow') ||
        lower.contains('draw triangle') ||
        lower.contains('draw polygon') ||
        lower.contains('draw oval')) {
      return const DiscoveredToolIntent(
        toolId: 'add-shapes',
        toolName: 'Add Shapes',
        label: 'Add Vector Shapes to PDF',
        category: 'edit',
        targetFormat: 'pdf',
        acknowledgment:
            'Select shapes, colors, border thickness, fill, and placement on your PDF.',
      );
    }

    // 75. CREATE BOOKMARKS
    if (lower.contains('create bookmark') ||
        lower.contains('add bookmark') ||
        lower.contains('add a bookmark') ||
        lower.contains('create bookmarks') ||
        lower.contains('add bookmarks') ||
        lower.contains('chapter bookmark') ||
        lower.contains('bookmarks in this pdf') ||
        lower.contains('bookmarks to selected pages') ||
        lower.contains('bookmark to page') ||
        lower.contains('table of contents') ||
        lower.contains('புக்மார்க்') ||
        lower.contains('bookmark podu') ||
        lower.contains('bookmark add pannu')) {
      final bmParams = <String, dynamic>{};
      final pageMatch = RegExp(r'\bpage\s*(\d+)\b').firstMatch(lower);
      if (pageMatch != null) {
        final p = int.tryParse(pageMatch.group(1) ?? '');
        if (p != null && p > 0) {
          bmParams['prefillPage'] = p;
        }
      }
      return DiscoveredToolIntent(
        toolId: 'pdf_create_bookmarks',
        toolName: 'Create Bookmarks',
        label: 'Add PDF Bookmarks',
        category: 'organize',
        params: bmParams,
        targetFormat: 'pdf',
        acknowledgment: 'Auto-generate from headings, TOC, or add custom PDF bookmarks.',
      );
    }

    if (lower.contains('edit metadata') ||
        lower.contains('pdf metadata') ||
        lower.contains('edit pdf metadata') ||
        lower.contains('change metadata') ||
        lower.contains('update metadata') ||
        lower.contains('metadata mathu') ||
        prompt.contains('மெட்டாடேட்டா')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_edit_metadata',
        toolName: 'Edit PDF Metadata',
        label: 'Edit PDF Metadata Fields',
        category: 'organize',
        targetFormat: 'pdf',
        acknowledgment: 'Inspect and edit Title, Author, Subject, Keywords, and Creator metadata.',
      );
    }

    // 72. AI QUESTION GENERATOR
    if (lower.contains('question generator') ||
        lower.contains('generate question') ||
        lower.contains('generate questions') ||
        lower.contains('create quiz') ||
        lower.contains('make questions') ||
        lower.contains('exam questions') ||
        lower.contains('q&a') ||
        lower.contains('questions from pdf') ||
        lower.contains('கேள்விகள் உருவாக்கு') ||
        lower.contains('question create pannu') ||
        lower.contains('questions podu')) {
      return const DiscoveredToolIntent(
        toolId: 'ai_question_generator',
        toolName: 'AI Question Generator',
        label: 'Generate Questions & Answers',
        category: 'intelligence',
        targetFormat: 'txt',
        acknowledgment: 'Configure question count, difficulty, and types to generate Q&A from your PDF.',
      );
    }

    if (lower.contains('automated workflow') ||
        lower.contains('workflow') ||
        lower.contains('multi-step') ||
        lower.contains('pipeline')) {
      return const DiscoveredToolIntent(
        toolId: 'automated_workflows',
        toolName: 'Automated Workflows',
        label: 'Build & Run Automated Workflow',
        category: 'workflow',
        targetFormat: 'pdf',
        acknowledgment: 'Select and order the document operations for your automated workflow.',
      );
    }

    // -------------------------------------------------------------------------
    // 5. SECURITY & WATERMARK
    // -------------------------------------------------------------------------
    if (lower.contains('protect') ||
        lower.contains('lock') ||
        lower.contains('set password') ||
        lower.contains('encrypt')) {
      // Extract optional password in prompt
      String? pass;
      final passMatch = RegExp(r'password\s+(?:is\s+|to\s+|as\s+)?([^\s,.]+)').firstMatch(lower);
      if (passMatch != null) {
        pass = passMatch.group(1);
      }
      return DiscoveredToolIntent(
        toolId: 'pdf_protect',
        toolName: 'Protect PDF',
        label: 'Encrypt and Password-Protect PDF',
        category: 'security',
        params: pass != null ? {'password': pass} : const {},
        targetFormat: 'pdf',
        acknowledgment: "I'll encrypt your PDF document with secure AES password protection.",
      );
    }

    if (lower.contains('unlock') || lower.contains('remove password')) {
      String? pass;
      final passMatch = RegExp(r'password\s+(?:is\s+|with\s+)?([^\s,.]+)').firstMatch(lower);
      if (passMatch != null) {
        pass = passMatch.group(1);
      }
      return DiscoveredToolIntent(
        toolId: 'pdf_unlock',
        toolName: 'Unlock PDF',
        label: 'Remove Password Protection',
        category: 'security',
        params: pass != null ? {'password': pass} : const {},
        targetFormat: 'pdf',
        acknowledgment: "I'll remove the security restrictions and password lock from your PDF.",
      );
    }

    if (lower.contains('watermark')) {
      String wmText = 'CONFIDENTIAL';
      final match = RegExp(r'''watermark\s+(?:saying\s+|with\s+|as\s+)?["']?([^"'\n]+)["']?''').firstMatch(prompt);
      if (match != null && match.group(1) != null) {
        wmText = match.group(1)!.trim();
      }
      return DiscoveredToolIntent(
        toolId: 'pdf_watermark',
        toolName: 'Watermark PDF',
        label: 'Apply Watermark Stamp',
        category: 'security',
        params: {'text': wmText},
        targetFormat: 'pdf',
        acknowledgment: "Configure your watermark options for your PDF and tap Apply Watermark.",
      );
    }

    if (lower.contains('page number') ||
        lower.contains('page numbers') ||
        lower.contains('number page') ||
        lower.contains('pagination') ||
        lower.contains('numbering') ||
        lower.contains('add-page-numbers') ||
        lower.contains('pdf_page_numbers')) {
      final params = <String, dynamic>{};
      final startMatch = RegExp(r'start(?:ing)?\s*(?:at|from|with)?\s*(\d+)').firstMatch(lower);
      if (startMatch != null) {
        params['startNumber'] = int.tryParse(startMatch.group(1) ?? '') ?? 1;
      }
      if (lower.contains('top left')) params['position'] = 'topLeft';
      if (lower.contains('top center')) params['position'] = 'topCenter';
      if (lower.contains('top right')) params['position'] = 'topRight';
      if (lower.contains('bottom left')) params['position'] = 'bottomLeft';
      if (lower.contains('bottom center')) params['position'] = 'bottomCenter';
      if (lower.contains('bottom right')) params['position'] = 'bottomRight';
      final rangeMatch = RegExp(r'\b(\d+\s*-\s*\d+)\b').firstMatch(lower);
      if (rangeMatch != null) {
        params['pageRange'] = rangeMatch.group(1)!.replaceAll(' ', '');
      }
      return DiscoveredToolIntent(
        toolId: 'pdf_page_numbers',
        toolName: 'Add Page Numbers',
        label: 'Add Page Numbers to PDF',
        category: 'edit',
        params: params,
        targetFormat: 'pdf',
        acknowledgment: 'Configure page numbering options for your PDF and tap Apply Page Numbers.',
      );
    }

    if (lower.contains('crop pdf') ||
        lower.contains('crop page') ||
        lower.contains('trim margin') ||
        lower.contains('crop margin') ||
        lower.contains('crop-pdf') ||
        lower.contains('pdf_crop') ||
        lower.trim() == 'crop') {
      return const DiscoveredToolIntent(
        toolId: 'pdf_crop',
        toolName: 'Crop PDF',
        label: 'Crop PDF Page Margins',
        category: 'edit',
        targetFormat: 'pdf',
        acknowledgment: 'Adjust crop margins on the preview and tap Apply Crop.',
      );
    }

    if (lower.contains('pdf form') ||
        lower.contains('pdf forms') ||
        lower.contains('fill form') ||
        lower.contains('create form') ||
        lower.contains('edit form') ||
        lower.contains('form field') ||
        lower.contains('interactive form') ||
        lower.contains('acroform') ||
        lower.contains('form fill pannu') ||
        prompt.contains('படிவம்')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_forms',
        toolName: 'PDF Forms',
        label: 'Open Interactive PDF Forms Editor',
        category: 'edit',
        targetFormat: 'pdf',
        acknowledgment: 'Launching interactive PDF Forms editor...',
      );
    }

    if (lower.contains('edit pdf') ||
        lower.contains('modify pdf') ||
        lower.contains('add text to pdf') ||
        lower.contains('annotate pdf') ||
        lower.contains('edit-pdf') ||
        lower.contains('pdf_edit')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_edit',
        toolName: 'Edit PDF',
        label: 'Edit & Annotate PDF',
        category: 'edit',
        targetFormat: 'pdf',
        acknowledgment: 'Opening Edit PDF so you can add text, images, highlights, and annotations.',
      );
    }

    // -------------------------------------------------------------------------
    // 6. INTELLIGENCE & OCR
    // -------------------------------------------------------------------------
    if (lower.contains('ocr') ||
        lower.contains('scanned') ||
        lower.contains('recognize text')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_ocr',
        toolName: 'OCR & Extract',
        label: 'Intelligent Optical Character Recognition (OCR)',
        category: 'intelligence',
        targetFormat: 'txt',
        acknowledgment: "I'll run on-device OCR on your document to extract all machine-readable text.",
      );
    }

    if (lower.contains('translate') ||
        lower.contains('mozhi peyar') ||
        lower.contains('la maathu') ||
        lower.contains('la mathu') ||
        lower.contains('ku maathu') ||
        lower.contains('ku mathu') ||
        prompt.contains('மொழிபெயர்') ||
        prompt.contains('தமிழில்')) {
      final detectedLang = detectLanguageFromPrompt(prompt);
      final translateParams = <String, dynamic>{};
      if (detectedLang != null) {
        translateParams['targetLanguage'] = detectedLang.code;
        translateParams['languageName'] = detectedLang.name;
      }
      final pageMatch = RegExp(r'pages?\s+(\d+(?:\s*-\s*\d+)?(?:\s*,\s*\d+(?:\s*-\s*\d+)?)*)').firstMatch(lower);
      if (pageMatch != null && pageMatch.group(1) != null) {
        translateParams['prefillPageRange'] = pageMatch.group(1)!.replaceAll(' ', '');
        translateParams['translationMode'] = 'selected_pages';
      }
      if (lower.contains('word') || lower.contains('docx')) {
        translateParams['exportFormat'] = 'docx';
      }
      if (detectedLang == null) {
        return DiscoveredToolIntent(
          toolId: 'pdf_translate',
          toolName: 'Translate PDF',
          label: 'Translate PDF Document',
          category: 'intelligence',
          params: translateParams,
          targetFormat: translateParams['exportFormat']?.toString() ?? 'pdf',
          acknowledgment: 'Please choose the target language and options for translating your PDF.',
        );
      }

      return DiscoveredToolIntent(
        toolId: 'pdf_translate',
        toolName: 'Translate PDF',
        label: 'Translate to ${detectedLang.name}',
        category: 'intelligence',
        params: translateParams,
        targetFormat: translateParams['exportFormat']?.toString() ?? 'pdf',
        acknowledgment: "Choose translation scope and confirm translating your PDF into ${detectedLang.name}.",
      );
    }

    if (lower.contains('compare pdf') ||
        lower.contains('compare two pdf') ||
        lower.contains('compare these pdf') ||
        lower.contains('diff pdf') ||
        lower.contains('difference between pdf') ||
        lower.contains('similarity between')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_compare',
        toolName: 'Compare PDF',
        label: 'Compare Two PDFs',
        category: 'intelligence',
        targetFormat: 'pdf',
        acknowledgment: 'Compare both PDF documents for page differences and similarity.',
      );
    }

    if (lower.contains('redact') ||
        lower.contains('hide sensitive') ||
        lower.contains('mask sensitive') ||
        lower.contains('remove pii') ||
        lower.contains('censor pdf')) {
      return const DiscoveredToolIntent(
        toolId: 'pdf_redact',
        toolName: 'Redact PDF',
        label: 'Permanently Redact Sensitive Info',
        category: 'security',
        targetFormat: 'pdf',
        acknowledgment: 'Select sensitive categories or keywords to permanently redact from your PDF.',
      );
    }

    if (lower.contains('summarize') ||
        lower.contains('summary') ||
        lower.contains('study notes') ||
        lower.contains('key points') ||
        lower.contains('overview')) {
      final sumParams = <String, dynamic>{};
      if (lower.contains('short') || lower.contains('quick')) sumParams['prefillMode'] = 'quick';
      if (lower.contains('detailed')) sumParams['prefillMode'] = 'detailed';
      if (lower.contains('key points') || lower.contains('bullet')) sumParams['prefillMode'] = 'bullet';
      if (lower.contains('page-wise') || lower.contains('page wise')) sumParams['prefillMode'] = 'pageWise';
      if (lower.contains('chapter')) sumParams['prefillMode'] = 'chapter';
      if (lower.contains('study notes')) sumParams['prefillMode'] = 'studyNotes';
      if (lower.contains('executive')) sumParams['prefillMode'] = 'executive';
      final detectedLang = detectLanguageFromPrompt(prompt);
      if (detectedLang != null) {
        sumParams['prefillLanguage'] = detectedLang.code;
      }
      return DiscoveredToolIntent(
        toolId: 'pdf_summarize',
        toolName: 'AI PDF Summarizer',
        label: 'Summarize PDF Document',
        category: 'intelligence',
        params: sumParams,
        targetFormat: 'txt',
        acknowledgment: 'Choose your summary style and language to analyze your PDF.',
      );
    }

    return null;
  }

  /// Detects target language from natural language or Tanglish prompts.
  /// Returns null when no target language was specified.
  static SupportedLanguage? detectLanguageFromPrompt(String prompt) {
    final lower = prompt.toLowerCase();
    final patterns = <String, List<String>>{
      'ta': ['tamil', 'tamizh', 'thamizh', 'தமிழ்'],
      'hi': ['hindi', 'indhi', 'हिन्दी', 'हिंदी'],
      'en': ['english', 'angilam'],
      'te': ['telugu', 'தெலுங்கு', 'తెలుగు'],
      'ml': ['malayalam', 'മലയാളം'],
      'kn': ['kannada', 'ಕನ್ನಡ'],
      'bn': ['bengali', 'bangla', 'বাংলা'],
      'gu': ['gujarati', 'ગુજરાતી'],
      'mr': ['marathi', 'मराठी'],
      'ur': ['urdu', 'اردو'],
      'ar': ['arabic', 'arabi', 'العربية'],
      'fr': ['french', 'français'],
      'de': ['german', 'deutsch'],
      'es': ['spanish', 'español'],
      'zh': ['chinese', 'mandarin', '中文'],
      'ja': ['japanese', '日本語'],
      'ko': ['korean', '한국어'],
      'pt': ['portuguese'],
      'it': ['italian'],
      'ru': ['russian'],
    };

    for (final entry in patterns.entries) {
      for (final keyword in entry.value) {
        if (lower.contains(keyword)) {
          return findLanguageByCode(entry.key);
        }
      }
    }
    return null;
  }

  /// Maps a backend Gemini-identified feature ID (e.g., from /api/assistant/chat)
  /// to a local executable [DiscoveredToolIntent].
  static DiscoveredToolIntent? intentFromFeatureId(
    String featureId,
    String prompt,
  ) {
    final normalized = featureId.trim().toLowerCase().replaceAll('-', '_');
    // First check if prompt already yields a rich intent with extracted params
    final fromPrompt = detectIntent(prompt);
    if (fromPrompt != null && fromPrompt.toolId == normalized) {
      return fromPrompt;
    }

    switch (normalized) {
      case 'pdf_to_word':
        return const DiscoveredToolIntent(
          toolId: 'pdf_to_word',
          toolName: 'PDF to Word',
          label: 'Convert PDF to Word (DOCX)',
          category: 'convert_from',
          targetFormat: 'docx',
          acknowledgment: "I'll convert your PDF into an editable Word document.",
        );
      case 'word_to_pdf':
        return const DiscoveredToolIntent(
          toolId: 'word_to_pdf',
          toolName: 'Word to PDF',
          label: 'Convert Word to PDF',
          category: 'convert_to',
          targetFormat: 'pdf',
          acknowledgment: "I'll convert your Word document into a formatted PDF.",
        );
      case 'pdf_merge':
        return const DiscoveredToolIntent(
          toolId: 'pdf_merge',
          toolName: 'Merge PDFs',
          label: 'Merge Multiple PDFs',
          category: 'organize',
          targetFormat: 'pdf',
          acknowledgment: "I'll merge your PDF documents into a single consolidated file.",
        );
      case 'pdf_split':
        return const DiscoveredToolIntent(
          toolId: 'pdf_split',
          toolName: 'Split PDF',
          label: 'Split PDF by Pages or Ranges',
          category: 'organize',
          targetFormat: 'pdf',
          acknowledgment: "I'll split your PDF into separate documents.",
        );
      case 'pdf_compress':
        return const DiscoveredToolIntent(
          toolId: 'pdf_compress',
          toolName: 'Compress PDF',
          label: 'Compress PDF Document',
          category: 'optimize',
          params: {'level': 'medium'},
          targetFormat: 'pdf',
          acknowledgment: "I'll compress your PDF document to significantly reduce its size.",
        );
      case 'pdf_to_excel':
        return const DiscoveredToolIntent(
          toolId: 'pdf_to_excel',
          toolName: 'PDF to Excel',
          label: 'Convert PDF to Excel (XLSX)',
          category: 'convert_from',
          targetFormat: 'xlsx',
          acknowledgment: "I'll convert your PDF tables into an Excel spreadsheet.",
        );
      case 'pdf_to_powerpoint':
        return const DiscoveredToolIntent(
          toolId: 'pdf_to_powerpoint',
          toolName: 'PDF to PowerPoint',
          label: 'Convert PDF to PowerPoint (PPTX)',
          category: 'convert_from',
          targetFormat: 'pptx',
          acknowledgment: "I'll convert your PDF pages into PowerPoint presentation slides.",
        );
      case 'pdf_to_jpg':
        return const DiscoveredToolIntent(
          toolId: 'pdf_to_jpg',
          toolName: 'PDF to JPG',
          label: 'Convert PDF to JPG Images',
          category: 'convert_from',
          targetFormat: 'jpg',
          acknowledgment: "I'll convert your PDF pages into high-resolution JPG images.",
        );
      case 'pdf_to_pdfa':
        return const DiscoveredToolIntent(
          toolId: 'pdf_to_pdfa',
          toolName: 'PDF to PDF/A',
          label: 'Convert PDF to PDF/A',
          category: 'convert_from',
          targetFormat: 'pdf',
          acknowledgment: "I'll convert your PDF into ISO-archival PDF/A format.",
        );
      case 'pdf_to_png':
        return const DiscoveredToolIntent(
          toolId: 'pdf_to_png',
          toolName: 'PDF to PNG',
          label: 'Convert PDF to PNG Images',
          category: 'convert_from',
          targetFormat: 'png',
          acknowledgment: "I'll render your PDF pages as transparent PNG images.",
        );
      case 'pdf_to_text':
        return const DiscoveredToolIntent(
          toolId: 'pdf_to_text',
          toolName: 'PDF to Text',
          label: 'Extract Plain Text (TXT)',
          category: 'convert_from',
          targetFormat: 'txt',
          acknowledgment: "I'll extract the plain text content from your PDF document.",
        );
      case 'pdf_to_markdown':
        return const DiscoveredToolIntent(
          toolId: 'pdf_to_markdown',
          toolName: 'PDF to Markdown',
          label: 'Convert to Structured Markdown (MD)',
          category: 'convert_from',
          targetFormat: 'md',
          acknowledgment: "I'll convert your PDF structure and headings into clean Markdown.",
        );
      case 'pdf_extract_images':
        return const DiscoveredToolIntent(
          toolId: 'pdf_extract_images',
          toolName: 'Extract Images',
          label: 'Extract Embedded Images from PDF',
          category: 'convert_from',
          targetFormat: 'zip',
          acknowledgment: "I'll extract all embedded image assets from your PDF.",
        );
      case 'excel_to_pdf':
        return const DiscoveredToolIntent(
          toolId: 'excel_to_pdf',
          toolName: 'Excel to PDF',
          label: 'Convert Excel to PDF',
          category: 'convert_to',
          targetFormat: 'pdf',
          acknowledgment: "I'll convert your spreadsheet table into a PDF document.",
        );
      case 'powerpoint_to_pdf':
        return const DiscoveredToolIntent(
          toolId: 'powerpoint_to_pdf',
          toolName: 'PowerPoint to PDF',
          label: 'Convert PowerPoint to PDF',
          category: 'convert_to',
          targetFormat: 'pdf',
          acknowledgment: "I'll convert your PowerPoint presentation into a PDF document.",
        );
      case 'jpg_to_pdf':
        return const DiscoveredToolIntent(
          toolId: 'jpg_to_pdf',
          toolName: 'Image to PDF',
          label: 'Convert Image to PDF',
          category: 'convert_to',
          targetFormat: 'pdf',
          acknowledgment: "I'll assemble your images into a PDF document.",
        );
      case 'html_to_pdf':
        return const DiscoveredToolIntent(
          toolId: 'html_to_pdf',
          toolName: 'HTML to PDF',
          label: 'Convert HTML to PDF',
          category: 'convert_to',
          targetFormat: 'pdf',
          acknowledgment: "I'll convert your HTML document into a PDF file.",
        );
      case 'csv_to_pdf':
        return const DiscoveredToolIntent(
          toolId: 'csv_to_pdf',
          toolName: 'CSV to PDF',
          label: 'Convert CSV to PDF Table',
          category: 'convert_to',
          targetFormat: 'pdf',
          acknowledgment: "I'll format your CSV data into a styled PDF table.",
        );
      case 'txt_to_pdf':
        return const DiscoveredToolIntent(
          toolId: 'txt_to_pdf',
          toolName: 'Text to PDF',
          label: 'Convert Text to PDF',
          category: 'convert_to',
          targetFormat: 'pdf',
          acknowledgment: "I'll format your plain text into a PDF document.",
        );
      case 'epub_to_pdf':
        return const DiscoveredToolIntent(
          toolId: 'epub_to_pdf',
          toolName: 'EPUB to PDF',
          label: 'Convert EPUB eBook to PDF',
          category: 'convert_to',
          targetFormat: 'pdf',
          acknowledgment: "I'll convert your EPUB book pages into a PDF.",
        );
      case 'pdf_grayscale':
        return const DiscoveredToolIntent(
          toolId: 'pdf_grayscale',
          toolName: 'Grayscale PDF',
          label: 'Convert PDF to Grayscale',
          category: 'optimize',
          targetFormat: 'pdf',
          acknowledgment: "I'll convert all color pages and graphics to clean monochrome grayscale.",
        );
      case 'pdf_flatten':
        return const DiscoveredToolIntent(
          toolId: 'pdf_flatten',
          toolName: 'Flatten PDF',
          label: 'Flatten Form Fields and Annotations',
          category: 'optimize',
          targetFormat: 'pdf',
          acknowledgment: "I'll flatten all annotations and interactive form fields into non-editable page content.",
        );
      case 'pdf_rotate':
        return const DiscoveredToolIntent(
          toolId: 'pdf_rotate',
          toolName: 'Rotate PDF',
          label: 'Rotate PDF Pages',
          category: 'edit',
          params: {'angle': 90},
          targetFormat: 'pdf',
          acknowledgment: "I'll rotate your PDF pages.",
        );
      case 'pdf_reverse_pages':
        return const DiscoveredToolIntent(
          toolId: 'pdf_reverse_pages',
          toolName: 'Reverse Pages',
          label: 'Reverse PDF Page Order',
          category: 'organize',
          targetFormat: 'pdf',
          acknowledgment: "I'll reverse the page order of your PDF.",
        );
      case 'pdf_protect':
        return const DiscoveredToolIntent(
          toolId: 'pdf_protect',
          toolName: 'Protect PDF',
          label: 'Encrypt PDF with Password',
          category: 'security',
          targetFormat: 'pdf',
          acknowledgment: "I'll protect your PDF with password encryption.",
        );
      case 'pdf_unlock':
        return const DiscoveredToolIntent(
          toolId: 'pdf_unlock',
          toolName: 'Unlock PDF',
          label: 'Remove PDF Password',
          category: 'security',
          targetFormat: 'pdf',
          acknowledgment: "I'll unlock your PDF document.",
        );
      case 'pdf_watermark':
      case 'add-watermark':
        return const DiscoveredToolIntent(
          toolId: 'pdf_watermark',
          toolName: 'Add Watermark',
          label: 'Add Watermark to PDF',
          category: 'edit',
          targetFormat: 'pdf',
          acknowledgment: "Configure your watermark options for your PDF and tap Apply Watermark.",
        );
      case 'pdf_organize':
      case 'organize-pdf':
        return const DiscoveredToolIntent(
          toolId: 'pdf_organize',
          toolName: 'Organize PDF',
          label: 'Reorder, Rotate & Delete PDF Pages',
          category: 'organize',
          targetFormat: 'pdf',
          acknowledgment: 'Opening Organize PDF so you can reorder, rotate, or delete pages.',
        );
      case 'pdf_scan_to_pdf':
      case 'scan-to-pdf':
        return const DiscoveredToolIntent(
          toolId: 'pdf_scan_to_pdf',
          toolName: 'Scan to PDF',
          label: 'Scan Physical Pages to PDF',
          category: 'organize',
          targetFormat: 'pdf',
          acknowledgment: 'Opening Scan to PDF so you can capture pages and generate a PDF.',
        );
      case 'pdf_page_numbers':
      case 'add-page-numbers':
        return const DiscoveredToolIntent(
          toolId: 'pdf_page_numbers',
          toolName: 'Add Page Numbers',
          label: 'Add Page Numbers to PDF',
          category: 'edit',
          targetFormat: 'pdf',
          acknowledgment: 'Configure page numbering options for your PDF and tap Apply Page Numbers.',
        );
      case 'pdf_crop':
      case 'crop-pdf':
        return const DiscoveredToolIntent(
          toolId: 'pdf_crop',
          toolName: 'Crop PDF',
          label: 'Crop PDF Page Margins',
          category: 'edit',
          targetFormat: 'pdf',
          acknowledgment: 'Adjust crop margins on the preview and tap Apply Crop.',
        );
      case 'pdf_edit':
      case 'edit-pdf':
        return const DiscoveredToolIntent(
          toolId: 'pdf_edit',
          toolName: 'Edit PDF',
          label: 'Edit & Annotate PDF',
          category: 'edit',
          targetFormat: 'pdf',
          acknowledgment: 'Opening Edit PDF so you can add text, images, highlights, and annotations.',
        );
      case 'pdf_ocr':
      case 'ocr_pdf':
      case 'ocr-pdf':
      case 'ocr_text_recognition':
        return const DiscoveredToolIntent(
          toolId: 'pdf_ocr',
          toolName: 'OCR PDF',
          label: 'OCR PDF (PDF to Editable Text)',
          category: 'intelligence',
          targetFormat: 'txt',
          acknowledgment: 'Opening OCR PDF options for your document.',
        );
      case 'pdf_remove_pages':
      case 'remove_pages':
      case 'remove-pages':
        return const DiscoveredToolIntent(
          toolId: 'pdf_remove_pages',
          toolName: 'Remove Pages',
          label: 'Remove Selected Pages from PDF',
          category: 'organize',
          targetFormat: 'pdf',
          acknowledgment: 'Opening Remove Pages so you can select which pages to remove.',
        );
      case 'pdf_extract_pages':
      case 'extract_pages':
      case 'extract-pages':
        return const DiscoveredToolIntent(
          toolId: 'pdf_extract_pages',
          toolName: 'Extract Pages',
          label: 'Extract Selected Pages into New PDF',
          category: 'organize',
          targetFormat: 'pdf',
          acknowledgment: 'Opening Extract Pages so you can preview and select pages to extract.',
        );
      case 'pdf_repair':
      case 'repair_pdf':
      case 'repair-pdf':
        return const DiscoveredToolIntent(
          toolId: 'pdf_repair',
          toolName: 'Repair PDF',
          label: 'Repair Corrupted PDF',
          category: 'optimize',
          targetFormat: 'pdf',
          acknowledgment: 'Opening Repair PDF options for your document.',
        );
      case 'pdf_split_by_size':
      case 'split_by_size':
        return const DiscoveredToolIntent(
          toolId: 'pdf_split_by_size',
          toolName: 'Split by Size',
          label: 'Split PDF by Target Size',
          category: 'organize',
          targetFormat: 'pdf',
          acknowledgment: 'Choose the maximum target size (KB/MB) for each split PDF part.',
        );
      case 'pdf_split_by_text':
      case 'split_by_text':
        return const DiscoveredToolIntent(
          toolId: 'pdf_split_by_text',
          toolName: 'Split by Text',
          label: 'Split PDF by Text Keyword',
          category: 'organize',
          targetFormat: 'pdf',
          acknowledgment: 'Enter the keyword or text phrase to detect split boundaries.',
        );
      case 'pdf_split_in_half':
      case 'split_in_half':
        return const DiscoveredToolIntent(
          toolId: 'pdf_split_in_half',
          toolName: 'Split in Half',
          label: 'Split PDF in Half',
          category: 'organize',
          targetFormat: 'pdf',
          acknowledgment: 'Review the page count and confirm splitting the PDF into two halves.',
        );
      case 'pdf_split_by_bookmarks':
      case 'split_by_bookmarks':
        return const DiscoveredToolIntent(
          toolId: 'pdf_split_by_bookmarks',
          toolName: 'Split by Bookmarks',
          label: 'Split PDF by Bookmarks',
          category: 'organize',
          targetFormat: 'pdf',
          acknowledgment: 'Select the bookmarks or outline level to split your PDF.',
        );
      case 'pdf_resize':
      case 'resize_pdf':
        return const DiscoveredToolIntent(
          toolId: 'pdf_resize',
          toolName: 'Resize PDF',
          label: 'Resize PDF Pages',
          category: 'organize',
          targetFormat: 'pdf',
          acknowledgment: 'Select target page size, orientation, and scaling options.',
        );
      case 'pdf_remove_annotations':
      case 'remove_annotations':
        return const DiscoveredToolIntent(
          toolId: 'pdf_remove_annotations',
          toolName: 'Remove Annotations',
          label: 'Remove PDF Annotations',
          category: 'edit',
          targetFormat: 'pdf',
          acknowledgment: 'Inspecting annotations in your PDF so you can choose what to remove.',
        );
      case 'pdf_deskew':
      case 'deskew_pdf':
        return const DiscoveredToolIntent(
          toolId: 'pdf_deskew',
          toolName: 'Deskew PDF',
          label: 'Deskew & Straighten Pages',
          category: 'optimize',
          targetFormat: 'pdf',
          acknowledgment: 'Configure or auto-detect page skew correction.',
        );
      case 'pdf_flip':
      case 'flip_pdf':
        return const DiscoveredToolIntent(
          toolId: 'pdf_flip',
          toolName: 'Flip PDF',
          label: 'Flip PDF Pages',
          category: 'edit',
          targetFormat: 'pdf',
          acknowledgment: 'Choose horizontal, vertical, or both-axis page flipping.',
        );
      case 'pdf_header_footer':
      case 'header_footer':
        return const DiscoveredToolIntent(
          toolId: 'pdf_header_footer',
          toolName: 'Header & Footer',
          label: 'Add Headers & Footers',
          category: 'edit',
          targetFormat: 'pdf',
          acknowledgment: 'Configure your header and footer text, dates, and page macros.',
        );
      case 'pdf_nup':
      case 'nup_pdf':
        return const DiscoveredToolIntent(
          toolId: 'pdf_nup',
          toolName: 'N-up PDF',
          label: 'Arrange Multiple Pages Per Sheet',
          category: 'organize',
          targetFormat: 'pdf',
          acknowledgment: 'Configure N-up grid layout and sheet size.',
        );
      case 'pdf_rename':
      case 'rename_pdf':
        return const DiscoveredToolIntent(
          toolId: 'pdf_rename',
          toolName: 'Rename PDF',
          label: 'Rename PDF Document',
          category: 'organize',
          targetFormat: 'pdf',
          acknowledgment: 'Enter the new filename for your PDF without modifying its contents.',
        );
      case 'rtf_to_pdf':
        return const DiscoveredToolIntent(
          toolId: 'rtf_to_pdf',
          toolName: 'RTF to PDF',
          label: 'Convert RTF to PDF',
          category: 'convert_to',
          targetFormat: 'pdf',
          acknowledgment: "I'll convert your RTF document to PDF.",
        );
      case 'hwp_to_pdf':
        return const DiscoveredToolIntent(
          toolId: 'hwp_to_pdf',
          toolName: 'HWP to PDF',
          label: 'Convert HWP to PDF',
          category: 'convert_to',
          targetFormat: 'pdf',
          acknowledgment: "I'll convert your HWP/HWPX document to PDF.",
        );
      case 'zip_to_pdf':
        return const DiscoveredToolIntent(
          toolId: 'zip_to_pdf',
          toolName: 'ZIP to PDF',
          label: 'Convert ZIP Archive to PDF',
          category: 'convert_to',
          targetFormat: 'pdf',
          acknowledgment: "I'll extract supported files from the ZIP archive and convert them to PDF.",
        );
      case 'pages_to_pdf':
        return const DiscoveredToolIntent(
          toolId: 'pages_to_pdf',
          toolName: 'Pages to PDF',
          label: 'Convert Apple Pages to PDF',
          category: 'convert_to',
          targetFormat: 'pdf',
          acknowledgment: "I'll convert your Apple Pages document to PDF.",
        );
      case 'odt_to_pdf':
        return const DiscoveredToolIntent(
          toolId: 'odt_to_pdf',
          toolName: 'ODT to PDF',
          label: 'Convert ODT to PDF',
          category: 'convert_to',
          targetFormat: 'pdf',
          acknowledgment: "I'll convert your OpenDocument Text (.odt) file to PDF.",
        );
      case 'ods_to_pdf':
        return const DiscoveredToolIntent(
          toolId: 'ods_to_pdf',
          toolName: 'ODS to PDF',
          label: 'Convert ODS to PDF',
          category: 'convert_to',
          targetFormat: 'pdf',
          acknowledgment: "I'll convert your OpenDocument Spreadsheet (.ods) file to PDF.",
        );
      case 'odp_to_pdf':
        return const DiscoveredToolIntent(
          toolId: 'odp_to_pdf',
          toolName: 'ODP to PDF',
          label: 'Convert ODP to PDF',
          category: 'convert_to',
          targetFormat: 'pdf',
          acknowledgment: "I'll convert your OpenDocument Presentation (.odp) file to PDF.",
        );
      case 'pdf_annotator':
        return const DiscoveredToolIntent(
          toolId: 'pdf_annotator',
          toolName: 'PDF Annotator',
          label: 'Annotate & Markup PDF',
          category: 'edit',
          targetFormat: 'pdf',
          acknowledgment: 'Opening PDF Annotator so you can add highlights, comments, and drawings.',
        );
      case 'pdf_reader':
        return const DiscoveredToolIntent(
          toolId: 'pdf_reader',
          toolName: 'PDF Reader',
          label: 'Open in PDF Reader',
          category: 'view',
          targetFormat: 'pdf',
          acknowledgment: 'Preparing your PDF for reading, search, zoom, and navigation.',
        );
      case 'pdf_share':
      case 'share_pdf':
        return const DiscoveredToolIntent(
          toolId: 'pdf_share',
          toolName: 'Share PDF',
          label: 'Share PDF via Android Share Sheet',
          category: 'share',
          targetFormat: 'pdf',
          acknowledgment: 'Opening the native Android share sheet for your PDF.',
        );
      case 'request_signatures':
        return const DiscoveredToolIntent(
          toolId: 'request_signatures',
          toolName: 'Request Signatures',
          label: 'Send Electronic Signature Request',
          category: 'security',
          targetFormat: 'pdf',
          acknowledgment: 'Enter recipient details and confirm before sending the signature request.',
        );
      case 'pdf_sign':
      case 'sign_pdf':
        return const DiscoveredToolIntent(
          toolId: 'pdf_sign',
          toolName: 'Sign PDF',
          label: 'Sign PDF Document',
          category: 'security',
          targetFormat: 'pdf',
          acknowledgment: 'Configure or draw your electronic signature and confirm before signing.',
        );
      case 'pdf_bates_numbering':
      case 'bates_numbering':
        return const DiscoveredToolIntent(
          toolId: 'pdf_bates_numbering',
          toolName: 'Bates Numbering',
          label: 'Apply Sequential Bates Numbers',
          category: 'organize',
          targetFormat: 'pdf',
          acknowledgment: 'Configure Bates prefix, starting number, padding, and placement.',
        );
      case 'pdf_create_bookmarks':
      case 'create_bookmarks':
        return const DiscoveredToolIntent(
          toolId: 'pdf_create_bookmarks',
          toolName: 'Create Bookmarks',
          label: 'Add PDF Bookmarks',
          category: 'organize',
          targetFormat: 'pdf',
          acknowledgment: 'Add bookmark titles and target pages to embed into your PDF.',
        );
      case 'ai_question_generator':
      case 'pdf_question_generator':
        return const DiscoveredToolIntent(
          toolId: 'ai_question_generator',
          toolName: 'AI Question Generator',
          label: 'Generate Questions & Answers',
          category: 'intelligence',
          targetFormat: 'txt',
          acknowledgment: 'Configure question count, difficulty, and types to generate Q&A from your PDF.',
        );
      case 'automated_workflows':
        return const DiscoveredToolIntent(
          toolId: 'automated_workflows',
          toolName: 'Automated Workflows',
          label: 'Build & Run Automated Workflow',
          category: 'workflow',
          targetFormat: 'pdf',
          acknowledgment: 'Select and order the document operations for your automated workflow.',
        );
      case 'pdf_alternate_mix':
      case 'alternate_mix':
        return const DiscoveredToolIntent(
          toolId: 'pdf_alternate_mix',
          toolName: 'Alternate & Mix',
          label: 'Alternate & Mix PDFs',
          category: 'organize',
          targetFormat: 'pdf',
          acknowledgment: 'Configure the file order and alternating page sequence for your PDFs.',
        );
      case 'pdf_translator':
      case 'pdf_translate':
        final detectedLang = detectLanguageFromPrompt(prompt);
        return DiscoveredToolIntent(
          toolId: 'pdf_translate',
          toolName: 'Translate PDF',
          label: 'Translate PDF',
          category: 'intelligence',
          params: detectedLang != null
              ? {'targetLanguage': detectedLang.code, 'languageName': detectedLang.name}
              : const {},
          targetFormat: 'pdf',
          acknowledgment: 'Choose translation options and confirm.',
        );
      case 'pdf_edit_metadata':
      case 'edit_metadata':
        return const DiscoveredToolIntent(
          toolId: 'pdf_edit_metadata',
          toolName: 'Edit PDF Metadata',
          label: 'Edit PDF Metadata Fields',
          category: 'organize',
          targetFormat: 'pdf',
          acknowledgment: 'Inspect and edit Title, Author, Subject, Keywords, and Creator metadata.',
        );
      case 'pdf_edit_metadata':
      case 'edit_metadata':
        return const DiscoveredToolIntent(
          toolId: 'pdf_edit_metadata',
          toolName: 'Edit PDF Metadata',
          label: 'Edit PDF Metadata Fields',
          category: 'organize',
          targetFormat: 'pdf',
          acknowledgment: 'Inspect and edit Title, Author, Subject, Keywords, and Creator metadata.',
        );
      case 'pdf_compare':
      case 'compare_pdf':
        return const DiscoveredToolIntent(
          toolId: 'pdf_compare',
          toolName: 'Compare PDF',
          label: 'Compare Two PDFs',
          category: 'intelligence',
          targetFormat: 'pdf',
          acknowledgment: 'Compare both PDF documents for page differences and similarity.',
        );
      case 'pdf_redact':
      case 'redact_pdf':
        return const DiscoveredToolIntent(
          toolId: 'pdf_redact',
          toolName: 'Redact PDF',
          label: 'Permanently Redact Sensitive Info',
          category: 'security',
          targetFormat: 'pdf',
          acknowledgment: 'Select sensitive categories or keywords to permanently redact from your PDF.',
        );
      case 'ai_pdf_summarizer':
      case 'ai-summarizer':
      case 'summarize_pdf':
      case 'pdf_summarize':
        return const DiscoveredToolIntent(
          toolId: 'pdf_summarize',
          toolName: 'AI PDF Summarizer',
          label: 'Summarize PDF Document',
          category: 'intelligence',
          targetFormat: 'txt',
          acknowledgment: 'Choose your summary style and language to analyze your PDF.',
        );
      case 'add-images':
      case 'pdf_add_images':
        return const DiscoveredToolIntent(
          toolId: 'add-images',
          toolName: 'Add Images & Stamps',
          label: 'Add Images & Stamps to PDF',
          category: 'edit',
          targetFormat: 'pdf',
          acknowledgment:
              'Attach or choose images and stamps, configure placement and size, and apply to your PDF.',
        );
      case 'add-shapes':
      case 'pdf_add_shapes':
        return const DiscoveredToolIntent(
          toolId: 'add-shapes',
          toolName: 'Add Shapes',
          label: 'Add Vector Shapes to PDF',
          category: 'edit',
          targetFormat: 'pdf',
          acknowledgment:
              'Select shapes, colors, border thickness, fill, and placement on your PDF.',
        );
      default:
        return null;
    }
  }

  /// Executes the selected tool against an actual document file on device,
  /// updating status through the [onStageChange] callback.
  static Future<ToolExecutionResult> executeTool({
    required String toolId,
    required File inputFile,
    List<File>? additionalFiles,
    Map<String, dynamic> params = const {},
    void Function(String stage)? onStageChange,
  }) async {
    if (!inputFile.existsSync()) {
      return ToolExecutionResult.failure(
        toolId: toolId,
        toolName: toolId,
        errorMessage: 'The input file "${inputFile.path}" could not be found.',
      );
    }

    final originalName = inputFile.path.split(RegExp(r'[/\\]')).last;
    final cleanBaseName = originalName.replaceAll(RegExp(r'\.[a-zA-Z0-9]+$'), '');

    try {
      onStageChange?.call('Preparing input file');
      await Future.delayed(const Duration(milliseconds: 250));

      onStageChange?.call('Processing document structure');

      final rawResult = await _executeToolInternal(
        toolId: toolId,
        inputFile: inputFile,
        originalName: originalName,
        cleanBaseName: cleanBaseName,
        additionalFiles: additionalFiles,
        params: params,
        onStageChange: onStageChange,
      );

      if (!rawResult.success) {
        return rawResult;
      }

      onStageChange?.call('Validating output file');
      return await validateOutputFile(rawResult);
    } catch (e) {
      debugPrint('[AI-ORCHESTRATOR] Execution error: $e');
      return ToolExecutionResult.failure(
        toolId: toolId,
        toolName: toolId,
        errorMessage: e.toString().replaceFirst('Exception: ', ''),
      );
    }
  }

  /// Validates that the generated output file exists, is non-empty, and opens cleanly.
  static Future<ToolExecutionResult> validateOutputFile(
    ToolExecutionResult result,
  ) async {
    if (!result.success) return result;

    final path = result.outputFilePath;
    if (path == null || path.trim().isEmpty) {
      return ToolExecutionResult.failure(
        toolId: result.toolId,
        toolName: result.toolName,
        errorMessage: 'No output file path was produced.',
      );
    }

    final file = File(path);
    if (!await file.exists()) {
      return ToolExecutionResult.failure(
        toolId: result.toolId,
        toolName: result.toolName,
        errorMessage: 'Generated output file does not exist on device.',
      );
    }

    final size = await file.length();
    if (size <= 0) {
      return ToolExecutionResult.failure(
        toolId: result.toolId,
        toolName: result.toolName,
        errorMessage: 'Generated output file is empty (0 bytes).',
      );
    }

    try {
      final lower = path.toLowerCase();
      final bytes = await file.readAsBytes();

      if (lower.endsWith('.pdf')) {
        if (result.toolId == 'pdf_protect') {
          if (bytes.length < 5 || String.fromCharCodes(bytes.take(5)) != '%PDF-') {
            return ToolExecutionResult.failure(
              toolId: result.toolId,
              toolName: result.toolName,
              errorMessage: 'Generated protected PDF has an invalid header.',
            );
          }
        } else {
          final doc = sf.PdfDocument(inputBytes: bytes);
          final pageCount = doc.pages.count;
          doc.dispose();
          if (pageCount <= 0) {
            return ToolExecutionResult.failure(
              toolId: result.toolId,
              toolName: result.toolName,
              errorMessage: 'Generated PDF has 0 pages.',
            );
          }
        }
      } else if (lower.endsWith('.zip') ||
          lower.endsWith('.docx') ||
          lower.endsWith('.xlsx') ||
          lower.endsWith('.pptx')) {
        if (bytes.length < 4 || bytes[0] != 0x50 || bytes[1] != 0x4B) {
          return ToolExecutionResult.failure(
            toolId: result.toolId,
            toolName: result.toolName,
            errorMessage: 'Generated archive/Office file has an invalid header.',
          );
        }
      } else if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
        if (bytes.length < 3 || bytes[0] != 0xFF || bytes[1] != 0xD8) {
          return ToolExecutionResult.failure(
            toolId: result.toolId,
            toolName: result.toolName,
            errorMessage: 'Generated JPEG image is invalid.',
          );
        }
      } else if (lower.endsWith('.png')) {
        if (bytes.length < 4 ||
            bytes[0] != 0x89 ||
            bytes[1] != 0x50 ||
            bytes[2] != 0x4E ||
            bytes[3] != 0x47) {
          return ToolExecutionResult.failure(
            toolId: result.toolId,
            toolName: result.toolName,
            errorMessage: 'Generated PNG image is invalid.',
          );
        }
      }
    } catch (e) {
      return ToolExecutionResult.failure(
        toolId: result.toolId,
        toolName: result.toolName,
        errorMessage: 'Generated output file failed validation: ${e.toString().replaceFirst('Exception: ', '')}',
      );
    }

    return ToolExecutionResult(
      success: true,
      toolId: result.toolId,
      toolName: result.toolName,
      outputFilePath: result.outputFilePath,
      outputFileName: result.outputFileName,
      outputFileSize: size,
      originalFileSize: result.originalFileSize,
      reductionPercentage: result.reductionPercentage,
      outputMimeType: result.outputMimeType,
      completionMessage: result.completionMessage,
      targetMet: result.targetMet,
      targetExplanation: result.targetExplanation,
      requestedTargetSizeBytes: result.requestedTargetSizeBytes,
      generatedFiles: result.generatedFiles,
      textContent: result.textContent,
      detectedSourceLanguage: result.detectedSourceLanguage,
      stepResults: result.stepResults,
      zipFilePath: result.zipFilePath,
      extraData: result.extraData,
    );
  }

  static String _requireOutputPath(String? outPath, String toolName) {
    if (outPath == null || outPath.trim().isEmpty) {
      throw Exception('$toolName did not produce an output file.');
    }
    final file = File(outPath);
    if (!file.existsSync() || file.lengthSync() == 0) {
      throw Exception('$toolName output file is missing or empty.');
    }
    return outPath;
  }

  static Future<ToolExecutionResult> _executeToolInternal({
    required String toolId,
    required File inputFile,
    required String originalName,
    required String cleanBaseName,
    List<File>? additionalFiles,
    Map<String, dynamic> params = const {},
    void Function(String stage)? onStageChange,
  }) async {
    switch (toolId) {
        // -------------------------------------------------------------
        // CONVERT FROM PDF / IMAGE TO WORD
        // -------------------------------------------------------------
        case 'pdf_to_word':
        case 'image_to_word':
          if (_isImageFile(inputFile.path)) {
            return await _convertImageToWordViaOcr(
              inputFile: inputFile,
              originalName: originalName,
              cleanBaseName: cleanBaseName,
              toolId: toolId,
              onStageChange: onStageChange,
            );
          }
          onStageChange?.call('Generating Word (DOCX) document');
          final res = await PdfConversionApiService.convertPdfToWord(
            file: inputFile,
            outputTitle: '${cleanBaseName}_Converted',
          );
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'PDF to Word',
            outputFilePath: res.outputFile.path,
            outputFileName: res.outputFile.path.split(RegExp(r'[/\\]')).last,
            outputFileSize: res.outputFile.lengthSync(),
            outputMimeType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
            completionMessage: 'Your Word document is ready.',
          );

        case 'pdf_to_excel':
          onStageChange?.call('Extracting tables and generating Excel (XLSX)');
          final res = await PdfConversionApiService.convertPdfToExcel(
            file: inputFile,
            outputTitle: '${cleanBaseName}_Converted',
          );
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'PDF to Excel',
            outputFilePath: res.outputFile.path,
            outputFileName: res.outputFile.path.split(RegExp(r'[/\\]')).last,
            outputFileSize: res.outputFile.lengthSync(),
            outputMimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
            completionMessage: 'Your Excel spreadsheet is ready.',
          );

        case 'pdf_to_powerpoint':
          onStageChange?.call('Formatting 16:9 slides and generating PPTX');
          final res = await PdfConversionApiService.convertPdfToPowerpoint(
            file: inputFile,
            outputTitle: '${cleanBaseName}_Converted',
          );
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'PDF to PowerPoint',
            outputFilePath: res.outputFile.path,
            outputFileName: res.outputFile.path.split(RegExp(r'[/\\]')).last,
            outputFileSize: res.outputFile.lengthSync(),
            outputMimeType: 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
            completionMessage: 'Your PowerPoint presentation is ready.',
          );

        case 'pdf_to_jpg':
          onStageChange?.call('Rendering PDF pages as JPG images');
          final res = await LocalPdfService.pdfToJpg(inputFile);
          final firstImage = res.zipFile ?? (res.imageFiles.isNotEmpty ? res.imageFiles.first : inputFile);
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'PDF to JPG',
            outputFilePath: firstImage.path,
            outputFileName: firstImage.path.split(RegExp(r'[/\\]')).last,
            outputFileSize: firstImage.lengthSync(),
            outputMimeType: res.zipFile != null ? 'application/zip' : 'image/jpeg',
            completionMessage: 'Successfully converted ${res.totalImages} pages to JPG images.',
          );

        case 'pdf_to_pdfa':
          final conformance = (params['conformance'] ?? 'PDF/A-2b').toString();
          onStageChange?.call('Converting PDF to archival $conformance standard');
          final res = await LocalPdfService.pdfToPdfA(
            inputFile,
            conformance: conformance,
          );
          final outPath = _requireOutputPath(res.document.storagePath, 'PDF to PDF/A');
          final outBytes = await File(outPath).readAsBytes();
          final outLatin = String.fromCharCodes(outBytes);
          final hasOutputIntent = outLatin.contains('/OutputIntents');
          final hasXmpPart = outLatin.contains('pdfaid:part');
          final isUnencrypted = !outLatin.contains('/Encrypt');
          final isCompliant = hasOutputIntent && hasXmpPart && isUnencrypted;
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'PDF to PDF/A',
            outputFilePath: outPath,
            outputFileName: outPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: outBytes.length,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            extraData: {
              'conformance': conformance,
              'isCompliant': isCompliant,
              'hasOutputIntent': hasOutputIntent,
              'hasXmpPart': hasXmpPart,
              'isUnencrypted': isUnencrypted,
            },
            completionMessage: isCompliant
                ? 'Converted to $conformance (Verified: OutputIntent + XMP metadata embedded, unencrypted, ${res.pageCount} page(s)).'
                : 'Converted to $conformance (${res.pageCount} page(s)).',
          );

        case 'pdf_to_png':
          onStageChange?.call('Rendering pages to transparent PNG images');
          final res = await ExtractionFormatEngine.pdfToPng(file: inputFile);
          if (res.imageFiles.isEmpty && res.zipFile == null) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'PDF to PNG',
              errorMessage: 'No PNG images could be rendered from "$originalName".',
            );
          }
          final firstImg = res.zipFile ?? res.imageFiles.first;
          final genFiles = res.imageFiles
              .where((f) => f.existsSync())
              .map((f) => {
                    'path': f.path,
                    'name': f.path.split(RegExp(r'[/\\]')).last,
                    'size': f.lengthSync(),
                    'mimeType': 'image/png',
                  })
              .toList();
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'PDF to PNG',
            outputFilePath: firstImg.path,
            outputFileName: firstImg.path.split(RegExp(r'[/\\]')).last,
            outputFileSize: firstImg.lengthSync(),
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: res.zipFile != null ? 'application/zip' : 'image/png',
            zipFilePath: res.zipFile?.path,
            generatedFiles: genFiles.isNotEmpty ? genFiles : null,
            completionMessage: 'Successfully extracted ${res.imageFiles.length} PNG image(s).',
          );

        case 'pdf_to_text':
          onStageChange?.call('Extracting full unicode text');
          final res = await ExtractionFormatEngine.pdfToText(file: inputFile);
          final outFile = res.txtFile ??
              (await () async {
                final dir = await LocalStorageService.getLocalVaultDirectory();
                final f = File('${dir.path}${Platform.pathSeparator}${cleanBaseName}_Extracted.txt');
                await f.writeAsString(res.fullText);
                return f;
              }());
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'PDF to Text',
            outputFilePath: outFile.path,
            outputFileName: outFile.path.split(RegExp(r'[/\\]')).last,
            outputFileSize: outFile.lengthSync(),
            outputMimeType: 'text/plain',
            completionMessage: 'Extracted ${res.totalCharacters} characters across ${res.pages.length} pages.',
          );

        case 'pdf_to_markdown':
          onStageChange?.call('Extracting text & synthesizing Markdown');
          final bytes = await inputFile.readAsBytes();
          final mdResult = await LocalPdfIntelligenceService.convertToMarkdownOnDevice(
            bytes,
            originalName,
          );
          if (mdResult.markdown.trim().isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'PDF to Markdown',
              errorMessage: 'Could not extract readable text from "$originalName".',
            );
          }
          final outFile = await LocalPdfIntelligenceService.saveMarkdownFile(
            mdResult.markdown,
            cleanBaseName,
          );
          final limitationNote = mdResult.unprocessablePages.isNotEmpty
              ? ' (Note: complex or image-only layout on page(s) ${mdResult.unprocessablePages.join(", ")} had limited text extraction.)'
              : '';
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'PDF to Markdown',
            outputFilePath: outFile.path,
            outputFileName: outFile.path.split(RegExp(r'[/\\]')).last,
            outputFileSize: outFile.lengthSync(),
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'text/markdown',
            textContent: mdResult.markdown,
            extraData: {
              'headingCount': mdResult.headingCount,
              'tableCount': mdResult.tableCount,
              'wordCount': mdResult.wordCount,
              'pageCount': mdResult.pageCount,
              'unprocessablePages': mdResult.unprocessablePages,
            },
            completionMessage:
                'Your PDF has been successfully converted to Markdown.$limitationNote',
          );

        case 'pdf_extract_images':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Extract Images',
              errorMessage: 'Image extraction requires explicit user confirmation.',
            );
          }
          onStageChange?.call('Extracting embedded graphics & photos');
          List<int>? extractPages;
          final rawExtractRange = params['pageRange']?.toString().trim() ?? '';
          if (rawExtractRange.isNotEmpty) {
            final b = await inputFile.readAsBytes();
            final d = sf.PdfDocument(inputBytes: b);
            final maxP = d.pages.count;
            d.dispose();
            extractPages = PageRangeParser.parse(rawExtractRange, maxP).toList()..sort();
            if (extractPages.isEmpty) {
              return ToolExecutionResult.failure(
                toolId: toolId,
                toolName: 'Extract Images',
                errorMessage: 'Page range "$rawExtractRange" has no valid pages (1-$maxP).',
              );
            }
          }
          final res = await ExtractionFormatEngine.extractImages(
            file: inputFile,
            pageNumbers: extractPages,
          );
          if (res.images.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Extract Images',
              errorMessage: 'No embedded images were found in "$originalName".',
            );
          }
          final genFiles = <Map<String, dynamic>>[];
          for (final item in res.images) {
            final f = item.savedFile;
            if (f != null && f.existsSync() && f.lengthSync() > 0) {
              final ext = item.format.toLowerCase();
              genFiles.add({
                'path': f.path,
                'name': f.path.split(RegExp(r'[/\\]')).last,
                'size': f.lengthSync(),
                'pageCount': 1,
                'mimeType': ext == 'png' ? 'image/png' : 'image/jpeg',
                'isImage': true,
                'pageNumber': item.pageNumber,
                'width': item.width,
                'height': item.height,
              });
            }
          }
          File? primaryOut;
          if (res.zipFile != null && res.zipFile!.existsSync() && res.images.length > 1) {
            primaryOut = res.zipFile!;
            genFiles.add({
              'path': primaryOut.path,
              'name': primaryOut.path.split(RegExp(r'[/\\]')).last,
              'size': primaryOut.lengthSync(),
              'pageCount': res.images.length,
              'mimeType': 'application/zip',
            });
          } else if (genFiles.isNotEmpty) {
            primaryOut = File(genFiles.first['path'].toString());
          }
          if (primaryOut == null || !primaryOut.existsSync()) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Extract Images',
              errorMessage: 'Extracted images could not be saved to storage.',
            );
          }
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Extract Images',
            outputFilePath: primaryOut.path,
            outputFileName: primaryOut.path.split(RegExp(r'[/\\]')).last,
            outputFileSize: primaryOut.lengthSync(),
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: primaryOut.path.endsWith('.zip')
                ? 'application/zip'
                : (primaryOut.path.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg'),
            generatedFiles: genFiles,
            completionMessage:
                'Extracted ${res.totalFound} embedded image${res.totalFound == 1 ? '' : 's'} from "$originalName".',
          );

        // -------------------------------------------------------------
        // CONVERT TO PDF
        // -------------------------------------------------------------
        case 'word_to_pdf':
          onStageChange?.call('Converting Word document to PDF');
          final res = await PdfConversionApiService.convertWordToPdf(file: inputFile);
          final outPath = _requireOutputPath(res.document.storagePath, 'Word to PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Word to PDF',
            outputFilePath: outPath,
            outputFileName: outPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(outPath).lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'Your PDF document is ready.',
          );

        case 'excel_to_pdf':
          onStageChange?.call('Rendering spreadsheet table to PDF');
          final res = await PdfConversionApiService.convertExcelToPdf(file: inputFile);
          final outPath = _requireOutputPath(res.document.storagePath, 'Excel to PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Excel to PDF',
            outputFilePath: outPath,
            outputFileName: outPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(outPath).lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'Your PDF document is ready.',
          );

        case 'powerpoint_to_pdf':
          onStageChange?.call('Rendering presentation slides to PDF');
          final res = await PdfConversionApiService.convertPowerpointToPdf(file: inputFile);
          final outPath = _requireOutputPath(res.document.storagePath, 'PowerPoint to PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'PowerPoint to PDF',
            outputFilePath: outPath,
            outputFileName: outPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(outPath).lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'Your PDF document is ready.',
          );

        case 'jpg_to_pdf':
          onStageChange?.call('Assembling images into PDF pages');
          final imageFiles = <File>[inputFile, ...?additionalFiles]
              .where((f) => f.existsSync())
              .toList();
          final res = await LocalPdfService.scanToPdf(imageFiles: imageFiles);
          final outPath = _requireOutputPath(res.document.storagePath, 'Image to PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Image to PDF',
            outputFilePath: outPath,
            outputFileName: outPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(outPath).lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'Images converted to PDF document successfully.',
          );

        case 'txt_to_pdf':
          onStageChange?.call('Formatting text into PDF');
          final res = await DocumentConversionEngine.convertTxtToPdf(file: inputFile);
          final outPath = _requireOutputPath(res.document.storagePath, 'Text to PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Text to PDF',
            outputFilePath: outPath,
            outputFileName: outPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(outPath).lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'Text document converted to PDF successfully.',
          );

        case 'html_to_pdf':
          onStageChange?.call('Converting HTML to PDF');
          final res = await LocalPdfService.htmlToPdf(inputFile.path);
          final outPath = _requireOutputPath(res.document.storagePath, 'HTML to PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'HTML to PDF',
            outputFilePath: outPath,
            outputFileName: outPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(outPath).lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'HTML document converted to PDF successfully.',
          );

        case 'csv_to_pdf':
          onStageChange?.call('Generating styled PDF table from CSV');
          final res = await DocumentConversionEngine.convertCsvToPdf(file: inputFile);
          final outPath = _requireOutputPath(res.document.storagePath, 'CSV to PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'CSV to PDF',
            outputFilePath: outPath,
            outputFileName: outPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(outPath).lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'CSV table converted to PDF successfully.',
          );

        case 'epub_to_pdf':
          onStageChange?.call('Converting EPUB eBook chapters to PDF');
          final res = await DocumentConversionEngine.convertEpubToPdf(file: inputFile);
          final outPath = _requireOutputPath(res.document.storagePath, 'EPUB to PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'EPUB to PDF',
            outputFilePath: outPath,
            outputFileName: outPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(outPath).lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'EPUB eBook converted to PDF successfully.',
          );

        // -------------------------------------------------------------
        // OPTIMIZE PDF
        // -------------------------------------------------------------
        case 'pdf_compress':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Compress PDF',
              errorMessage: 'Compression requires explicit user confirmation and target size selection.',
            );
          }
          final targetSizeBytes = (params['targetSizeBytes'] as num?)?.toInt();
          if (targetSizeBytes != null && targetSizeBytes <= 0) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Compress PDF',
              errorMessage: 'Please enter a valid target size in KB or MB.',
            );
          }
          final origFileSize = inputFile.lengthSync();
          if (targetSizeBytes != null && targetSizeBytes >= origFileSize) {
            return ToolExecutionResult(
              success: true,
              toolId: toolId,
              toolName: 'Compress PDF',
              outputFilePath: inputFile.path,
              outputFileName: originalName,
              outputFileSize: origFileSize,
              originalFileSize: origFileSize,
              reductionPercentage: 0.0,
              outputMimeType: 'application/pdf',
              targetMet: true,
              requestedTargetSizeBytes: targetSizeBytes,
              targetExplanation:
                  'Compression is unnecessary: "$originalName" (${FileUtils.formatBytes(origFileSize)}) is already smaller than or equal to the requested target (${FileUtils.formatBytes(targetSizeBytes)}).',
              completionMessage:
                  'Compression is unnecessary: "$originalName" (${FileUtils.formatBytes(origFileSize)}) is already smaller than ${FileUtils.formatBytes(targetSizeBytes)}.',
            );
          }
          onStageChange?.call('Compressing document streams & fonts');
          final levelStr = (params['level'] ?? 'medium').toString().toLowerCase();
          final preset = levelStr == 'low'
              ? CompressionPreset.low
              : (levelStr == 'high'
                  ? CompressionPreset.high
                  : (levelStr == 'extreme'
                      ? CompressionPreset.extreme
                      : CompressionPreset.medium));
          final useGray = params['grayscale'] == true;
          final baseAdv = AdvancedCompressionSettings.fromPreset(preset);
          final res = await CompressPdfEngine.executeSmartCompression(
            file: inputFile,
            config: CompressPdfConfig(
              preset: preset,
              targetSizeBytes: targetSizeBytes,
              advanced: useGray
                  ? baseAdv.copyWith(convertToGrayscale: true)
                  : baseAdv,
            ),
            outputTitle: '${cleanBaseName}_Compressed_${DateTime.now().millisecondsSinceEpoch % 10000}',
          );
          final outFile = res.outputFile;
          if (!outFile.existsSync() || outFile.lengthSync() <= 0) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Compress PDF',
              errorMessage: 'Compression failed to produce a valid output PDF file.',
            );
          }
          final spaceSaved = res.originalSizeBytes > res.compressedSizeBytes
              ? res.originalSizeBytes - res.compressedSizeBytes
              : 0;
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Compress PDF',
            outputFilePath: outFile.path,
            outputFileName: outFile.path.split(RegExp(r'[/\\]')).last,
            outputFileSize: outFile.lengthSync(),
            originalFileSize: res.originalSizeBytes,
            reductionPercentage: res.reductionPercentage,
            outputMimeType: 'application/pdf',
            targetMet: res.targetMet,
            targetExplanation: res.targetExplanation,
            requestedTargetSizeBytes: targetSizeBytes,
            extraData: {
              'preset': preset.name,
              'spaceSavedBytes': spaceSaved,
              'isReduced': res.isReduced,
            },
            completionMessage: targetSizeBytes == null
                ? (res.isReduced
                    ? 'Compressed (${preset.name}) from ${FileUtils.formatBytes(res.originalSizeBytes)} to ${FileUtils.formatBytes(res.compressedSizeBytes)} (${res.reductionPercentage.toStringAsFixed(1)}% saved, ${FileUtils.formatBytes(spaceSaved)} reduced).'
                    : 'Document is already maximally optimized at ${FileUtils.formatBytes(res.originalSizeBytes)} (0.0% saved).')
                : (res.targetMet
                    ? 'Compressed from ${FileUtils.formatBytes(res.originalSizeBytes)} to ${FileUtils.formatBytes(res.compressedSizeBytes)} (${res.reductionPercentage.toStringAsFixed(1)}% saved).'
                    : 'Requested ${FileUtils.formatBytes(targetSizeBytes)} could not be reached; actual compressed size is ${FileUtils.formatBytes(res.compressedSizeBytes)} (${res.reductionPercentage.toStringAsFixed(1)}% saved).'),
          );

        case 'pdf_grayscale':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Grayscale PDF',
              errorMessage: 'Grayscale conversion requires explicit user confirmation.',
            );
          }
          onStageChange?.call('Converting color elements to grayscale');
          final inBytes = await inputFile.readAsBytes();
          final inDoc = sf.PdfDocument(inputBytes: inBytes);
          final expectedPages = inDoc.pages.count;
          inDoc.dispose();
          final dpi = (params['dpi'] as num?)?.toInt() ?? 150;
          final res = await ExtractionFormatEngine.grayscalePdf(
            file: inputFile,
            dpi: dpi,
          );
          final outPath = res.document.storagePath ?? '';
          if (outPath.isEmpty || !File(outPath).existsSync() || File(outPath).lengthSync() <= 0) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Grayscale PDF',
              errorMessage: 'Grayscale conversion did not produce a valid PDF file.',
            );
          }
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Grayscale PDF',
            outputFilePath: outPath,
            outputFileName: outPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(outPath).lengthSync(),
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage:
                'Converted "$originalName" ($expectedPages page${expectedPages == 1 ? '' : 's'}) to grayscale PDF.',
          );

        case 'pdf_flatten':
          onStageChange?.call('Flattening interactive fields and annotations');
          final flattenForms = params['flattenForms'] != false;
          final flattenAnnots = params['flattenAnnotations'] != false;
          final bytes = await inputFile.readAsBytes();
          final doc = sf.PdfDocument(inputBytes: bytes);
          doc.fileStructure.incrementalUpdate = false;
          final origPageCount = doc.pages.count;
          if (flattenForms && doc.form.fields.count > 0) {
            doc.form.flattenAllFields();
          }
          if (flattenAnnots) {
            for (int pIdx = 0; pIdx < doc.pages.count; pIdx++) {
              final page = doc.pages[pIdx];
              if (page.annotations.count > 0) {
                page.annotations.flattenAllAnnotations();
              }
            }
          }
          final outBytes = await doc.save();
          doc.dispose();
          final verifyDoc = sf.PdfDocument(inputBytes: outBytes);
          final remainingFields = verifyDoc.form.fields.count;
          verifyDoc.dispose();
          final dir = await LocalStorageService.getLocalVaultDirectory();
          final outFile = File('${dir.path}${Platform.pathSeparator}${cleanBaseName}_Flattened.pdf');
          await outFile.writeAsBytes(outBytes, flush: true);
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Flatten PDF',
            outputFilePath: outFile.path,
            outputFileName: outFile.path.split(RegExp(r'[/\\]')).last,
            outputFileSize: outFile.lengthSync(),
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage:
                'Flattened "$originalName" ($origPageCount page(s); remaining interactive fields: $remainingFields).',
          );

        // -------------------------------------------------------------
        // ORGANIZE PDF
        // -------------------------------------------------------------
        case 'pdf_merge':
          onStageChange?.call('Merging PDF documents');
          final mergeFiles = <File>[inputFile];
          final seenPaths = <String>{inputFile.path};
          if (additionalFiles != null) {
            for (final f in additionalFiles) {
              if (f.existsSync() && seenPaths.add(f.path)) {
                mergeFiles.add(f);
              }
            }
          }
          if (mergeFiles.length < 2) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Merge PDFs',
              errorMessage: 'Please attach at least 2 PDF files to merge.',
            );
          }
          final res = await LocalPdfService.mergePdfs(files: mergeFiles);
          final outPath = _requireOutputPath(res.document.storagePath, 'Merge PDFs');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Merge PDFs',
            outputFilePath: outPath,
            outputFileName: outPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(outPath).lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'Merged ${mergeFiles.length} PDF files successfully.',
          );

        case 'pdf_split':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Split PDF',
              errorMessage: 'Splitting requires explicit user confirmation and page selection.',
            );
          }
          onStageChange?.call('Validating PDF pages');
          final splitMode = (params['splitMode'] ?? params['mode'] ?? '').toString();
          if (splitMode != 'by_range' &&
              splitMode != 'every_page' &&
              splitMode != 'two_halves' &&
              splitMode != 'custom_ranges') {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Split PDF',
              errorMessage: 'Please select a valid split option before splitting.',
            );
          }

          final rangeString = (params['rangeString'] ?? params['pageRanges'] ?? '').toString().trim();
          final rawSelected = params['selectedPages'];
          final selectedPages = rawSelected is List
              ? rawSelected.map((e) => (e as num).toInt()).where((p) => p > 0).toList()
              : <int>[];

          // Validate page count and bounds strictly against the actual PDF
          final splitBytes = await inputFile.readAsBytes();
          final checkDoc = sf.PdfDocument(inputBytes: splitBytes);
          final totalPageCount = checkDoc.pages.count;
          checkDoc.dispose();

          if (totalPageCount <= 0) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Split PDF',
              errorMessage: 'The PDF has no valid pages to split.',
            );
          }
          if (splitMode == 'two_halves' && totalPageCount < 2) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Split PDF',
              errorMessage: 'PDF must have at least 2 pages to split into two halves.',
            );
          }
          if ((splitMode == 'by_range' || splitMode == 'custom_ranges') &&
              rangeString.isEmpty &&
              selectedPages.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Split PDF',
              errorMessage: 'Please enter valid page numbers or ranges (1-$totalPageCount).',
            );
          }
          for (final p in selectedPages) {
            if (p < 1 || p > totalPageCount) {
              return ToolExecutionResult.failure(
                toolId: toolId,
                toolName: 'Split PDF',
                errorMessage: 'Page $p is out of bounds (1-$totalPageCount).',
              );
            }
          }

          onStageChange?.call('Splitting PDF document');
          final generatedList = <Map<String, dynamic>>[];

          if (splitMode == 'custom_ranges' && selectedPages.isNotEmpty) {
            final sourceDoc = sf.PdfDocument(inputBytes: splitBytes);
            final outDoc = sf.PdfDocument();
            outDoc.pageSettings.margins.all = 0;

            for (final p in selectedPages) {
              if (p < 1 || p > sourceDoc.pages.count) continue;
              final srcPage = sourceDoc.pages[p - 1];
              final template = srcPage.createTemplate();
              final section = outDoc.sections!.add();
              section.pageSettings.margins.all = 0;
              section.pageSettings.size = srcPage.size;
              final newPage = section.pages.add();
              newPage.graphics.drawPdfTemplate(template, Offset.zero, srcPage.size);
            }

            final outBytes = await outDoc.save();
            outDoc.dispose();
            sourceDoc.dispose();

            final dir = await LocalStorageService.getLocalVaultDirectory();
            final outFile = File('${dir.path}${Platform.pathSeparator}${cleanBaseName}_Custom_${DateTime.now().millisecondsSinceEpoch % 10000}.pdf');
            await outFile.writeAsBytes(outBytes, flush: true);

            if (!outFile.existsSync() || outFile.lengthSync() <= 0) {
              return ToolExecutionResult.failure(
                toolId: toolId,
                toolName: 'Split PDF',
                errorMessage: 'Failed to write split PDF output file.',
              );
            }

            generatedList.add({
              'path': outFile.path,
              'fileName': outFile.path.split(RegExp(r'[/\\]')).last,
              'sizeBytes': outFile.lengthSync(),
            });

            return ToolExecutionResult(
              success: true,
              toolId: toolId,
              toolName: 'Split PDF',
              outputFilePath: outFile.path,
              outputFileName: outFile.path.split(RegExp(r'[/\\]')).last,
              outputFileSize: outFile.lengthSync(),
              outputMimeType: 'application/pdf',
              generatedFiles: generatedList,
              completionMessage: 'Extracted ${selectedPages.length} selected page(s) into 1 PDF.',
            );
          }

          final docs = splitMode == 'every_page'
              ? await LocalPdfService.splitPdf(file: inputFile)
              : await LocalPdfService.splitPdfByRanges(
                  file: inputFile,
                  rangeString: splitMode == 'two_halves'
                      ? '1-${(totalPageCount / 2).ceil()}, ${(totalPageCount / 2).ceil() + 1}-$totalPageCount'
                      : rangeString,
                );

          for (final d in docs) {
            if (d.storagePath != null &&
                File(d.storagePath!).existsSync() &&
                File(d.storagePath!).lengthSync() > 0) {
              generatedList.add({
                'path': d.storagePath!,
                'fileName': d.fileName,
                'sizeBytes': File(d.storagePath!).lengthSync(),
              });
            }
          }

          if (generatedList.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Split PDF',
              errorMessage: 'No valid output PDF files were generated.',
            );
          }

          final firstPath = generatedList.first['path'].toString();
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Split PDF',
            outputFilePath: firstPath,
            outputFileName: firstPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(firstPath).lengthSync(),
            outputMimeType: 'application/pdf',
            generatedFiles: generatedList,
            completionMessage: 'Split into ${generatedList.length} PDF file(s).',
          );

        case 'pdf_remove_pages':
          final rawPages = params['pagesToRemove'] ?? params['pages'];
          final pagesToRemove = rawPages is List
              ? rawPages.map((e) => int.tryParse(e.toString()) ?? 0).where((n) => n > 0).toList()
              : <int>[];
          if (pagesToRemove.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Remove Pages',
              errorMessage: 'Please select at least one page to remove.',
            );
          }
          onStageChange?.call('Removing ${pagesToRemove.length} selected page(s)');
          final res = await LocalPdfService.removePages(
            file: inputFile,
            pagesToRemove: pagesToRemove,
          );
          final outPath = _requireOutputPath(res.document.storagePath, 'Remove Pages');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Remove Pages',
            outputFilePath: outPath,
            outputFileName: res.document.fileName,
            outputFileSize: res.sizeBytes,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage:
                'Removed ${pagesToRemove.length} page(s). New PDF has ${res.pageCount} remaining page(s).',
          );

        case 'pdf_extract_pages':
          final rawPages = params['pagesToExtract'] ?? params['pages'];
          final pagesToExtract = rawPages is List
              ? rawPages.map((e) => int.tryParse(e.toString()) ?? 0).where((n) => n > 0).toList()
              : <int>[];
          if (pagesToExtract.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Extract Pages',
              errorMessage: 'Please select at least one page to extract.',
            );
          }
          onStageChange?.call('Extracting ${pagesToExtract.length} selected page(s)');
          final res = await LocalPdfService.extractPages(
            file: inputFile,
            pagesToExtract: pagesToExtract,
          );
          final outPath = _requireOutputPath(res.document.storagePath, 'Extract Pages');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Extract Pages',
            outputFilePath: outPath,
            outputFileName: res.document.fileName,
            outputFileSize: res.sizeBytes,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage:
                'Extracted ${res.pageCount} page(s) into a new PDF.',
          );

        case 'pdf_repair':
          onStageChange?.call('Diagnosing and repairing PDF structure');
          final fixStructure = params['fixFileStructure'] != false;
          final recoverPages = params['recoverPages'] == true;
          final fixContent = params['fixContent'] == true;
          final fixFormatting = params['fixFormatting'] == true;

          String? outPath;
          String outName = '${cleanBaseName}_repaired.pdf';
          int outSize = 0;
          int recovered = 0;
          final repairsApplied = <String>[];
          bool backendHandled = false;

          try {
            final repairBytes = await inputFile.readAsBytes();
            final resp = await ApiClient.multipartPost(
              '/pdf/repair',
              files: [
                http.MultipartFile.fromBytes(
                  'file',
                  repairBytes,
                  filename: originalName,
                ),
              ],
              fields: {
                'saveToVault': 'false',
                'returnBase64': 'true',
                'fixFileStructure': fixStructure.toString(),
                'recoverPages': recoverPages.toString(),
                'fixContent': fixContent.toString(),
                'fixFormatting': fixFormatting.toString(),
              },
              requiresAuth: true,
            );
            backendHandled = true;
            if (resp['isRepaired'] != true) {
              return ToolExecutionResult.failure(
                toolId: toolId,
                toolName: 'Repair PDF',
                errorMessage: resp['error']?.toString() ??
                    resp['message']?.toString() ??
                    'PDF is irreparably damaged and could not be recovered.',
              );
            }
            final b64 = resp['repairedPdfBase64']?.toString();
            if (b64 != null && b64.isNotEmpty) {
              final decoded = base64Decode(b64);
              final verifyDoc = sf.PdfDocument(inputBytes: decoded);
              recovered = verifyDoc.pages.count;
              verifyDoc.dispose();
              final vaultDir = await LocalPdfService.getLocalVaultDirectory();
              final ts = DateTime.now().millisecondsSinceEpoch % 100000;
              outName = '${cleanBaseName}_repaired_$ts.pdf';
              final outFile = File('${vaultDir.path}${Platform.pathSeparator}$outName');
              await outFile.writeAsBytes(decoded, flush: true);
              outPath = outFile.path;
              outSize = await outFile.length();
              if (resp['repairsApplied'] is List) {
                repairsApplied.addAll(
                  (resp['repairsApplied'] as List).map((e) => e.toString()),
                );
              }
            }
          } catch (e) {
            if (backendHandled || e.toString().contains('422')) {
              return ToolExecutionResult.failure(
                toolId: toolId,
                toolName: 'Repair PDF',
                errorMessage: e.toString().replaceFirst('Exception: ', ''),
              );
            }
          }

          if (outPath == null) {
            final res = await LocalPdfService.repairPdf(inputFile);
            if (!res.isRepaired || res.document?.storagePath == null) {
              return ToolExecutionResult.failure(
                toolId: toolId,
                toolName: 'Repair PDF',
                errorMessage: res.error ??
                    'PDF is irreparably damaged and could not be recovered.',
              );
            }
            outPath = res.document!.storagePath!;
            outName = res.document!.fileName;
            outSize = res.document!.fileSizeBytes;
            recovered = res.recoveredPages;
            repairsApplied.addAll(res.repairsApplied);
          }

          final repairNote = (fixContent || fixFormatting)
              ? ' Structural recovery succeeded; note that permanently deleted binary content streams cannot be reconstructed if absent from the source file.'
              : '';
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Repair PDF',
            outputFilePath: outPath,
            outputFileName: outName,
            outputFileSize: outSize,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            extraData: {
              'repairsApplied': repairsApplied,
              'recoveredPages': recovered,
              if (repairNote.isNotEmpty) 'warning': repairNote.trim(),
            },
            completionMessage:
                'PDF repaired successfully ($recovered page(s) recovered).$repairNote',
          );

        case 'pdf_rotate':
          final degrees = (params['degrees'] as num?)?.toInt() ?? 90;
          final rotRangeStr = params['pageRange']?.toString().trim() ?? '';
          List<int>? selectedPages;
          if (rotRangeStr.isNotEmpty && rotRangeStr.toLowerCase() != 'all') {
            final checkDoc = sf.PdfDocument(inputBytes: await inputFile.readAsBytes());
            final total = checkDoc.pages.count;
            checkDoc.dispose();
            final parsed = PageRangeParser.parse(rotRangeStr, total);
            if (parsed.isEmpty) {
              return ToolExecutionResult.failure(
                toolId: toolId,
                toolName: 'Rotate PDF',
                errorMessage: 'Invalid page range "$rotRangeStr" (document has $total pages).',
              );
            }
            selectedPages = parsed;
          }
          onStageChange?.call('Rotating document pages');
          final res = await LocalPdfService.rotatePdfAdvanced(
            file: inputFile,
            defaultRotation: degrees,
            selectedPages: selectedPages,
          );
          final outPath = _requireOutputPath(res.document.storagePath, 'Rotate PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Rotate PDF',
            outputFilePath: outPath,
            outputFileName: outPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(outPath).lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: selectedPages == null
                ? 'All pages rotated $degrees degrees.'
                : '${selectedPages.length} selected page(s) rotated $degrees degrees.',
          );

        case 'pdf_reverse_pages':
          onStageChange?.call('Inverting page order');
          final res = await ReversePageOrderEngine.reversePages(file: inputFile);
          final outPath = _requireOutputPath(res.document.storagePath, 'Reverse Pages');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Reverse Pages',
            outputFilePath: outPath,
            outputFileName: outPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(outPath).lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'Page order reversed from last to first.',
          );

        // -------------------------------------------------------------
        // SECURITY & WATERMARK
        // -------------------------------------------------------------
        case 'pdf_protect':
          final pass = params['password']?.toString().trim() ?? '';
          if (pass.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Protect PDF',
              errorMessage: 'Please provide a password to encrypt this PDF.',
            );
          }
          onStageChange?.call('Applying AES-256 password protection');
          final res = await LocalPdfService.protectPdf(file: inputFile, userPassword: pass);
          final outPath = _requireOutputPath(res.document.storagePath, 'Protect PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Protect PDF',
            outputFilePath: outPath,
            outputFileName: outPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(outPath).lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'PDF encrypted with password protection.',
          );

        case 'pdf_unlock':
          final unlockPass = params['password']?.toString() ?? '';
          if (unlockPass.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Unlock PDF',
              errorMessage: 'Please enter the PDF password to unlock this document.',
            );
          }
          onStageChange?.call('Verifying password and removing encryption');
          final res = await LocalPdfService.unlockPdf(file: inputFile, password: unlockPass);
          final outPath = _requireOutputPath(res.document.storagePath, 'Unlock PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Unlock PDF',
            outputFilePath: outPath,
            outputFileName: outPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(outPath).lengthSync(),
            outputMimeType: 'application/pdf',
            extraData: {'pageCount': res.pageCount},
            completionMessage: 'PDF unlocked successfully (${res.pageCount} page(s) preserved).',
          );

        case 'pdf_watermark':
          final wmText = params['text']?.toString() ?? 'CONFIDENTIAL';
          final wmImagePath = params['imagePath']?.toString();
          final wmIsImage = params['isImage'] == true &&
              wmImagePath != null &&
              wmImagePath.isNotEmpty &&
              File(wmImagePath).existsSync();
          final wmFontSize = (params['fontSize'] as num?)?.toDouble() ?? 42.0;
          final wmOpacity = (params['opacity'] as num?)?.toDouble() ?? 0.3;
          final wmRotation = (params['rotation'] as num?)?.toDouble() ?? -45.0;
          final wmColorVal = (params['colorValue'] as num?)?.toInt();
          final wmColor = wmColorVal != null ? Color(wmColorVal) : const Color(0xFF9E9E9E);
          final wmPos = params['position']?.toString() ?? 'center';
          final wmFontFamily = params['fontFamily']?.toString() ?? 'helvetica';
          final wmScale = (params['scale'] as num?)?.toDouble() ?? 1.0;
          final wmPagesRaw = params['pages'] as List?;
          List<int>? wmPages = wmPagesRaw?.map((e) => (e as num).toInt()).toList();
          final wmRangeStr = params['pageRange']?.toString().trim() ?? '';
          if (wmPages == null && wmRangeStr.isNotEmpty && wmRangeStr.toLowerCase() != 'all') {
            final checkDoc = sf.PdfDocument(inputBytes: await inputFile.readAsBytes());
            final total = checkDoc.pages.count;
            checkDoc.dispose();
            wmPages = PageRangeParser.parse(wmRangeStr, total);
          }
          onStageChange?.call('Stamping watermark across pages');
          final res = await LocalPdfService.addWatermarkAdvanced(
            file: inputFile,
            config: WatermarkConfig(
              isImage: wmIsImage,
              text: wmText,
              imageFile: wmIsImage ? File(wmImagePath) : null,
              fontSize: wmFontSize,
              fontFamily: wmFontFamily,
              scale: wmScale,
              color: wmColor,
              opacity: wmOpacity,
              rotationDegrees: wmRotation,
              position: wmPos,
              pages: wmPages,
            ),
          );
          final outPath = _requireOutputPath(res.document.storagePath, 'Watermark PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Watermark PDF',
            outputFilePath: outPath,
            outputFileName: outPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(outPath).lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: wmIsImage
                ? 'Image watermark stamped successfully.'
                : 'Watermark "$wmText" stamped successfully.',
          );

        case 'pdf_organize':
          onStageChange?.call('Reordering & rotating PDF pages');
          final rawPages = params['pages'] as List?;
          if (rawPages == null || rawPages.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Organize PDF',
              errorMessage: 'Please configure page order, rotation, or deletions before applying.',
            );
          }
          final pageItems = <OrganizePageItem>[];
          for (int idx = 0; idx < rawPages.length; idx++) {
            final item = rawPages[idx];
            if (item is Map) {
              pageItems.add(
                OrganizePageItem(
                  id: item['id']?.toString() ?? 'p_$idx',
                  originalPageIndex: (item['originalPageIndex'] as num).toInt(),
                  sourceFile: inputFile,
                  sourceFileName: inputFile.path.split(RegExp(r'[/\\]')).last,
                  rotation: (item['rotation'] as num?)?.toInt() ?? 0,
                  isDeleted: item['isDeleted'] == true,
                ),
              );
            }
          }
          final orgRes = await LocalPdfService.organizePdf(
            file: inputFile,
            pages: pageItems,
          );
          final orgOutPath = _requireOutputPath(orgRes.document.storagePath, 'Organize PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Organize PDF',
            outputFilePath: orgOutPath,
            outputFileName: orgOutPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(orgOutPath).lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'Organized PDF saved (${orgRes.pageCount} page(s)).',
          );

        case 'pdf_scan_to_pdf':
          final preGenerated = params['generatedFilePath']?.toString();
          if (preGenerated != null && preGenerated.isNotEmpty && File(preGenerated).existsSync()) {
            return ToolExecutionResult(
              success: true,
              toolId: toolId,
              toolName: 'Scan to PDF',
              outputFilePath: preGenerated,
              outputFileName: preGenerated.split(RegExp(r'[/\\]')).last,
              outputFileSize: File(preGenerated).lengthSync(),
              outputMimeType: 'application/pdf',
              completionMessage: 'Scanned PDF generated successfully.',
            );
          }
          final imagePathsRaw = params['imagePaths'] as List?;
          final scanImages = <File>[];
          if (imagePathsRaw != null) {
            for (final p in imagePathsRaw) {
              final f = File(p.toString());
              if (f.existsSync()) scanImages.add(f);
            }
          } else if (inputFile.existsSync()) {
            final lowerPath = inputFile.path.toLowerCase();
            if (lowerPath.endsWith('.jpg') ||
                lowerPath.endsWith('.jpeg') ||
                lowerPath.endsWith('.png') ||
                lowerPath.endsWith('.webp')) {
              scanImages.add(inputFile);
            }
          }
          if (scanImages.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Scan to PDF',
              errorMessage: 'Please capture or select at least one page image to generate a PDF.',
            );
          }
          onStageChange?.call('Converting ${scanImages.length} scanned page(s) to PDF');
          final scanRes = await LocalPdfService.scanToPdf(
            imageFiles: scanImages,
            fitToA4: params['fitToA4'] != false,
          );
          final scanOutPath = _requireOutputPath(scanRes.document.storagePath, 'Scan to PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Scan to PDF',
            outputFilePath: scanOutPath,
            outputFileName: scanOutPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(scanOutPath).lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'Created ${scanRes.pageCount}-page scanned PDF.',
          );

        case 'pdf_page_numbers':
          onStageChange?.call('Adding page numbers to PDF');
          final pnPosStr = params['position']?.toString() ?? 'bottomCenter';
          final pnPos = PageNumberPosition.values.firstWhere(
            (e) => e.name == pnPosStr,
            orElse: () => PageNumberPosition.bottomCenter,
          );
          final pnFormat = params['format']?.toString() ?? 'Page {n} of {total}';
          final pnStart = (params['startNumber'] as num?)?.toInt() ?? 1;
          final pnFontFamily = params['fontFamily']?.toString() ?? 'Helvetica';
          final pnFontSize = (params['fontSize'] as num?)?.toDouble() ?? 12.0;
          final pnMargin = (params['margin'] as num?)?.toDouble() ?? 24.0;
          final pnColorVal = (params['colorValue'] as num?)?.toInt();
          final pnColor = pnColorVal != null ? Color(pnColorVal) : const Color(0xFF16A34A);
          final pnBgColorVal = (params['backgroundColorValue'] as num?)?.toInt();
          final pnBgColor = pnBgColorVal != null ? Color(pnBgColorVal) : null;
          final pnPagesRaw = params['pages'] as List?;
          final pnPages = pnPagesRaw?.map((e) => (e as num).toInt()).toList();
          final pnRes = await LocalPdfService.addPageNumbersAdvanced(
            file: inputFile,
            config: PageNumberConfig(
              position: pnPos,
              format: pnFormat,
              startNumber: pnStart,
              fontFamily: pnFontFamily,
              fontSize: pnFontSize,
              color: pnColor,
              backgroundColor: pnBgColor,
              margin: pnMargin,
              pages: pnPages,
            ),
          );
          final pnOutPath = _requireOutputPath(pnRes.document.storagePath, 'Add Page Numbers');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Add Page Numbers',
            outputFilePath: pnOutPath,
            outputFileName: pnOutPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(pnOutPath).lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'Added page numbers across ${pnRes.pageCount} page(s).',
          );

        case 'pdf_crop':
          onStageChange?.call('Cropping PDF pages');
          final cropLeft = (params['left'] as num?)?.toDouble() ?? 0.0;
          final cropTop = (params['top'] as num?)?.toDouble() ?? 0.0;
          final cropRight = (params['right'] as num?)?.toDouble() ?? 0.0;
          final cropBottom = (params['bottom'] as num?)?.toDouble() ?? 0.0;
          final cropPagesRaw = params['pages'] as List?;
          final cropPages = cropPagesRaw?.map((e) => (e as num).toInt()).toList();
          final cropRes = await LocalPdfService.cropPdf(
            file: inputFile,
            cropConfig: CropBoxConfig(
              left: cropLeft,
              top: cropTop,
              right: cropRight,
              bottom: cropBottom,
            ),
            pages: cropPages,
          );
          final cropOutPath = _requireOutputPath(cropRes.document.storagePath, 'Crop PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Crop PDF',
            outputFilePath: cropOutPath,
            outputFileName: cropOutPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(cropOutPath).lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'Cropped PDF saved (${cropRes.pageCount} page(s)).',
          );

        case 'pdf_forms':
          onStageChange?.call('Saving interactive PDF form');
          final rawExisting = params['existingFieldValues'];
          final existingValues = rawExisting is Map
              ? Map<String, dynamic>.from(rawExisting)
              : <String, dynamic>{};
          final rawCustom = params['customFields'];
          final customFields = rawCustom is List
              ? rawCustom.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
              : <Map<String, dynamic>>[];
          final rawDeleted = params['deletedFieldNames'];
          final deletedNames = rawDeleted is List
              ? rawDeleted.map((e) => e.toString()).toSet()
              : <String>{};
          final flatten = params['flatten'] == true;
          final res = await LocalPdfService.saveCustomPdfForm(
            file: inputFile,
            existingFieldValues: existingValues,
            customFields: customFields,
            deletedFieldNames: deletedNames,
            flatten: flatten,
          );
          final outPath = _requireOutputPath(res.document.storagePath, 'PDF Forms');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'PDF Forms',
            outputFilePath: outPath,
            outputFileName: outPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(outPath).lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: flatten
                ? 'Form fields filled and flattened into PDF.'
                : 'Interactive PDF form saved (${existingValues.length + customFields.length} field(s)).',
          );

        case 'pdf_edit':
          final editedFilePath = params['generatedFilePath']?.toString();
          if (editedFilePath != null && editedFilePath.isNotEmpty && File(editedFilePath).existsSync()) {
            return ToolExecutionResult(
              success: true,
              toolId: toolId,
              toolName: 'Edit PDF',
              outputFilePath: editedFilePath,
              outputFileName: editedFilePath.split(RegExp(r'[/\\]')).last,
              outputFileSize: File(editedFilePath).lengthSync(),
              outputMimeType: 'application/pdf',
              completionMessage: 'Edited PDF saved successfully.',
            );
          }
          return ToolExecutionResult.failure(
            toolId: toolId,
            toolName: 'Edit PDF',
            errorMessage: 'Please open the PDF editor, apply your edits, and tap Save Changes.',
          );

        // -------------------------------------------------------------
        // INTELLIGENCE & OCR
        // -------------------------------------------------------------
        case 'pdf_ocr':
          onStageChange?.call('Analyzing document & preparing OCR');
          final langLabel = params['language']?.toString() ?? 'Auto Detect';
          final extractImages = params['extractImages'] == true;
          final pageRangeStr = params['pageRange']?.toString().trim() ?? '';
          final ocrExportFmt =
              (params['exportFormat']?.toString() ?? 'pdf').toLowerCase();

          final analysis = await IntelligentOcrEngine.analyzeDocument(inputFile);
          final hasScanned = analysis.scannedPages.isNotEmpty;
          String? ocrWarning;
          if (hasScanned && langLabel.toLowerCase() == 'tamil') {
            ocrWarning =
                'Tamil script is not supported by the on-device scanned OCR engine (ML Kit supports Latin, Devanagari, Chinese, Japanese, Korean). Digital Tamil text is still extracted, while scanned pages may not be recognized accurately.';
          }

          OcrLanguage ocrLang = OcrLanguage.english;
          if (langLabel == 'Auto Detect') {
            final detected =
                await IntelligentOcrEngine.autoDetectLanguage(inputFile);
            if (detected.detectedLanguages.isNotEmpty) {
              ocrLang = detected.detectedLanguages.first;
            }
          } else {
            ocrLang = OcrLanguage.allSupported.firstWhere(
              (l) =>
                  l.name.toLowerCase() == langLabel.toLowerCase() ||
                  l.code.toLowerCase() == langLabel.toLowerCase(),
              orElse: () => OcrLanguage.english,
            );
          }

          Set<int>? customPages;
          if (pageRangeStr.isNotEmpty &&
              pageRangeStr.toLowerCase() != 'all') {
            final parsed =
                PageRangeParser.parse(pageRangeStr, analysis.totalPages);
            if (parsed.isEmpty) {
              return ToolExecutionResult.failure(
                toolId: toolId,
                toolName: 'OCR PDF',
                errorMessage:
                    'Invalid page range "$pageRangeStr" (document has ${analysis.totalPages} pages).',
              );
            }
            customPages = parsed.toSet();
          }

          onStageChange?.call('Running OCR (${ocrLang.name})');
          final ocrRes = await IntelligentOcrEngine.processOcr(
            pdfFile: inputFile,
            mode: OcrMode.standard,
            languages: [ocrLang],
            options: OcrAdvancedOptions.standardDefault,
            selectedPages: customPages,
            onProgress: (stage, _, cur, tot) {
              onStageChange?.call(
                  tot > 0 ? '${stage.displayTitle} ($cur/$tot)' : stage.displayTitle);
            },
          );

          String extractedText = ocrRes.fullExtractedText;
          if (customPages != null) {
            extractedText = ocrRes.pages
                .where((p) => customPages!.contains(p.pageNumber))
                .map((p) => '--- Page ${p.pageNumber} ---\n${p.text}')
                .join('\n\n');
            if (ocrRes.txtFilePath != null) {
              await File(ocrRes.txtFilePath!)
                  .writeAsString(extractedText, flush: true);
            }
          }

          int extractedImgCount = 0;
          if (extractImages) {
            try {
              final imgRes =
                  await ExtractionFormatEngine.extractImages(file: inputFile);
              extractedImgCount = imgRes.totalFound;
            } catch (_) {}
          }

          final txtPath = ocrRes.txtFilePath;
          final docxPath = ocrRes.docxFilePath;
          final pdfPath = ocrRes.document.storagePath;
          String primaryPath = txtPath ?? docxPath ?? pdfPath ?? inputFile.path;
          String primaryMime = 'text/plain';
          if (ocrExportFmt == 'docx' && docxPath != null && File(docxPath).existsSync()) {
            primaryPath = docxPath;
            primaryMime =
                'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
          } else if (ocrExportFmt == 'pdf' &&
              pdfPath != null &&
              File(pdfPath).existsSync()) {
            primaryPath = pdfPath;
            primaryMime = 'application/pdf';
          }
          final outFile = File(primaryPath);
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'OCR PDF',
            outputFilePath: outFile.path,
            outputFileName: outFile.path.split(RegExp(r'[/\\]')).last,
            outputFileSize: outFile.existsSync() ? outFile.lengthSync() : 0,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: primaryMime,
            textContent: extractedText,
            extraData: {
              if (txtPath != null) 'txtPath': txtPath,
              if (docxPath != null) 'docxPath': docxPath,
              if (pdfPath != null) 'pdfPath': pdfPath,
              'extractedImagesCount': extractedImgCount,
              if (ocrWarning != null) 'warning': ocrWarning,
            },
            completionMessage:
                'OCR completed (${ocrRes.totalWords} words across ${customPages?.length ?? ocrRes.pages.length} page(s)${extractedImgCount > 0 ? ", $extractedImgCount image(s) extracted" : ""}).${ocrWarning != null ? " Note: $ocrWarning" : ""}',
          );

        case 'pdf_translate':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'PDF Translator',
              errorMessage: 'PDF translation requires explicit user confirmation and target language selection.',
            );
          }
          final targetLangCode = params['targetLanguage']?.toString() ?? '';
          if (targetLangCode.trim().isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'PDF Translator',
              errorMessage: 'Please select a target language before translating.',
            );
          }
          final targetLang = findLanguageByCode(targetLangCode);
          final sourceLangCode = params['sourceLanguage']?.toString() ?? 'auto';
          final sourceLang = (sourceLangCode.isNotEmpty && sourceLangCode != 'auto')
              ? findLanguageByCode(sourceLangCode)
              : null;
          final langName = params['languageName']?.toString() ?? targetLang.name;
          final modeStr = params['translationMode']?.toString() ?? 'full';
          final exportFormat = (params['exportFormat']?.toString() ?? 'pdf').toLowerCase();
          final rawPages = params['selectedPages'];
          List<int>? selectedPages;
          if (rawPages is List) {
            selectedPages = rawPages.map((e) => (e as num).toInt()).where((p) => p > 0).toList();
          } else if (params['pageRange'] is String && params['pageRange'].toString().trim().isNotEmpty) {
            final bytesForCount = await inputFile.readAsBytes();
            final countDoc = sf.PdfDocument(inputBytes: bytesForCount);
            final maxPages = countDoc.pages.count;
            countDoc.dispose();
            selectedPages = PageRangeParser.parse(params['pageRange'].toString(), maxPages).toList()..sort();
            if (selectedPages.isEmpty) {
              return ToolExecutionResult.failure(
                toolId: toolId,
                toolName: 'PDF Translator',
                errorMessage: 'Selected page range "${params['pageRange']}" has no valid pages (1-$maxPages).',
              );
            }
          }
          final transMode = (modeStr == 'selected_pages' || (selectedPages != null && selectedPages.isNotEmpty))
              ? TranslationMode.selectedPages
              : TranslationMode.full;

          onStageChange?.call('Detecting source language & translating to $langName');
          final bytes = await inputFile.readAsBytes();
          late final HybridTranslationOutput transOutput;
          try {
            transOutput = await PdfTranslationService().translateDocument(
              fileBytes: bytes,
              fileName: originalName,
              sourceLanguage: sourceLang,
              targetLanguage: targetLang,
              hybridMode: HybridTranslationMode.automatic,
              translationMode: transMode,
              selectedPages: selectedPages,
              onProgress: (stage, detail, _) {
                onStageChange?.call(detail);
              },
            );
          } on MissingOfflineModelException catch (e) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'PDF Translator',
              errorMessage: e.message,
              extraData: {
                'missingOfflineLanguageCode': e.language.code,
                'missingOfflineLanguageName': e.language.name,
              },
            );
          }
          final translatedText = transOutput.result.translatedText;
          if (translatedText.trim().isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'PDF Translator',
              errorMessage: 'Translation returned empty output.',
            );
          }
          final wordCount = translatedText
              .split(RegExp(r'\s+'))
              .where((s) => s.isNotEmpty)
              .length;
          final detectedSource = transOutput.result.sourceLanguage;

          File outFile;
          String outMime;
          if (exportFormat == 'docx') {
            final dir = await LocalStorageService.getLocalVaultDirectory();
            final docxBytes = DocxBuilder.createDocx(
              title: '${cleanBaseName}_$langName',
              paragraphs: translatedText.split('\n\n'),
            );
            outFile = File('${dir.path}${Platform.pathSeparator}${cleanBaseName}_${targetLang.code}_${DateTime.now().millisecondsSinceEpoch % 10000}.docx');
            await outFile.writeAsBytes(docxBytes, flush: true);
            outMime = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
          } else {
            final outDoc = transOutput.outputDocument;
            outFile = File(outDoc.storagePath ?? '');
            outMime = 'application/pdf';
          }

          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'PDF Translator',
            outputFilePath: outFile.path,
            outputFileName: outFile.path.split(RegExp(r'[/\\]')).last,
            outputFileSize: outFile.existsSync() ? outFile.lengthSync() : 0,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: outMime,
            textContent: translatedText,
            detectedSourceLanguage: detectedSource,
            completionMessage:
                'Translated ${transMode == TranslationMode.selectedPages ? "selected pages" : "full PDF"} ($wordCount words) from $detectedSource to $langName${transOutput.usedOcr ? " using OCR" : ""}.',
          );

        case 'pdf_summarize':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'AI PDF Summarizer',
              errorMessage: 'Summarization requires explicit user confirmation and summary mode selection.',
            );
          }
          final modeKey = params['mode']?.toString() ?? 'executive';
          final summaryMode = SummaryMode.values.firstWhere(
            (m) => m.name.toLowerCase() == modeKey.toLowerCase() || m.apiValue.toLowerCase() == modeKey.toLowerCase(),
            orElse: () => SummaryMode.executive,
          );
          final language = params['language']?.toString() ?? 'English';
          final summaryLength = params['summaryLength']?.toString();
          final customInstruction = params['customInstruction']?.toString();
          if (summaryMode == SummaryMode.custom && (customInstruction == null || customInstruction.trim().isEmpty)) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'AI PDF Summarizer',
              errorMessage: 'Please provide custom instructions for Custom Summary mode.',
            );
          }
          onStageChange?.call('Analyzing full PDF with Gemini AI (${summaryMode.label})');
          final summaryResult = await AiIntelligenceApiService.summarizeWithOcrFallback(
            file: inputFile,
            fileName: originalName,
            mode: summaryMode,
            customInstruction: customInstruction,
            language: language,
            summaryLength: summaryLength,
            onStageChange: onStageChange,
          );
          if (summaryResult.summary.trim().isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'AI PDF Summarizer',
              errorMessage: 'Gemini AI returned an empty summary.',
            );
          }
          final exportFmt = (params['exportFormat']?.toString() ?? 'txt').toLowerCase();
          final sb = StringBuffer();
          final isMd = exportFmt == 'md';
          if (isMd) {
            sb.writeln('# ${summaryMode.label} Summary: $originalName');
            sb.writeln('> Language: $language | Pages: ${summaryResult.totalPages}\n');
            sb.writeln(summaryResult.summary.trim());
            if (summaryResult.keyTopics.isNotEmpty) {
              sb.writeln('\n## Key Topics');
              for (final t in summaryResult.keyTopics) {
                sb.writeln('- $t');
              }
            }
            if (summaryResult.importantFindings.isNotEmpty) {
              sb.writeln('\n## Important Findings');
              for (final f in summaryResult.importantFindings) {
                sb.writeln('- $f');
              }
            }
            if (summaryResult.conclusion.trim().isNotEmpty) {
              sb.writeln('\n## Conclusion');
              sb.writeln(summaryResult.conclusion.trim());
            }
          } else {
            sb.writeln('=== ${summaryMode.label.toUpperCase()} SUMMARY: $originalName ===');
            sb.writeln('Language: $language | Pages: ${summaryResult.totalPages}\n');
            sb.writeln(summaryResult.summary.trim());
            if (summaryResult.keyTopics.isNotEmpty) {
              sb.writeln('\n--- Key Topics ---');
              for (final t in summaryResult.keyTopics) {
                sb.writeln('• $t');
              }
            }
            if (summaryResult.importantFindings.isNotEmpty) {
              sb.writeln('\n--- Important Findings ---');
              for (final f in summaryResult.importantFindings) {
                sb.writeln('• $f');
              }
            }
            if (summaryResult.conclusion.trim().isNotEmpty) {
              sb.writeln('\n--- Conclusion ---');
              sb.writeln(summaryResult.conclusion.trim());
            }
          }
          final fullSummaryText = sb.toString();
          final vaultDir = await LocalStorageService.getLocalVaultDirectory();
          final txtOutFile = File(
            '${vaultDir.path}${Platform.pathSeparator}${cleanBaseName}_${summaryMode.apiValue}_Summary_${DateTime.now().millisecondsSinceEpoch % 10000}.txt',
          );
          await txtOutFile.writeAsString(fullSummaryText, flush: true);

          late final File outFile;
          late final String outMime;
          String? pdfOutPath;
          if (exportFmt == 'pdf') {
            final pdfDoc = await LocalPdfIntelligenceService.exportTextToPdf(
              title: '${cleanBaseName}_${summaryMode.apiValue}_Summary',
              textContent: fullSummaryText,
              subtitle: 'Language: $language | Pages: ${summaryResult.totalPages}',
              keyTopics: summaryResult.keyTopics,
              isRtl: language.toLowerCase() == 'arabic',
            );
            outFile = File(pdfDoc.storagePath!);
            pdfOutPath = outFile.path;
            outMime = 'application/pdf';
          } else if (exportFmt == 'md') {
            outFile = await LocalPdfIntelligenceService.saveMarkdownFile(
              fullSummaryText,
              '${cleanBaseName}_${summaryMode.apiValue}_Summary',
            );
            outMime = 'text/markdown';
          } else {
            outFile = txtOutFile;
            outMime = 'text/plain';
          }
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'AI PDF Summarizer',
            outputFilePath: outFile.path,
            outputFileName: outFile.path.split(RegExp(r'[/\\]')).last,
            outputFileSize: outFile.lengthSync(),
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: outMime,
            textContent: fullSummaryText,
            extraData: {
              'summaryLanguage': language,
              'summaryMode': summaryMode.label,
              'txtPath': txtOutFile.path,
              if (pdfOutPath != null) 'pdfPath': pdfOutPath,
            },
            completionMessage:
                'Generated ${summaryMode.label} summary in $language across ${summaryResult.totalPages} page${summaryResult.totalPages == 1 ? '' : 's'}.',
          );

        case 'pdf_split_by_size':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Split by Size',
              errorMessage: 'Split by Size requires explicit user confirmation and target size.',
            );
          }
          final splitTargetBytes = (params['targetSizeBytes'] as num?)?.toInt();
          if (splitTargetBytes == null || splitTargetBytes <= 0) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Split by Size',
              errorMessage: 'Please specify a valid split size in KB or MB.',
            );
          }
          onStageChange?.call('Splitting PDF into parts by target size');
          final sizeRes = await SplitBySizeEngine.splitBySize(
            file: inputFile,
            targetSizeBytes: splitTargetBytes,
          );
          if (sizeRes.outputFiles.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Split by Size',
              errorMessage: 'Split by Size did not produce any output files.',
            );
          }
          if (sizeRes.singleOversizedPages.isNotEmpty) {
            // Clean up oversized partial files if we cannot meet the requested single-page size
            for (final f in sizeRes.outputFiles) {
              if (f.existsSync()) {
                try { f.deleteSync(); } catch (_) {}
              }
            }
            if (sizeRes.zipFile != null && sizeRes.zipFile!.existsSync()) {
              try { sizeRes.zipFile!.deleteSync(); } catch (_) {}
            }
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Split by Size',
              errorMessage:
                  'Cannot split within ${FileUtils.formatBytes(splitTargetBytes)}: '
                  'single page(s) ${sizeRes.singleOversizedPages.join(", ")} already exceed that limit on their own. '
                  'Please choose a larger target size.',
            );
          }
          final sizeGenFiles = <Map<String, dynamic>>[];
          for (int i = 0; i < sizeRes.parts.length; i++) {
            final part = sizeRes.parts[i];
            final f = part.file;
            if (f != null && f.existsSync() && f.lengthSync() > 0) {
              sizeGenFiles.add({
                'path': f.path,
                'name': f.path.split(RegExp(r'[/\\]')).last,
                'size': f.lengthSync(),
                'pageCount': part.pageCount,
                'pageRange': part.pageRangeLabel,
                'exceedsTarget': f.lengthSync() > splitTargetBytes,
              });
            }
          }
          final sizeZip = sizeRes.zipFile ??
              await SplitByBookmarkEngine.createZipFromFiles(
                sizeRes.outputFiles,
                '${originalName.replaceAll('.pdf', '')}_split_size',
              );
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Split by Size',
            outputFilePath: sizeRes.outputFiles.first.path,
            outputFileName: sizeRes.outputFiles.first.path.split(RegExp(r'[/\\]')).last,
            outputFileSize: sizeRes.outputFiles.first.lengthSync(),
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            generatedFiles: sizeGenFiles,
            zipFilePath: sizeZip?.path,
            requestedTargetSizeBytes: splitTargetBytes,
            completionMessage:
                'Split "$originalName" into ${sizeGenFiles.length} PDF part${sizeGenFiles.length == 1 ? '' : 's'} (≤ ${FileUtils.formatBytes(splitTargetBytes)}).',
          );

        case 'pdf_split_by_text':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Split by Text',
              errorMessage: 'Split by Text requires explicit user confirmation.',
            );
          }
          final searchText = params['searchText']?.toString().trim() ?? '';
          if (searchText.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Split by Text',
              errorMessage: 'Please enter the text or keyword used for splitting.',
            );
          }
          onStageChange?.call('Detecting text boundaries & splitting PDF');
          final matches = await SplitByTextEngine.findTextMatches(
            file: inputFile,
            pattern: searchText,
            caseSensitive: params['matchCase'] == true,
          );
          if (matches.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Split by Text',
              errorMessage: 'No pages matched "$searchText" in "$originalName".',
            );
          }
          final textSplitRes = await SplitByTextEngine.splitByText(
            file: inputFile,
            pattern: searchText,
            caseSensitive: params['matchCase'] == true,
          );
          if (textSplitRes.outputFiles.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Split by Text',
              errorMessage: 'Split by Text produced no output files.',
            );
          }
          final textGenFiles = <Map<String, dynamic>>[];
          for (int i = 0; i < textSplitRes.outputFiles.length; i++) {
            final f = textSplitRes.outputFiles[i];
            if (f.existsSync() && f.lengthSync() > 0) {
              final desc = i < textSplitRes.telemetry.chunkDescriptions.length
                  ? textSplitRes.telemetry.chunkDescriptions[i]
                  : '';
              textGenFiles.add({
                'path': f.path,
                'name': f.path.split(RegExp(r'[/\\]')).last,
                'size': f.lengthSync(),
                if (desc.isNotEmpty) 'pageRange': desc,
              });
            }
          }
          final textZip = await SplitByBookmarkEngine.createZipFromFiles(
            textSplitRes.outputFiles,
            '${originalName.replaceAll('.pdf', '')}_split_text',
          );
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Split by Text',
            outputFilePath: textSplitRes.outputFiles.first.path,
            outputFileName: textSplitRes.outputFiles.first.path.split(RegExp(r'[/\\]')).last,
            outputFileSize: textSplitRes.outputFiles.first.lengthSync(),
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            generatedFiles: textGenFiles,
            zipFilePath: textZip?.path,
            completionMessage:
                'Matched "$searchText" on ${matches.length} page(s) and created ${textGenFiles.length} PDF files.',
          );

        case 'pdf_split_in_half':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Split in Half',
              errorMessage: 'Split in Half requires explicit user confirmation.',
            );
          }
          onStageChange?.call('Splitting PDF into two halves');
          final halfRes = await SplitInHalfEngine.splitDocumentInHalf(file: inputFile);
          if (halfRes.outputFiles.length < 2) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Split in Half',
              errorMessage: 'Could not split "$originalName" into two halves.',
            );
          }
          final halfGenFiles = <Map<String, dynamic>>[];
          for (int i = 0; i < halfRes.outputFiles.length; i++) {
            final f = halfRes.outputFiles[i];
            if (f.existsSync() && f.lengthSync() > 0) {
              final d = sf.PdfDocument(inputBytes: f.readAsBytesSync());
              final pc = d.pages.count;
              d.dispose();
              final desc = i < halfRes.telemetry.chunkDescriptions.length
                  ? halfRes.telemetry.chunkDescriptions[i]
                  : '$pc pages';
              halfGenFiles.add({
                'path': f.path,
                'name': f.path.split(RegExp(r'[/\\]')).last,
                'size': f.lengthSync(),
                'pageCount': pc,
                'pageRange': desc,
              });
            }
          }
          final halfZip = await SplitByBookmarkEngine.createZipFromFiles(
            halfRes.outputFiles,
            '${originalName.replaceAll('.pdf', '')}_split_half',
          );
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Split in Half',
            outputFilePath: halfRes.outputFiles.first.path,
            outputFileName: halfRes.outputFiles.first.path.split(RegExp(r'[/\\]')).last,
            outputFileSize: halfRes.outputFiles.first.lengthSync(),
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            generatedFiles: halfGenFiles,
            zipFilePath: halfZip?.path,
            completionMessage:
                'Split "$originalName" into 2 documents (${halfGenFiles.map((g) => "${g['pageRange']}").join(" & ")}).',
          );

        case 'pdf_split_by_bookmarks':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Split by Bookmarks',
              errorMessage: 'Split by Bookmarks requires explicit user confirmation.',
            );
          }
          onStageChange?.call('Reading PDF bookmarks & splitting');
          final overridePath = params['overrideInputFilePath']?.toString();
          final effectiveBookmarkFile = (overridePath != null &&
                  overridePath.isNotEmpty &&
                  File(overridePath).existsSync())
              ? File(overridePath)
              : inputFile;
          final bookmarks = await SplitByBookmarkEngine.extractBookmarks(effectiveBookmarkFile);
          if (bookmarks.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Split by Bookmarks',
              errorMessage: 'This PDF contains no bookmarks or outline entries. Try "Create Bookmarks" or "Split by Pages".',
            );
          }
          final targetLevel = (params['targetLevel'] as num?)?.toInt() ?? 1;
          final rawSelected = params['selectedTitles'];
          final selectedTitles = rawSelected is List
              ? rawSelected.map((e) => e.toString()).toSet()
              : null;
          final bmRes = await SplitByBookmarkEngine.splitByBookmarks(
            file: effectiveBookmarkFile,
            targetLevel: targetLevel,
            selectedTitles: selectedTitles,
          );
          if (bmRes.outputFiles.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Split by Bookmarks',
              errorMessage: 'No output files were produced from the selected bookmarks.',
            );
          }
          final bmGenFiles = <Map<String, dynamic>>[];
          for (int i = 0; i < bmRes.outputFiles.length; i++) {
            final f = bmRes.outputFiles[i];
            if (f.existsSync() && f.lengthSync() > 0) {
              final desc = i < bmRes.telemetry.chunkDescriptions.length
                  ? bmRes.telemetry.chunkDescriptions[i]
                  : '';
              bmGenFiles.add({
                'path': f.path,
                'name': f.path.split(RegExp(r'[/\\]')).last,
                'size': f.lengthSync(),
                if (desc.isNotEmpty) 'pageRange': desc,
              });
            }
          }
          final bmZip = await SplitByBookmarkEngine.createZipFromFiles(
            bmRes.outputFiles,
            '${originalName.replaceAll('.pdf', '')}_bookmarks',
          );
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Split by Bookmarks',
            outputFilePath: bmRes.outputFiles.first.path,
            outputFileName: bmRes.outputFiles.first.path.split(RegExp(r'[/\\]')).last,
            outputFileSize: bmRes.outputFiles.first.lengthSync(),
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            generatedFiles: bmGenFiles,
            zipFilePath: bmZip?.path,
            completionMessage:
                'Split "$originalName" into ${bmGenFiles.length} PDF files using bookmarks.',
          );

        case 'pdf_resize':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Resize PDF',
              errorMessage: 'Resize PDF requires explicit user confirmation.',
            );
          }
          onStageChange?.call('Resizing PDF pages');
          final stdKey = (params['standard']?.toString() ?? 'a4').toLowerCase();
          final standard = PageResizeStandard.values.firstWhere(
            (s) => s.name.toLowerCase() == stdKey,
            orElse: () => PageResizeStandard.a4,
          );
          Size? customSize;
          if (standard == PageResizeStandard.custom) {
            final cw = (params['customWidthPt'] as num?)?.toDouble() ?? 595.0;
            final ch = (params['customHeightPt'] as num?)?.toDouble() ?? 842.0;
            if (cw < 36 || ch < 36) {
              return ToolExecutionResult.failure(
                toolId: toolId,
                toolName: 'Resize PDF',
                errorMessage: 'Custom page dimensions must be at least 36 pt (0.5 in).',
              );
            }
            customSize = Size(cw, ch);
          }
          final orientStr = (params['orientation']?.toString() ?? 'auto').toLowerCase();
          final orientation = orientStr == 'portrait'
              ? SheetOrientation.portrait
              : (orientStr == 'landscape' ? SheetOrientation.landscape : SheetOrientation.auto);
          final resizeRes = await ResizePdfEngine.resizePdf(
            file: inputFile,
            standard: standard,
            customSize: customSize,
            scaleMode: ResizeScaleMode.fitToPage,
            orientation: orientation,
          );
          final resizedPath = resizeRes.document.storagePath ?? '';
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Resize PDF',
            outputFilePath: resizedPath,
            outputFileName: resizedPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: resizeRes.sizeBytes,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage:
                'Resized ${resizeRes.pageCount} page(s) to ${standard.name.toUpperCase()} (${orientation.name}).',
          );

        case 'pdf_remove_annotations':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Remove Annotations',
              errorMessage: 'Removing annotations requires explicit user confirmation.',
            );
          }
          onStageChange?.call('Scanning & removing annotations');
          final annotCounts = await RemoveAnnotationsEngine.inspectAnnotationTypes(inputFile);
          final selTypes = (params['selectedTypes'] as List?)?.map((e) => e.toString()).toList();
          final cleanRes = await RemoveAnnotationsEngine.removeAnnotations(
            file: inputFile,
            selectedTypes: selTypes,
            pageRange: params['pageRange']?.toString(),
          );
          final remainingAnnots = await RemoveAnnotationsEngine.inspectAnnotationTypes(
            File(cleanRes.document.storagePath ?? ''),
          );
          final remTotal = remainingAnnots.values.fold<int>(0, (a, b) => a + b);
          final cleanPath = cleanRes.document.storagePath ?? '';
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Remove Annotations',
            outputFilePath: cleanPath,
            outputFileName: cleanPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: cleanRes.sizeBytes,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: annotCounts.isEmpty
                ? 'No removable annotations were found in "$originalName"; saved verified copy (${cleanRes.pageCount} pages preserved).'
                : 'Removed ${selTypes == null || selTypes.isEmpty ? "all" : selTypes.join(", ")} annotations from "$originalName" ($remTotal remaining, ${cleanRes.pageCount} pages preserved).',
          );

        case 'pdf_compare':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Compare PDF',
              errorMessage: 'Compare PDF requires explicit user confirmation.',
            );
          }
          if (additionalFiles == null || additionalFiles.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Compare PDF',
              errorMessage: 'Please attach 2 PDF files to compare.',
            );
          }
          final fileB = additionalFiles.first;
          final fileBName = fileB.path.split(RegExp(r'[/\\]')).last;
          onStageChange?.call('Comparing content across both PDFs');
          final cmpResult = await LocalPdfService.comparePdfs(
            fileA: inputFile,
            fileB: fileB,
          );
          onStageChange?.call('Generating comparison report');
          final reportRes = await LocalPdfService.generateComparisonReport(
            result: cmpResult,
            docAName: originalName,
            docBName: fileBName,
          );
          final reportFile = File(reportRes.document.storagePath!);
          final matchedPages = cmpResult.pageComparisons.where((p) => !p.hasDifferences).length;
          final addedPages = cmpResult.docBPageCount > cmpResult.docAPageCount
              ? cmpResult.docBPageCount - cmpResult.docAPageCount
              : 0;
          final removedPages = cmpResult.docAPageCount > cmpResult.docBPageCount
              ? cmpResult.docAPageCount - cmpResult.docBPageCount
              : 0;
          final modifiedPages = cmpResult.pageComparisons
              .where((p) =>
                  p.hasDifferences &&
                  p.pageNumber <= cmpResult.docAPageCount &&
                  p.pageNumber <= cmpResult.docBPageCount)
              .length;
          final sim = cmpResult.similarityPercentage;
          final matchTier = sim >= 80.0
              ? 'Good Match'
              : (sim >= 50.0 ? 'Moderate Match' : 'Low Match');
          final pageDiffs = cmpResult.pageComparisons
              .where((p) => p.hasDifferences)
              .take(20)
              .map((p) => {
                    'page': p.pageNumber,
                    'additions': p.additions.take(8).toList(),
                    'deletions': p.deletions.take(8).toList(),
                    'addedParagraphs': p.addedParagraphs.take(4).toList(),
                    'removedParagraphs': p.removedParagraphs.take(4).toList(),
                    'modifiedPairs': p.modifiedPairs.take(4).toList(),
                    'docAWords': p.docAWordCount,
                    'docBWords': p.docBWordCount,
                    'isScannedA': p.isScannedA,
                    'isScannedB': p.isScannedB,
                  })
              .toList();

          final diffSummaryBuf = StringBuffer()
            ..writeln(cmpResult.summary);
          for (final p in cmpResult.pageComparisons.where((x) => x.hasDifferences).take(5)) {
            diffSummaryBuf.writeln('\nPage ${p.pageNumber}:');
            for (final mod in p.modifiedPairs.take(2)) {
              diffSummaryBuf.writeln('  • Modified: "${mod['original']}" → "${mod['modified']}"');
            }
            for (final add in p.addedParagraphs.take(2)) {
              diffSummaryBuf.writeln('  + Added: "$add"');
            }
            for (final rem in p.removedParagraphs.take(2)) {
              diffSummaryBuf.writeln('  - Removed: "$rem"');
            }
          }

          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Compare PDF',
            outputFilePath: reportFile.path,
            outputFileName: reportFile.path.split(RegExp(r'[/\\]')).last,
            outputFileSize: reportFile.existsSync() ? reportFile.lengthSync() : 0,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            textContent: diffSummaryBuf.toString().trim(),
            extraData: {
              'similarityPercentage': sim,
              'differencePercentage': cmpResult.differencePercentage,
              'matchTier': matchTier,
              'totalPages': cmpResult.pageComparisons.length,
              'matchedPages': matchedPages,
              'modifiedPages': modifiedPages,
              'addedPages': addedPages,
              'removedPages': removedPages,
              'fileAName': originalName,
              'fileASize': inputFile.lengthSync(),
              'fileAPages': cmpResult.docAPageCount,
              'fileAPath': inputFile.path,
              'fileBName': fileBName,
              'fileBSize': fileB.lengthSync(),
              'fileBPages': cmpResult.docBPageCount,
              'fileBPath': fileB.path,
              'commonTopics': cmpResult.commonTopics,
              'uniqueTopicsA': cmpResult.uniqueTopicsA,
              'uniqueTopicsB': cmpResult.uniqueTopicsB,
              'summary': cmpResult.summary,
              'usedOcr': cmpResult.usedOcr,
              'pageDiffs': pageDiffs,
            },
            completionMessage:
                '$matchTier (${sim.toStringAsFixed(1)}% similarity) between "$originalName" and "$fileBName".',
          );

        case 'pdf_redact':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Redact PDF',
              errorMessage: 'Redact PDF requires explicit user confirmation.',
            );
          }
          final rawTargets = params['targets'];
          final targets = rawTargets is List
              ? rawTargets.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
              : <String>[];
          if (targets.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Redact PDF',
              errorMessage: 'Please select at least one sensitive item or keyword to redact.',
            );
          }
          onStageChange?.call('Permanently redacting sensitive information');
          final redactRes = await LocalPdfService.redactMultipleTargets(
            file: inputFile,
            targets: targets,
          );
          final outFile = File(redactRes.document.storagePath!);
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Redact PDF',
            outputFilePath: outFile.path,
            outputFileName: outFile.path.split(RegExp(r'[/\\]')).last,
            outputFileSize: outFile.existsSync() ? outFile.lengthSync() : 0,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            extraData: {
              'redactedCount': redactRes.redactedOccurrences,
              'originalFilePath': inputFile.path,
              'originalFileName': originalName,
              'metadataSanitized': redactRes.metadataSanitized,
            },
            completionMessage:
                'Permanently redacted ${redactRes.redactedOccurrences} sensitive occurrence(s) from "$originalName".',
          );

        case 'pdf_deskew':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Deskew PDF',
              errorMessage: 'Deskew PDF requires explicit user confirmation.',
            );
          }
          onStageChange?.call('Straightening tilted scanned pages');
          final angle = (params['angleDegrees'] as num?)?.toDouble() ?? 0.0;
          final autoDetect = params['autoDetect'] == true;
          final deskewRes = await DeskewPdfEngine.deskewPdf(
            file: inputFile,
            angleDegrees: angle,
            autoDetect: autoDetect,
          );
          final deskewPath = deskewRes.document.storagePath ?? '';
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Deskew PDF',
            outputFilePath: deskewPath,
            outputFileName: deskewPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: deskewRes.sizeBytes,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            extraData: {
              'originalFilePath': inputFile.path,
              'originalFileName': originalName,
              'angleDegrees': angle,
              'autoDetect': autoDetect,
            },
            completionMessage:
                'Deskewed ${deskewRes.pageCount} page(s) of "$originalName" cleanly.',
          );

        case 'pdf_alternate_mix':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Alternate & Mix',
              errorMessage: 'Alternate & Mix requires explicit user confirmation.',
            );
          }
          final mixFiles = <File>[inputFile, ...(additionalFiles ?? const <File>[])];
          if (mixFiles.length < 2) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Alternate & Mix',
              errorMessage: 'Alternate & Mix requires at least 2 attached PDF files.',
            );
          }
          onStageChange?.call('Interleaving pages from ${mixFiles.length} PDFs');
          final revFlags = (params['reverseFlags'] as List?)?.map((e) => e == true).toList();
          final mixMode = params['mixMode']?.toString() ?? 'interleave';
          late final LocalPdfResult mixRes;
          if (mixMode == 'custom_order') {
            final rawOrder = params['customOrder']?.toString() ?? '';
            final tokens = rawOrder
                .split(RegExp(r'[\s,;]+'))
                .map((e) => e.trim())
                .where((e) => e.isNotEmpty)
                .toList();
            mixRes = await AlternateMixEngine.alternateAndMixCustomOrder(
              files: mixFiles,
              customSequence: tokens,
            );
          } else {
            final unmatchedStr = params['unmatched']?.toString() ?? 'append';
            final unmatched = unmatchedStr == 'drop'
                ? UnmatchedPageBehavior.drop
                : (unmatchedStr == 'alternateBlank'
                    ? UnmatchedPageBehavior.alternateBlank
                    : UnmatchedPageBehavior.append);
            mixRes = await AlternateMixEngine.alternateAndMixMultiple(
              files: mixFiles,
              reverseFlags: revFlags,
              mixMode: mixMode,
              unmatched: unmatched,
            );
          }
          final mixPath = mixRes.document.storagePath ?? '';
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Alternate & Mix',
            outputFilePath: mixPath,
            outputFileName: mixPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: mixRes.sizeBytes,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage:
                'Combined ${mixFiles.length} PDFs (${mixRes.pageCount} total pages) in $mixMode order.',
          );

        case 'automated_workflows':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Automated Workflows',
              errorMessage: 'Automated workflow requires explicit user confirmation.',
            );
          }
          final rawSteps = params['steps'];
          if (rawSteps is! List || rawSteps.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Automated Workflows',
              errorMessage: 'Please add at least one operation step to the workflow.',
            );
          }
          // Validate input/output compatibility between consecutive steps
          const nonPdfOutputTools = {
            'pdf_to_word',
            'pdf_to_excel',
            'pdf_to_powerpoint',
            'pdf_to_jpg',
            'pdf_to_png',
            'pdf_to_text',
            'pdf_to_markdown',
            'pdf_extract_images',
            'pdf_summarize',
          };
          for (int i = 0; i < rawSteps.length - 1; i++) {
            final curId = (rawSteps[i] as Map)['toolId']?.toString() ?? '';
            final nextId = (rawSteps[i + 1] as Map)['toolId']?.toString() ?? '';
            if (nonPdfOutputTools.contains(curId) && nextId != 'save' && nextId != 'share') {
              return ToolExecutionResult.failure(
                toolId: toolId,
                toolName: 'Automated Workflows',
                errorMessage:
                    'Incompatible workflow steps: Step ${i + 1} ($curId) does not output a PDF, so Step ${i + 2} ($nextId) cannot process its output.',
              );
            }
          }
          File currentFile = inputFile;
          final stepResults = <Map<String, dynamic>>[];
          ToolExecutionResult? lastResult;
          for (int i = 0; i < rawSteps.length; i++) {
            final step = Map<String, dynamic>.from(rawSteps[i] as Map);
            final stepToolId = step['toolId']?.toString() ?? '';
            final stepToolName = step['toolName']?.toString() ?? stepToolId;
            final stepParams = <String, dynamic>{
              ...?(step['params'] is Map ? Map<String, dynamic>.from(step['params'] as Map) : null),
              'confirmed': true,
            };
            if (stepToolId == 'pdf_watermark' && (stepParams['text'] == null || stepParams['text'].toString().trim().isEmpty)) {
              stepParams['text'] = 'CONFIDENTIAL';
            }
            if (stepToolId == 'pdf_rotate' && stepParams['degrees'] == null) {
              stepParams['degrees'] = 90;
            }
            onStageChange?.call('Step ${i + 1}/${rawSteps.length}: Running $stepToolName');
            final stepRes = await executeTool(
              toolId: stepToolId,
              inputFile: currentFile,
              additionalFiles: additionalFiles,
              params: stepParams,
              onStageChange: (subStage) {
                onStageChange?.call('Step ${i + 1}/${rawSteps.length} ($stepToolName): $subStage');
              },
            );
            stepResults.add({
              'step': i + 1,
              'toolId': stepToolId,
              'toolName': stepToolName,
              'success': stepRes.success,
              'message': stepRes.success ? stepRes.completionMessage : (stepRes.errorMessage ?? 'Failed'),
              if (stepRes.outputFilePath != null) 'outputFilePath': stepRes.outputFilePath,
            });
            if (!stepRes.success || stepRes.outputFilePath == null) {
              return ToolExecutionResult(
                success: false,
                toolId: toolId,
                toolName: 'Automated Workflows',
                completionMessage: 'Workflow stopped at step ${i + 1} ($stepToolName).',
                errorMessage: 'Step ${i + 1} ($stepToolName) failed: ${stepRes.errorMessage ?? "Unknown error"}',
                stepResults: stepResults,
              );
            }
            currentFile = File(stepRes.outputFilePath!);
            lastResult = stepRes;
          }
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Automated Workflows',
            outputFilePath: lastResult!.outputFilePath,
            outputFileName: lastResult.outputFileName,
            outputFileSize: lastResult.outputFileSize,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: lastResult.outputMimeType,
            generatedFiles: lastResult.generatedFiles,
            textContent: lastResult.textContent,
            stepResults: stepResults,
            completionMessage:
                'Completed all ${stepResults.length} workflow step(s) successfully.',
          );

        case 'pdf_flip':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Flip PDF',
              errorMessage: 'Flip PDF requires explicit user confirmation.',
            );
          }
          onStageChange?.call('Flipping PDF pages');
          final dirStr = (params['direction']?.toString() ?? 'horizontal').toLowerCase();
          final direction = dirStr == 'vertical'
              ? FlipDirection.vertical
              : (dirStr == 'both' ? FlipDirection.both : FlipDirection.horizontal);
          final rangeStr = params['pageRange']?.toString().trim();
          List<int>? pageNums;
          if (rangeStr != null && rangeStr.isNotEmpty) {
            final inDoc = sf.PdfDocument(inputBytes: await inputFile.readAsBytes());
            final maxP = inDoc.pages.count;
            inDoc.dispose();
            pageNums = PageRangeParser.parse(rangeStr, maxP).toList()..sort();
          }
          final flipRes = await ExtractionFormatEngine.flipPdf(
            file: inputFile,
            direction: direction,
            pageNumbers: pageNums,
          );
          final flipPath = _requireOutputPath(flipRes.document.storagePath, 'Flip PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Flip PDF',
            outputFilePath: flipPath,
            outputFileName: flipPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: flipRes.sizeBytes,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage:
                'Flipped ${flipRes.pageCount} page(s) of "$originalName" (${direction.name}).',
          );

        case 'pdf_header_footer':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Header & Footer',
              errorMessage: 'Header & Footer requires explicit user confirmation.',
            );
          }
          onStageChange?.call('Applying headers and footers');
          final hl = params['headerLeft']?.toString();
          final hc = params['headerCenter']?.toString();
          final hr = params['headerRight']?.toString();
          final fl = params['footerLeft']?.toString();
          final fc = params['footerCenter']?.toString();
          final fr = params['footerRight']?.toString();
          if ([hl, hc, hr, fl, fc, fr].every((s) => s == null || s.trim().isEmpty)) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Header & Footer',
              errorMessage: 'Please enter at least one header or footer field.',
            );
          }
          final fontSize = (params['fontSize'] as num?)?.toDouble() ?? 10.0;
          final margin = (params['margin'] as num?)?.toDouble() ?? 36.0;
          final colorHex = (params['colorHex'] as num?)?.toInt() ?? 0xFF4B5563;
          final pageRange = params['pageRange']?.toString();
          final hfRes = await HeaderFooterEngine.applyHeaderFooter(
            file: inputFile,
            headerLeft: hl,
            headerCenter: hc,
            headerRight: hr,
            footerLeft: fl,
            footerCenter: fc,
            footerRight: fr,
            fontSize: fontSize,
            margin: margin,
            textColor: Color(colorHex),
            pageRange: pageRange,
          );
          final hfPath = _requireOutputPath(hfRes.document.storagePath, 'Header & Footer');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Header & Footer',
            outputFilePath: hfPath,
            outputFileName: hfPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: hfRes.sizeBytes,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage:
                'Applied headers & footers to ${hfRes.pageCount} page(s) of "$originalName".',
          );

        case 'pdf_nup':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'N-up PDF',
              errorMessage: 'N-up PDF requires explicit user confirmation.',
            );
          }
          onStageChange?.call('Arranging multiple pages per sheet');
          final layoutStr = params['layout']?.toString() ?? 'twoUp';
          final layout = NUpLayout.values.firstWhere(
            (l) => l.name == layoutStr,
            orElse: () => NUpLayout.twoUp,
          );
          final stdStr = (params['standard']?.toString() ?? 'a4').toLowerCase();
          final sheetStd = PageResizeStandard.values.firstWhere(
            (s) => s.name.toLowerCase() == stdStr,
            orElse: () => PageResizeStandard.a4,
          );
          final drawBorders = params['drawBorders'] == true;
          final orientStr = (params['orientation']?.toString() ?? 'auto').toLowerCase();
          final sheetOrient = SheetOrientation.values.firstWhere(
            (o) => o.name.toLowerCase() == orientStr,
            orElse: () => SheetOrientation.auto,
          );
          final marginVal = (params['margin'] as num?)?.toDouble() ?? 24.0;
          final pageOrder = params['pageOrder']?.toString() ?? 'ltr_ttb';
          final addPageNumbers = params['addPageNumbers'] == true;
          final nupRes = await NUpPdfEngine.createNUp(
            file: inputFile,
            layout: layout,
            orientation: sheetOrient,
            sheetStandard: sheetStd,
            margin: marginVal,
            drawBorders: drawBorders,
            pageOrder: pageOrder,
            addPageNumbers: addPageNumbers,
          );
          final nupPath = _requireOutputPath(nupRes.document.storagePath, 'N-up PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'N-up PDF',
            outputFilePath: nupPath,
            outputFileName: nupPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: nupRes.sizeBytes,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage:
                'Created N-up (${layout.name}) PDF with ${nupRes.pageCount} output sheet(s).',
          );

        case 'pdf_rename':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Rename PDF',
              errorMessage: 'Rename PDF requires explicit user confirmation.',
            );
          }
          final rawNewName = (params['newName']?.toString() ?? '').trim();
          if (rawNewName.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Rename PDF',
              errorMessage: 'Please provide a valid new filename.',
            );
          }
          onStageChange?.call('Renaming PDF without modifying contents');
          final sanitized = rawNewName
              .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
              .replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '')
              .trim();
          if (sanitized.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Rename PDF',
              errorMessage: 'New filename contains only invalid characters.',
            );
          }
          final vaultDir = await LocalPdfService.getLocalVaultDirectory();
          final renamedFile = File('${vaultDir.path}${Platform.pathSeparator}$sanitized.pdf');
          final origBytes = await inputFile.readAsBytes();
          await renamedFile.writeAsBytes(origBytes, flush: true);
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Rename PDF',
            outputFilePath: renamedFile.path,
            outputFileName: '$sanitized.pdf',
            outputFileSize: renamedFile.lengthSync(),
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage:
                'Renamed "$originalName" to "$sanitized.pdf" (${origBytes.length} bytes preserved identically).',
          );

        case 'rtf_to_pdf':
          onStageChange?.call('Converting RTF document to PDF');
          final rtfRes = await DocumentConversionEngine.convertRtfToPdf(file: inputFile);
          final rtfPath = _requireOutputPath(rtfRes.document.storagePath, 'RTF to PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'RTF to PDF',
            outputFilePath: rtfPath,
            outputFileName: rtfPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: rtfRes.sizeBytes,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'RTF document converted to PDF (${rtfRes.pageCount} page(s)).',
          );

        case 'hwp_to_pdf':
          onStageChange?.call('Converting Hangul (HWP/HWPX) document to PDF');
          final hwpRes = await DocumentConversionEngine.convertHwpToPdf(file: inputFile);
          final hwpPath = _requireOutputPath(hwpRes.document.storagePath, 'HWP to PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'HWP to PDF',
            outputFilePath: hwpPath,
            outputFileName: hwpPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: hwpRes.sizeBytes,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'HWP document converted to PDF (${hwpRes.pageCount} page(s)).',
          );

        case 'zip_to_pdf':
          onStageChange?.call('Extracting & converting ZIP contents to PDF');
          final zipRes = await DocumentConversionEngine.convertZipToPdf(file: inputFile);
          final zipOutPath = _requireOutputPath(zipRes.document.storagePath, 'ZIP to PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'ZIP to PDF',
            outputFilePath: zipOutPath,
            outputFileName: zipOutPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: zipRes.sizeBytes,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'ZIP archive converted to PDF (${zipRes.pageCount} page(s)).',
          );

        case 'pages_to_pdf':
          onStageChange?.call('Converting Apple Pages document to PDF');
          final pagesRes = await DocumentConversionEngine.convertPagesToPdf(
            file: inputFile,
            outputTitle: params['outputTitle']?.toString(),
            pageRange: params['pageRange']?.toString(),
            quality: params['quality']?.toString() ?? 'high',
          );
          final pagesPath = _requireOutputPath(pagesRes.document.storagePath, 'Pages to PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Pages to PDF',
            outputFilePath: pagesPath,
            outputFileName: pagesPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: pagesRes.sizeBytes,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage:
                'Apple Pages document converted to PDF (${pagesRes.pageCount} page(s)) using embedded QuickLook vector preview.',
          );

        case 'odt_to_pdf':
          onStageChange?.call('Converting OpenDocument Text (ODT) to PDF');
          final odtRes = await DocumentConversionEngine.convertOdtToPdf(file: inputFile);
          final odtPath = _requireOutputPath(odtRes.document.storagePath, 'ODT to PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'ODT to PDF',
            outputFilePath: odtPath,
            outputFileName: odtPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: odtRes.sizeBytes,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'ODT document converted to PDF (${odtRes.pageCount} page(s)).',
          );

        case 'ods_to_pdf':
          onStageChange?.call('Converting OpenDocument Spreadsheet (ODS) to PDF');
          final odsRes = await DocumentConversionEngine.convertOdsToPdf(file: inputFile);
          final odsPath = _requireOutputPath(odsRes.document.storagePath, 'ODS to PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'ODS to PDF',
            outputFilePath: odsPath,
            outputFileName: odsPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: odsRes.sizeBytes,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'ODS spreadsheet converted to PDF (${odsRes.pageCount} page(s)).',
          );

        case 'odp_to_pdf':
          onStageChange?.call('Converting OpenDocument Presentation (ODP) to PDF');
          final odpRes = await DocumentConversionEngine.convertOdpToPdf(file: inputFile);
          final odpPath = _requireOutputPath(odpRes.document.storagePath, 'ODP to PDF');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'ODP to PDF',
            outputFilePath: odpPath,
            outputFileName: odpPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: odpRes.sizeBytes,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'ODP presentation converted to PDF (${odpRes.pageCount} slide(s)).',
          );

        case 'pdf_annotator':
          onStageChange?.call('Preparing PDF Annotator');
          final noteText = params['note']?.toString().trim();
          if (noteText != null && noteText.isNotEmpty) {
            final annRes = await PdfAnnotatorEngine.applyAnnotations(
              file: inputFile,
              annotations: [
                PdfAnnotationItem(
                  id: 'ann_${DateTime.now().millisecondsSinceEpoch}',
                  type: PdfAnnotationType.stickyNote,
                  pageNumber: (params['pageNumber'] as num?)?.toInt() ?? 1,
                  rect: const Rect.fromLTWH(48, 48, 24, 24),
                  text: noteText,
                  createdAt: DateTime.now(),
                ),
              ],
            );
            final annPath = _requireOutputPath(annRes.document.storagePath, 'PDF Annotator');
            return ToolExecutionResult(
              success: true,
              toolId: toolId,
              toolName: 'PDF Annotator',
              outputFilePath: annPath,
              outputFileName: annPath.split(RegExp(r'[/\\]')).last,
              outputFileSize: annRes.fileSizeBytes,
              originalFileSize: inputFile.lengthSync(),
              outputMimeType: 'application/pdf',
              extraData: {
                'openScreen': 'pdf_annotator',
                'inputFilePath': annPath,
                'fileName': annPath.split(RegExp(r'[/\\]')).last,
              },
              completionMessage: 'Added annotation to "$originalName". Tap "Open PDF Annotator" for highlights, drawings & more.',
            );
          }
          final annotCount = await PdfAnnotatorEngine.countEmbeddedAnnotations(inputFile);
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'PDF Annotator',
            outputFilePath: inputFile.path,
            outputFileName: originalName,
            outputFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            extraData: {
              'openScreen': 'pdf_annotator',
              'inputFilePath': inputFile.path,
              'fileName': originalName,
              'existingAnnotations': annotCount,
            },
            completionMessage:
                'Ready to annotate "$originalName" ($annotCount existing annotation(s)). Tap "Open PDF Annotator" to add highlights, comments, or drawings.',
          );

        case 'pdf_reader':
          onStageChange?.call('Opening PDF Reader');
          final readerDoc = await PdfReaderService.loadDocument(inputFile);
          final readerPages = readerDoc.pages.count;
          readerDoc.dispose();
          final page1Text = await PdfReaderService.extractPageText(inputFile, 1);
          await PdfReaderService.recordRecentDocument(
            filePath: inputFile.path,
            title: cleanBaseName,
            pageCount: readerPages,
            lastPageRead: 1,
          );
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'PDF Reader',
            outputFilePath: inputFile.path,
            outputFileName: originalName,
            outputFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            textContent: page1Text.trim().isNotEmpty
                ? (page1Text.trim().length > 400
                    ? '${page1Text.trim().substring(0, 400)}...'
                    : page1Text.trim())
                : null,
            extraData: {
              'openScreen': 'pdf_reader',
              'inputFilePath': inputFile.path,
              'fileName': originalName,
              'pageCount': readerPages,
            },
            completionMessage:
                'Loaded "$originalName" ($readerPages page${readerPages == 1 ? '' : 's'}). Tap "Open PDF Reader" to read, search, zoom & navigate.',
          );

        case 'pdf_share':
          onStageChange?.call('Opening native Android share sheet');
          final shareResult = await PdfShareEngine.sharePdf(
            file: inputFile,
            subject: originalName,
            textMessage: 'Shared via Vertex Docs Mobile',
          );
          if (shareResult.status == ShareResultStatus.dismissed) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Share PDF',
              errorMessage: 'Share was cancelled before selecting an app.',
            );
          }
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Share PDF',
            outputFilePath: inputFile.path,
            outputFileName: originalName,
            outputFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'Shared "$originalName" via native Android share sheet.',
          );

        case 'request_signatures':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Request Signatures',
              errorMessage: 'Sending a signature request requires explicit user confirmation.',
            );
          }
          final recipientName = (params['recipientName']?.toString() ?? '').trim();
          final rawEmails = (params['recipientEmail']?.toString() ?? '').trim();
          final emailList = rawEmails
              .split(',')
              .map((e) => e.trim())
              .where((e) => e.contains('@') && e.contains('.'))
              .toList();
          if (recipientName.isEmpty || emailList.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Request Signatures',
              errorMessage: 'Valid recipient name and email address are required.',
            );
          }
          final targetPageIdx = (((params['targetPage'] as num?)?.toInt() ?? 1) - 1).clamp(0, 9999);
          onStageChange?.call('Dispatching authorized signature request');
          final sigBytes = await inputFile.readAsBytes();
          final recipients = <SignatureRecipientItem>[];
          final fields = <SignatureFieldItem>[];
          for (int rIdx = 0; rIdx < emailList.length; rIdx++) {
            final rid = 'r${rIdx + 1}';
            final rEmail = emailList[rIdx];
            final rName = rIdx == 0 ? recipientName : rEmail.split('@').first;
            recipients.add(
              SignatureRecipientItem(
                id: rid,
                name: rName,
                email: rEmail,
                orderIndex: rIdx,
              ),
            );
            fields.add(
              SignatureFieldItem(
                id: 'f${rIdx + 1}',
                recipientId: rid,
                recipientEmail: rEmail,
                fieldType: SignatureFieldType.signature,
                pageIndex: targetPageIdx,
                normalizedX: 0.12,
                normalizedY: (0.78 - rIdx * 0.12).clamp(0.15, 0.85),
                normalizedWidth: 0.30,
                normalizedHeight: 0.08,
                isRequired: true,
              ),
            );
          }
          final sigReq = await SignatureRequestService.createRequest(
            fileBytes: sigBytes,
            fileName: originalName,
            title: (params['title']?.toString() ?? '').trim().isNotEmpty
                ? params['title'].toString().trim()
                : 'Signature Request: $cleanBaseName',
            message: params['message']?.toString().trim(),
            signingOrder: SigningOrder.sequential,
            recipients: recipients,
            fields: fields,
          );
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Request Signatures',
            outputFilePath: inputFile.path,
            outputFileName: originalName,
            outputFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            extraData: {
              'openScreen': 'request_signatures',
              'requestId': sigReq.id,
              'recipientEmail': emailList.join(', '),
              'status': sigReq.status.name,
            },
            completionMessage:
                'Signature request "${sigReq.title}" (${sigReq.status.name.toUpperCase()}) sent to ${emailList.join(", ")}.',
          );

        case 'ai_question_generator':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'AI Question Generator',
              errorMessage: 'Question generation requires user confirmation.',
            );
          }
          onStageChange?.call('Generating questions & answers from PDF');
          final qBytes = await inputFile.readAsBytes();
          final qCount = (params['count'] as num?)?.toInt().clamp(1, 15) ?? 5;
          final qDiffStr = (params['difficulty']?.toString() ?? 'medium').toLowerCase();
          final qDiff = QuestionDifficulty.values.firstWhere(
            (d) => d.name.toLowerCase() == qDiffStr,
            orElse: () => QuestionDifficulty.medium,
          );
          final qLanguage = params['language']?.toString() ?? 'English';
          final qExportFmt = (params['exportFormat']?.toString() ?? 'txt').toLowerCase();
          final rawTypes = (params['questionTypes'] as List?)?.map((e) => e.toString()).toList();
          final qTypes = (rawTypes != null && rawTypes.isNotEmpty)
              ? rawTypes.map((t) => QuestionType.fromString(t)).toList()
              : [
                  QuestionType.multipleChoice,
                  QuestionType.trueFalse,
                  QuestionType.shortAnswer,
                ];
          final qResult = await AiQuestionService.generateQuestions(
            fileBytes: qBytes,
            fileName: originalName,
            questionTypes: qTypes,
            difficulty: qDiff,
            count: qCount,
            language: qLanguage,
          );
          if (qResult.questions.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'AI Question Generator',
              errorMessage: 'Could not extract enough readable text from "$originalName" to generate questions.',
            );
          }
          final qaBuffer = StringBuffer();
          qaBuffer.writeln('Questions & Answers — $originalName');
          qaBuffer.writeln('Difficulty: ${qDiff.displayName} • Language: $qLanguage • Total: ${qResult.questions.length}');
          qaBuffer.writeln('');
          for (int qi = 0; qi < qResult.questions.length; qi++) {
            final q = qResult.questions[qi];
            qaBuffer.writeln('Q${qi + 1} [${q.type.displayName}]: ${q.question}');
            if (q.options.isNotEmpty) {
              for (int oi = 0; oi < q.options.length; oi++) {
                qaBuffer.writeln('   ${String.fromCharCode(65 + oi)}) ${q.options[oi]}');
              }
            }
            qaBuffer.writeln('Answer: ${q.correctAnswer}');
            if (q.explanation.trim().isNotEmpty) {
              qaBuffer.writeln('Explanation: ${q.explanation}');
            }
            qaBuffer.writeln('');
          }
          final qaText = qaBuffer.toString().trim();
          File qaOutFile;
          String qaMime;
          if (qExportFmt == 'pdf') {
            final qaDoc = await LocalPdfIntelligenceService.exportTextToPdf(
              title: '${cleanBaseName}_Questions',
              subtitle: 'AI Question Generator • ${qDiff.displayName} • $qLanguage',
              textContent: qaText,
              keyTopics: [qDiff.displayName, qLanguage, '${qResult.questions.length} Questions'],
            );
            qaOutFile = File(qaDoc.storagePath ?? '');
            qaMime = 'application/pdf';
          } else {
            final qaVaultDir = await LocalPdfService.getLocalVaultDirectory();
            qaOutFile = File('${qaVaultDir.path}${Platform.pathSeparator}${cleanBaseName}_Questions.txt');
            await qaOutFile.writeAsString(qaText, flush: true);
            qaMime = 'text/plain';
          }
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'AI Question Generator',
            outputFilePath: qaOutFile.path,
            outputFileName: qaOutFile.path.split(RegExp(r'[/\\]')).last,
            outputFileSize: qaOutFile.lengthSync(),
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: qaMime,
            textContent: qaText,
            completionMessage:
                'Generated ${qResult.questions.length} ${qDiff.displayName.toLowerCase()} question(s) in $qLanguage from "$originalName".',
          );

        case 'pdf_sign':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Sign PDF',
              errorMessage: 'Sign PDF requires explicit user confirmation.',
            );
          }
          final sigImagePath = params['signatureImagePath']?.toString();
          Uint8List? sigBytes;
          if (sigImagePath != null && sigImagePath.isNotEmpty && File(sigImagePath).existsSync()) {
            sigBytes = await File(sigImagePath).readAsBytes();
          }
          final typedInitials = params['initials']?.toString().trim();
          if (sigBytes == null && (typedInitials == null || typedInitials.isEmpty)) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Sign PDF',
              errorMessage: 'Please type a signature/initials or upload/draw a signature image.',
            );
          }
          onStageChange?.call('Embedding visual electronic signature');
          final signPage = (params['pageNumber'] as num?)?.toInt() ?? 1;
          final applyToAllPages = params['applyToAllPages'] == true;
          final rawTargetPages = params['targetPages'];
          List<int>? targetPages;
          if (rawTargetPages is List) {
            targetPages = rawTargetPages
                .map((e) => (e as num).toInt())
                .where((p) => p > 0)
                .toList();
          } else if (params['pageRange'] is String &&
              params['pageRange'].toString().trim().isNotEmpty &&
              !applyToAllPages) {
            final checkDoc = sf.PdfDocument(inputBytes: await inputFile.readAsBytes());
            final maxP = checkDoc.pages.count;
            checkDoc.dispose();
            targetPages = PageRangeParser.parse(params['pageRange'].toString(), maxP).toList()..sort();
          }
          final sigModel = PdfSignatureModel(
            type: 'visual',
            pageNumber: signPage,
            applyToAllPages: applyToAllPages,
            targetPages: targetPages,
            x: (params['x'] as num?)?.toDouble() ?? 340,
            y: (params['y'] as num?)?.toDouble() ?? 680,
            width: (params['width'] as num?)?.toDouble() ?? 180,
            height: (params['height'] as num?)?.toDouble() ?? 60,
            rotation: (params['rotation'] as num?)?.toDouble() ?? 0.0,
            signatureBytes: sigBytes,
            initials: typedInitials,
          );
          final signRes = await LocalPdfService.signPdf(
            file: inputFile,
            signature: sigModel,
          );
          final signOutPath = _requireOutputPath(signRes.document.storagePath, 'Sign PDF');
          final scopeLabel = applyToAllPages
              ? 'all ${signRes.pageCount} page(s)'
              : (targetPages != null && targetPages.isNotEmpty
                  ? 'pages ${targetPages.join(', ')}'
                  : 'page $signPage');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Sign PDF',
            outputFilePath: signOutPath,
            outputFileName: signOutPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(signOutPath).lengthSync(),
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            extraData: {
              'openScreen': 'pdf_sign',
              'inputFilePath': inputFile.path,
              'fileName': originalName,
              'signatureType': 'Visual Electronic Signature',
              'applyToAllPages': applyToAllPages,
              'targetPages': targetPages,
            },
            completionMessage: 'Visual electronic signature embedded on $scopeLabel of "$originalName" (not a certificate-based cryptographic signature).',
          );

        case 'pdf_bates_numbering':
          final bPrefix = params['prefix']?.toString() ?? 'CONFIDENTIAL-';
          final bSuffix = params['suffix']?.toString() ?? '';
          final bStart = (params['startNumber'] as num?)?.toInt() ?? 1;
          final bDigits = ((params['digitCount'] as num?)?.toInt() ?? 6).clamp(1, 10);
          final bFontSize = ((params['fontSize'] as num?)?.toDouble() ?? 10.0).clamp(6.0, 24.0);
          final bPosStr = params['position']?.toString() ?? 'bottomRight';
          final bPos = BatesPosition.values.firstWhere(
            (e) => e.name == bPosStr,
            orElse: () => BatesPosition.bottomRight,
          );
          onStageChange?.call('Applying sequential Bates numbers');
          final bRes = await BatesNumberingEngine.applyBatesNumbering(
            file: inputFile,
            prefix: bPrefix,
            suffix: bSuffix,
            startNumber: bStart,
            digitCount: bDigits,
            position: bPos,
            fontSize: bFontSize,
          );
          final bOutPath = _requireOutputPath(bRes.document.storagePath, 'Bates Numbering');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Bates Numbering',
            outputFilePath: bOutPath,
            outputFileName: bOutPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(bOutPath).lengthSync(),
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'Applied sequential Bates numbering (${bPrefix}${bStart.toString().padLeft(bDigits, '0')}$bSuffix...) across ${bRes.pageCount} page(s).',
          );

        case 'pdf_create_bookmarks':
          final rawBms = params['bookmarks'] as List?;
          CustomBookmarkItem? parseBm(dynamic item) {
            if (item is! Map) return null;
            final title = item['title']?.toString().trim() ?? '';
            final pageNum = (item['pageNumber'] as num?)?.toInt() ?? 1;
            if (title.isEmpty) return null;
            final rawChildren = item['children'] as List?;
            final children = <CustomBookmarkItem>[];
            if (rawChildren != null) {
              for (final c in rawChildren) {
                final parsed = parseBm(c);
                if (parsed != null) children.add(parsed);
              }
            }
            return CustomBookmarkItem(
              title: title,
              pageNumber: pageNum,
              children: children,
            );
          }

          final bmList = <CustomBookmarkItem>[];
          if (rawBms != null) {
            for (final item in rawBms) {
              final parsed = parseBm(item);
              if (parsed != null) bmList.add(parsed);
            }
          }
          if (bmList.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Create Bookmarks',
              errorMessage: 'Please add at least one bookmark with a title and target page.',
            );
          }
          onStageChange?.call('Embedding ${bmList.length} PDF bookmark(s)');
          final bmRes = await BookmarksEditorEngine.addBookmarks(
            file: inputFile,
            bookmarks: bmList,
          );
          final bmOutPath = _requireOutputPath(bmRes.document.storagePath, 'Create Bookmarks');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Create Bookmarks',
            outputFilePath: bmOutPath,
            outputFileName: bmOutPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: File(bmOutPath).lengthSync(),
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage: 'Embedded ${bmList.length} bookmark(s) into "$originalName".',
          );

        case 'pdf_edit_metadata':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Edit PDF Metadata',
              errorMessage: 'Metadata editing requires explicit user confirmation.',
            );
          }
          onStageChange?.call('Updating PDF metadata fields');
          final metaRes = await EditMetadataEngine.saveMetadata(
            file: inputFile,
            metadata: PdfMetadataModel(
              title: params['title']?.toString() ?? '',
              author: params['author']?.toString() ?? '',
              subject: params['subject']?.toString() ?? '',
              keywords: params['keywords']?.toString() ?? '',
              creator: params['creator']?.toString() ?? '',
              producer: params['producer']?.toString() ?? 'Vertex Docs',
            ),
          );
          final metaOutPath = _requireOutputPath(metaRes.document.storagePath, 'Edit PDF Metadata');
          return ToolExecutionResult(
            success: true,
            toolId: toolId,
            toolName: 'Edit PDF Metadata',
            outputFilePath: metaOutPath,
            outputFileName: metaOutPath.split(RegExp(r'[/\\]')).last,
            outputFileSize: metaRes.sizeBytes,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage:
                'Updated PDF metadata (${metaRes.pageCount} page(s) preserved) for "$originalName".',
          );

        case 'add-images':
        case 'pdf_add_images':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Add Images & Stamps',
              errorMessage: 'Adding images and stamps requires explicit confirmation.',
            );
          }
          final rawOverlays = params['overlays'];
          if (rawOverlays is! List || rawOverlays.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Add Images & Stamps',
              errorMessage: 'Please attach at least one image or stamp before applying.',
            );
          }
          onStageChange?.call('Reading PDF page dimensions');
          final srcBytes = await inputFile.readAsBytes();
          final sfDoc = sf.PdfDocument(inputBytes: srcBytes);
          final totalPages = sfDoc.pages.count;
          final pageSizes = List<Size>.generate(
            totalPages,
            (i) => sfDoc.pages[i].getClientSize(),
          );
          sfDoc.dispose();

          final imageModels = <PdfImageOverlayModel>[];
          for (int i = 0; i < rawOverlays.length; i++) {
            final item = rawOverlays[i];
            if (item is! Map) continue;
            Uint8List? imgBytes;
            if (item['bytes'] is List<int>) {
              imgBytes = Uint8List.fromList((item['bytes'] as List).cast<int>());
            } else if (item['base64'] is String && (item['base64'] as String).isNotEmpty) {
              imgBytes = base64Decode(item['base64'] as String);
            } else if (item['path'] is String && (item['path'] as String).isNotEmpty) {
              final imgFile = File(item['path'] as String);
              if (imgFile.existsSync()) {
                imgBytes = await imgFile.readAsBytes();
              }
            }
            if (imgBytes == null || imgBytes.isEmpty) continue;

            final pageNum = ((item['pageNumber'] as num?)?.toInt() ?? 1).clamp(1, totalPages);
            final pSize = pageSizes[pageNum - 1];
            final width = ((item['width'] as num?)?.toDouble() ?? 120.0).clamp(24.0, pSize.width);
            final height = ((item['height'] as num?)?.toDouble() ?? 80.0).clamp(24.0, pSize.height);
            final pos = item['position']?.toString() ?? 'Top Left';
            double x = ((item['normX'] as num?)?.toDouble() ?? -1.0) >= 0
                ? ((item['normX'] as num).toDouble().clamp(0.0, 1.0) * pSize.width)
                : ((item['x'] as num?)?.toDouble() ?? 36.0);
            double y = ((item['normY'] as num?)?.toDouble() ?? -1.0) >= 0
                ? ((item['normY'] as num).toDouble().clamp(0.0, 1.0) * pSize.height)
                : ((item['y'] as num?)?.toDouble() ?? 36.0);

            if ((item['normX'] == null) && (item['x'] == null)) {
              switch (pos) {
                case 'Top Right':
                  x = (pSize.width - width - 36.0).clamp(0.0, pSize.width);
                  y = 36.0;
                  break;
                case 'Center':
                  x = ((pSize.width - width) / 2).clamp(0.0, pSize.width);
                  y = ((pSize.height - height) / 2).clamp(0.0, pSize.height);
                  break;
                case 'Bottom Left':
                  x = 36.0;
                  y = (pSize.height - height - 36.0).clamp(0.0, pSize.height);
                  break;
                case 'Bottom Right':
                  x = (pSize.width - width - 36.0).clamp(0.0, pSize.width);
                  y = (pSize.height - height - 36.0).clamp(0.0, pSize.height);
                  break;
                default: // Top Left
                  x = 36.0;
                  y = 36.0;
              }
            }

            final applyAll = item['applyToAllPages'] == true;
            final targetPagesRaw = item['targetPages'];
            List<int>? targetPages;
            if (targetPagesRaw is List) {
              targetPages = targetPagesRaw.map((e) => (e as num).toInt()).toList();
            } else if (item['pageRange'] is String && (item['pageRange'] as String).trim().isNotEmpty) {
              targetPages = PageRangeParser.parse(item['pageRange'] as String, totalPages);
            }

            imageModels.add(
              PdfImageOverlayModel(
                id: item['id']?.toString() ?? 'img_$i',
                imageBytes: imgBytes,
                imageName: item['name']?.toString(),
                pageNumber: pageNum,
                x: x.clamp(0.0, (pSize.width - 10).clamp(0.0, pSize.width)),
                y: y.clamp(0.0, (pSize.height - 10).clamp(0.0, pSize.height)),
                width: width,
                height: height,
                rotation: (item['rotation'] as num?)?.toDouble() ?? 0.0,
                opacity: ((item['opacity'] as num?)?.toDouble() ?? 1.0).clamp(0.05, 1.0),
                applyToAllPages: applyAll,
                targetPages: targetPages,
              ),
            );
          }

          if (imageModels.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Add Images & Stamps',
              errorMessage: 'No valid PNG/JPG image files could be loaded.',
            );
          }

          onStageChange?.call('Embedding ${imageModels.length} image(s)/stamp(s) into PDF');
          final imgRes = await LocalPdfService.addImagesToPdf(
            file: inputFile,
            images: imageModels,
            outputTitle: '${cleanBaseName}_with_Images_Stamps',
          );
          final outImgFile = File(imgRes.document.storagePath ?? '');
          return ToolExecutionResult(
            success: true,
            toolId: 'add-images',
            toolName: 'Add Images & Stamps',
            outputFilePath: outImgFile.path,
            outputFileName: imgRes.document.fileName,
            outputFileSize: imgRes.sizeBytes,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage:
                'Added ${imageModels.length} image/stamp overlay(s) across ${imgRes.pageCount} page(s).',
          );

        case 'add-shapes':
        case 'pdf_add_shapes':
          if (params['confirmed'] != true) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Add Shapes',
              errorMessage: 'Adding shapes requires explicit confirmation.',
            );
          }
          final rawShapes = params['shapes'];
          if (rawShapes is! List || rawShapes.isEmpty) {
            return ToolExecutionResult.failure(
              toolId: toolId,
              toolName: 'Add Shapes',
              errorMessage: 'Please place at least one shape on the PDF preview.',
            );
          }
          onStageChange?.call('Reading PDF page dimensions');
          final shapeSrcBytes = await inputFile.readAsBytes();
          final shapeSfDoc = sf.PdfDocument(inputBytes: shapeSrcBytes);
          final shapeTotalPages = shapeSfDoc.pages.count;
          final shapePageSizes = List<Size>.generate(
            shapeTotalPages,
            (i) => shapeSfDoc.pages[i].getClientSize(),
          );
          shapeSfDoc.dispose();

          final shapeModels = <PdfShapeOverlayModel>[];
          for (int i = 0; i < rawShapes.length; i++) {
            final item = rawShapes[i];
            if (item is! Map) continue;
            final typeStr = item['type']?.toString().toLowerCase() ?? 'rectangle';
            final shapeType = ShapeType.values.firstWhere(
              (t) => t.name.toLowerCase() == typeStr,
              orElse: () => ShapeType.rectangle,
            );
            final pageNum = ((item['pageNumber'] as num?)?.toInt() ?? 1).clamp(1, shapeTotalPages);
            final pSize = shapePageSizes[pageNum - 1];
            final width = ((item['normW'] as num?)?.toDouble() ?? -1.0) > 0
                ? ((item['normW'] as num).toDouble().clamp(0.02, 1.0) * pSize.width)
                : ((item['width'] as num?)?.toDouble() ?? 120.0).clamp(16.0, pSize.width);
            final height = ((item['normH'] as num?)?.toDouble() ?? -1.0) > 0
                ? ((item['normH'] as num).toDouble().clamp(0.02, 1.0) * pSize.height)
                : ((item['height'] as num?)?.toDouble() ?? 80.0).clamp(16.0, pSize.height);
            final x = ((item['normX'] as num?)?.toDouble() ?? -1.0) >= 0
                ? ((item['normX'] as num).toDouble().clamp(0.0, 1.0) * pSize.width)
                : ((item['x'] as num?)?.toDouble() ?? 80.0);
            final y = ((item['normY'] as num?)?.toDouble() ?? -1.0) >= 0
                ? ((item['normY'] as num).toDouble().clamp(0.0, 1.0) * pSize.height)
                : ((item['y'] as num?)?.toDouble() ?? 100.0);

            final strokeColorVal = (item['strokeColor'] as num?)?.toInt() ?? 0xFF0E8A44;
            final fillColorVal = (item['fillColor'] as num?)?.toInt();
            final fillModeStr = item['fillMode']?.toString().toLowerCase() ?? 'transparent';
            final fillMode = ShapeFillMode.values.firstWhere(
              (m) => m.name.toLowerCase() == fillModeStr,
              orElse: () => ShapeFillMode.transparent,
            );

            final applyAll = item['applyToAllPages'] == true;
            final targetPagesRaw = item['targetPages'];
            List<int>? targetPages;
            if (targetPagesRaw is List) {
              targetPages = targetPagesRaw.map((e) => (e as num).toInt()).toList();
            } else if (item['pageRange'] is String && (item['pageRange'] as String).trim().isNotEmpty) {
              targetPages = PageRangeParser.parse(item['pageRange'] as String, shapeTotalPages);
            }

            List<Offset>? freehandPoints;
            if (item['freehandPoints'] is List) {
              freehandPoints = (item['freehandPoints'] as List)
                  .whereType<Map>()
                  .map((pt) => Offset(
                        ((pt['x'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0),
                        ((pt['y'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0),
                      ))
                  .toList();
            }

            shapeModels.add(
              PdfShapeOverlayModel(
                id: item['id']?.toString() ?? 'shape_$i',
                type: shapeType,
                pageNumber: pageNum,
                x: x.clamp(0.0, (pSize.width - 10).clamp(0.0, pSize.width)),
                y: y.clamp(0.0, (pSize.height - 10).clamp(0.0, pSize.height)),
                width: width,
                height: height,
                strokeColor: Color(strokeColorVal),
                fillColor: fillColorVal != null ? Color(fillColorVal) : null,
                strokeWidth: ((item['strokeWidth'] as num?)?.toDouble() ?? 2.0).clamp(1.0, 12.0),
                fillMode: fillMode,
                opacity: ((item['opacity'] as num?)?.toDouble() ?? 1.0).clamp(0.05, 1.0),
                rotation: (item['rotation'] as num?)?.toDouble() ?? 0.0,
                applyToAllPages: applyAll,
                targetPages: targetPages,
                freehandPoints: freehandPoints,
              ),
            );
          }

          onStageChange?.call('Drawing ${shapeModels.length} vector shape(s) onto PDF');
          final shapeRes = await LocalPdfService.addShapesToPdf(
            file: inputFile,
            shapes: shapeModels,
            outputTitle: '${cleanBaseName}_with_Shapes',
          );
          final outShapeFile = File(shapeRes.document.storagePath ?? '');
          return ToolExecutionResult(
            success: true,
            toolId: 'add-shapes',
            toolName: 'Add Shapes',
            outputFilePath: outShapeFile.path,
            outputFileName: shapeRes.document.fileName,
            outputFileSize: shapeRes.sizeBytes,
            originalFileSize: inputFile.lengthSync(),
            outputMimeType: 'application/pdf',
            completionMessage:
                'Added ${shapeModels.length} vector shape(s) across ${shapeRes.pageCount} page(s).',
          );

        default:
          return ToolExecutionResult.failure(
            toolId: toolId,
            toolName: toolId,
            errorMessage: 'Tool "$toolId" execution is pending or not mapped.',
          );
    }
  }

  static bool _isImageFile(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.bmp');
  }

  /// Converts a JPG/PNG/WEBP image into an editable Word (.docx) document via OCR.
  static Future<ToolExecutionResult> _convertImageToWordViaOcr({
    required File inputFile,
    required String originalName,
    required String cleanBaseName,
    required String toolId,
    void Function(String stage)? onStageChange,
  }) async {
    onStageChange?.call('Running OCR on image');
    String extractedText = '';

    // 1. Primary: On-device Google ML Kit OCR directly on the image
    TextRecognizer? recognizer;
    try {
      recognizer = TextRecognizer(script: TextRecognitionScript.latin);
      final inputImage = InputImage.fromFile(inputFile);
      final recognized = await recognizer.processImage(inputImage);
      extractedText = recognized.text.trim();
    } catch (e) {
      debugPrint('[AI-ORCHESTRATOR] ML Kit image OCR fallback: $e');
    } finally {
      try {
        await recognizer?.close();
      } catch (_) {}
    }

    // 2. Fallback: Convert image -> PDF and run backend/hybrid OCR if ML Kit returned empty
    if (extractedText.isEmpty) {
      try {
        onStageChange?.call('Extracting text via OCR service');
        final scanRes = await LocalPdfService.scanToPdf(imageFiles: [inputFile]);
        final tempPdfPath = scanRes.document.storagePath;
        if (tempPdfPath != null && File(tempPdfPath).existsSync()) {
          final ocrRes = await PdfConversionApiService.ocrPdf(
            file: File(tempPdfPath),
          );
          extractedText = (ocrRes.fullText ??
                  ocrRes.pages.map((p) => p.text).join('\n'))
              .trim();
        }
      } catch (e) {
        debugPrint('[AI-ORCHESTRATOR] Image-to-PDF OCR fallback warning: $e');
      }
    }

    onStageChange?.call('Generating Word (DOCX) document');
    final paragraphs = extractedText.isNotEmpty
        ? extractedText
            .split(RegExp(r'\r?\n'))
            .map((line) => line.trim())
            .where((line) => line.isNotEmpty)
            .toList()
        : <String>[
            'OCR completed for "$originalName". No recognizable text was detected in the image.',
          ];

    final vaultDir = await LocalPdfService.getLocalVaultDirectory();
    final outFile = File('${vaultDir.path}/${cleanBaseName}_Converted.docx');
    await DocxBuilder.saveDocxFile(
      targetFile: outFile,
      title: cleanBaseName,
      paragraphs: paragraphs,
    );

    final size = outFile.existsSync() ? outFile.lengthSync() : 0;
    return ToolExecutionResult(
      success: true,
      toolId: toolId,
      toolName: 'Image to Word (OCR)',
      outputFilePath: outFile.path,
      outputFileName: outFile.path.split(RegExp(r'[/\\]')).last,
      outputFileSize: size,
      originalFileSize: inputFile.lengthSync(),
      outputMimeType:
          'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      textContent: extractedText.isNotEmpty ? extractedText : null,
      completionMessage: extractedText.isNotEmpty
          ? 'Converted image to Word document (DOCX) via OCR (${extractedText.split(RegExp(r'\s+')).length} words extracted).'
          : 'Generated Word document (DOCX) from "$originalName" (no readable text detected in image).',
    );
  }
}
