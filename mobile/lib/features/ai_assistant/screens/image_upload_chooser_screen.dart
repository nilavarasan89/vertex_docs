import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../core/theme/ai_agent_theme.dart';
import '../services/local_image_history_service.dart';
import '../widgets/vertex_chatbot_app_bar.dart';
import 'image_history_screen.dart';
import 'image_ocr_analysis_screen.dart';

/// Screen 5 – Image Upload Chooser with Camera, Gallery, Recent Images,
/// Image History, Android permission handling, and image preview confirmation.
class ImageUploadChooserScreen extends StatefulWidget {
  final bool returnPathOnly;

  const ImageUploadChooserScreen({
    super.key,
    this.returnPathOnly = false,
  });

  @override
  State<ImageUploadChooserScreen> createState() =>
      _ImageUploadChooserScreenState();
}

class _ImageUploadChooserScreenState extends State<ImageUploadChooserScreen> {
  final ImagePicker _picker = ImagePicker();
  final LocalImageHistoryService _historyService = LocalImageHistoryService();

  String? _selectedImagePath;
  List<ImageHistoryItem> _recentImages = [];
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    _loadRecent();
  }

  Future<void> _loadRecent() async {
    final items = await _historyService.getItems();
    if (!mounted) return;
    setState(() {
      _recentImages = items.take(6).toList();
    });
  }

  Future<bool> _ensurePermission(Permission permission, String label) async {
    try {
      final status = await permission.status;
      if (status.isGranted || status.isLimited) return true;
      final requested = await permission.request();
      if (requested.isGranted || requested.isLimited) return true;
      if (requested.isPermanentlyDenied && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$label permission is required. Enable it in Settings.'),
            action: SnackBarAction(
              label: 'Settings',
              onPressed: openAppSettings,
            ),
          ),
        );
      }
      return false;
    } catch (_) {
      // On desktop/widget tests where permission_handler channel isn't registered
      return true;
    }
  }

  Future<void> _pickImage(ImageSource source) async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    try {
      if (source == ImageSource.camera) {
        final ok = await _ensurePermission(Permission.camera, 'Camera');
        if (!ok) return;
      } else {
        if (Platform.isAndroid) {
          await _ensurePermission(Permission.photos, 'Photos');
        }
      }

      final picked = await _picker.pickImage(
        source: source,
        imageQuality: 92,
      );
      if (picked != null && mounted) {
        setState(() => _selectedImagePath = picked.path);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not access image: $e')),
      );
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  void _confirmSelection() {
    final path = _selectedImagePath;
    if (path == null) return;
    if (widget.returnPathOnly) {
      Navigator.of(context).pop(path);
      return;
    }
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => ImageOcrAnalysisScreen(imagePath: path),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: AiAgentTheme.background(context),
      appBar: const VertexChatbotAppBar(title: 'Upload Image'),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_selectedImagePath != null) ...[
              // Image preview & attachment confirmation
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AiAgentTheme.cardSurface(context),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: AiAgentTheme.primaryActionGreen(context),
                    width: 1.5,
                  ),
                  boxShadow: AiAgentTheme.softShadow(context),
                ),
                child: Column(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 220),
                        child: Image.file(
                          File(_selectedImagePath!),
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () =>
                                setState(() => _selectedImagePath = null),
                            style: OutlinedButton.styleFrom(
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: const Text('Choose Another'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: _confirmSelection,
                            style: ElevatedButton.styleFrom(
                              backgroundColor:
                                  AiAgentTheme.primaryActionGreen(context),
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            icon: const Icon(Icons.check_rounded, size: 18),
                            label: Text(
                              widget.returnPathOnly ? 'Attach' : 'Analyze (OCR)',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
            ] else ...[
              // Hero Illustration
              Center(
                child: Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(
                    color: isDark
                        ? AiAgentTheme.chipBgDark
                        : AiAgentTheme.chipBgLight,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Icon(
                    Icons.add_photo_alternate_outlined,
                    size: 52,
                    color: AiAgentTheme.primaryActionGreen(context),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Add an Image',
                textAlign: TextAlign.center,
                style: AiAgentTheme.cleanText(
                  context,
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Capture a new photo or choose an image from your device to analyze, read text (OCR), edit or use with AI.',
                textAlign: TextAlign.center,
                style: AiAgentTheme.cleanText(
                  context,
                  fontSize: 13.5,
                  color: AiAgentTheme.secondaryText(context),
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 24),
            ],

            // Camera & Gallery Cards
            Row(
              children: [
                Expanded(
                  child: _SourceCard(
                    icon: Icons.camera_alt_outlined,
                    title: 'Camera',
                    subtitle: 'Take a new photo',
                    onTap: () => _pickImage(ImageSource.camera),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _SourceCard(
                    icon: Icons.photo_library_outlined,
                    title: 'Gallery',
                    subtitle: 'Choose from device',
                    onTap: () => _pickImage(ImageSource.gallery),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),

            // Recent Images
            _ListRowTile(
              icon: Icons.access_time_rounded,
              title: 'Recent Images',
              trailingText: _recentImages.isEmpty
                  ? null
                  : '${_recentImages.length} saved',
              onTap: () async {
                if (_recentImages.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('No recent images yet.')),
                  );
                  return;
                }
                setState(() => _selectedImagePath = _recentImages.first.filePath);
              },
            ),
            const SizedBox(height: 10),

            // Image History
            _ListRowTile(
              icon: Icons.history_rounded,
              title: 'Image History',
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ImageHistoryScreen(
                      onSelectImage: (item) {
                        Navigator.of(context).pop();
                        setState(() => _selectedImagePath = item.filePath);
                      },
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _SourceCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _SourceCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 18),
        decoration: BoxDecoration(
          color: AiAgentTheme.cardSurface(context),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AiAgentTheme.border(context)),
          boxShadow: AiAgentTheme.softShadow(context),
        ),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isDark ? AiAgentTheme.chipBgDark : AiAgentTheme.chipBgLight,
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                size: 28,
                color: AiAgentTheme.primaryActionGreen(context),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              title,
              style: AiAgentTheme.cleanText(
                context,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: AiAgentTheme.cleanText(
                context,
                fontSize: 11.5,
                color: AiAgentTheme.secondaryText(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ListRowTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? trailingText;
  final VoidCallback onTap;

  const _ListRowTile({
    required this.icon,
    required this.title,
    this.trailingText,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: AiAgentTheme.cardSurface(context),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AiAgentTheme.border(context)),
        ),
        child: Row(
          children: [
            Icon(icon, color: AiAgentTheme.primaryActionGreen(context)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                style: AiAgentTheme.cleanText(
                  context,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (trailingText != null) ...[
              Text(
                trailingText!,
                style: AiAgentTheme.cleanText(
                  context,
                  fontSize: 12,
                  color: AiAgentTheme.secondaryText(context),
                ),
              ),
              const SizedBox(width: 6),
            ],
            Icon(
              Icons.chevron_right_rounded,
              color: AiAgentTheme.secondaryText(context),
            ),
          ],
        ),
      ),
    );
  }
}
