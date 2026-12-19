import 'package:flutter/material.dart';

import '../../../../core/theme/ai_agent_theme.dart';
import 'vertex_ai_robot_illustration.dart';

/// Green gradient hero banner for VertexAI Chatbot Dashboard (Screen 1).
class AiHeroCard extends StatelessWidget {
  final bool animate;

  const AiHeroCard({
    super.key,
    this.animate = true,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: AiAgentTheme.dashboardHeaderGradient,
        borderRadius: BorderRadius.circular(18),
        boxShadow: AiAgentTheme.heroShadow,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Stack(
          children: [
            Positioned(
              right: -24,
              top: -24,
              child: Container(
                width: 130,
                height: 130,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.08),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 14, 16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'AI Chatbot',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'NotoSans',
                            fontFamilyFallback: ['NotoSansTamil', 'sans-serif'],
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                            letterSpacing: -0.4,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Your intelligent document\nand image assistant',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'NotoSans',
                            fontFamilyFallback: ['NotoSansTamil', 'sans-serif'],
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: Colors.white.withValues(alpha: 0.92),
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  VertexAiRobotIllustration(
                    size: 76,
                    animate: animate,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
