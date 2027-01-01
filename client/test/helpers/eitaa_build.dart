import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/core/utils/platform_features.dart';

/// The rest of this test (or of the group, from `setUp`) runs as the Eitaa build.
void asEitaaBuild() {
  PlatformFeatures.debugIsWeb = true;
  PlatformFeatures.debugEitaa = true;
  addTearDown(() {
    PlatformFeatures.debugIsWeb = null;
    PlatformFeatures.debugEitaa = null;
  });
}
