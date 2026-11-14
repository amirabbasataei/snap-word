import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:wordchain/core/di/injection.dart';
import 'package:wordchain/core/widgets/z_toast.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/auth/view/widgets/username_account_dialog.dart';

/// Online features (the lobby, friends, boards, the Daily) need an account, but
/// the account is only a username: no phone number and no code. Returns true
/// when the player is signed in — already, or because they just made an
/// account here — and the caller carries on to its page. A returning player
/// who picks «وارد شو» is sent to the phone sign-in, which brings them back to
/// [returnTo]; the answer is then false.
Future<bool> ensureAccount(
  BuildContext context, {
  required String returnTo,
}) async {
  if (getIt<AuthCubit>().state is AuthAuthenticated) return true;
  final result = await showUsernameAccountDialog(context);
  if (result == UsernameAccountResult.signIn && context.mounted) {
    context.push('/login?return=${Uri.encodeComponent(returnTo)}');
  }
  return result == UsernameAccountResult.created;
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
