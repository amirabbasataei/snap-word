import 'package:flutter/material.dart';
import 'package:wordchain/core/di/injection.dart';
import 'package:wordchain/core/theme/app_game_metrics.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/theme/app_typography.dart';
import 'package:wordchain/core/utils/avatar_initial.dart';
import 'package:wordchain/core/utils/error_messages.dart';
import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/core/widgets/insufficient_coins_dialog.dart';
import 'package:wordchain/core/widgets/z_dialog.dart';
import 'package:wordchain/core/widgets/z_disc_avatar.dart';
import 'package:wordchain/core/widgets/z_toast.dart';
import 'package:wordchain/features/friends/data/friends_repository.dart';
import 'package:wordchain/features/friends/view/widgets/friends_parts.dart';
import 'package:wordchain/features/game/data/game_constants.dart';

/// What the player picked for a tapped name.
enum PlayerAction { challenge, friendRequest }

/// The whole flow for a name tapped in a list (leaderboard rows, podium): the
/// dialog, then `POST /challenges` or `POST /friends/request`, then a toast
/// with the outcome. A challenge needs no friendship; when it is accepted the
/// app-wide `ChallengeWatcher` takes the sender into the room. Does nothing
/// when the player backs out.
///
/// The Friends tab keeps its own path (`FriendsCubit`, which also reloads its
/// list); the lists that call this have no friends state to refresh, and the
/// Friends tab reloads whenever it is opened.
Future<void> promptPlayerActions(
  BuildContext context, {
  required String userId,
  required String username,
  String? avatarId,
  bool canAddFriend = true,
}) async {
  final action = await showFriendRequestDialog(
    context,
    username: username,
    avatarId: avatarId,
    canAddFriend: canAddFriend,
  );
  if (action == null || !context.mounted) return;
  final friends = getIt<FriendsRepository>();
  try {
    final String done;
    switch (action) {
      case PlayerAction.challenge:
        await friends.sendChallenge(userId, 'classic');
        done = challengeSentMessage;
      case PlayerAction.friendRequest:
        await friends.sendFriendRequest(username);
        done = friendRequestSentMessage(username);
    }
    if (!context.mounted) return;
    ZToast.show(context, done, kind: ZToastKind.success);
  } on FriendsException catch (e) {
    if (!context.mounted) return;
    if (e.code == 'insufficient_coins') {
      await showInsufficientCoinsDialog(context);
      return;
    }
    ZToast.show(
      context,
      e.message,
      kind:
          e.code == 'challenge_already_sent'
              ? ZToastKind.info
              : ZToastKind.error,
    );
  } catch (_) {
    if (!context.mounted) return;
    ZToast.show(context, genericErrorMessage, kind: ZToastKind.error);
  }
}

/// Resolves to the picked action; «بی‌خیال», the scrim and back give null.
Future<PlayerAction?> showFriendRequestDialog(
  BuildContext context, {
  required String username,
  String? avatarId,
  bool canAddFriend = true,
}) => showZDialog<PlayerAction>(
  context,
  builder:
      (dialogContext) => FriendRequestDialog(
        username: username,
        avatarId: avatarId,
        onChallenge:
            () => Navigator.of(dialogContext).pop(PlayerAction.challenge),
        onAddFriend:
            canAddFriend
                ? () =>
                    Navigator.of(dialogContext).pop(PlayerAction.friendRequest)
                : null,
        onCancel: () => Navigator.of(dialogContext).pop(),
      ),
);

class FriendRequestDialog extends StatelessWidget {
  final String username;
  final String? avatarId;
  final VoidCallback onChallenge;

  /// Null hides the friend request (the player is a friend already).
  final VoidCallback? onAddFriend;
  final VoidCallback onCancel;

  const FriendRequestDialog({
    super.key,
    required this.username,
    required this.onChallenge,
    required this.onCancel,
    this.onAddFriend,
    this.avatarId,
  });

  static const challengeLabel = 'دعوت به بازی';
  static const friendRequestLabel = 'درخواست دوستی';

  /// The name goes in a bidi isolate so a Latin username cannot reorder the
  /// Persian around it.
  static String titleFor(String username) => isolate(username);

  /// The entry fee is stated here because one tap sends the challenge.
  static final body =
      'ورودی بازی ${toPersianDigits(GameConstants.entryFeeCoins)} سکه‌ست و برنده '
      '${toPersianDigits(GameConstants.entryFeePot)} تا می‌گیره. '
      'سکه وقتی کم می‌شه که بازی شروع بشه.';

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final title = titleFor(username);
    final addFriend = onAddFriend;
    final challenge = ZDialogButton.primary(
      label: challengeLabel,
      onTap: onChallenge,
      height: 54,
      radius: 18,
      depth: ZGame.depthSm + 1,
      fontSize: 16,
    );
    return ZDialogCard(
      semanticLabel: title,
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: ExcludeSemantics(
              child: ZDiscAvatar.opponent(
                context,
                letter: avatarInitial(username, fallback: '؟'),
                size: 60,
                avatarId: avatarId,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: ZTypography.screenTitle.copyWith(
              fontSize: 21,
              height: 1.35,
              color: z.ink,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            body,
            textAlign: TextAlign.center,
            style: ZTypography.body.copyWith(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              height: 1.65,
              color: z.ink60,
            ),
          ),
          const SizedBox(height: 16),
          MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (addFriend == null)
                  challenge
                else
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: challenge),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ZDialogButton.primary(
                          label: friendRequestLabel,
                          onTap: addFriend,
                          accent: ZDialogAccent.indigo,
                          height: 54,
                          radius: 18,
                          depth: ZGame.depthSm + 1,
                          fontSize: 16,
                        ),
                      ),
                    ],
                  ),
                const SizedBox(height: 10),
                ZDialogButton.secondary(label: 'بی‌خیال', onTap: onCancel),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
