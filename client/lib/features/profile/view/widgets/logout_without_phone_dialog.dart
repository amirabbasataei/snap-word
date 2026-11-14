import 'package:flutter/material.dart';
import 'package:wordchain/core/widgets/z_dialog.dart';
import 'package:wordchain/core/widgets/z_form_dialog.dart';
import 'package:wordchain/core/widgets/z_mascot.dart';

/// What a player with a username-only account chose when asking to log out.
enum LogoutWithoutPhoneChoice { addPhone, logout }

/// Logging out of an account with no phone number loses it for good: nothing
/// can sign back in to it. Says so and offers the number first. Null when the
/// dialog was dismissed.
Future<LogoutWithoutPhoneChoice?> showLogoutWithoutPhoneDialog(
  BuildContext context,
) => showZDialog<LogoutWithoutPhoneChoice>(
  context,
  builder:
      (ctx) => ZFormDialog(
        mood: ZMascotMood.surprised,
        pillText: 'خروج از حساب',
        pillAccent: ZDialogAccent.coral,
        title: 'این حساب رو از دست می‌دی!',
        body:
            'به این حساب شماره‌ای وصل نیست، پس بعد از خروج نمی‌تونی برگردی '
            'و سکه‌ها و پیشرفتت از بین می‌رن.',
        primaryLabel: 'ثبت شماره',
        primaryAccent: ZDialogAccent.teal,
        onPrimary:
            () => Navigator.of(ctx).pop(LogoutWithoutPhoneChoice.addPhone),
        secondaryLabel: 'خروج',
        onSecondary:
            () => Navigator.of(ctx).pop(LogoutWithoutPhoneChoice.logout),
      ),
);
