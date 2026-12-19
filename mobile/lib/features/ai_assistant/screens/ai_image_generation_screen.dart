import 'package:flutter/material.dart';

import '../../../core/theme/ai_agent_theme.dart';
import '../widgets/vertex_chatbot_app_bar.dart';
import 'generated_images_screen.dart';

/// Screen 8 – AI Image Generation Prompt:
/// Prompt input with 500-char counter, Style selector, Aspect Ratio (1:1, 16:9, 9:16),
/// Generate Image button, real loading and honest capability limitation state.
class AiImageGenerationScreen extends StatefulWidget {
  final String? initialPrompt;

  const AiImageGenerationScreen({super.key, this.initialPrompt});

  @override
  State<AiImageGenerationScreen> createState() =>
      _AiImageGenerationScreenState();
}

class _AiImageGenerationScreenState extends State<AiImageGenerationScreen> {
  static const int _maxChars = 500;
  late final TextEditingController _promptController;

  String _selectedStyle = 'Realistic';
  String _selectedAspectRatio = '1:1';
  bool _isGenerating = false;
  String? _errorMessage;

  static const List<String> _styles = [
    'Realistic',
    'Illustration',
    '3D Render',
    'Minimalist',
    'Watercolor',
    'Sketch',
  ];

  static const List<String> _aspectRatios = ['1:1', '16:9', '9:16'];

  @override
  void initState() {
    super.initState();
    _promptController = TextEditingController(text: widget.initialPrompt ?? '');
  }

  @override
  void dispose() {
    _promptController.dispose();
    super.dispose();
  }

  Future<void> _handleGenerate() async {
    final prompt = _promptController.text.trim();
    if (prompt.isEmpty) {
      setState(() {
        _errorMessage = 'Please enter a description for the image you want to generate.';
      });
      return;
    }

    setState(() {
      _isGenerating = true;
      _errorMessage = null;
    });

    // No authorized image-generation backend endpoint is currently configured in ApiEndpoints.
    // Surface an honest limitation state instead of generating fake placeholder images.
    await Future<void>.delayed(const Duration(milliseconds: 350));
    if (!mounted) return;

    setState(() {
      _isGenerating = false;
      _errorMessage =
          'AI image generation service is not configured on the current backend server. '
          'You can refine your prompt or view previously saved images.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final charCount = _promptController.text.length;

    return Scaffold(
      backgroundColor: AiAgentTheme.background(context),
      appBar: VertexChatbotAppBar(
        title: 'Generate Image',
        actions: [
          IconButton(
            icon: const Icon(Icons.grid_view_rounded, color: Colors.white),
            tooltip: 'View Results',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => GeneratedImagesScreen(
                    prompt: _promptController.text.trim(),
                    style: _selectedStyle,
                    aspectRatio: _selectedAspectRatio,
                  ),
                ),
              );
            },
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 88,
                height: 88,
                decoration: BoxDecoration(
                  color: isDark
                      ? AiAgentTheme.chipBgDark
                      : AiAgentTheme.chipBgLight,
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Icon(
                  Icons.auto_awesome_outlined,
                  size: 46,
                  color: AiAgentTheme.primaryActionGreen(context),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'AI Image Generation',
              textAlign: TextAlign.center,
              style: AiAgentTheme.cleanText(
                context,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Create high-quality images from a text description using AI.',
              textAlign: TextAlign.center,
              style: AiAgentTheme.cleanText(
                context,
                fontSize: 13.5,
                color: AiAgentTheme.secondaryText(context),
              ),
            ),
            const SizedBox(height: 20),

            // Prompt TextField
            Container(
              decoration: BoxDecoration(
                color: AiAgentTheme.cardSurface(context),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AiAgentTheme.border(context)),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: TextField(
                controller: _promptController,
                maxLines: 4,
                maxLength: _maxChars,
                onChanged: (_) => setState(() {}),
                style: AiAgentTheme.cleanText(context, fontSize: 14),
                decoration: InputDecoration(
                  border: InputBorder.none,
                  hintText:
                      'Describe the image you want to create (e.g. A modern workspace with a laptop, coffee cup and green plants)...',
                  hintStyle: AiAgentTheme.cleanText(
                    context,
                    fontSize: 13.5,
                    color: AiAgentTheme.secondaryText(context),
                  ),
                  counterText: '$charCount / $_maxChars',
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Style Dropdown
            Text(
              'Style',
              style: AiAgentTheme.cleanText(
                context,
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: AiAgentTheme.cardSurface(context),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AiAgentTheme.border(context)),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: _selectedStyle,
                  isExpanded: true,
                  dropdownColor: AiAgentTheme.cardSurface(context),
                  items: _styles
                      .map((s) => DropdownMenuItem(
                            value: s,
                            child: Text(
                              s,
                              style: AiAgentTheme.cleanText(context, fontSize: 14),
                            ),
                          ))
                      .toList(),
                  onChanged: (val) {
                    if (val != null) setState(() => _selectedStyle = val);
                  },
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Aspect Ratio
            Text(
              'Aspect Ratio',
              style: AiAgentTheme.cleanText(
                context,
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: _aspectRatios.map((ratio) {
                final selected = _selectedAspectRatio == ratio;
                return Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                      right: ratio == _aspectRatios.last ? 0 : 8,
                    ),
                    child: InkWell(
                      onTap: () => setState(() => _selectedAspectRatio = ratio),
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        decoration: BoxDecoration(
                          color: selected
                              ? AiAgentTheme.primaryActionGreen(context)
                              : AiAgentTheme.cardSurface(context),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: selected
                                ? Colors.transparent
                                : AiAgentTheme.border(context),
                          ),
                        ),
                        child: Text(
                          ratio,
                          textAlign: TextAlign.center,
                          style: AiAgentTheme.cleanText(
                            context,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: selected
                                ? Colors.white
                                : AiAgentTheme.primaryText(context),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),

            if (_errorMessage != null) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF2B1D12)
                      : const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFF59E0B)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.info_outline_rounded,
                      color: Color(0xFFD97706),
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _errorMessage!,
                        style: AiAgentTheme.cleanText(
                          context,
                          fontSize: 12.5,
                          color: isDark
                              ? const Color(0xFFFDE68A)
                              : const Color(0xFF92400E),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 22),

            // Generate Image Button
            SizedBox(
              height: 50,
              child: ElevatedButton.icon(
                onPressed: _isGenerating ? null : _handleGenerate,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AiAgentTheme.primaryActionGreen(context),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(25),
                  ),
                ),
                icon: _isGenerating
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.auto_awesome_rounded),
                label: Text(
                  _isGenerating ? 'Generating...' : 'Generate Image',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
