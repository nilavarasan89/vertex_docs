import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:flutter/material.dart';

/// Centralized File Type and MIME Type Registry for JM Doxs
///
/// Encapsulates MIME types, display labels, icons, and in-app capability
/// checks for all supported document and media formats.
class FileTypeInfo {
  final String extension;
  final String mimeType;
  final String displayName;
  final bool isEditableInApp;
  final bool isViewableInApp;
  final IconData icon;

  const FileTypeInfo({
    required this.extension,
    required this.mimeType,
    required this.displayName,
    required this.isEditableInApp,
    required this.isViewableInApp,
    required this.icon,
  });
}

class FileTypeRegistry {
  static const Map<String, FileTypeInfo> _registry = {
    'pdf': FileTypeInfo(
      extension: 'pdf',
      mimeType: 'application/pdf',
      displayName: 'PDF Document',
      isEditableInApp: true,
      isViewableInApp: true,
      icon: Icons.picture_as_pdf_rounded,
    ),
    'doc': FileTypeInfo(
      extension: 'doc',
      mimeType: 'application/msword',
      displayName: 'Word Document (Legacy)',
      isEditableInApp: true,
      isViewableInApp: true,
      icon: Icons.description_rounded,
    ),
    'docx': FileTypeInfo(
      extension: 'docx',
      mimeType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      displayName: 'Word Document (OpenXML)',
      isEditableInApp: true,
      isViewableInApp: true,
      icon: Icons.description_rounded,
    ),
    'xlsx': FileTypeInfo(
      extension: 'xlsx',
      mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      displayName: 'Excel Spreadsheet',
      isEditableInApp: false,
      isViewableInApp: true,
      icon: Icons.table_chart_rounded,
    ),
    'xls': FileTypeInfo(
      extension: 'xls',
      mimeType: 'application/vnd.ms-excel',
      displayName: 'Excel Spreadsheet (Legacy)',
      isEditableInApp: false,
      isViewableInApp: true,
      icon: Icons.table_chart_rounded,
    ),
    'pptx': FileTypeInfo(
      extension: 'pptx',
      mimeType: 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
      displayName: 'PowerPoint Presentation',
      isEditableInApp: false,
      isViewableInApp: false,
      icon: Icons.slideshow_rounded,
    ),
    'ppt': FileTypeInfo(
      extension: 'ppt',
      mimeType: 'application/vnd.ms-powerpoint',
      displayName: 'PowerPoint Presentation (Legacy)',
      isEditableInApp: false,
      isViewableInApp: false,
      icon: Icons.slideshow_rounded,
    ),
    'txt': FileTypeInfo(
      extension: 'txt',
      mimeType: 'text/plain',
      displayName: 'Plain Text File',
      isEditableInApp: true,
      isViewableInApp: true,
      icon: Icons.text_snippet_rounded,
    ),
    'csv': FileTypeInfo(
      extension: 'csv',
      mimeType: 'text/csv',
      displayName: 'CSV Data Sheet',
      isEditableInApp: false,
      isViewableInApp: true,
      icon: Icons.view_column_rounded,
    ),
    'jpg': FileTypeInfo(
      extension: 'jpg',
      mimeType: 'image/jpeg',
      displayName: 'JPEG Image',
      isEditableInApp: true,
      isViewableInApp: true,
      icon: Icons.image_rounded,
    ),
    'jpeg': FileTypeInfo(
      extension: 'jpeg',
      mimeType: 'image/jpeg',
      displayName: 'JPEG Image',
      isEditableInApp: true,
      isViewableInApp: true,
      icon: Icons.image_rounded,
    ),
    'png': FileTypeInfo(
      extension: 'png',
      mimeType: 'image/png',
      displayName: 'PNG Image',
      isEditableInApp: true,
      isViewableInApp: true,
      icon: Icons.image_rounded,
    ),
    'webp': FileTypeInfo(
      extension: 'webp',
      mimeType: 'image/webp',
      displayName: 'WebP Image',
      isEditableInApp: false,
      isViewableInApp: true,
      icon: Icons.image_rounded,
    ),
    'zip': FileTypeInfo(
      extension: 'zip',
      mimeType: 'application/zip',
      displayName: 'ZIP Archive',
      isEditableInApp: false,
      isViewableInApp: false,
      icon: Icons.archive_rounded,
    ),
    'odt': FileTypeInfo(
      extension: 'odt',
      mimeType: 'application/vnd.oasis.opendocument.text',
      displayName: 'OpenDocument Text',
      isEditableInApp: false,
      isViewableInApp: false,
      icon: Icons.description_rounded,
    ),
    'ods': FileTypeInfo(
      extension: 'ods',
      mimeType: 'application/vnd.oasis.opendocument.spreadsheet',
      displayName: 'OpenDocument Spreadsheet',
      isEditableInApp: false,
      isViewableInApp: false,
      icon: Icons.table_chart_rounded,
    ),
    'odp': FileTypeInfo(
      extension: 'odp',
      mimeType: 'application/vnd.oasis.opendocument.presentation',
      displayName: 'OpenDocument Presentation',
      isEditableInApp: false,
      isViewableInApp: false,
      icon: Icons.slideshow_rounded,
    ),
    'md': FileTypeInfo(
      extension: 'md',
      mimeType: 'text/markdown',
      displayName: 'Markdown',
      isEditableInApp: false,
      isViewableInApp: true,
      icon: Icons.article_rounded,
    ),
    'html': FileTypeInfo(
      extension: 'html',
      mimeType: 'text/html',
      displayName: 'HTML Document',
      isEditableInApp: true,
      isViewableInApp: true,
      icon: Icons.code_rounded,
    ),
    'htm': FileTypeInfo(
      extension: 'htm',
      mimeType: 'text/html',
      displayName: 'HTML Document',
      isEditableInApp: true,
      isViewableInApp: true,
      icon: Icons.code_rounded,
    ),
  };

  /// Extracts the lower-case file extension from a path or file name.
  static String extractExtension(String pathOrName) {
    final clean = pathOrName.trim().toLowerCase();
    final dotIndex = clean.lastIndexOf('.');
    if (dotIndex != -1 && dotIndex < clean.length - 1) {
      return clean.substring(dotIndex + 1);
    }
    return clean;
  }

  /// Looks up [FileTypeInfo] for a path or extension.
  static FileTypeInfo? lookup(String pathOrExt) {
    final ext = extractExtension(pathOrExt);
    return _registry[ext];
  }

  /// Returns the MIME type for a given path or extension.
  static String getMimeType(String pathOrExt) {
    final info = lookup(pathOrExt);
    return info?.mimeType ?? 'application/octet-stream';
  }

  /// Returns whether this document format can be opened inside JM Doxs.
  static bool canOpenInApp(String pathOrExt) {
    final info = lookup(pathOrExt);
    return info?.isViewableInApp ?? false;
  }

  /// Returns whether this document format can be edited inside JM Doxs.
  static bool canEditInApp(String pathOrExt) {
    final info = lookup(pathOrExt);
    return info?.isEditableInApp ?? false;
  }

  /// Checks if file is a PDF
  static bool isPdf(String pathOrExt) => extractExtension(pathOrExt) == 'pdf';

  /// Checks if file is a Word document (DOC/DOCX)
  static bool isWord(String pathOrExt) {
    final ext = extractExtension(pathOrExt);
    return ext == 'doc' || ext == 'docx';
  }

  /// Checks if file is an Image (JPG/JPEG/PNG/WEBP)
  static bool isImage(String pathOrExt) {
    final ext = extractExtension(pathOrExt);
    return ext == 'jpg' || ext == 'jpeg' || ext == 'png' || ext == 'webp';
  }

  /// Checks if file is an Archive (ZIP)
  static bool isArchive(String pathOrExt) => extractExtension(pathOrExt) == 'zip';

  /// Checks if file is an HTML document (HTML/HTM)
  static bool isHtml(String pathOrExt) {
    final ext = extractExtension(pathOrExt);
    return ext == 'html' || ext == 'htm';
  }

  /// Detects the genuine file extension from magic bytes and internal ZIP/OpenDocument
  /// structure (handles Android files with missing extensions or generic MIME types).
  static String? detectExtensionFromBytes(List<int> bytes) {
    if (bytes.length >= 5 &&
        bytes[0] == 0x25 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x44 &&
        bytes[3] == 0x46 &&
        bytes[4] == 0x2D) {
      return 'pdf';
    }
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'jpg';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'webp';
    }
    // ZIP / OpenDocument / OOXML / EPUB container (PK\x03\x04 or empty ZIP PK\x05\x06)
    if (bytes.length >= 4 &&
        bytes[0] == 0x50 &&
        bytes[1] == 0x4B &&
        ((bytes[2] == 0x03 && bytes[3] == 0x04) ||
            (bytes[2] == 0x05 && bytes[3] == 0x06))) {
      try {
        final archive = ZipDecoder().decodeBytes(bytes);
        final names = <String>{};
        String? mimetypeText;
        String? contentXmlSample;
        for (final entry in archive) {
          final lowerName = entry.name.toLowerCase();
          names.add(lowerName);
          if (lowerName == 'mimetype' && entry.isFile) {
            final content = entry.content;
            mimetypeText = utf8.decode(content, allowMalformed: true).trim().toLowerCase();
          } else if (lowerName == 'content.xml' && entry.isFile && contentXmlSample == null) {
            final content = entry.content;
            final slice = content.length > 2048 ? content.sublist(0, 2048) : content;
            contentXmlSample = utf8.decode(slice, allowMalformed: true).toLowerCase();
          }
        }

        if (mimetypeText == 'application/vnd.oasis.opendocument.text') return 'odt';
        if (mimetypeText == 'application/vnd.oasis.opendocument.spreadsheet') return 'ods';
        if (mimetypeText == 'application/vnd.oasis.opendocument.presentation') return 'odp';
        if (mimetypeText == 'application/epub+zip') return 'epub';
        if (names.contains('word/document.xml')) return 'docx';
        if (names.contains('xl/workbook.xml')) return 'xlsx';
        if (names.contains('ppt/presentation.xml')) return 'pptx';
        if (contentXmlSample != null) {
          if (contentXmlSample.contains('<office:text')) return 'odt';
          if (contentXmlSample.contains('<office:spreadsheet')) return 'ods';
          if (contentXmlSample.contains('<office:presentation')) return 'odp';
        }
        return 'zip';
      } catch (_) {
        // Corrupted ZIP container
        return null;
      }
    }

    // HTML / HTM text detection (for extensionless Android SAF files)
    final sampleLen = bytes.length > 4096 ? 4096 : bytes.length;
    if (sampleLen > 0) {
      final sample = bytes.sublist(0, sampleLen);
      final hasNull = sample.any((b) => b == 0);
      if (!hasNull) {
        final text = utf8
            .decode(sample, allowMalformed: true)
            .replaceFirst('\uFEFF', '')
            .trimLeft()
            .toLowerCase();
        if (text.startsWith('<!doctype html') ||
            text.startsWith('<html') ||
            text.contains('<html') ||
            (text.contains('<head') && text.contains('</head>')) ||
            (text.contains('<body') && text.contains('</body>')) ||
            (RegExp(r'<(h[1-6]|p|div|table|section|article|ul|ol)\b').hasMatch(text) &&
                RegExp(r'</(h[1-6]|p|div|table|section|article|ul|ol)>').hasMatch(text))) {
          return 'html';
        }
      }
    }
    return null;
  }

  /// Reads up to 50 MB from [file] and detects its genuine format from contents.
  static Future<String?> detectExtensionFromFile(File file) async {
    try {
      if (!file.existsSync()) return null;
      final len = await file.length();
      if (len <= 0 || len > 50 * 1024 * 1024) return null;
      final bytes = await file.readAsBytes();
      return detectExtensionFromBytes(bytes);
    } catch (_) {
      return null;
    }
  }
}
