import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/localization/locale_provider.dart';
import '../../../core/theme/ai_agent_theme.dart';
import '../../../core/theme/theme_provider.dart';
import '../../profile/screens/account_settings_screen.dart';
import '../providers/ai_assistant_provider.dart';
import '../services/chatbot_preferences_service.dart';
import '../services/local_image_history_service.dart';
import '../widgets/vertex_chatbot_app_bar.dart';

/// Screen 14 – Settings and Privacy for VertexAI Chatbot:
/// Account (My Profile), Preferences (AI Model/Response Style, Language, Theme,
/// Download & Storage), Privacy & Security (Privacy Policy, Terms of Use,
/// Clear Chat History with confirmation).
class ChatbotSettingsScreen extends StatefulWidget {
  const ChatbotSettingsScreen({super.key});

  @override
  State<ChatbotSettingsScreen> createState() => _ChatbotSettingsScreenState();
}

class _ChatbotSettingsScreenState extends State<ChatbotSettingsScreen> {
  final ChatbotPreferencesService _prefs = ChatbotPreferencesService();
  final LocalImageHistoryService _imageHistory = LocalImageHistoryService();
  String _responseStyle = 'Balanced';

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final style = await _prefs.getResponseStyle();
    if (!mounted) return;
    setState(() => _responseStyle = style);
  }

  Future<void> _selectResponseStyle() async {
    final chosen = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: ['Balanced', 'Concise', 'Detailed'].map((style) {
            return ListTile(
              leading: Icon(
                style == _responseStyle
                    ? Icons.radio_button_checked
                    : Icons.radio_button_off,
                color: AiAgentTheme.primaryActionGreen(context),
              ),
              title: Text(style),
              onTap: () => Navigator.of(ctx).pop(style),
            );
          }).toList(),
        ),
      ),
    );
    if (chosen != null) {
      await _prefs.setResponseStyle(chosen);
      if (mounted) setState(() => _responseStyle = chosen);
    }
  }

  Future<void> _selectLanguage() async {
    LocaleProvider? localeProvider;
    AiAssistantProvider? aiProvider;
    try {
      localeProvider = context.read<LocaleProvider>();
    } catch (_) {}
    try {
      aiProvider = context.read<AiAssistantProvider>();
    } catch (_) {}
    final chosen = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('English (en)'),
              onTap: () => Navigator.of(ctx).pop('en'),
            ),
            ListTile(
              title: const Text('Tamil (தமிழ்)'),
              onTap: () => Navigator.of(ctx).pop('ta'),
            ),
          ],
        ),
      ),
    );
    if (chosen != null) {
      localeProvider?.setLocale(Locale(chosen));
      aiProvider?.setLocale(chosen == 'ta' ? 'ta_IN' : 'en_US');
    }
  }

  Future<void> _selectTheme() async {
    ThemeProvider? themeProvider;
    try {
      themeProvider = context.read<ThemeProvider>();
    } catch (_) {}
    if (themeProvider == null) return;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.light_mode_outlined),
              title: const Text('Light'),
              onTap: () {
                themeProvider?.setThemeMode(ThemeMode.light);
                Navigator.of(ctx).pop();
              },
            ),
            ListTile(
              leading: const Icon(Icons.dark_mode_outlined),
              title: const Text('Dark'),
              onTap: () {
                themeProvider?.setThemeMode(ThemeMode.dark);
                Navigator.of(ctx).pop();
              },
            ),
            ListTile(
              leading: const Icon(Icons.brightness_auto_outlined),
              title: const Text('System Default'),
              onTap: () {
                themeProvider?.setThemeMode(ThemeMode.system);
                Navigator.of(ctx).pop();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmClearHistory() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear Chat History?'),
        content: const Text(
          'This will remove all local VertexAI chat conversations from this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red.shade700,
              foregroundColor: Colors.white,
            ),
            child: const Text('Clear All'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await context.read<AiAssistantProvider>().clearAllConversations();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Chat history cleared')),
      );
    }
  }

  void _showLegalDialog(String title, String body) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Text(body, style: const TextStyle(fontSize: 13.5, height: 1.45)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ThemeProvider? themeProvider;
    LocaleProvider? localeProvider;
    try {
      themeProvider = context.watch<ThemeProvider>();
    } catch (_) {}
    try {
      localeProvider = context.watch<LocaleProvider>();
    } catch (_) {}

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final themeLabel = themeProvider == null
        ? (isDark ? 'Dark' : 'Light')
        : (themeProvider.themeMode == ThemeMode.dark
            ? 'Dark'
            : (themeProvider.themeMode == ThemeMode.light
                ? 'Light'
                : 'Light / Dark'));
    final langLabel =
        localeProvider?.locale.languageCode == 'ta' ? 'Tamil' : 'English';

    return Scaffold(
      backgroundColor: isDark ? AiAgentTheme.backgroundDark : Colors.white,
      appBar: VertexChatbotAppBar(
        title: 'Settings',
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
            onSelected: (value) {
              if (value == 'clear_history') {
                _confirmClearHistory();
              }
            },
            itemBuilder: (ctx) => const [
              PopupMenuItem(
                value: 'clear_history',
                child: Text('Clear Chat History'),
              ),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
        children: [
          _SectionLabel('Account'),
          _SettingsCard(
            children: [
              _SettingsTile(
                icon: Icons.person_outline_rounded,
                title: 'My Profile',
                subtitle: 'Update your name and details',
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const AccountSettingsScreen(),
                    ),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 16),

          _SectionLabel('Preferences'),
          _SettingsCard(
            children: [
              _SettingsTile(
                icon: Icons.auto_awesome_outlined,
                title: 'AI Model',
                subtitle: 'Response style: $_responseStyle',
                onTap: _selectResponseStyle,
              ),
              const Divider(height: 1),
              _SettingsTile(
                icon: Icons.language_rounded,
                title: 'Language',
                subtitle: langLabel,
                onTap: _selectLanguage,
              ),
              const Divider(height: 1),
              _SettingsTile(
                icon: Icons.palette_outlined,
                title: 'Theme',
                subtitle: themeLabel,
                onTap: _selectTheme,
              ),
              const Divider(height: 1),
              _SettingsTile(
                icon: Icons.folder_outlined,
                title: 'Download & Storage',
                subtitle: 'Manage saved files and images',
                onTap: () async {
                  final imgs = await _imageHistory.getItems();
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        'Saved images in local history: ${imgs.length}',
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 16),

          _SectionLabel('Privacy & Security'),
          _SettingsCard(
            children: [
              _SettingsTile(
                icon: Icons.shield_outlined,
                title: 'Privacy Policy',
                onTap: () => _showLegalDialog(
                  'Privacy Policy',
                  'Vertex Docs processes your documents locally whenever possible. '
                      'Cloud AI requests are only sent after explicit consent and '
                      'never share your files with unauthorized third parties.',
                ),
              ),
              const Divider(height: 1),
              _SettingsTile(
                icon: Icons.description_outlined,
                title: 'Terms of Use',
                onTap: () => _showLegalDialog(
                  'Terms of Use',
                  'Use VertexAI responsibly for document analysis, translation, '
                      'OCR, and PDF workflows in accordance with your organization policies.',
                ),
              ),
              const Divider(height: 1),
              _SettingsTile(
                icon: Icons.delete_outline_rounded,
                title: 'Clear Chat History',
                iconColor: Colors.red.shade600,
                onTap: _confirmClearHistory,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        text,
        style: AiAgentTheme.cleanText(
          context,
          fontSize: 13.5,
          fontWeight: FontWeight.w700,
          color: AiAgentTheme.primaryActionGreen(context),
        ),
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  final List<Widget> children;
  const _SettingsCard({required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AiAgentTheme.cardSurface(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AiAgentTheme.border(context)),
        boxShadow: AiAgentTheme.softShadow(context),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(children: children),
      ),
    );
  }
}

class _SettingsTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Color? iconColor;
  final VoidCallback onTap;

  const _SettingsTile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.iconColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      onTap: onTap,
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: Theme.of(context).brightness == Brightness.dark
              ? AiAgentTheme.chipBgDark
              : AiAgentTheme.chipBgLight,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(
          icon,
          size: 20,
          color: iconColor ?? AiAgentTheme.primaryActionGreen(context),
        ),
      ),
      title: Text(
        title,
        style: AiAgentTheme.cleanText(
          context,
          fontSize: 14.5,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: subtitle != null
          ? Text(
              subtitle!,
              style: AiAgentTheme.cleanText(
                context,
                fontSize: 12,
                color: AiAgentTheme.secondaryText(context),
              ),
            )
          : null,
      trailing: Icon(
        Icons.chevron_right_rounded,
        color: AiAgentTheme.secondaryText(context),
      ),
    );
  }
}
