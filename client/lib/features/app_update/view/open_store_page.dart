import 'package:flutter/widgets.dart';
import 'package:wordchain/core/widgets/z_toast.dart';
import 'package:wordchain/features/app_update/data/app_store_launcher.dart';

/// Opens the store page of the new version; a toast says so when neither the
/// store app nor a browser would open (the player can still go there by hand).
Future<void> openStorePage(
  BuildContext context,
  AppStoreLauncher launcher, {
  String storeUrl = '',
}) async {
  final opened = await launcher.open(storeUrl: storeUrl);
  if (opened || !context.mounted) return;
  ZToast.show(
    context,
    'بازار باز نشد. خودت از کافه‌بازار آپدیت کن.',
    kind: ZToastKind.error,
  );
}
