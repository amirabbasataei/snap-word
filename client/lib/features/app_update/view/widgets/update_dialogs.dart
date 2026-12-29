import 'package:flutter/material.dart';
import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/core/utils/platform_features.dart';
import 'package:wordchain/core/widgets/z_dialog.dart';
import 'package:wordchain/core/widgets/z_form_dialog.dart';
import 'package:wordchain/core/widgets/z_mascot.dart';
import 'package:wordchain/features/app_update/data/app_version_models.dart';
import 'package:wordchain/features/app_update/view/widgets/release_notes_panel.dart';

String _versionPill(ReleaseNotes release) =>
    'نسخهٔ ${toPersianDigits(release.versionName)}';

/// The launch dialog for a mandatory update: it cannot be dismissed (no
/// barrier tap, no back button), and its one button opens the store (the web
/// app reloads). It stays up until the new version starts.
Future<void> showMandatoryUpdateDialog(
  BuildContext context, {
  required ReleaseNotes latest,
  required VoidCallback onUpdate,
}) => showZDialog<void>(
  context,
  barrierDismissible: false,
  builder:
      (ctx) => PopScope(
        canPop: false,
        child: ZFormDialog(
          mood: ZMascotMood.surprised,
          pillText: _versionPill(latest),
          pillAccent: ZDialogAccent.coral,
          title: 'باید آپدیت کنی!',
          body:
              PlatformFeatures.storeUpdates
                  ? 'این نسخه قدیمی شده. برای ادامهٔ بازی، نسخهٔ جدید رو نصب کن.'
                  : 'این نسخه قدیمی شده. دکمه رو بزن تا نسخهٔ جدید باز بشه.',
          panel:
              latest.changes.isEmpty
                  ? null
                  : ReleaseNotesPanel(changes: latest.changes),
          primaryLabel: 'آپدیت',
          primaryAccent: ZDialogAccent.teal,
          onPrimary: onUpdate,
        ),
      ),
);

/// Shown once after the player updated: what the installed version changed,
/// in the admin's own words.
Future<void> showWhatsNewDialog(
  BuildContext context, {
  required ReleaseNotes release,
}) => showZDialog<void>(
  context,
  builder:
      (ctx) => ZFormDialog(
        mood: ZMascotMood.happy,
        pillText: _versionPill(release),
        pillAccent: ZDialogAccent.teal,
        title: 'آپدیت شد!',
        body: 'این چیزا تو این نسخه عوض شده:',
        panel: ReleaseNotesPanel(changes: release.changes),
        primaryLabel: 'باشه',
        primaryAccent: ZDialogAccent.teal,
        onPrimary: () => Navigator.of(ctx).pop(),
      ),
);
