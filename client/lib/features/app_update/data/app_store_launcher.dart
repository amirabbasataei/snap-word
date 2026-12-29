import 'package:logger/logger.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wordchain/core/services/legal_links.dart';

/// Opens the store page where the player installs the new version; on the web
/// it reloads the page instead ([reload]).
///
/// Without an explicit link from the release, Cafe Bazaar's own app is tried
/// first (`bazaar://details`) and its web page is the fallback for a phone
/// without the Bazaar app.
class AppStoreLauncher {
  static const packageName = 'com.ataei.zanjir';
  static final bazaarApp = Uri.parse('bazaar://details?id=$packageName');
  static final bazaarWeb = Uri.parse('https://cafebazaar.ir/app/$packageName');

  final UrlOpener _open;
  final void Function()? _reload;
  final Logger _log = Logger();

  AppStoreLauncher({UrlOpener? opener, void Function()? reload})
    : _open = opener ?? _launchExternally,
      _reload = reload;

  static Future<bool> _launchExternally(Uri url) =>
      launchUrl(url, mode: LaunchMode.externalApplication);

  /// True when some store page was opened. Never throws.
  Future<bool> open({String? storeUrl}) async {
    final reload = _reload;
    if (reload != null) {
      reload();
      return true;
    }
    final custom = Uri.tryParse((storeUrl ?? '').trim());
    final targets = [
      if (custom != null && custom.hasScheme)
        custom
      else ...[
        bazaarApp,
        bazaarWeb,
      ],
    ];
    for (final url in targets) {
      try {
        if (await _open(url)) return true;
      } catch (e) {
        _log.w('Could not open $url: $e');
      }
    }
    return false;
  }
}
