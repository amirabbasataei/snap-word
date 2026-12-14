import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/widgets/z_dialog.dart';
import 'package:wordchain/core/widgets/z_empty_state.dart';
import 'package:wordchain/core/widgets/z_load_state.dart';
import 'package:wordchain/core/widgets/z_mascot.dart';
import 'package:wordchain/core/widgets/z_ribbon_title.dart';
import 'package:wordchain/core/widgets/z_state_card.dart';
import 'package:wordchain/features/home/view/widgets/home_scene_background.dart';
import 'package:wordchain/features/party/cubit/party_list_cubit.dart'
    show PartyListStatus;
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';
import 'package:wordchain/features/party/view/widgets/party_icons.dart';
import 'package:wordchain/features/party/view/widgets/party_parts.dart';
import 'package:wordchain/features/party/view/widgets/party_room_card.dart';

export 'package:wordchain/features/party/cubit/party_list_cubit.dart'
    show PartyListStatus;

/// The «اتاق» tab, driven only by its arguments. A loaded list with no rooms
/// is the empty state.
class PartyListView extends StatelessWidget {
  final PartyListStatus status;
  final List<PartyRoomSummary> rooms;
  final String? message;
  final VoidCallback onQuickJoin;
  final VoidCallback onCreate;
  final VoidCallback onJoinCode;
  final ValueChanged<String> onJoin;
  final VoidCallback onRetry;

  /// Set while the player still has a seat somewhere: the way back to it.
  final VoidCallback? onResume;

  const PartyListView({
    super.key,
    required this.status,
    this.rooms = const [],
    this.message,
    required this.onQuickJoin,
    required this.onCreate,
    required this.onJoinCode,
    required this.onJoin,
    required this.onRetry,
    this.onResume,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.zs.sky3,
      body: Stack(
        children: [
          const Positioned.fill(child: HomeSceneBackground()),
          SafeArea(
            child: Column(
              children: [
                const Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(14, 10, 14, 0),
                  child: Center(
                    child: ZRibbonTitle(
                      PartyCopy.title,
                      accent: ZDialogAccent.amber,
                      expand: false,
                    ),
                  ),
                ),
                Expanded(child: _body(context)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _notice(List<Widget> children) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );

  Widget _codeButton() => PartyButton(
    label: PartyCopy.joinCode,
    icon: (c) => PartyIcons.key(c),
    onTap: onJoinCode,
  );

  Widget _resumeButton(BuildContext context) {
    final z = context.z;
    return PartyButton(
      label: PartyCopy.resume,
      accent: (fill: z.amber, deep: z.amberDeep, on: z.onAmber),
      onTap: onResume,
    );
  }

  /// Under a state card, when there is a room to go back to.
  List<Widget> _resumeBelow(BuildContext context) => [
    if (onResume != null) ...[
      const SizedBox(height: 14),
      _resumeButton(context),
    ],
  ];

  Widget _body(BuildContext context) {
    final z = context.z;
    switch (status) {
      case PartyListStatus.loading:
        return _notice(const [ZStateCard(child: ZLoadState.loading())]);
      case PartyListStatus.failed:
        return _notice([
          ZStateCard(
            child: ZLoadState.error(
              message: message ?? PartyCopy.listFailed,
              onRetry: onRetry,
            ),
          ),
          ..._resumeBelow(context),
        ]);
      case PartyListStatus.closed:
        // A game that is already running finishes, rooms off or not.
        return _notice([
          const ZStateCard(
            child: ZEmptyState(
              title: PartyCopy.closed,
              mood: ZMascotMood.thinking,
            ),
          ),
          ..._resumeBelow(context),
        ]);
      case PartyListStatus.loaded:
        if (rooms.isEmpty) {
          return _notice([
            ZStateCard(
              child: ZEmptyState(
                title: PartyCopy.emptyList,
                actionLabel: PartyCopy.create,
                onAction: onCreate,
              ),
            ),
            const SizedBox(height: 14),
            // Private rooms are never listed, so the code stays reachable.
            _codeButton(),
            ..._resumeBelow(context),
          ]);
        }
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (onResume != null) ...[
                    _resumeButton(context),
                    const SizedBox(height: 10),
                  ],
                  PartyButton(
                    label: PartyCopy.quickJoin,
                    icon: (c) => PartyIcons.bolt(c),
                    accent: (fill: z.teal, deep: z.tealDeep, on: z.onTeal),
                    height: 58,
                    fontSize: 19,
                    onTap: onQuickJoin,
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: PartyButton(
                          label: PartyCopy.create,
                          icon: (c) => PartyIcons.plus(c),
                          height: 46,
                          fontSize: 15,
                          onTap: onCreate,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: PartyButton(
                          label: PartyCopy.joinCode,
                          icon: (c) => PartyIcons.key(c),
                          height: 46,
                          fontSize: 15,
                          onTap: onJoinCode,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                children: [
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: 4,
                      bottom: 8,
                    ),
                    child: Semantics(
                      header: true,
                      child: Text(
                        PartyCopy.openRooms,
                        style: partyText(15, FontWeight.w900, z.ink),
                      ),
                    ),
                  ),
                  for (final room in rooms) ...[
                    PartyRoomCard(
                      key: ValueKey(room.id),
                      room: room,
                      onJoin: () => onJoin(room.id),
                    ),
                    const SizedBox(height: 8),
                  ],
                ],
              ),
            ),
          ],
        );
    }
  }
}
