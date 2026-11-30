import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_config.dart';
import 'api_exception.dart';
import 'token_store.dart';

BaseOptions _apiOptions(String baseUrl) {
  return BaseOptions(
    baseUrl: '$baseUrl/api/v1',
    connectTimeout: const Duration(seconds: 25),
    sendTimeout: const Duration(seconds: 30),
    receiveTimeout: const Duration(seconds: 45),
    headers: const <String, String>{'Accept': 'application/json'},
  );
}

class ApiClient {
  ApiClient({
    required String baseUrl,
    String? fallbackBaseUrl,
    required TokenStore tokenStore,
    Dio? dio,
    Dio? refreshDio,
  }) : _tokenStore = tokenStore,
       _dio = dio ?? Dio(_apiOptions(baseUrl)),
       _refreshDio = refreshDio ?? Dio(_apiOptions(baseUrl)),
       _fallbackApiBaseUrl =
           (fallbackBaseUrl == null || fallbackBaseUrl.trim().isEmpty)
           ? null
           : '${fallbackBaseUrl.trim()}/api/v1' {
    _dio.interceptors.add(
      InterceptorsWrapper(onRequest: _onRequest, onError: _onError),
    );
  }

  final TokenStore _tokenStore;
  final Dio _dio;
  final Dio _refreshDio;
  final String? _fallbackApiBaseUrl;
  Future<String?>? _refreshFuture;

  Dio get dio => _dio;

  /// API base URLs (with the /api/v1 suffix) in failover order: primary
  /// first, then the configured fallback. WebSocket clients rotate through
  /// these when a connection drops.
  List<String> get candidateApiBaseUrls {
    final fallback = _fallbackApiBaseUrl;
    return <String>[
      _dio.options.baseUrl,
      if (fallback != null) fallback,
    ];
  }

  Future<void> _onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    if (options.extra['anonymous'] == true) {
      handler.next(options);
      return;
    }
    final accessToken = await _tokenStore.readAccessToken();
    if (accessToken != null) {
      options.headers['Authorization'] = 'Bearer $accessToken';
    }
    handler.next(options);
  }

  Future<void> _onError(
    DioException error,
    ErrorInterceptorHandler handler,
  ) async {
    final request = error.requestOptions;
    final shouldRefresh =
        error.response?.statusCode == 401 &&
        request.extra['anonymous'] != true &&
        request.extra['retried'] != true &&
        !request.path.endsWith('/auth/refresh');
    if (!shouldRefresh) {
      if (_shouldRetryOnFallback(error)) {
        request.extra['fallback_tried'] = true;
        request.baseUrl = _fallbackApiBaseUrl!;
        try {
          final response = await _dio.fetch<Object?>(request);
          handler.resolve(response);
        } on DioException catch (retryError) {
          handler.next(retryError);
        }
        return;
      }
      handler.next(error);
      return;
    }

    final accessToken = await _refreshAccessToken();
    if (accessToken == null) {
      handler.next(error);
      return;
    }

    request.extra['retried'] = true;
    request.headers['Authorization'] = 'Bearer $accessToken';
    try {
      final response = await _dio.fetch<Object?>(request);
      handler.resolve(response);
    } on DioException catch (retryError) {
      handler.next(retryError);
    }
  }

  /// True when the request may be retried once against the fallback origin.
  ///
  /// Failures before the server could process the request (connect errors,
  /// connect timeouts, TLS failures) are safe to retry for any method.
  /// Timeouts after sending and 5xx responses are only retried for reads, so
  /// a retried POST can never double-submit.
  bool _shouldRetryOnFallback(DioException error) {
    final fallback = _fallbackApiBaseUrl;
    if (fallback == null) {
      return false;
    }
    final request = error.requestOptions;
    if (request.extra['fallback_tried'] == true) {
      return false;
    }
    if (request.baseUrl != _dio.options.baseUrl) {
      return false;
    }
    final response = error.response;
    if (response == null) {
      return switch (error.type) {
        DioExceptionType.connectionError ||
        DioExceptionType.connectionTimeout ||
        DioExceptionType.badCertificate => true,
        _ => _isReadMethod(request.method),
      };
    }
    final status = response.statusCode ?? 0;
    return status >= 500 && _isReadMethod(request.method);
  }

  static bool _isReadMethod(String method) {
    return const <String>{'GET', 'HEAD', 'OPTIONS'}.contains(
      method.toUpperCase(),
    );
  }

  Future<String?> _refreshAccessToken() {
    final activeRefresh = _refreshFuture;
    if (activeRefresh != null) {
      return activeRefresh;
    }
    final refresh = _performRefresh();
    _refreshFuture = refresh;
    return refresh.whenComplete(() => _refreshFuture = null);
  }

  Future<String?> _performRefresh() async {
    final refreshToken = await _tokenStore.readRefreshToken();
    if (refreshToken == null) {
      return null;
    }
    try {
      final response = await _refreshDio.post<Map<String, dynamic>>(
        '/auth/refresh',
        data: <String, dynamic>{'refresh_token': refreshToken},
      );
      final data = response.data;
      final accessToken = data?['access_token'] as String?;
      final rotatedRefreshToken = data?['refresh_token'] as String?;
      if (accessToken == null || rotatedRefreshToken == null) {
        await _tokenStore.clear();
        return null;
      }
      await _tokenStore.save(
        accessToken: accessToken,
        refreshToken: rotatedRefreshToken,
      );
      return accessToken;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 400 || status == 401 || status == 403) {
        await _tokenStore.clear();
      }
      return null;
    }
  }

  ApiException mapError(Object error) {
    if (error is ApiException) {
      return error;
    }
    if (error is DioException) {
      final response = error.response;
      final payload = response?.data;
      return ApiException(
        message: _networkMessage(error, payload),
        statusCode: response?.statusCode,
        payload: payload,
        retryAfterSeconds: _parseRetryAfter(response?.headers),
      );
    }
    return ApiException(message: error.toString());
  }

  String _networkMessage(DioException error, Object? payload) {
    if (payload is Map) {
      return _extractMessage(payload);
    }
    return switch (error.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout =>
        'الخادم استغرق وقتًا أطول من المتوقع. حاول مرة أخرى.',
      DioExceptionType.connectionError =>
        'تعذر الوصول إلى الخادم. تحقق من الإنترنت وحاول مجددًا.',
      _ => 'تعذر الاتصال بالخادم. حاول مرة أخرى.',
    };
  }

  String _extractMessage(Object? payload) {
    const fallback = 'تعذر الاتصال بالخادم. حاول مرة أخرى.';
    if (payload is! Map) {
      return fallback;
    }
    final detail = payload['detail'];
    if (detail is String && detail.trim().isNotEmpty) {
      final text = detail.trim();
      if (text == 'Authentication required' || text == 'Invalid or expired access token') {
        return 'انتهت الجلسة. يرجى تسجيل الدخول مرة أخرى.';
      }
      return text;
    }
    if (detail is Map) {
      final msg = detail['message'] ?? detail['msg'];
      if (msg is String && msg.trim().isNotEmpty) {
        return msg.trim();
      }
    }
    if (detail is List) {
      final messages = detail
          .map((item) {
            if (item is Map) {
              final message = item['msg'];
              if (message is String && message.trim().isNotEmpty) {
                return message.trim();
              }
            }
            return null;
          })
          .whereType<String>()
          .toList(growable: false);
      if (messages.isNotEmpty) {
        return messages.join('\n');
      }
    }
    return fallback;
  }

  int? _parseRetryAfter(Headers? headers) {
    if (headers == null) {
      return null;
    }
    return int.tryParse(headers.value('retry-after') ?? '');
  }
}

final apiClientProvider = Provider<ApiClient>((ref) {
  final config = ref.watch(appConfigProvider);
  final tokenStore = ref.watch(tokenStoreProvider);
  return ApiClient(
    baseUrl: config.apiBaseUrl,
    fallbackBaseUrl: config.apiFallbackUrlOrNull,
    tokenStore: tokenStore,
  );
});
