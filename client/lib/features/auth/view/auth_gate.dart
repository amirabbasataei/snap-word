import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:wordchain/core/di/injection.dart';
import 'package:wordchain/core/utils/error_messages.dart';
import 'package:wordchain/core/utils/platform_features.dart';
import 'package:wordchain/core/widgets/z_toast.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/auth/data/auth_repository.dart';
import 'package:wordchain/features/auth/view/widgets/username_account_dialog.dart';

/// Online features (the lobby, friends, boards, the Daily) need an account, but
/// the account is only a username: no phone number and no code. Returns true
/// when the player is signed in — already, or because they just made an
/// account here — and the caller carries on to its page. A returning player
/// who picks «وارد شو» is sent to the phone sign-in, which brings them back to
/// [returnTo]; the answer is then false.
///
/// In Eitaa there is nothing to ask: the player was signed in at the start, and
/// a guest is one whose sign-in failed then, so it is tried again.
Future<bool> ensureAccount(
  BuildContext context, {
  required String returnTo,
}) async {
  if (getIt<AuthCubit>().state is AuthAuthenticated) return true;
  if (!PlatformFeatures.ownSignIn) return _signInWithEitaa(context);
  final result = await showUsernameAccountDialog(context);
  if (result == UsernameAccountResult.signIn && context.mounted) {
    context.push('/login?return=${Uri.encodeComponent(returnTo)}');
  }
  if (result != UsernameAccountResult.created) return false;
  final auth = getIt<AuthCubit>().state;
  if (context.mounted && auth is AuthAuthenticated && auth.coins > 0) {
    ZToast.show(
      context,
      usernameAccountWelcomeMessage(auth.coins),
      message: 'با اینا می‌تونی با دوستت بازی کنی.',
      kind: ZToastKind.success,
    );
  }
  return true;
}

Future<bool> _signInWithEitaa(BuildContext context) async {
  String error;
  try {
    await getIt<AuthCubit>().signInWithEitaa();
    return true;
  } on AuthException catch (e) {
    error = e.message;
  } on NetworkException catch (e) {
    error = e.message;
  }
  if (context.mounted) {
    ZToast.show(context, error, kind: ZToastKind.error);
  }
  return false;
}

/// Buying coins or a subscription is the one thing that needs a phone number:
/// a purchase must belong to an account the player can get back. Returns true
/// when the account has one. Otherwise the player is told why and sent to the
/// phone sign-in, which attaches the number to this same account (a guest
/// simply signs up there) and returns to [returnTo]; the answer is then false.
bool ensurePhone(BuildContext context, {required String returnTo}) {
  final auth = getIt<AuthCubit>().state;
  if (auth is AuthAuthenticated && auth.hasPhone) return true;
  if (auth is AuthAuthenticated) {
    ZToast.show(
      context,
      'برای خرید باید شمارهٔ موبایلت رو ثبت کنی',
      message: 'اینجوری خریدت به حسابت وصل می‌مونه و گم نمی‌شه.',
      kind: ZToastKind.info,
    );
  }
  context.push('/login?return=${Uri.encodeComponent(returnTo)}');
  return false;
}
