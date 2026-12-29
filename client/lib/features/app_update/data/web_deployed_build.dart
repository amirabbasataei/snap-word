import 'dart:convert';

import 'package:dio/dio.dart';

/// The build number of the web app the site hands out right now, read from the
/// `version.json` that `flutter build web` puts beside the page. Null when it
/// cannot be read.
class WebDeployedBuild {
  final Dio _dio;
  final Uri Function() _page;
  final DateTime Function() _now;

  WebDeployedBuild({Dio? dio, Uri Function()? page, DateTime Function()? now})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 10),
            ),
          ),
      _page = page ?? (() => Uri.base),
      _now = now ?? DateTime.now;

  Future<int?> read() async {
    try {
      final url = _page().resolve(
        'version.json?t=${_now().millisecondsSinceEpoch}',
      );
      final res = await _dio.getUri<String>(
        url,
        options: Options(responseType: ResponseType.plain),
      );
      final json = jsonDecode(res.data ?? '') as Map<String, dynamic>;
      return int.tryParse('${json['build_number']}');
    } catch (_) {
      return null;
    }
  }
}
