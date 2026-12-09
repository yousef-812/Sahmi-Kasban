import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_windows/webview_windows.dart' as win_wv;

import '../../core/network/api_exception.dart';
import '../../data/backend_repository.dart';
import '../../domain/models.dart';
import '../../widgets/algorithmic_signature_card.dart';
import '../monetization/free_plan_ads.dart';
import '../flow/stock_flow_card.dart';
import '../flow/stock_flow_providers.dart';
import '../news/widgets/stock_news_section.dart';
import '../order_flow/order_flow_card.dart';
import '../order_flow/order_flow_providers.dart';
import '../order_flow/top_of_book_card.dart';
import '../scanner/scanner_providers.dart';
import '../sentiment/sentiment_card.dart';
import '../sentiment/sentiment_providers.dart';
import '../signals/signals_card.dart';
import '../signals/signals_providers.dart';
import '../volume_profile/volume_profile_card.dart';
import '../volume_profile/volume_profile_providers.dart';
import 'indicators_card.dart';
import 'live_price_chart.dart';
import 'market_quotes_providers.dart';
import 'stock_fundamentals_card.dart';
import 'stock_fundamentals_providers.dart';
import 'stock_quote_card.dart';

class StockDetailScreen extends ConsumerStatefulWidget {
  const StockDetailScreen({super.key, required this.ticker});

  final String ticker;

  @override
  ConsumerState<StockDetailScreen> createState() => _StockDetailScreenState();
}

class _StockDetailScreenState extends ConsumerState<StockDetailScreen> {
  bool _fullscreenOpen = false;
  bool _autoFullscreen = false;
  bool _rotationCheckScheduled = false;
  bool _hideSideToolbar = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_rotationCheckScheduled) {
      return;
    }
    _rotationCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _rotationCheckScheduled = false;
      if (!mounted) {
        return;
      }
      final orientation = MediaQuery.orientationOf(context);
      if (orientation == Orientation.landscape && !_fullscreenOpen) {
        _openFullscreenChart(auto: true);
      } else if (orientation == Orientation.portrait && _autoFullscreen) {
        _autoFullscreen = false;
        Navigator.of(context).pop();
        _fullscreenOpen = false;
      }
    });
  }

  Future<void> _openFullscreenChart({bool auto = false}) async {
    if (_fullscreenOpen) {
      return;
    }
    _fullscreenOpen = true;
    _autoFullscreen = auto;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => StatefulBuilder(
          builder: (context, setModalState) {
            return Scaffold(
              backgroundColor: Theme.of(context).scaffoldBackgroundColor,
              appBar: AppBar(
                title: Text(widget.ticker, textDirection: TextDirection.ltr),
                actions: [
                  IconButton(
                    tooltip: _hideSideToolbar
                        ? 'إظهار أدوات الرسم'
                        : 'إخفاء أدوات الرسم',
                    onPressed: () {
                      setState(() {
                        _hideSideToolbar = !_hideSideToolbar;
                      });
                      setModalState(() {});
                    },
                    icon: Icon(
                      _hideSideToolbar
                          ? Icons.edit_note_rounded
                          : Icons.edit_off_rounded,
                    ),
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ],
              ),
              body: SafeArea(
                child: LayoutBuilder(
                  builder: (context, constraints) => StockChartPanel(
                    ticker: widget.ticker,
                    height: constraints.maxHeight - 48,
                    tradingViewBuilder: (_) => TradingViewWidget(
                      symbol: widget.ticker,
                      height: constraints.maxHeight - 48,
                      hideSideToolbar: _hideSideToolbar,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
    _fullscreenOpen = false;
    _autoFullscreen = false;
  }

  Future<void> _refreshAll() async {
    ref.invalidate(stockSentimentProvider(widget.ticker));
    ref.invalidate(whaleActivityProvider(widget.ticker));
    ref.invalidate(orderBookProvider(widget.ticker));
    ref.invalidate(recentTradesProvider(widget.ticker));
    ref.invalidate(marketDepthProvider(widget.ticker));
    ref.invalidate(topOfBookProvider(widget.ticker));
    ref.invalidate(stockFlowProvider(widget.ticker));
    ref.invalidate(volumeProfileProvider(widget.ticker));
    ref.invalidate(scannerTechnicalSymbolProvider(widget.ticker));
    ref.invalidate(stockInvestmentProvider(widget.ticker));
    ref.invalidate(earningsCalendarProvider(widget.ticker));
    ref.invalidate(signalsListProvider(SignalsFilter(ticker: widget.ticker)));
    await ref.read(stockQuoteProvider(widget.ticker).notifier).refresh();
  }

  @override
  Widget build(BuildContext context) {
    final quoteState = ref.watch(stockQuoteProvider(widget.ticker));
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.ticker, textDirection: TextDirection.ltr),
        actions: [
          IconButton(
            tooltip: 'استفسار AI',
            onPressed: () =>
                context.push('/ai-copilot?ticker=${widget.ticker}'),
            icon: const Icon(Icons.auto_awesome_rounded),
          ),
          IconButton(
            tooltip: 'تحديث',
            onPressed: quoteState.isLoading
                ? null
                : () => ref
                      .read(stockQuoteProvider(widget.ticker).notifier)
                      .refresh(),
            icon: quoteState.isLoading
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: quoteState.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => _ErrorView(
          error: error,
          onRetry: () => ref.invalidate(stockQuoteProvider(widget.ticker)),
        ),
        data: (quote) => _DetailContent(
          quote: quote,
          ticker: widget.ticker,
          hideSideToolbar: _hideSideToolbar,
          onToggleSideToolbar: (hide) =>
              setState(() => _hideSideToolbar = hide),
          onOpenFullscreen: _openFullscreenChart,
          onRefresh: _refreshAll,
        ),
      ),
    );
  }
}

class _DetailContent extends StatelessWidget {
  const _DetailContent({
    required this.quote,
    required this.ticker,
    required this.hideSideToolbar,
    required this.onToggleSideToolbar,
    required this.onOpenFullscreen,
    required this.onRefresh,
  });

  final MarketQuote quote;
  final String ticker;
  final bool hideSideToolbar;
  final ValueChanged<bool> onToggleSideToolbar;
  final VoidCallback onOpenFullscreen;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(vertical: 12),
        children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _Header(quote: quote),
        ),
        const SizedBox(height: 12),
        _StatsRow(quote: quote),
        const SizedBox(height: 8),
        _AnnualRange(quote: quote),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _QuickActions(ticker: ticker, quote: quote),
        ),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'الرسم البياني اللحظي',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              IconButton(
                tooltip: hideSideToolbar
                    ? 'إظهار أدوات الرسم'
                    : 'إخفاء أدوات الرسم',
                onPressed: () => onToggleSideToolbar(!hideSideToolbar),
                icon: Icon(
                  hideSideToolbar
                      ? Icons.edit_note_rounded
                      : Icons.edit_off_rounded,
                ),
                color: Theme.of(context).colorScheme.primary,
              ),
              IconButton(
                tooltip: 'ملء الشاشة',
                onPressed: onOpenFullscreen,
                icon: const Icon(Icons.fullscreen_rounded),
                color: Theme.of(context).colorScheme.primary,
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        StockChartPanel(
          ticker: ticker,
          tradingViewBuilder: (_) =>
              TradingViewWidget(symbol: ticker, hideSideToolbar: hideSideToolbar),
        ),
        const SizedBox(height: 12),
        _StockSignatureSection(ticker: ticker),
        const SizedBox(height: 12),
        // ── لوحة المؤشرات الفنية (WP-28) ────────────────────────
        StockIndicatorsCard(ticker: ticker),
        const SizedBox(height: 12),
        // ── معنويات الأخبار (WP-17) ─────────────────────────────
        StockSentimentCard(ticker: ticker),
        const SizedBox(height: 12),
        // ── أفضل سعر bid/ask لحظي (WP-27) ──────────────────────
        TopOfBookCard(ticker: ticker),
        const SizedBox(height: 12),
        // ── ضغط الشراء والبيع من OHLCV (WP-29) ─────────────────
        StockFlowCard(ticker: ticker),
        const SizedBox(height: 12),
        // ── حجم السعر POC/منطقة القيمة (WP-30) ────────────────
        VolumeProfileCard(ticker: ticker),
        const SizedBox(height: 12),
        // ── الأساسيات والأرباح (WP-31) ─────────────────────────
        StockFundamentalsCard(ticker: ticker),
        const SizedBox(height: 12),
        // ── إشارات السهم (WP-32) ───────────────────────────────
        StockSignalsCard(ticker: ticker),
        const SizedBox(height: 12),
        // ── تدفق الأوامر ونشاط الحيتان (WP-19) ──────────────────
        StockOrderFlowSection(ticker: ticker),
        const SizedBox(height: 12),
        // ── أخبار السهم ──────────────────────────────────────
        StockNewsSection(ticker: ticker),
        const SizedBox(height: 4),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: FreePlanNativeAd(),
        ),
        const SizedBox(height: 8),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.quote});

  final MarketQuote quote;

  @override
  Widget build(BuildContext context) {
    final isUp = (quote.changePercent ?? 0) > 0;
    final isDown = (quote.changePercent ?? 0) < 0;
    final accent = isUp
        ? Colors.green
        : isDown
        ? Colors.redAccent
        : Theme.of(context).colorScheme.primary;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    quote.description.isEmpty
                        ? quote.ticker
                        : quote.description,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (quote.sector != null)
                  Chip(
                    label: Text(quote.sector!),
                    labelStyle: Theme.of(context).textTheme.labelSmall,
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.end,
              runSpacing: 8,
              spacing: 12,
              children: [
                Text(
                  formatPrice(quote.currentPrice),
                  textDirection: TextDirection.ltr,
                  style: Theme.of(context).textTheme.displaySmall?.copyWith(
                    fontWeight: FontWeight.w900,
                    color: accent,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    formatChangePercent(quote.changePercent),
                    textDirection: TextDirection.ltr,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: changeColor(context, quote.changePercent),
                    ),
                  ),
                ),
                if (quote.volume != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          'الحجم',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                        ),
                        Text(
                          _formatVolume(quote.volume),
                          textDirection: TextDirection.ltr,
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StatsRow extends StatelessWidget {
  const _StatsRow({required this.quote});

  final MarketQuote quote;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          _Stat(
            label: 'الفتح',
            value: formatPrice(quote.openPrice),
            color: Theme.of(context).colorScheme.onSurface,
          ),
          _Stat(
            label: 'سعر الإغلاق',
            value: formatPrice(quote.currentPrice),
            color: Theme.of(context).colorScheme.onSurface,
          ),
          _Stat(
            label: 'الأعلى',
            value: formatPrice(quote.sessionHigh ?? quote.week52High),
            color: Colors.green,
          ),
          _Stat(
            label: 'الأدنى',
            value: formatPrice(quote.sessionLow ?? quote.week52Low),
            color: Colors.redAccent,
          ),
        ],
      ),
    );
  }
}

class _AnnualRange extends StatelessWidget {
  const _AnnualRange({required this.quote});

  final MarketQuote quote;

  @override
  Widget build(BuildContext context) {
    final hasHigh = quote.week52High != null;
    final hasLow = quote.week52Low != null;
    if (!hasHigh && !hasLow) {
      return const SizedBox.shrink();
    }
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'النطاق السنوي (52 أسبوع)',
              style: Theme.of(
                context,
              ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                _Stat(
                  label: 'أعلى سعر سنوي',
                  value: formatPrice(quote.week52High),
                  color: Colors.green,
                ),
                _Stat(
                  label: 'أدنى سعر سنوي',
                  value: formatPrice(quote.week52Low),
                  color: Colors.redAccent,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value, required this.color});

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Text(
            label,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickActions extends ConsumerWidget {
  const _QuickActions({required this.ticker, required this.quote});

  final String ticker;
  final MarketQuote quote;

  static Widget _label(String text) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(text, maxLines: 1, softWrap: false),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final analyze = FilledButton.icon(
      onPressed: () => context.push('/market/analyze/${quote.ticker}'),
      icon: const Icon(Icons.auto_graph_rounded),
      label: _label('تحليل'),
    );
    final compare = OutlinedButton.icon(
      onPressed: () => context.push('/market/compare'),
      icon: const Icon(Icons.compare_arrows_rounded),
      label: _label('مقارنة'),
    );
    final ask = FilledButton.tonalIcon(
      onPressed: () => context.push('/ai-copilot?ticker=${quote.ticker}'),
      icon: const Icon(Icons.auto_awesome_rounded),
      label: _label('استفسار AI'),
    );
    // With large text or a narrow screen, stack full-width buttons so the
    // Arabic labels never wrap or clip.
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final width = MediaQuery.sizeOf(context).width;
    // Large text: stack full-width. Narrow screens: two buttons, then the AI
    // button full width. Labels never wrap or shrink to unreadable sizes.
    if (scale > 1.15) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          analyze,
          const SizedBox(height: 8),
          compare,
          const SizedBox(height: 8),
          ask,
        ],
      );
    }
    if (width < 420) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: analyze),
              const SizedBox(width: 8),
              Expanded(child: compare),
            ],
          ),
          const SizedBox(height: 8),
          ask,
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: analyze),
        const SizedBox(width: 8),
        Expanded(child: compare),
        const SizedBox(width: 8),
        Expanded(child: ask),
      ],
    );
  }
}

class TradingViewWidget extends StatefulWidget {
  const TradingViewWidget({
    super.key,
    required this.symbol,
    this.height = 420,
    this.hideSideToolbar = true,
  });

  final String symbol;
  final double height;
  final bool hideSideToolbar;

  @override
  State<TradingViewWidget> createState() => _TradingViewWidgetState();
}

class _TradingViewWidgetState extends State<TradingViewWidget> {
  WebViewController? _controller;
  win_wv.WebviewController? _winController;
  bool _initialized = false;
  bool _hasWebView = false;

  @override
  void initState() {
    super.initState();
    _initWebView();
  }

  Future<void> _initWebView() async {
    if (kIsWeb) return;
    if (defaultTargetPlatform == TargetPlatform.windows) {
      try {
        final controller = win_wv.WebviewController();
        await controller.initialize();
        if (mounted) {
          setState(() {
            _winController = controller;
            _hasWebView = true;
          });
        }
      } catch (e) {
        debugPrint('TradingView Windows WebView initialization error: $e');
      }
    } else if (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS) {
      try {
        final controller = WebViewController()
          ..setJavaScriptMode(JavaScriptMode.unrestricted);
        if (mounted) {
          setState(() {
            _controller = controller;
            _hasWebView = true;
          });
        }
      } catch (e) {
        debugPrint('TradingView Mobile WebView initialization error: $e');
      }
    }
  }

  @override
  void dispose() {
    _winController?.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant TradingViewWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_hasWebView) {
      if (oldWidget.hideSideToolbar != widget.hideSideToolbar ||
          oldWidget.symbol != widget.symbol) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final html = _buildHtml(isDark);
        if (_winController != null && _winController!.value.isInitialized) {
          _winController!.loadStringContent(html);
        } else if (_controller != null) {
          _controller!.loadHtmlString(html);
        }
      }
    }
  }

  String _buildHtml(bool isDark) {
    final raw = widget.symbol.toUpperCase();
    final symbol = raw.contains(':') ? raw : 'EGX:$raw';
    final hideTools = widget.hideSideToolbar ? 'true' : 'false';
    final themeStr = isDark ? 'dark' : 'light';
    final bgHex = isDark ? '#101418' : '#ffffff';
    final toolbarBgHex = isDark ? '#161a22' : '#f1f3f6';
    final spinnerBgHex = isDark ? '#262c36' : '#e0e0e0';

    return '''
<!DOCTYPE html>
<html>
<head>
<meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
<style>
  html, body {
    margin: 0; padding: 0; height: 100%; background: $bgHex;
    font-family: -apple-system, "Segoe UI", Roboto, sans-serif;
  }
  #tv { width: 100%; height: 100%; }
  body.loading #tv { visibility: hidden; }
  .center { position: fixed; inset: 0; display: flex; align-items: center; justify-content: center; }
  .spinner { width: 28px; height: 28px; border: 3px solid $spinnerBgHex; border-top-color: #2fa87b; border-radius: 50%; animation: spin 0.8s linear infinite; }
  @keyframes spin { to { transform: rotate(360deg); } }
</style>
</head>
<body class="loading">
<div class="center"><div class="spinner"></div></div>
<div id="tv"></div>
<script type="text/javascript" src="https://s3.tradingview.com/tv.js"></script>
<script type="text/javascript">
  new TradingView.widget({
    "container_id": "tv",
    "autosize": true,
    "width": "100%",
    "height": "100%",
    "symbol": "$symbol",
    "interval": "D",
    "timezone": "Africa/Cairo",
    "theme": "$themeStr",
    "style": "1",
    "locale": "ar_AE",
    "toolbar_bg": "$toolbarBgHex",
    "enable_publishing": false,
    "hide_side_toolbar": $hideTools,
    "allow_symbol_change": true,
    "hide_top_toolbar": false,
    "studies": [],
    "disabled_features": ["create_volume_indicator_by_default"],
    "details": true,
    "hotlist": true,
    "calendar": false,
    "support_host": "https://www.tradingview.com"
  });
  function ready() {
    document.body.classList.remove('loading');
  }
  setTimeout(ready, 1200);
</script>
</body>
</html>
''';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final symbol = widget.symbol.toUpperCase();
    final html = _buildHtml(isDark);

    if (_winController != null && _winController!.value.isInitialized) {
      if (!_initialized) {
        _initialized = true;
        _winController!.loadStringContent(html);
      }
      return SizedBox(
        height: widget.height,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: win_wv.Webview(_winController!),
        ),
      );
    }

    if (!_hasWebView || _controller == null) {
      return SizedBox(
        height: widget.height,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF101418) : const Color(0xFFFFFFFF),
              border: Border.all(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.show_chart,
                    size: 44,
                    color: Color(0xFF2FA87B),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'شارت $symbol (TradingView)',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 10),
                  ElevatedButton.icon(
                    onPressed: () {
                      final url = Uri.parse(
                        'https://www.tradingview.com/symbols/${symbol.replaceFirst(':', '-')}/',
                      );
                      launchUrl(url, mode: LaunchMode.externalApplication);
                    },
                    icon: const Icon(Icons.open_in_new, size: 18),
                    label: const Text('فتح الشارت التفصيلي في المتصفح'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (!_initialized) {
      _initialized = true;
      _controller!
        ..setBackgroundColor(
          isDark ? const Color(0xFF101418) : const Color(0xFFFFFFFF),
        )
        ..loadHtmlString(html);
    }

    return SizedBox(
      height: widget.height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface,
                ),
                child: const Center(child: CircularProgressIndicator()),
              ),
            ),
            Positioned.fill(child: WebViewWidget(controller: _controller!)),
          ],
        ),
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_rounded, size: 48),
            const SizedBox(height: 12),
            Text(
              error is ApiException
                  ? (error as ApiException).message
                  : 'تعذر تحميل بيانات السهم.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('إعادة المحاولة'),
            ),
          ],
        ),
      ),
    );
  }
}

String _formatVolume(double? value) {
  if (value == null) {
    return '—';
  }
  if (value >= 1000000) {
    return '${(value / 1000000).toStringAsFixed(2)}M';
  }
  if (value >= 1000) {
    return '${(value / 1000).toStringAsFixed(1)}K';
  }
  return value.toStringAsFixed(0);
}

class _StockSignatureSection extends ConsumerWidget {
  const _StockSignatureSection({required this.ticker});

  final String ticker;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return FutureBuilder<Map<String, dynamic>?>(
      future: ref.read(backendRepositoryProvider).getStockSignature(ticker),
      builder: (context, snapshot) {
        if (!snapshot.hasData || snapshot.data == null) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: AlgorithmicSignatureCard.fromMap(snapshot.data!),
        );
      },
    );
  }
}
