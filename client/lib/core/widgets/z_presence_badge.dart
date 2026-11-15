import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_tokens.dart';

/// A player's avatar with a presence dot on its corner: green while they have
/// the app open, red otherwise (`ZColors.online` / `offline`). [online] null
/// draws no dot. The ring is in the card colour so the dot reads on any avatar;
/// the state is also spoken, so it is never colour-only.
class ZPresenceBadge extends StatelessWidget {
  final Widget child;
  final bool? online;

  /// Diameter of the avatar [child], used to scale the dot.
  final double size;

  const ZPresenceBadge({
    super.key,
    required this.child,
    required this.online,
    required this.size,
  });

  static const onlineLabel = 'آنلاین';
  static const offlineLabel = 'آفلاین';

  @override
  Widget build(BuildContext context) {
    final isOnline = online;
    if (isOnline == null) return child;
    final z = context.z;
    final dot = (size * 0.31).clamp(10.0, 16.0);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        PositionedDirectional(
          end: -1,
          bottom: -1,
          child: Semantics(
            label: isOnline ? onlineLabel : offlineLabel,
            child: Container(
              key: ValueKey(isOnline ? 'presence-online' : 'presence-offline'),
              width: dot,
              height: dot,
              decoration: BoxDecoration(
                color: isOnline ? z.online : z.offline,
                shape: BoxShape.circle,
                border: Border.all(color: z.surface, width: 2.5),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
