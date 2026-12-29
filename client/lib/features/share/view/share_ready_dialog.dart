import 'package:flutter/widgets.dart';
import 'package:wordchain/core/widgets/z_dialog.dart';
import 'package:wordchain/core/widgets/z_form_dialog.dart';
import 'package:wordchain/core/widgets/z_mascot.dart';

/// Web only: the result image is made, but the browser wants a new tap before
/// it opens its share sheet. [onShare] runs inside that tap.
Future<void> showShareReadyDialog(
  BuildContext context, {
  required VoidCallback onShare,
}) => showZDialog<void>(
  context,
  builder:
      (ctx) => ZFormDialog(
        mood: ZMascotMood.happy,
        pillText: 'اشتراک‌گذاری',
        pillAccent: ZDialogAccent.teal,
        title: 'عکس نتیجه آماده‌ست',
        body: 'بفرستش برای دوستات یا بذارش تو استوری.',
        primaryLabel: 'بفرست',
        primaryAccent: ZDialogAccent.teal,
        onPrimary: () {
          onShare();
          Navigator.of(ctx).pop();
        },
        secondaryLabel: 'بی‌خیال',
        onSecondary: () => Navigator.of(ctx).pop(),
      ),
);
