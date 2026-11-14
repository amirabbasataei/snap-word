import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wordchain/core/di/injection.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/theme/app_typography.dart';
import 'package:wordchain/core/utils/error_messages.dart';
import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/core/widgets/z_dialog.dart';
import 'package:wordchain/core/widgets/z_form_dialog.dart';
import 'package:wordchain/core/widgets/z_mascot.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/auth/data/auth_repository.dart';
import 'package:wordchain/features/auth/view/widgets/edit_username_dialog.dart';

/// How the username dialog ended.
enum UsernameAccountResult {
  /// The account was made and the player is signed in.
  created,

  /// «قبلاً ثبت‌نام کردی؟»: they have an account on a phone number.
  signIn,

  /// Closed without doing anything.
  cancelled,
}

/// The username dialog on its own; most callers want `ensureAccount`
/// (`auth_gate.dart`).
Future<UsernameAccountResult> showUsernameAccountDialog(
  BuildContext context,
) async =>
    await showZDialog<UsernameAccountResult>(
      context,
      builder: (_) => const UsernameAccountDialog(),
    ) ??
    UsernameAccountResult.cancelled;

class UsernameAccountDialog extends StatefulWidget {
  const UsernameAccountDialog({super.key});

  @override
  State<UsernameAccountDialog> createState() => _UsernameAccountDialogState();
}

class _UsernameAccountDialogState extends State<UsernameAccountDialog> {
  final _controller = TextEditingController();
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String get _name => _controller.text.trim();
  bool get _lengthOk =>
      _name.runes.length >= UsernameRules.minLength &&
      _name.runes.length <= UsernameRules.maxLength;
  bool get _charsOk => _name.isNotEmpty && UsernameRules.chars.hasMatch(_name);
  bool get _canSubmit => _lengthOk && _charsOk && !_submitting;

  Future<void> _submit() async {
    if (!_canSubmit) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await getIt<AuthCubit>().createUsernameAccount(_name);
      if (!mounted) return;
      Navigator.of(context).pop(UsernameAccountResult.created);
    } on AuthException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = errorMessageFor(e.code);
      });
    } on NetworkException catch (_) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = networkErrorMessage;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final charsBad = _name.isNotEmpty && !_charsOk;
    final message = _error ?? (charsBad ? 'فقط حرف، عدد و _ می‌شه' : null);
    final bad = message != null;
    return ZFormDialog(
      mood: bad ? ZMascotMood.surprised : ZMascotMood.thinking,
      pillText: 'بازی آنلاین',
      pillAccent: ZDialogAccent.indigo,
      title: 'اسمت چیه؟',
      body: 'یه نام کاربری بذار تا دوستات پیدات کنن. شماره نمی‌خوایم.',
      panel: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ZDialogField(
            border: bad ? z.coral : null,
            child: Row(
              textDirection: TextDirection.ltr,
              children: [
                const UsernameAtBadge(),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _controller,
                    autofocus: true,
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.left,
                    maxLength: UsernameRules.maxLength,
                    inputFormatters: [
                      FilteringTextInputFormatter.deny(RegExp(r'\s')),
                    ],
                    onChanged: (_) => setState(() => _error = null),
                    onSubmitted: (_) => _submit(),
                    cursorColor: z.indigo,
                    style: ZTypography.cardTitle.copyWith(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: z.ink,
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                      counterText: '',
                      hintText: 'username',
                      hintStyle: TextStyle(color: z.ink40),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  '${toPersianDigits(_name.runes.length)}/${toPersianDigits(UsernameRules.maxLength)}',
                  textDirection: TextDirection.rtl,
                  style: ZTypography.metaLabel.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: z.ink60,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              UsernameRuleChip(
                label:
                    '${toPersianDigits(UsernameRules.minLength)} تا ${toPersianDigits(UsernameRules.maxLength)} نویسه',
                pass: _lengthOk,
              ),
              UsernameRuleChip(label: 'حرف، عدد و _', pass: _charsOk),
            ],
          ),
          if (bad) ...[
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: ZTypography.metaLabel.copyWith(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                height: 1.5,
                color: context.zs.coralInk,
              ),
            ),
          ],
          const SizedBox(height: 4),
          // Someone who already signed up with a phone number (a new install,
          // a new phone) gets to their account from here.
          Semantics(
            button: true,
            child: InkWell(
              onTap:
                  _submitting
                      ? null
                      : () => Navigator.of(
                        context,
                      ).pop(UsernameAccountResult.signIn),
              borderRadius: BorderRadius.circular(12),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Center(
                  child: Text(
                    'قبلاً ثبت‌نام کردی؟ وارد شو',
                    textAlign: TextAlign.center,
                    style: ZTypography.metaLabel.copyWith(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: z.indigo,
                      decoration: TextDecoration.underline,
                      decorationColor: z.indigo,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      primaryLabel: _submitting ? '...' : 'شروع',
      primaryAccent: ZDialogAccent.indigo,
      onPrimary: _canSubmit ? _submit : null,
      secondaryLabel: 'بی‌خیال',
      onSecondary:
          () => Navigator.of(context).pop(UsernameAccountResult.cancelled),
    );
  }
}
