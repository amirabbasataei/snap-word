import 'package:flutter/material.dart';
import 'package:wordchain/core/di/injection.dart';
import 'package:wordchain/core/theme/app_game_metrics.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/theme/app_typography.dart';
import 'package:wordchain/core/utils/avatar_initial.dart';
import 'package:wordchain/core/utils/error_messages.dart';
import 'package:wordchain/core/widgets/z_dialog.dart';
import 'package:wordchain/core/widgets/z_disc_avatar.dart';
import 'package:wordchain/core/widgets/z_toast.dart';
import 'package:wordchain/features/friends/data/friends_repository.dart';
import 'package:wordchain/features/friends/view/widgets/friends_parts.dart';

/// The whole «add this player» flow for a name tapped in a list (leaderboard
/// rows, podium): the confirm dialog, then `POST /friends/request`, then a
/// toast with the outcome. Does nothing when the player backs out.
///
/// The Friends tab keeps its own path (`FriendsCubit.sendFriendRequest`, which
/// also reloads its list); the lists that call this have no friends state to
/// refresh, and the Friends tab reloads whenever it is opened.
Future<void> promptFriendRequest(
  BuildContext context, {
  required String username,
  String? avatarId,
}) async {
  final send = await showFriendRequestDialog(
    context,
    username: username,
    avatarId: avatarId,
  );
  if (!send || !context.mounted) return;
  try {
    await getIt<FriendsRepository>().sendFriendRequest(username);
    if (!context.mounted) return;
    ZToast.show(
      context,
      friendRequestSentMessage(username),
      kind: ZToastKind.success,
    );
  } on FriendsException catch (e) {
    if (!context.mounted) return;
    ZToast.show(context, e.message, kind: ZToastKind.error);
  } catch (_) {
    if (!context.mounted) return;
    ZToast.show(context, genericErrorMessage, kind: ZToastKind.error);
  }
}

/// Resolves to true only for «ارسال درخواست»; «بی‌خیال», the scrim and back
/// all give false.
Future<bool> showFriendRequestDialog(
  BuildContext context, {
  required String username,
  String? avatarId,
}) async {
  final send = await showZDialog<bool>(
    context,
    builder:
        (dialogContext) => FriendRequestDialog(
          username: username,
          avatarId: avatarId,
          onConfirm: () => Navigator.of(dialogContext).pop(true),
          onCancel: () => Navigator.of(dialogContext).pop(false),
        ),
  );
  return send ?? false;
}

class FriendRequestDialog extends StatelessWidget {
  final String username;
  final String? avatarId;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  const FriendRequestDialog({
    super.key,
    required this.username,
    required this.onConfirm,
    required this.onCancel,
    this.avatarId,
  });

  /// The name goes in a bidi isolate so a Latin username cannot reorder the
  /// Persian around it.
  static String titleFor(String username) =>
      '${isolate(username)} رو به دوستات اضافه کنی؟';

  static const body =
      'براش درخواست دوستی می‌ره. وقتی قبول کنه، می‌تونی به بازی دعوتش کنی.';

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final title = titleFor(username);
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
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 10,
                  child: ZDialogButton.secondary(
                    label: 'بی‌خیال',
                    onTap: onCancel,
                    height: 54,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 16,
                  child: ZDialogButton.primary(
                    label: 'ارسال درخواست',
                    onTap: onConfirm,
                    height: 54,
                    radius: 18,
                    depth: ZGame.depthSm + 1,
                    fontSize: 16,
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
