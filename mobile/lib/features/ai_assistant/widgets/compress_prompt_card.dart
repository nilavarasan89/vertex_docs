import 'package:flutter/material.dart';

import '../../../core/theme/ai_agent_theme.dart';
import '../../../core/utils/file_utils.dart';

class _SizePreset {
  final String label;
  final int? bytes; // null = Custom Size
  final String unit;
  final String inputValue;

  const _SizePreset({
    required this.label,
    required this.bytes,
    required this.unit,
    required this.inputValue,
  });
}

class CompressPromptCard extends StatefulWidget {
  final String fileName;
  final int originalSizeBytes;
  final int? initialTargetBytes;
  final bool isProcessing;
  final void Function(String preset, int? targetSizeBytes) onCompress;
  final VoidCallback? onCancel;

  const CompressPromptCard({
    super.key,
    required this.fileName,
    required this.originalSizeBytes,
    this.initialTargetBytes,
    this.isProcessing = false,
    required this.onCompress,
    this.onCancel,
  });

  @override
  State<CompressPromptCard> createState() => _CompressPromptCardState();
}

class _CompressPromptCardState extends State<CompressPromptCard> {
  final TextEditingController _targetController = TextEditingController();
  String _unit = 'KB'; // 'KB' or 'MB'
  String? _selectedPresetLabel;
  String? _selectedLevel; // 'low' | 'medium' | 'high'
  String? _validationError;

  static const List<_SizePreset> _allPresets = [
    _SizePreset(label: '25 KB', bytes: 25 * 1024, unit: 'KB', inputValue: '25'),
    _SizePreset(label: '50 KB', bytes: 50 * 1024, unit: 'KB', inputValue: '50'),
    _SizePreset(label: '100 KB', bytes: 100 * 1024, unit: 'KB', inputValue: '100'),
    _SizePreset(label: '250 KB', bytes: 250 * 1024, unit: 'KB', inputValue: '250'),
    _SizePreset(label: '500 KB', bytes: 500 * 1024, unit: 'KB', inputValue: '500'),
    _SizePreset(label: '1 MB', bytes: 1024 * 1024, unit: 'MB', inputValue: '1'),
    _SizePreset(label: '2 MB', bytes: 2 * 1024 * 1024, unit: 'MB', inputValue: '2'),
    _SizePreset(label: '5 MB', bytes: 5 * 1024 * 1024, unit: 'MB', inputValue: '5'),
    _SizePreset(label: 'Custom Size', bytes: null, unit: 'KB', inputValue: ''),
  ];

  @override
  void initState() {
    super.initState();
    _applyInitialState();
  }

  @override
  void didUpdateWidget(covariant CompressPromptCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fileName != widget.fileName ||
        oldWidget.originalSizeBytes != widget.originalSizeBytes ||
        oldWidget.initialTargetBytes != widget.initialTargetBytes) {
      _applyInitialState();
    }
  }

  void _applyInitialState() {
    _validationError = null;
    if (widget.initialTargetBytes != null && widget.initialTargetBytes! > 0) {
      final bytes = widget.initialTargetBytes!;
      if (bytes >= 1024 * 1024 && bytes % (1024 * 1024) == 0) {
        _unit = 'MB';
        _targetController.text = (bytes ~/ (1024 * 1024)).toString();
      } else {
        _unit = 'KB';
        _targetController.text = (bytes / 1024).round().toString();
      }
      _selectedPresetLabel = 'Custom Size';
      for (final p in _allPresets) {
        if (p.bytes == bytes) {
          _selectedPresetLabel = p.label;
          break;
        }
      }
      _validate(setStateNow: false);
    } else {
      _targetController.clear();
      _unit = widget.originalSizeBytes > 2 * 1024 * 1024 ? 'MB' : 'KB';
      _selectedPresetLabel = null;
    }
  }

  @override
  void dispose() {
    _targetController.dispose();
    super.dispose();
  }

  List<_SizePreset> _suitablePresets() {
    final suitable = _allPresets.where((p) {
      if (p.bytes == null) return true; // Always include Custom Size
      return p.bytes! < widget.originalSizeBytes;
    }).toList();
    return suitable;
  }

  int? _computeTargetBytes() {
    final raw = _targetController.text.trim();
    if (raw.isEmpty) return null;
    final val = double.tryParse(raw);
    if (val == null || val <= 0) return -1;
    final multiplier = _unit == 'MB' ? 1024 * 1024 : 1024;
    return (val * multiplier).round();
  }

  void _validate({bool setStateNow = true}) {
    final targetBytes = _computeTargetBytes();
    String? err;
    if (targetBytes == null) {
      err = null;
    } else if (targetBytes <= 0) {
      err = 'Enter a valid positive target size.';
    } else if (targetBytes >= widget.originalSizeBytes) {
      err =
          'Target must be smaller than original (${FileUtils.formatBytes(widget.originalSizeBytes)}).';
    }
    if (setStateNow) {
      setState(() => _validationError = err);
    } else {
      _validationError = err;
    }
  }

  void _selectPreset(_SizePreset preset) {
    setState(() {
      _selectedPresetLabel = preset.label;
      if (preset.bytes != null) {
        _unit = preset.unit;
        _targetController.text = preset.inputValue;
        _selectedLevel = _inferCompressionLevel(preset.bytes!);
      }
      _validate(setStateNow: false);
    });
  }

  void _selectLevel(String level) {
    setState(() {
      _selectedLevel = level;
      _selectedPresetLabel = null;
      _targetController.clear();
      _validationError = null;
    });
  }

  String _inferCompressionLevel(int targetBytes) {
    if (widget.originalSizeBytes <= 0) return 'medium';
    final ratio = targetBytes / widget.originalSizeBytes;
    if (ratio <= 0.45) return 'high';
    if (ratio <= 0.75) return 'medium';
    return 'low';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final targetBytes = _computeTargetBytes();
    final hasValidTarget = targetBytes != null &&
        targetBytes > 0 &&
        targetBytes < widget.originalSizeBytes;
    final canCompress = hasValidTarget || (_selectedLevel != null && targetBytes == null);
    final presets = _suitablePresets();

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
              const Icon(
                Icons.compress_rounded,
                size: 18,
                color: AiAgentTheme.primaryGreen,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Compress PDF',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: isDark ? Colors.white : const Color(0xFF14231A),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF14231A)
                      : const Color(0xFFE9F8EE),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  'Original: ${FileUtils.formatBytes(widget.originalSizeBytes)}',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AiAgentTheme.primaryGreen,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            widget.fileName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'Compression level',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: isDark ? const Color(0xFF9EABA2) : const Color(0xFF475569),
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ('low', 'Low'),
              ('medium', 'Medium'),
              ('high', 'High'),
              ('extreme', 'Extreme'),
            ].map((entry) {
              final levelKey = entry.$1;
              final levelLabel = entry.$2;
              final selected = _selectedPresetLabel == null && _selectedLevel == levelKey;
              return ChoiceChip(
                label: Text(
                  levelLabel,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: selected
                        ? Colors.white
                        : (isDark ? Colors.white70 : const Color(0xFF1E293B)),
                  ),
                ),
                selected: selected,
                selectedColor: AiAgentTheme.primaryGreen,
                backgroundColor:
                    isDark ? const Color(0xFF14231A) : Colors.white,
                side: BorderSide(
                  color: selected
                      ? AiAgentTheme.primaryGreen
                      : const Color(0xFFCBD5E1),
                ),
                onSelected: widget.isProcessing ? null : (_) => _selectLevel(levelKey),
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          Text(
            'Or select target file size',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: isDark ? const Color(0xFF9EABA2) : const Color(0xFF475569),
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: presets.map((preset) {
              final selected = _selectedPresetLabel == preset.label;
              return ChoiceChip(
                label: Text(
                  preset.label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: selected
                        ? Colors.white
                        : (isDark ? Colors.white70 : const Color(0xFF1E293B)),
                  ),
                ),
                selected: selected,
                selectedColor: AiAgentTheme.primaryGreen,
                backgroundColor:
                    isDark ? const Color(0xFF14231A) : Colors.white,
                side: BorderSide(
                  color: selected
                      ? AiAgentTheme.primaryGreen
                      : const Color(0xFFCBD5E1),
                ),
                onSelected: widget.isProcessing
                    ? null
                    : (_) => _selectPreset(preset),
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _targetController,
                  enabled: !widget.isProcessing,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (_) {
                    _selectedPresetLabel = 'Custom Size';
                    _validate();
                  },
                  style: TextStyle(
                    fontSize: 13.5,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                  decoration: InputDecoration(
                    hintText: 'Enter target size',
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 9,
                    ),
                    filled: true,
                    fillColor: isDark ? const Color(0xFF14231A) : Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ToggleButtons(
                isSelected: [_unit == 'KB', _unit == 'MB'],
                onPressed: widget.isProcessing
                    ? null
                    : (idx) {
                        setState(() {
                          _unit = idx == 0 ? 'KB' : 'MB';
                          _selectedPresetLabel = 'Custom Size';
                        });
                        _validate();
                      },
                borderRadius: BorderRadius.circular(8),
                selectedColor: Colors.white,
                fillColor: AiAgentTheme.primaryGreen,
                color: isDark ? Colors.white70 : const Color(0xFF334155),
                constraints: const BoxConstraints(minWidth: 44, minHeight: 36),
                children: const [
                  Text('KB', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  Text('MB', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                ],
              ),
            ],
          ),
          if (_validationError != null) ...[
            const SizedBox(height: 6),
            Text(
              _validationError!,
              style: const TextStyle(
                fontSize: 11.5,
                color: Color(0xFFDC2626),
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              if (widget.onCancel != null) ...[
                Expanded(
                  flex: 2,
                  child: OutlinedButton(
                    onPressed: widget.isProcessing ? null : widget.onCancel,
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(
                        color: isDark ? const Color(0xFF475569) : const Color(0xFFCBD5E1),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                    child: Text(
                      'Cancel',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white70 : const Color(0xFF475569),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                flex: 3,
                child: ElevatedButton.icon(
                  onPressed: (widget.isProcessing || !canCompress)
                      ? null
                      : () => widget.onCompress(
                            hasValidTarget
                                ? _inferCompressionLevel(targetBytes)
                                : (_selectedLevel ?? 'medium'),
                            hasValidTarget ? targetBytes : null,
                          ),
                  icon: const Icon(Icons.compress_rounded, size: 16, color: Colors.white),
                  label: const Text(
                    'Compress PDF',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AiAgentTheme.primaryGreen,
                    disabledBackgroundColor: const Color(0xFF94A3B8),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    elevation: 0,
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
