import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_game_metrics.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/theme/app_typography.dart';
import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/widgets/z_dialog.dart';
import 'package:wordchain/features/app_update/data/app_version_models.dart';
import 'package:wordchain/features/app_update/view/widgets/release_notes_panel.dart';

/// «نسخهٔ جدید آماده‌ست»: shown on the profile tab while a newer version
/// exists, with the admin's change list and the «آپدیت» button that opens the
/// store. It is the optional-update counterpart of the launch dialog.
class ProfileUpdateCard extends StatelessWidget {
  final ReleaseNotes latest;
  final VoidCallback onUpdate;

  const ProfileUpdateCard({
    super.key,
    required this.latest,
    required this.onUpdate,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return ChunkyBox(
      fill: z.surface,
      depth: ZGame.depthMd,
      radius: 20,
      highlight: false,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              'نسخهٔ ${toPersianDigits(latest.versionName)} آماده‌ست',
              style: ZTypography.button.copyWith(
                fontSize: 15,
                height: 1.3,
                color: z.ink,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'آپدیت کن تا از تازه‌ترین تغییرات جا نمونی.',
            style: ZTypography.button.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              height: 1.5,
              color: z.ink60,
            ),
          ),
          if (latest.changes.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: z.wash,
                borderRadius: BorderRadius.circular(14),
              ),
              child: ReleaseNotesPanel(changes: latest.changes, maxHeight: 130),
            ),
          ],
          const SizedBox(height: 10),
          ZDialogButton.primary(
            label: 'آپدیت',
            onTap: onUpdate,
            accent: ZDialogAccent.teal,
            height: 48,
            fontSize: 17,
          ),
        ],
      ),
    );
  }
}
