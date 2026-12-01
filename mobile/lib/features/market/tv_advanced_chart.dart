import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/network/api_client.dart';

/// TradingView Advanced Charts host (Android/iOS WebView).
///
/// The library files are not in the repo (TradingView licence): until
/// `assets/chart/tv/charting_library/` exists this widget reports
/// [onUnavailable] and the caller keeps the Lightweight Charts chart.
///
/// The page has no token and no network of its own. It asks this widget for
/// candles over the `SahmiBridge` channel, and live prices are pushed in with
/// [TvAdvancedChartController.pushTick].
class TvAdvancedChart extends ConsumerStatefulWidget {
  const TvAdvancedChart({
    super.key,
    required this.ticker,
    required this.height,
    this.controller,
    this.onUnavailable,
  });

  final String ticker;
  final double height;
  final TvAdvancedChartController? controller;
  final VoidCallback? onUnavailable;

  @override
  ConsumerState<TvAdvancedChart> createState() => _TvAdvancedChartState();
}

class TvAdvancedChartController {
  WebViewController? _web;

  void pushTick(double price, {double? volume}) {
    final seconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    _web?.runJavaScript(
      'window.sahmiTick && window.sahmiTick($price, $seconds, ${volume ?? 0});',
    );
  }
}

class _TvAdvancedChartState extends ConsumerState<TvAdvancedChart> {
  late final WebViewController _web;
  bool _unavailable = false;

  @override
  void initState() {
    super.initState();
    if (kIsWeb ||
        !(defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS)) {
      _markUnavailable();
      return;
    }
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('SahmiBridge', onMessageReceived: _onBridge)
      ..setNavigationDelegate(
        NavigationDelegate(onPageFinished: (_) => _start()),
      )
      ..loadFlutterAsset('assets/chart/tv/host.html');
    widget.controller?._web = _web;
  }

  void _start() {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ticker = jsonEncode(widget.ticker.trim().toUpperCase());
    _web.runJavaScript(
      "window.sahmiStart($ticker, '${dark ? 'dark' : 'light'}', 'ar');",
    );
  }

  void _markUnavailable() {
    if (_unavailable) return;
    _unavailable = true;
    scheduleMicrotask(() => widget.onUnavailable?.call());
  }

  Future<void> _onBridge(JavaScriptMessage message) async {
    final Map<String, dynamic> msg;
    try {
      msg = jsonDecode(message.message) as Map<String, dynamic>;
    } on Object {
      return;
    }
    final type = msg['type'];
    final id = msg['id'];
    if (type == 'library_missing') return _markUnavailable();
    if (type == 'ready' || id is! int || id == 0) return;
    Object payload;
    try {
      if (type == 'candles') {
        final params = (msg['params'] as Map).cast<String, dynamic>();
        final ticker = '${params['ticker']}'.toUpperCase();
        final response = await ref
            .read(apiClientProvider)
            .dio
            .get<Map<String, dynamic>>(
              '/market/candles/$ticker',
              queryParameters: <String, dynamic>{
                'interval': params['interval'] ?? '1d',
              },
            );
        payload = response.data ?? const <String, dynamic>{'candles': []};
      } else {
        payload = const <String, dynamic>{'items': []};
      }
    } on Object catch (error) {
      payload = <String, dynamic>{'error': '$error'};
    }
    if (!mounted) return;
    final json = jsonEncode(jsonEncode(payload));
    unawaited(_web.runJavaScript('window.sahmiBridgeReply($id, $json);'));
  }

  @override
  Widget build(BuildContext context) {
    if (_unavailable) return SizedBox(height: widget.height);
    return SizedBox(
      height: widget.height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: WebViewWidget(controller: _web),
      ),
    );
  }
}
