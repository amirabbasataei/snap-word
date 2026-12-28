import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/widgets/z_load_state.dart';
import 'package:wordchain/core/widgets/z_state_card.dart';
import 'package:wordchain/features/game/view/widgets/z_game_hud.dart';
import 'package:wordchain/features/home/view/widgets/home_scene_background.dart';
import 'package:wordchain/features/party/data/party_socket.dart';
import 'package:wordchain/features/party/party_routes.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';
import 'package:wordchain/features/party/view/widgets/party_parts.dart';

/// Takes a room page off the screen, with any dialog it opened. From a cold
/// start there is nothing under it: go to the rooms tab.
void leavePartyPage(BuildContext context) {
  final navigator = Navigator.of(context, rootNavigator: true);
  navigator.popUntil((route) => route is! PopupRoute);
  if (context.canPop()) {
    context.pop();
  } else {
    context.go(PartyRoutes.list);
  }
}

/// A room page before there is anything to draw: a spinner, or a retry once the
/// connection was given up, and the way out: ✕ leaves the room, the arrow
/// ([back]) only the page.
class PartyLoadingFrame extends StatelessWidget {
  final bool lost;
  final bool back;
  final VoidCallback onClose;
  final VoidCallback onRetry;

  const PartyLoadingFrame({
    super.key,
    required this.lost,
    this.back = false,
    required this.onClose,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.zs.sky3,
      body: Stack(
        children: [
          const Positioned.fill(child: HomeSceneBackground(calm: true)),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: ZGameBackButton(
                      close: !back,
                      semanticLabel:
                          back ? PartyCopy.back : PartyCopy.leaveRoom,
                      onTap: onClose,
                    ),
                  ),
                ),
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: ZStateCard(
                        child:
                            lost
                                ? ZLoadState.error(
                                  message: PartyCopy.offline,
                                  onRetry: onRetry,
                                )
                                : const ZLoadState.loading(),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Lays a connection notice over a room screen while its socket is down.
class PartyLinkOverlay extends StatelessWidget {
  final PartyLink link;
  final VoidCallback onRetry;
  final Widget child;

  const PartyLinkOverlay({
    super.key,
    required this.link,
    required this.onRetry,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final lost = link == PartyLink.lost;
    final down = lost || link == PartyLink.reconnecting;
    return Stack(
      children: [
        child,
        if (down)
          PositionedDirectional(
            top: MediaQuery.paddingOf(context).top + 66,
            start: 14,
            end: 14,
            child: Material(
              type: MaterialType.transparency,
              child: Semantics(
                liveRegion: true,
                child: Center(
                  child: ChunkyBox(
                    fill: z.inkSurface,
                    depth: 3,
                    radius: 16,
                    highlight: false,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            lost ? PartyCopy.offline : PartyCopy.reconnecting,
                            style: partyText(
                              13,
                              FontWeight.w800,
                              z.onInkSurface,
                            ),
                          ),
                        ),
                        if (lost) ...[
                          const SizedBox(width: 10),
                          SizedBox(
                            width: 110,
                            child: PartyButton(
                              label: PartyCopy.retry,
                              height: 34,
                              fontSize: 13,
                              onTap: onRetry,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
