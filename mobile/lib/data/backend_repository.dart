import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/network/api_client.dart';
import '../core/network/api_exception.dart';
import '../core/network/token_store.dart';
import '../domain/models.dart';
import 'websocket_helper/websocket_helper.dart';

class BackendRepository {
  BackendRepository({
    required ApiClient apiClient,
    required TokenStore tokenStore,
  }) : _apiClient = apiClient,
       _tokenStore = tokenStore;

  final ApiClient _apiClient;
  final TokenStore _tokenStore;

  Future<RegistrationResult> register({
    required String email,
    required String password,
    required String displayName,
    String avatarKey = 'avatar_01',
    String? referralCode,
  }) async {
    try {
      final response = await _apiClient.dio.post<Map<String, dynamic>>(
        '/auth/register',
        data: <String, dynamic>{
          'email': email.trim(),
          'password': password,
          'display_name': displayName.trim(),
          'avatar_key': avatarKey,
          if (referralCode != null && referralCode.trim().isNotEmpty)
            'referral_code': referralCode.trim(),
        },
        options: Options(extra: <String, dynamic>{'anonymous': true}),
      );
      return RegistrationResult.fromJson(_requiredData(response));
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<String> verifyEmail({required String email, required String code}) {
    return _anonymousMessage(
      path: '/auth/verify-email',
      data: <String, dynamic>{'email': email.trim(), 'code': code.trim()},
    );
  }

  Future<String> resendVerification(String email) {
    return _anonymousMessage(
      path: '/auth/resend-verification',
      data: <String, dynamic>{'email': email.trim()},
    );
  }

  Future<String> forgotPassword(String email) {
    return _anonymousMessage(
      path: '/auth/forgot-password',
      data: <String, dynamic>{'email': email.trim()},
    );
  }

  Future<String> resetPassword({
    required String email,
    required String code,
    required String newPassword,
  }) {
    return _anonymousMessage(
      path: '/auth/reset-password',
      data: <String, dynamic>{
        'email': email.trim(),
        'code': code.trim(),
        'new_password': newPassword,
      },
    );
  }

  Future<TokenPair> login({
    required String email,
    required String password,
  }) async {
    try {
      final response = await _apiClient.dio.post<Map<String, dynamic>>(
        '/auth/login',
        data: <String, dynamic>{'email': email.trim(), 'password': password},
        options: Options(extra: <String, dynamic>{'anonymous': true}),
      );
      final tokens = TokenPair.fromJson(_requiredData(response));
      await _tokenStore.save(
        accessToken: tokens.accessToken,
        refreshToken: tokens.refreshToken,
      );
      return tokens;
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<TokenPair> loginWithGoogle({
    required String idToken,
    String? referralCode,
  }) async {
    try {
      final response = await _apiClient.dio.post<Map<String, dynamic>>(
        '/auth/google',
        data: <String, dynamic>{
          'id_token': idToken,
          if (referralCode != null && referralCode.trim().isNotEmpty)
            'referral_code': referralCode.trim(),
        },
        options: Options(extra: <String, dynamic>{'anonymous': true}),
      );
      final tokens = TokenPair.fromJson(_requiredData(response));
      await _tokenStore.save(
        accessToken: tokens.accessToken,
        refreshToken: tokens.refreshToken,
      );
      return tokens;
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<void> logout() async {
    final refreshToken = await _tokenStore.readRefreshToken();
    try {
      if (refreshToken != null) {
        await _apiClient.dio.post<Map<String, dynamic>>(
          '/auth/logout',
          data: <String, dynamic>{'refresh_token': refreshToken},
        );
      }
    } on Object {
      // Local logout must still complete if the network is unavailable.
    } finally {
      await _tokenStore.clear();
    }
  }

  Future<UserProfile> getProfile() async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/profile/me',
      );
      return UserProfile.fromJson(_requiredData(response));
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<List<AvatarOption>> getAvatarOptions() async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/profile/avatars',
      );
      final payload = _requiredData(response);
      final rawItems = payload['avatars'];
      if (rawItems is! List) {
        throw const ApiException(message: 'قائمة الصور الرمزية غير صالحة.');
      }
      return rawItems
          .map((item) => AvatarOption.fromJson(_requiredMap(item)))
          .toList(growable: false);
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<UserProfile> updateProfile({
    required String displayName,
    required String avatarKey,
    String? bio,
  }) async {
    try {
      final response = await _apiClient.dio.patch<Map<String, dynamic>>(
        '/profile/me',
        data: <String, dynamic>{
          'display_name': displayName.trim(),
          'avatar_key': avatarKey,
          if (bio != null) 'bio': bio.trim(),
        },
      );
      return UserProfile.fromJson(_requiredData(response));
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<WalletSummary> getWallet() async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/wallet',
      );
      return WalletSummary.fromJson(_requiredData(response));
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<WalletHistoryPage> getWalletHistory({
    int limit = 20,
    int offset = 0,
  }) async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/wallet/history',
        queryParameters: <String, dynamic>{'limit': limit, 'offset': offset},
      );
      return WalletHistoryPage.fromJson(_requiredData(response));
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<List<MarketInstrument>> searchInstruments(
    String query, {
    int limit = 30,
  }) async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/market/instruments',
        queryParameters: <String, dynamic>{
          'query': query.trim().toUpperCase(),
          'limit': limit,
        },
      );
      final payload = _requiredData(response);
      final rawItems = payload['items'];
      if (rawItems is! List) {
        throw const ApiException(message: 'قائمة الأسهم غير صالحة.');
      }
      return rawItems
          .map((item) => MarketInstrument.fromJson(_requiredMap(item)))
          .toList(growable: false);
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<StockAnalysisResult> analyzeStock(String ticker) async {
    try {
      final response = await _apiClient.dio.post<Map<String, dynamic>>(
        '/stocks/${ticker.trim().toUpperCase()}/analysis',
        data: const <String, dynamic>{'language': 'ar'},
      );
      return StockAnalysisResult.fromJson(_requiredData(response));
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<Map<String, dynamic>?> getStockSignature(String ticker) async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/stocks/${ticker.trim().toUpperCase()}/signature',
      );
      return _requiredData(response);
    } on Object {
      return null;
    }
  }

  Future<StockAnalysisResult?> getLatestOwnedStockAnalysis(
    String ticker,
  ) async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/stocks/${ticker.trim().toUpperCase()}/analysis/latest',
      );
      return StockAnalysisResult.fromJson(_requiredData(response));
    } on DioException catch (error) {
      if (error.response?.statusCode == 404) {
        return null;
      }
      throw _apiClient.mapError(error);
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<MarketReportPreview?> getLatestReportPreview() async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/market/reports/latest/preview',
      );
      return MarketReportPreview.fromJson(_requiredData(response));
    } on DioException catch (error) {
      if (error.response?.statusCode == 404) {
        return null;
      }
      throw _apiClient.mapError(error);
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<MarketReportPreview?> getInvestmentReportPreview() async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/market/reports/investment/preview',
      );
      return MarketReportPreview.fromJson(_requiredData(response));
    } on DioException catch (error) {
      if (error.response?.statusCode == 404) {
        return null;
      }
      throw _apiClient.mapError(error);
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<MarketReport> getInvestmentReport() async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/market/reports/investment/latest',
      );
      return MarketReport.fromJson(_requiredData(response));
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<StockInvestmentAnalysis> getStockInvestmentAnalysis(
    String ticker,
  ) async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/stocks/$ticker/investment',
      );
      return StockInvestmentAnalysis.fromJson(_requiredData(response));
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<EarningsCalendarSnapshot> getEarningsCalendar(
    String ticker, {
    int days = 90,
  }) async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/market/earnings-calendar',
        queryParameters: <String, dynamic>{'ticker': ticker, 'days': days},
      );
      return EarningsCalendarSnapshot.fromJson(_requiredData(response));
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<StockInvestmentComparisonResult> compareStocksInvestment(
    List<String> tickers,
  ) async {
    try {
      final response = await _apiClient.dio.post<Map<String, dynamic>>(
        '/market/comparisons/investment',
        data: <String, dynamic>{'tickers': tickers},
      );
      return StockInvestmentComparisonResult.fromJson(_requiredData(response));
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<MarketReportHistory> getReportHistory() async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/market/reports/history',
      );
      return MarketReportHistory.fromJson(_requiredData(response));
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<MarketReport> getMarketReport(String reportId) async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/market/reports/$reportId',
      );
      return MarketReport.fromJson(_requiredData(response));
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<MarketQuotesSnapshot> getMarketQuotes() async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/market/quotes',
      );
      return MarketQuotesSnapshot.fromJson(_requiredData(response));
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Stream<MarketQuotesSnapshot> streamMarketQuotes() async* {
    // 1. First emit instant cached snapshot from REST endpoint
    try {
      final initial = await getMarketQuotes();
      yield initial;
    } catch (_) {
      // Continue to WebSocket even if initial REST fails
    }

    // 2. Connect to WebSocket stream for real-time live price push
    var wsAttempt = 0;
    while (true) {
      dynamic socket;
      Timer? pingTimer;
      try {
        final token = await _tokenStore.readAccessToken();
        final candidates = _apiClient.candidateApiBaseUrls;
        final rawBase = candidates[wsAttempt % candidates.length];
        final wsScheme = rawBase.startsWith('https') ? 'wss' : 'ws';
        final hostAndPath = rawBase.replaceFirst(RegExp(r'^https?://'), '');
        final urlBuffer = StringBuffer(
          '$wsScheme://$hostAndPath/market/quotes/stream',
        );
        if (token != null && token.isNotEmpty) {
          urlBuffer.write('?token=$token');
        }

        final uri = Uri.parse(urlBuffer.toString());
        socket = await connectWebSocketUri(
          uri,
          timeout: const Duration(seconds: 8),
        );

        // Periodically ping to keep socket alive
        pingTimer = Timer.periodic(const Duration(seconds: 15), (_) {
          try {
            socket?.add('ping');
          } catch (_) {}
        });

        final socketStream = socket as Stream<dynamic>;
        await for (final message in socketStream) {
          if (message is String) {
            if (message == 'pong') continue;
            try {
              final decoded = jsonDecode(message);
              if (decoded is Map<String, dynamic>) {
                yield MarketQuotesSnapshot.fromJson(decoded);
              }
            } catch (_) {}
          }
        }
      } catch (_) {
        // Fallback: On disconnect or connection error, fetch one REST snapshot and wait before reconnecting
        try {
          final fallback = await getMarketQuotes();
          yield fallback;
        } catch (_) {}
      } finally {
        wsAttempt += 1;
        pingTimer?.cancel();
        try {
          await socket?.close();
        } catch (_) {}
      }

      // Exponential or safe delay before reconnect
      await Future<void>.delayed(const Duration(seconds: 4));
    }
  }

  Future<MarketQuote> getMarketQuote(
    String ticker, {
    bool forceRefresh = false,
  }) async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/market/quotes/${ticker.trim().toUpperCase()}',
        queryParameters: <String, dynamic>{
          if (forceRefresh) 'force_refresh': 'true',
        },
      );
      return MarketQuote.fromJson(_requiredData(response));
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<MarketIndicesSnapshot> getMarketIndices() async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/market/indices',
      );
      return MarketIndicesSnapshot.fromJson(_requiredData(response));
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<MarketQuote> getMarketIndexQuote(String ticker) async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/market/indices/${ticker.trim().toUpperCase()}/quote',
      );
      return MarketQuote.fromJson(_requiredData(response));
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<StockAnalysisResult> analyzeMarketIndex(String ticker) async {
    try {
      final response = await _apiClient.dio.post<Map<String, dynamic>>(
        '/market/indices/${ticker.trim().toUpperCase()}/analysis',
        data: const <String, dynamic>{'language': 'ar'},
      );
      return StockAnalysisResult.fromJson(_requiredData(response));
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<StockAnalysisResult?> getLatestOwnedIndexAnalysis(
    String ticker,
  ) async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/market/indices/${ticker.trim().toUpperCase()}/analysis/latest',
      );
      return StockAnalysisResult.fromJson(_requiredData(response));
    } on DioException catch (error) {
      if (error.response?.statusCode == 404) {
        return null;
      }
      throw _apiClient.mapError(error);
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<MarketReportUnlockResult> unlockMarketReport(String reportId) async {
    try {
      final response = await _apiClient.dio.post<Map<String, dynamic>>(
        '/market/reports/$reportId/unlock',
      );
      return MarketReportUnlockResult.fromJson(_requiredData(response));
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<String> _anonymousMessage({
    required String path,
    required Map<String, dynamic> data,
  }) async {
    try {
      final response = await _apiClient.dio.post<Map<String, dynamic>>(
        path,
        data: data,
        options: Options(extra: <String, dynamic>{'anonymous': true}),
      );
      return (_requiredData(response)['message'] as String?) ??
          'تم تنفيذ الطلب.';
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  Future<ReferralStats> getReferralStats() async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/referrals/me',
      );
      return ReferralStats.fromJson(_requiredData(response));
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  /// `GET /watchlist` — قائمة متابعة المستخدم.
  Future<WatchlistSnapshot> getWatchlist() async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/watchlist',
      );
      return WatchlistSnapshot.fromJson(_requiredData(response));
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }

  /// `POST /watchlist` — إضافة رمز واحد للمتابعة.
  /// الباك إند يرجع العنصر المضاف فقط، لذلك نعيد جلب القائمة كاملة.
  Future<WatchlistSnapshot> addToWatchlist(String ticker) async {
    try {
      await _apiClient.dio.post<Map<String, dynamic>>(
        '/watchlist',
        data: <String, dynamic>{'ticker': ticker},
      );
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
    return getWatchlist();
  }

  /// `DELETE /watchlist/{ticker}` — إزالة رمز من المتابعة (204 بدون محتوى).
  Future<WatchlistSnapshot> removeFromWatchlist(String ticker) async {
    try {
      await _apiClient.dio.delete<Map<String, dynamic>>(
        '/watchlist/$ticker',
      );
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
    return getWatchlist();
  }

  /// `POST /watchlist/{ticker}/refresh` — تحديث إشارة رمز في المتابعة.
  Future<WatchlistSnapshot> refreshWatchlistSignal(String ticker) async {
    try {
      await _apiClient.dio.post<Map<String, dynamic>>(
        '/watchlist/$ticker/refresh',
      );
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
    return getWatchlist();
  }

  /// `GET /portfolio/analytics` — تحليلات المحفظة (ارتباط/تنويع/قطاعات).
  Future<PortfolioAnalyticsSnapshot> getPortfolioAnalytics() async {
    try {
      final response = await _apiClient.dio.get<Map<String, dynamic>>(
        '/portfolio/analytics',
      );
      return PortfolioAnalyticsSnapshot.fromJson(_requiredData(response));
    } on Object catch (error) {
      throw _apiClient.mapError(error);
    }
  }
}

Map<String, dynamic> _requiredData(Response<Map<String, dynamic>> response) {
  final data = response.data;
  if (data == null) {
    throw const ApiException(message: 'استجابة الخادم غير صالحة.');
  }
  return data;
}

Map<String, dynamic> _requiredMap(Object? value) {
  if (value is Map<String, dynamic>) {
    return value;
  }
  if (value is Map) {
    return value.map((key, item) => MapEntry(key.toString(), item));
  }
  throw const ApiException(message: 'صيغة البيانات غير صالحة.');
}

final backendRepositoryProvider = Provider<BackendRepository>((ref) {
  return BackendRepository(
    apiClient: ref.watch(apiClientProvider),
    tokenStore: ref.watch(tokenStoreProvider),
  );
});
