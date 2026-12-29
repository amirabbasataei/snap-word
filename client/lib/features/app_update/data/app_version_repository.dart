import 'package:dio/dio.dart';
import 'package:wordchain/core/network/api_endpoints.dart';
import 'package:wordchain/core/utils/error_messages.dart';
import 'package:wordchain/features/app_update/data/app_version_models.dart';
import 'package:wordchain/features/auth/data/auth_repository.dart';

/// Asks the server whether this build is current (`GET /app/version`).
class AppVersionRepository {
  final Dio _dio;

  /// Web only: the build the site hands out now ([WebDeployedBuild.read]).
  final Future<int?> Function()? _deployedBuild;

  AppVersionRepository({
    required Dio dio,
    Future<int?> Function()? deployedBuild,
  }) : _dio = dio,
       _deployedBuild = deployedBuild;

  Future<VersionCheck> check(int build) async {
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        ApiEndpoints.appVersion,
        queryParameters: {'build': build},
      );
      final data = res.data?['data'];
      if (data is! Map<String, dynamic>) {
        throw const NetworkException('پاسخ نسخه خراب بود');
      }
      return _reachable(VersionCheck.fromJson(data), build);
    } on DioException catch (e) {
      throw NetworkException(apiErrorMessage(e));
    }
  }

  /// Releases are registered for the store. On the web a newer one counts only
  /// once the site serves a newer build too: until then a reload brings the same
  /// page back, and a mandatory release would lock the player out for good.
  Future<VersionCheck> _reachable(VersionCheck check, int build) async {
    final deployedBuild = _deployedBuild;
    if (deployedBuild == null || !check.updateAvailable) return check;
    final deployed = await deployedBuild();
    if (deployed != null && deployed > build) return check;
    return VersionCheck(current: check.current);
  }
}
