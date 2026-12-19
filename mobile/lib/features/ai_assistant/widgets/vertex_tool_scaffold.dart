import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/services/download_service.dart';
import '../../../core/utils/file_utils.dart';
import '../../documents/models/document_model.dart';
import '../../documents/providers/document_provider.dart';
import '../../pdf_tools/services/local_pdf_service.dart';
import '../../preview/screens/pdf_preview_screen.dart';

class VertexToolColors {
  static bool isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  static Color background(BuildContext context) =>
      isDark(context) ? const Color(0xFF020B09) : const Color(0xFFF7FAF8);

  static Color cardSurface(BuildContext context) =>
      isDark(context) ? const Color(0xFF0C201A) : Colors.white;

  static Color elevatedSurface(BuildContext context) =>
      isDark(context) ? const Color(0xFF102A1E) : const Color(0xFFF0F9F3);

  static Color border(BuildContext context) =>
      isDark(context) ? const Color(0xFF087A43) : const Color(0xFFDFE9E1);

  static Color primaryText(BuildContext context) =>
      isDark(context) ? Colors.white : const Color(0xFF050B08);

  static Color secondaryText(BuildContext context) =>
      isDark(context) ? const Color(0xFFAAB8B2) : const Color(0xFF718078);

  static const Color purple = Color(0xFF0E8A44);
  static const Color purpleBright = Color(0xFF00C853);
  static const Color purpleLight = Color(0xFF4ADE80);
  static const Color pdfRed = Color(0xFFEF4444);
  static const Color successGreen = Color(0xFF10B981);

  static const LinearGradient primaryGradient = LinearGradient(
    colors: [Color(0xFF0A5C36), Color(0xFF0E8A44)],
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
  );
}

class VertexToolHeader extends StatelessWidget {
  final String subtitle;
  final VoidCallback? onBack;

  const VertexToolHeader({
    super.key,
    required this.subtitle,
    this.onBack,
  });

  @override
  Widget build(BuildContext context) {
    final textColor = VertexToolColors.primaryText(context);
    final subColor = VertexToolColors.secondaryText(context);

    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
        child: Row(
          children: [
            IconButton(
              icon: Icon(Icons.arrow_back_rounded, color: textColor),
              onPressed: onBack ?? () => Navigator.of(context).pop(),
              tooltip: 'Back',
            ),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: VertexToolColors.primaryGradient,
                        ),
                        child: const Icon(
                          Icons.auto_awesome_rounded,
                          color: Colors.white,
                          size: 16,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'VertexAI',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: textColor,
                          letterSpacing: -0.3,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: subColor,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 48),
          ],
        ),
      ),
    );
  }
}

class VertexAttachedPdfCard extends StatelessWidget {
  final String fileName;
  final int? pageCount;
  final int sizeBytes;
  final VoidCallback? onView;
  final VoidCallback onRemove;

  const VertexAttachedPdfCard({
    super.key,
    required this.fileName,
    this.pageCount,
    required this.sizeBytes,
    this.onView,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = VertexToolColors.isDark(context);
    final sizeLabel = FileUtils.formatBytes(sizeBytes);
    final metaLabel = pageCount != null && pageCount! > 0
        ? '$pageCount pages • $sizeLabel'
        : sizeLabel;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: VertexToolColors.cardSurface(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: VertexToolColors.border(context)),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 44,
            decoration: BoxDecoration(
              color: VertexToolColors.pdfRed.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: VertexToolColors.pdfRed.withValues(alpha: 0.35),
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.picture_as_pdf_rounded,
                  color: VertexToolColors.pdfRed,
                  size: 18,
                ),
                const SizedBox(height: 1),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(
                    color: VertexToolColors.pdfRed,
                    borderRadius: BorderRadius.circular(3),
                  ),
                  child: const Text(
                    'PDF',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 7.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  fileName,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: VertexToolColors.primaryText(context),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 3),
                Text(
                  metaLabel,
                  style: TextStyle(
                    fontSize: 12,
                    color: VertexToolColors.secondaryText(context),
                  ),
                ),
              ],
            ),
          ),
          if (onView != null) ...[
            _circleIconButton(
              context: context,
              icon: Icons.visibility_outlined,
              tooltip: 'View PDF',
              isDark: isDark,
              onTap: onView!,
            ),
            const SizedBox(width: 8),
          ],
          _circleIconButton(
            context: context,
            icon: Icons.close_rounded,
            tooltip: 'Remove Attachment',
            isDark: isDark,
            onTap: onRemove,
          ),
        ],
      ),
    );
  }

  Widget _circleIconButton({
    required BuildContext context,
    required IconData icon,
    required String tooltip,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : const Color(0xFFF3F4F6),
          ),
          child: Icon(
            icon,
            size: 18,
            color: VertexToolColors.primaryText(context),
          ),
        ),
      ),
    );
  }
}

class VertexPrimaryGradientButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool isLoading;

  const VertexPrimaryGradientButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.isLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !isLoading;
    return Opacity(
      opacity: enabled ? 1.0 : 0.55,
      child: Container(
        width: double.infinity,
        height: 50,
        decoration: BoxDecoration(
          gradient: VertexToolColors.primaryGradient,
          borderRadius: BorderRadius.circular(14),
          boxShadow: enabled
              ? [
                  BoxShadow(
                    color: VertexToolColors.purple.withValues(alpha: 0.35),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: enabled ? onPressed : null,
            borderRadius: BorderRadius.circular(14),
            child: Center(
              child: isLoading
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: Colors.white,
                      ),
                    )
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, color: Colors.white, size: 20),
                        const SizedBox(width: 8),
                        Text(
                          label,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class VertexSecondaryButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final IconData? trailingIcon;

  const VertexSecondaryButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.trailingIcon,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: SizedBox(
        height: 46,
        child: OutlinedButton(
          onPressed: enabled ? onPressed : null,
          style: OutlinedButton.styleFrom(
            backgroundColor: VertexToolColors.cardSurface(context),
            side: BorderSide(color: VertexToolColors.border(context)),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(13),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 18,
                color: VertexToolColors.primaryText(context),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: VertexToolColors.primaryText(context),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (trailingIcon != null) ...[
                const SizedBox(width: 4),
                Icon(
                  trailingIcon,
                  size: 16,
                  color: VertexToolColors.secondaryText(context),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class VertexPdfOutputActions {
  static Future<void> viewPdf(
    BuildContext context, {
    required String filePath,
    required String title,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      _showSnack(context, 'PDF file not found on device.', isError: true);
      return;
    }
    final size = await file.length();
    final doc = DocumentModel(
      id: 'local_preview_${DateTime.now().millisecondsSinceEpoch}',
      title: title,
      fileName: file.path.split(RegExp(r'[/\\]')).last,
      mimeType: 'application/pdf',
      fileSizeBytes: size,
      storagePath: file.path,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      syncStatus: SyncStatus.localOnly,
    );
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => PdfPreviewScreen(document: doc)),
    );
  }

  static Future<void> downloadFile(
    BuildContext context, {
    required String filePath,
    String? preferredFileName,
  }) async {
    final source = File(filePath);
    if (!await source.exists()) {
      _showSnack(context, 'Output file not found.', isError: true);
      return;
    }
    try {
      final fileName =
          preferredFileName ?? source.path.split(RegExp(r'[/\\]')).last;
      final result = await DownloadService.saveToDownloads(
        sourcePath: source.path,
        preferredFileName: fileName,
      );
      if (!result.success) {
        throw Exception(result.message ?? 'Unable to save to Downloads.');
      }
      if (context.mounted) {
        _showSnack(
          context,
          'Saved to Downloads: ${result.displayName ?? fileName}',
        );
      }
    } catch (e) {
      if (context.mounted) {
        _showSnack(context, 'Download failed: $e', isError: true);
      }
    }
  }

  static Future<void> shareFile(
    BuildContext context, {
    required String filePath,
    String? subject,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      _showSnack(context, 'File not found to share.', isError: true);
      return;
    }
    try {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          subject: subject,
        ),
      );
    } catch (e) {
      if (context.mounted) {
        _showSnack(context, 'Share failed: $e', isError: true);
      }
    }
  }

  static Future<void> saveToLocalVault(
    BuildContext context, {
    required String filePath,
    required String title,
    String mimeType = 'application/pdf',
  }) async {
    final source = File(filePath);
    if (!await source.exists()) {
      _showSnack(context, 'File not found to save.', isError: true);
      return;
    }
    try {
      final vaultDir = await LocalPdfService.getLocalVaultDirectory();
      final fileName = source.path.split(RegExp(r'[/\\]')).last;
      final destPath = '${vaultDir.path}${Platform.pathSeparator}$fileName';
      if (source.path != destPath) {
        await source.copy(destPath);
      }
      final destFile = File(destPath);
      final doc = DocumentModel(
        id: 'vault_${DateTime.now().millisecondsSinceEpoch}',
        title: title,
        fileName: fileName,
        mimeType: mimeType,
        fileSizeBytes: await destFile.length(),
        storagePath: destPath,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
        syncStatus: SyncStatus.localOnly,
      );
      if (context.mounted) {
        try {
          await context.read<DocumentProvider>().addDocument(doc);
        } catch (_) {}
        if (context.mounted) {
          _showSnack(context, 'Saved "$fileName" to Local Vault.');
        }
      }
    } catch (e) {
      if (context.mounted) {
        _showSnack(context, 'Could not save to Local Vault: $e', isError: true);
      }
    }
  }

  static Future<void> showFullPagePreview(
    BuildContext context, {
    required Uint8List pdfBytes,
    required int pageIndexZeroBased,
    required int totalPages,
  }) async {
    await showDialog(
      context: context,
      barrierColor: Colors.black87,
      builder: (ctx) {
        return Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.all(12),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      'Page ${pageIndexZeroBased + 1} / $totalPages',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
              Expanded(
                child: FutureBuilder<Uint8List?>(
                  future: renderPdfPagePng(pdfBytes, pageIndexZeroBased, dpi: 150),
                  builder: (_, snap) {
                    if (snap.connectionState == ConnectionState.waiting) {
                      return const Center(
                        child: CircularProgressIndicator(color: Colors.white),
                      );
                    }
                    final img = snap.data;
                    if (img == null) {
                      return const Center(
                        child: Text(
                          'Could not render page preview.',
                          style: TextStyle(color: Colors.white70),
                        ),
                      );
                    }
                    return InteractiveViewer(
                      minScale: 0.8,
                      maxScale: 4.0,
                      child: Center(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.memory(img, fit: BoxFit.contain),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  static Future<Uint8List?> renderPdfPagePng(
    Uint8List pdfBytes,
    int pageIndexZeroBased, {
    double dpi = 72,
  }) async {
    try {
      await for (final page in Printing.raster(
        pdfBytes,
        pages: [pageIndexZeroBased],
        dpi: dpi,
      ).timeout(const Duration(seconds: 4))) {
        return await page.toPng();
      }
    } catch (_) {}
    return null;
  }

  static void _showSnack(BuildContext context, String msg,
      {bool isError = false}) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? Colors.red.shade700 : VertexToolColors.purple,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}
