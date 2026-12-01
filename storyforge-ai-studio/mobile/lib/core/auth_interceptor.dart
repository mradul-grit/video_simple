import 'package:dio/dio.dart';

/// Gives a request a token that is valid now ([force] refreshes it first); null = none.
typedef TokenRefresh = Future<String?> Function({bool force});

/// Keeps signed-in requests working across token expiry:
///  - before a request that carries a bearer token, swaps in a token that is still valid
///    (after a cold start or a long pause the saved one has usually expired);
///  - if the server still answers 401, refreshes once and repeats the request.
/// Calls to signed storage URLs carry no Authorization header and are left alone.
class AuthRetryInterceptor extends Interceptor {
  AuthRetryInterceptor(this._dio, this._refresh);

  final Dio _dio;
  final TokenRefresh _refresh;

  @override
  Future<void> onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    // A retry already carries the token that was just refreshed: leave it.
    if (options.headers.containsKey('Authorization') && options.extra['sf_retried'] != true) {
      final t = await _refresh();
      if (t != null) options.headers['Authorization'] = 'Bearer $t';
    }
    handler.next(options);
  }

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final o = err.requestOptions;
    final canRetry =
        err.response?.statusCode == 401 &&
        o.headers.containsKey('Authorization') &&
        o.extra['sf_retried'] != true &&
        o.data is! Stream; // a consumed upload stream cannot be sent twice
    if (canRetry) {
      final t = await _refresh(force: true);
      if (t != null) {
        o.extra['sf_retried'] = true;
        o.headers['Authorization'] = 'Bearer $t';
        try {
          handler.resolve(await _dio.fetch<dynamic>(o));
          return;
        } on DioException catch (e) {
          handler.next(e);
          return;
        }
      }
    }
    handler.next(err);
  }
}
