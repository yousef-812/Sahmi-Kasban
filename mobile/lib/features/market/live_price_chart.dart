import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_windows/webview_windows.dart' as win_wv;

import '../../core/network/api_client.dart';
import '../../core/network/token_store.dart';
import '../../data/websocket_helper/websocket_helper.dart';
import '../../domain/models.dart';
import 'market_quotes_providers.dart';

/// Chart panel for the stock detail screen. The TradingView widget stays the
/// default (and the backup); the live chart is an opt-in switch that draws
/// candles from our own backend and moves the last candle with the live price
/// stream the app already receives.
class StockChartPanel extends ConsumerStatefulWidget {
  const StockChartPanel({
    super.key,
    required this.ticker,
    required this.tradingViewBuilder,
  });

  final String ticker;
  final WidgetBuilder tradingViewBuilder;

  @override
  ConsumerState<StockChartPanel> createState() => _StockChartPanelState();
}

class _StockChartPanelState extends ConsumerState<StockChartPanel> {
  bool _live = false;
  bool _enabled = false;

  @override
  void initState() {
    super.initState();
    _checkAccess();
  }

  /// The live chart is a beta: the server says whether this account has it.
  Future<void> _checkAccess() async {
    try {
      final response = await ref
          .read(apiClientProvider)
          .dio
          .get<Map<String, dynamic>>('/market/live-chart/access');
      final enabled = response.data?['enabled'] == true;
      if (mounted && enabled) setState(() => _enabled = true);
    } on Object catch (_) {
      // Stay on TradingView.
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_enabled)
          Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('TradingView')),
              ButtonSegment(value: true, label: Text('شارت لحظي')),
            ],
            selected: {_live},
            onSelectionChanged: (value) => setState(() => _live = value.first),
          ),
        ),
        if (_enabled) const SizedBox(height: 8),
        if (_live && _enabled)
          LivePriceChart(
            ticker: widget.ticker,
            onFailed: () {
              if (mounted) setState(() => _live = false);
            },
          )
        else
          widget.tradingViewBuilder(context),
      ],
    );
  }
}

/// Lightweight Charts (TradingView, Apache-2.0) fed by our own candles and
/// the live quote stream. Calls [onFailed] if candles cannot be loaded so the
/// panel can fall back to the TradingView widget.
class LivePriceChart extends ConsumerStatefulWidget {
  const LivePriceChart({
    super.key,
    required this.ticker,
    this.height = 420,
    this.onFailed,
  });

  final String ticker;
  final double height;
  final VoidCallback? onFailed;

  @override
  ConsumerState<LivePriceChart> createState() => _LivePriceChartState();
}

class _LivePriceChartState extends ConsumerState<LivePriceChart> {
  WebViewController? _controller;
  win_wv.WebviewController? _winController;
  bool _ready = false;
  bool _failed = false;
  bool _disposed = false;
  Timer? _pingTimer;
  dynamic _tickSocket;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    if (kIsWeb) return _fail();
    try {
      final response = await ref
          .read(apiClientProvider)
          .dio
          .get<Map<String, dynamic>>(
            '/market/candles/${widget.ticker.trim().toUpperCase()}',
            queryParameters: const <String, dynamic>{'interval': '1d'},
          );
      final candles = (response.data?['candles'] as List?) ?? const [];
      if (candles.length < 2) return _fail();
      final script = await rootBundle.loadString(
        'assets/chart/lightweight-charts.standalone.production.js',
      );
      if (!mounted) return;
      final isDark = Theme.of(context).brightness == Brightness.dark;
      final html = buildLiveChartHtml(
        script: script,
        candlesJson: jsonEncode(candles),
        isDark: isDark,
      );
      if (defaultTargetPlatform == TargetPlatform.windows) {
        final controller = win_wv.WebviewController();
        await controller.initialize();
        await controller.loadStringContent(html);
        if (!mounted) return;
        setState(() {
          _winController = controller;
          _ready = true;
        });
        unawaited(_listenTicks());
      } else if (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS) {
        final dark = isDark;
        final ticker = jsonEncode(widget.ticker.trim().toUpperCase());
        final controller = WebViewController()
          ..setJavaScriptMode(JavaScriptMode.unrestricted)
          ..addJavaScriptChannel('SahmiBridge', onMessageReceived: _onBridge)
          ..setNavigationDelegate(
            NavigationDelegate(
              onPageFinished: (_) {
                _controller?.runJavaScript(
                  "window.sahmiStart($ticker, '${dark ? 'dark' : 'light'}');",
                );
              },
              onWebResourceError: (_) => _fail(),
            ),
          )
          ..loadFlutterAsset('assets/chart/kl/index.html');
        setState(() {
          _controller = controller;
          _ready = true;
        });
        unawaited(_listenTicks());
      } else {
        _fail();
      }
    } on Object catch (error) {
      debugPrint('Live chart failed: $error');
      _fail();
    }
  }

  /// The chart page asks for candles here (it holds no token and has no
  /// network of its own).
  Future<void> _onBridge(JavaScriptMessage message) async {
    final Map<String, dynamic> msg;
    try {
      msg = jsonDecode(message.message) as Map<String, dynamic>;
    } on Object {
      return;
    }
    final id = msg['id'];
    if (msg['type'] != 'candles' || id is! int) return;
    Object payload;
    try {
      final params = (msg['params'] as Map).cast<String, dynamic>();
      final ticker = '${params['ticker']}'.trim().toUpperCase();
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
    } on Object catch (error) {
      payload = <String, dynamic>{'error': '$error'};
    }
    if (!mounted || _disposed) return;
    final json = jsonEncode(jsonEncode(payload));
    unawaited(
      _controller?.runJavaScript('window.sahmiBridgeReply($id, $json);'),
    );
  }

  void _fail() {
    if (_failed) return;
    _failed = true;
    widget.onFailed?.call();
  }

  /// Per-second ticks from our server (/market/ticks/stream). The quote
  /// stream listener in build() stays as a slower backup.
  Future<void> _listenTicks() async {
    final ticker = widget.ticker.trim().toUpperCase();
    var wsAttempt = 0;
    while (!_disposed && !_failed) {
      try {
        final token = await ref.read(tokenStoreProvider).readAccessToken();
        if (token == null || token.isEmpty) return;
        final candidates = ref.read(apiClientProvider).candidateApiBaseUrls;
        final rawBase = candidates[wsAttempt % candidates.length];
        final scheme = rawBase.startsWith('https') ? 'wss' : 'ws';
        final hostAndPath = rawBase.replaceFirst(RegExp(r'^https?://'), '');
        final uri = Uri.parse(
          '$scheme://$hostAndPath/market/ticks/stream'
          '?token=${Uri.encodeQueryComponent(token)}&tickers=$ticker',
        );
        final socket = await connectWebSocketUri(
          uri,
          timeout: const Duration(seconds: 8),
        );
        _tickSocket = socket;
        _pingTimer?.cancel();
        _pingTimer = Timer.periodic(const Duration(seconds: 15), (_) {
          try {
            socket?.add('ping');
          } catch (_) {}
        });
        await for (final message in (socket as Stream<dynamic>)) {
          if (message is! String || message == 'pong') continue;
          final decoded = jsonDecode(message);
          if (decoded is! Map<String, dynamic>) continue;
          for (final item in (decoded['items'] as List? ?? const [])) {
            if (item is Map &&
                item['ticker'] == ticker &&
                item['price'] is num) {
              _push(
                (item['price'] as num).toDouble(),
                (item['volume'] as num?)?.toDouble(),
              );
            }
          }
        }
      } catch (_) {
        // Fall through to the reconnect delay.
      } finally {
        wsAttempt += 1;
        _pingTimer?.cancel();
        try {
          await _tickSocket?.close();
        } catch (_) {}
      }
      await Future<void>.delayed(const Duration(seconds: 5));
    }
  }

  void _push(double price, double? volume) {
    final seconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final js = 'window.sahmiTick && window.sahmiTick($price, $seconds, ${volume ?? 0});';
    if (_winController != null) {
      _winController!.executeScript(js);
    } else {
      _controller?.runJavaScript(js);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _pingTimer?.cancel();
    try {
      _tickSocket?.close();
    } catch (_) {}
    _winController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<MarketQuote>>(stockQuoteProvider(widget.ticker), (
      _,
      next,
    ) {
      final price = next.valueOrNull?.currentPrice;
      if (_ready && price != null && price > 0) {
        _push(price, next.valueOrNull?.volume);
      }
    });

    final Widget body;
    if (_winController != null) {
      body = win_wv.Webview(_winController!);
    } else if (_controller != null) {
      body = WebViewWidget(controller: _controller!);
    } else {
      body = const Center(child: CircularProgressIndicator());
    }
    return SizedBox(
      height: widget.height,
      child: ClipRRect(borderRadius: BorderRadius.circular(16), child: body),
    );
  }
}

/// Self-contained HTML page: no network access needed after the app has
/// fetched the candles. Exposed for tests.
String buildLiveChartHtml({
  required String script,
  required String candlesJson,
  required bool isDark,
}) {
  final bg = isDark ? '#101418' : '#ffffff';
  final fg = isDark ? '#d1d4dc' : '#222222';
  final grid = isDark ? '#1f2630' : '#eceff3';
  return '''
<!DOCTYPE html>
<html>
<head>
<meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
<style>
  html, body { margin: 0; padding: 0; height: 100%; background: $bg; }
  #c { width: 100%; height: 100%; }
  #attr { position: fixed; left: 8px; top: 6px; font: 11px sans-serif; z-index: 5; }
  #attr a { color: $fg; opacity: 0.7; text-decoration: none; }
</style>
</head>
<body>
<div id="c"></div>
<div id="attr"><a href="https://www.tradingview.com/">Charts by TradingView</a></div>
<script>
/* Lightweight Charts(TM) by TradingView, Apache-2.0. https://www.tradingview.com/ */
$script
</script>
<script>
  var chart = LightweightCharts.createChart(document.getElementById('c'), {
    autoSize: true,
    layout: { background: { color: '$bg' }, textColor: '$fg', attributionLogo: false },
    grid: { vertLines: { color: '$grid' }, horzLines: { color: '$grid' } },
    timeScale: { timeVisible: false, borderColor: '$grid' },
    rightPriceScale: { borderColor: '$grid' }
  });
  var series = chart.addCandlestickSeries({
    upColor: '#2fa87b', downColor: '#e0524a',
    borderUpColor: '#2fa87b', borderDownColor: '#e0524a',
    wickUpColor: '#2fa87b', wickDownColor: '#e0524a'
  });
  var data = $candlesJson;
  data = data.map(function (c) {
    return { time: c.time, open: c.open, high: c.high, low: c.low, close: c.close };
  });
  series.setData(data);
  chart.timeScale().fitContent();
  var last = data[data.length - 1];
  window.sahmiTick = function (price, ts) {
    if (!last || !(price > 0)) return;
    last = {
      time: last.time,
      open: last.open,
      high: Math.max(last.high, price),
      low: Math.min(last.low, price),
      close: price
    };
    series.update(last);
  };
</script>
</body>
</html>
''';
}
