import 'dart:ui';

import 'eitaa_web_app.dart';

EitaaWebApp createEitaaWebApp() => const _NoEitaaWebApp();

class _NoEitaaWebApp implements EitaaWebApp {
  const _NoEitaaWebApp();

  @override
  String get initData => '';

  @override
  void start({required VoidCallback onBack}) {}

  @override
  void setBackButton({required bool visible}) {}

  @override
  void openLink(Uri url) {}

  @override
  void share(String text, {Uri? link}) {}
}
