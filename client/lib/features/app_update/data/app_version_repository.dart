import 'package:dio/dio.dart';
import 'package:wordchain/core/network/api_endpoints.dart';
import 'package:wordchain/core/utils/error_messages.dart';
import 'package:wordchain/features/app_update/data/app_version_models.dart';
import 'package:wordchain/features/auth/data/auth_repository.dart';

/// Asks the server whether this build is current (`GET /app/version`).
class AppVersionRepository {
  final Dio _dio;

  AppVersionRepository({required Dio dio}) : _dio = dio;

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
      return VersionCheck.fromJson(data);
    } on DioException catch (e) {
      throw NetworkException(apiErrorMessage(e));
    }
  }
}
