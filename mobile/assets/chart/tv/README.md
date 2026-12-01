# TradingView Advanced Charts (not bundled)

`datafeed.js` and `host.html` are ours. The library itself is proprietary and is
NOT committed. After TradingView grants access:

1. Copy the library's `charting_library/` folder (the `charting_library.standalone.js`,
   `bundles/`, etc.) into `mobile/assets/chart/tv/charting_library/`.
2. Add every subfolder to `pubspec.yaml` assets (Flutter does not include subfolders
   automatically), then flip `kUseTvAdvancedChart` in `live_price_chart.dart`.
3. Keep the TradingView attribution/licence terms visible as the agreement requires.
4. Test: `node mobile/test/tv_datafeed_test.js`.
