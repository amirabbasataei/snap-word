import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/widgets/z_dialog.dart';
import 'package:wordchain/core/widgets/z_empty_state.dart';
import 'package:wordchain/core/widgets/z_invite_button.dart';
import 'package:wordchain/core/widgets/z_load_state.dart';
import 'package:wordchain/features/friends/data/friends_repository.dart';
import 'package:wordchain/features/friends/view/widgets/friends_parts.dart';
import 'package:wordchain/features/home/view/widgets/home_level_dialog.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';
import 'package:wordchain/features/party/view/widgets/party_parts.dart';

enum PartyFriendsStatus { loading, loaded, failed }

/// Opens the friend picker of a waiting room. An invited friend stays «دعوت
/// شد» for as long as the dialog is open.
Future<void> showPartyInviteDialog(
  BuildContext context, {
  required List<FriendModel> friends,
  required int freeSeats,
  required ValueChanged<String> onInvite,
  PartyFriendsStatus status = PartyFriendsStatus.loaded,
  Set<String> inRoom = const {},
  VoidCallback? onRetry,
}) {
  final invited = <String>{};
  return showZDialog<void>(
    context,
    builder:
        (dialogContext) => StatefulBuilder(
          builder:
              (context, setState) => PartyInviteDialog(
                status: status,
                friends: friends,
                invited: invited,
                inRoom: inRoom,
                freeSeats: freeSeats,
                onInvite: (id) {
                  setState(() => invited.add(id));
                  onInvite(id);
                },
                onClose: () => Navigator.of(dialogContext).pop(),
                onRetry: onRetry ?? () {},
              ),
        ),
  );
}

/// The host's friends, each with «دعوت». Driven only by its arguments.
class PartyInviteDialog extends StatelessWidget {
  final PartyFriendsStatus status;
  final List<FriendModel> friends;
  final Set<String> invited;

  /// Friends already seated in this room.
  final Set<String> inRoom;
  final int freeSeats;
  final ValueChanged<String> onInvite;
  final VoidCallback onClose;
  final VoidCallback onRetry;

  const PartyInviteDialog({
    super.key,
    required this.status,
    this.friends = const [],
    this.invited = const {},
    this.inRoom = const {},
    required this.freeSeats,
    required this.onInvite,
    required this.onClose,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final listHeight = MediaQuery.sizeOf(context).height * .52;
    return ZDialogCard(
      semanticLabel: PartyCopy.invite,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      PartyCopy.invite,
                      style: partyText(20, FontWeight.w900, z.ink),
                    ),
                    Text(
                      PartyCopy.freeSeats(freeSeats),
                      style: partyText(12.5, FontWeight.w800, z.ink60),
                    ),
                  ],
                ),
              ),
              HomeDialogCloseButton(onTap: onClose),
            ],
          ),
          const SizedBox(height: 10),
          switch (status) {
            PartyFriendsStatus.loading => const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: ZLoadState.loading(),
            ),
            PartyFriendsStatus.failed => Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: ZLoadState.error(
                message: PartyCopy.friendsFailed,
                onRetry: onRetry,
              ),
            ),
            PartyFriendsStatus.loaded when friends.isEmpty => const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: ZEmptyState(
                title: PartyCopy.noFriends,
                body: PartyCopy.noFriendsBody,
              ),
            ),
            PartyFriendsStatus.loaded => ConstrainedBox(
              constraints: BoxConstraints(maxHeight: listHeight),
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(horizontal: 3),
                itemCount: friends.length,
                itemBuilder:
                    (context, i) => _FriendRow(
                      friend: friends[i],
                      index: i,
                      invited:
                          invited.contains(friends[i].userId) ||
                          friends[i].invited,
                      inRoom: inRoom.contains(friends[i].userId),
                      onInvite: () => onInvite(friends[i].userId),
                    ),
              ),
            ),
          },
        ],
      ),
    );
  }
}

class _FriendRow extends StatelessWidget {
  final FriendModel friend;
  final int index;
  final bool invited;
  final bool inRoom;
  final VoidCallback onInvite;

  const _FriendRow({
    required this.friend,
    required this.index,
    required this.invited,
    required this.inRoom,
    required this.onInvite,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: rowDecoration(context, divider: index > 0),
      child: Row(
        children: [
          FriendDisc(
            name: friend.username,
            index: index,
            size: 40,
            avatarId: friend.avatarId,
            online: friend.online,
            playing: friend.playing,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FriendNameLine(
              name: friend.username,
              playing: friend.playing,
            ),
          ),
          const SizedBox(width: 8),
          if (inRoom)
            ChunkyBox(
              fill: z.tintTeal,
              depth: 0,
              radius: 999,
              borderWidth: 2,
              highlight: false,
              height: 30,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Center(
                widthFactor: 1,
                child: Text(
                  PartyCopy.inRoom,
                  style: partyText(12, FontWeight.w900, z.ink, height: 1),
                ),
              ),
            )
          else
            ZInviteButton(
              name: friend.username,
              invited: invited,
              busy: false,
              onTap: onInvite,
            ),
        ],
      ),
    );
  }
}
