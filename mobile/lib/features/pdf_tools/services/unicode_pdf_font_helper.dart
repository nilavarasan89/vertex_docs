import 'dart:io';
import 'package:flutter/services.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

/// Embedded Unicode TrueType font loader and script-aware font fallback helper
/// for Syncfusion PDF generation (supports English/Latin, Tamil, math symbols,
/// and extended Unicode without WinAnsi encoding crashes).
class UnicodePdfFontHelper {
  static Uint8List? _regularBytes;
  static Uint8List? _boldBytes;
  static Uint8List? _tamilBytes;
  static Uint8List? _symbolBytes;
  static bool _loadAttempted = false;

  static final RegExp _tamilRegex = RegExp(r'[\u0B80-\u0BFF]');
  static final RegExp _symbolRegex = RegExp(
    r'[\u1F00-\u1FFF\u2010-\u206F\u20A0-\u20CF\u2100-\u214F\u2190-\u2BFF\u2700-\u27BF]',
  );

  /// Loads bundled TTF font assets once and caches them in memory.
  static Future<void> ensureLoaded() async {
    if (_loadAttempted) return;
    _loadAttempted = true;

    _regularBytes = await _loadFontBytes('assets/fonts/NotoSans-Regular.ttf');
    _boldBytes = await _loadFontBytes('assets/fonts/NotoSans-Bold.ttf');
    _tamilBytes = await _loadFontBytes('assets/fonts/NotoSansTamil-Regular.ttf');
    _symbolBytes = await _loadFontBytes('assets/fonts/seguisym.ttf');
  }

  static Future<Uint8List?> _loadFontBytes(String assetPath) async {
    try {
      final data = await rootBundle.load(assetPath);
      return data.buffer.asUint8List();
    } catch (_) {
      // Fallback for unit tests or non-Flutter Dart environments
      for (final candidate in [assetPath, 'mobile/$assetPath']) {
        final file = File(candidate);
        if (await file.exists()) {
          return await file.readAsBytes();
        }
      }
      return null;
    }
  }

  static Uint8List? get regularBytes => _regularBytes;
  static Uint8List? get boldBytes => _boldBytes;
  static Uint8List? get tamilBytes => _tamilBytes;
  static Uint8List? get symbolBytes => _symbolBytes;

  /// Returns true if embedded Unicode fonts are available.
  static bool get hasUnicodeFonts =>
      _regularBytes != null || _tamilBytes != null || _symbolBytes != null;

  /// Selects the best [sf.PdfFont] for [text] with automatic script fallback.
  static sf.PdfFont selectFont({
    required String text,
    double size = 10,
    bool bold = false,
  }) {
    if (_tamilRegex.hasMatch(text) && _tamilBytes != null) {
      return sf.PdfTrueTypeFont(_tamilBytes!, size);
    }
    if (_symbolRegex.hasMatch(text) && _symbolBytes != null) {
      return sf.PdfTrueTypeFont(_symbolBytes!, size);
    }
    if (bold && _boldBytes != null) {
      return sf.PdfTrueTypeFont(_boldBytes!, size);
    }
    if (_regularBytes != null) {
      return sf.PdfTrueTypeFont(_regularBytes!, size);
    }
    if (_symbolBytes != null) {
      return sf.PdfTrueTypeFont(_symbolBytes!, size);
    }
    return sf.PdfStandardFont(
      sf.PdfFontFamily.helvetica,
      size,
      style: bold ? sf.PdfFontStyle.bold : sf.PdfFontStyle.regular,
    );
  }

  /// Returns a general-purpose Unicode regular font (never WinAnsi-restricted when TTF is loaded).
  static sf.PdfFont regularFont(double size) {
    if (_regularBytes != null) {
      return sf.PdfTrueTypeFont(_regularBytes!, size);
    }
    return sf.PdfStandardFont(sf.PdfFontFamily.helvetica, size);
  }

  /// Returns a general-purpose Unicode bold font.
  static sf.PdfFont boldFont(double size) {
    if (_boldBytes != null) {
      return sf.PdfTrueTypeFont(_boldBytes!, size);
    }
    return sf.PdfStandardFont(
      sf.PdfFontFamily.helvetica,
      size,
      style: sf.PdfFontStyle.bold,
    );
  }

  /// Splits [text] into contiguous script runs (Tamil vs Symbol vs General)
  /// so mixed-script paragraphs (e.g. English + Tamil + Math) render cleanly.
  static List<({String text, sf.PdfFont font})> splitRuns({
    required String text,
    required double size,
    bool bold = false,
  }) {
    if (text.isEmpty) return const [];

    final runs = <({String text, sf.PdfFont font})>[];
    final buffer = StringBuffer();
    String? currentScript;

    String classifyRune(int rune) {
      if (rune >= 0x0B80 && rune <= 0x0BFF) return 'tamil';
      if ((rune >= 0x1F00 && rune <= 0x1FFF) ||
          (rune >= 0x20A0 && rune <= 0x20CF) ||
          (rune >= 0x2100 && rune <= 0x2BFF)) {
        return 'symbol';
      }
      return 'latin';
    }

    sf.PdfFont fontForScript(String script) {
      switch (script) {
        case 'tamil':
          if (_tamilBytes != null) return sf.PdfTrueTypeFont(_tamilBytes!, size);
          break;
        case 'symbol':
          if (_symbolBytes != null) return sf.PdfTrueTypeFont(_symbolBytes!, size);
          break;
      }
      return bold ? boldFont(size) : regularFont(size);
    }

    for (final rune in text.runes) {
      // Keep ASCII spaces/punctuation with the active script run to avoid jitter
      final isNeutral = rune == 0x20 || rune == 0x09;
      final script = (isNeutral && currentScript != null)
          ? currentScript
          : classifyRune(rune);

      if (currentScript != null && script != currentScript && buffer.isNotEmpty) {
        runs.add((text: buffer.toString(), font: fontForScript(currentScript)));
        buffer.clear();
      }
      currentScript = script;
      buffer.writeCharCode(rune);
    }

    if (buffer.isNotEmpty && currentScript != null) {
      runs.add((text: buffer.toString(), font: fontForScript(currentScript)));
    }

    return runs;
  }
}
