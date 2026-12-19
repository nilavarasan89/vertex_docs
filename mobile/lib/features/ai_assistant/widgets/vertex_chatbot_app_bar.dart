import 'package:flutter/material.dart';
import 'package:vertexdoxs/core/theme/ai_agent_theme.dart';

/// Shared dark-green AppBar matching the VertexAI 14-screen reference design.
class VertexChatbotAppBar extends StatelessWidget
    implements PreferredSizeWidget {
  final String title;
  final Widget? subtitle;
  final Widget? leadingIcon;
  final List<Widget>? actions;
  final VoidCallback? onTitleTap;
  final bool showBackButton;
  final VoidCallback? onBack;

  const VertexChatbotAppBar({
    super.key,
    required this.title,
    this.subtitle,
    this.leadingIcon,
    this.actions,
    this.onTitleTap,
    this.showBackButton = true,
    this.onBack,
  });

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    return AppBar(
      backgroundColor: AiAgentTheme.appBarGreen(context),
      foregroundColor: Colors.white,
      elevation: 0,
      centerTitle: false,
      automaticallyImplyLeading: false,
      titleSpacing: showBackButton ? 0 : 12,
      leadingWidth: showBackButton ? 34 : null,
      leading: showBackButton
          ? IconButton(
              icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
              padding: EdgeInsets.zero,
              tooltip: 'Back',
              onPressed: onBack ?? () => Navigator.of(context).maybePop(),
            )
          : null,
      title: InkWell(
        onTap: onTitleTap,
        borderRadius: BorderRadius.circular(8),
        child: Row(
          children: [
            if (leadingIcon != null) ...[
              leadingIcon!,
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontFamily: 'NotoSans',
                      fontFamilyFallback: ['NotoSansTamil', 'sans-serif'],
                      fontSize: 16.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                      letterSpacing: -0.2,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 1),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: subtitle!,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
      actions: actions,
    );
  }
}
