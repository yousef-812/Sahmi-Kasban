/* Sahmi datafeed for TradingView Advanced Charts (JS API / IExternalDatafeed).
 *
 * Runs inside the WebView. The page has no auth and no network access of its
 * own: candles are fetched by the Flutter app (which owns the token) over the
 * JavaScript channel `SahmiBridge`, and live prices are pushed by Flutter into
 * window.sahmiTick(price, unixSeconds, dayVolume), same hook the Lightweight
 * Charts version uses.
 */
(function (root) {
  'use strict';

  var RES_TO_API = { '1': '1m', '5': '5m', '15': '15m', '30': '30m', '1D': '1d', 'D': '1d' };
  var RES_SECONDS = { '1': 60, '5': 300, '15': 900, '30': 1800, '1D': 86400, 'D': 86400 };
  var SUPPORTED = ['1', '5', '15', '30', '1D'];

  function createDatafeed(bridge) {
    var pending = {};
    var nextId = 1;
    var cache = {}; // "TICKER|1m" -> sorted bars
    var subs = {}; // listenerGuid -> {ticker, resolution, bar, onTick}

    function request(type, params) {
      return new Promise(function (resolve, reject) {
        var id = nextId++;
        pending[id] = { resolve: resolve, reject: reject };
        bridge.post(JSON.stringify({ id: id, type: type, params: params }));
      });
    }

    // Flutter calls this with the reply for request `id`.
    function reply(id, payloadJson) {
      var p = pending[id];
      if (!p) return;
      delete pending[id];
      try {
        var data = typeof payloadJson === 'string' ? JSON.parse(payloadJson) : payloadJson;
        if (data && data.error) p.reject(new Error(data.error));
        else p.resolve(data);
      } catch (e) {
        p.reject(e);
      }
    }

    function loadBars(ticker, resolution) {
      var key = ticker + '|' + resolution;
      if (cache[key]) return Promise.resolve(cache[key]);
      return request('candles', { ticker: ticker, interval: RES_TO_API[resolution] }).then(function (data) {
        var bars = (data.candles || []).map(function (c) {
          return { time: c.time * 1000, open: c.open, high: c.high, low: c.low, close: c.close, volume: c.volume || 0 };
        });
        bars.sort(function (a, b) { return a.time - b.time; });
        cache[key] = bars;
        return bars;
      });
    }

    var feed = {
      onReady: function (callback) {
        setTimeout(function () {
          callback({
            supported_resolutions: SUPPORTED,
            supports_marks: false,
            supports_timescale_marks: false,
            supports_time: false,
            exchanges: [{ value: 'EGX', name: 'EGX', desc: 'Egyptian Exchange' }],
            symbols_types: [{ name: 'Stock', value: 'stock' }]
          });
        }, 0);
      },

      searchSymbols: function (userInput, exchange, symbolType, onResult) {
        request('search', { query: userInput }).then(function (data) {
          onResult((data.items || []).map(function (s) {
            return { symbol: s.ticker, full_name: 'EGX:' + s.ticker, description: s.name || s.ticker, exchange: 'EGX', type: 'stock' };
          }));
        }, function () { onResult([]); });
      },

      resolveSymbol: function (symbolName, onResolved, onError) {
        var ticker = String(symbolName).replace(/^EGX:/i, '').toUpperCase();
        setTimeout(function () {
          onResolved({
            name: ticker,
            ticker: ticker,
            full_name: 'EGX:' + ticker,
            description: ticker,
            type: 'stock',
            exchange: 'EGX',
            listed_exchange: 'EGX',
            session: '1000-1430',
            timezone: 'Africa/Cairo',
            minmov: 1,
            pricescale: 100,
            has_intraday: true,
            has_daily: true,
            has_weekly_and_monthly: false,
            supported_resolutions: SUPPORTED,
            volume_precision: 0,
            data_status: 'streaming',
            format: 'price'
          });
        }, 0);
      },

      getBars: function (symbolInfo, resolution, periodParams, onResult, onError) {
        if (!RES_TO_API[resolution]) { onResult([], { noData: true }); return; }
        loadBars(symbolInfo.ticker, resolution).then(function (all) {
          var fromMs = periodParams.from * 1000;
          var toMs = periodParams.to * 1000;
          var bars = all.filter(function (b) { return b.time >= fromMs && b.time < toMs; });
          // countBack: widen the window leftwards if fewer bars than requested.
          if (periodParams.countBack && bars.length < periodParams.countBack) {
            var end = all.filter(function (b) { return b.time < toMs; });
            bars = end.slice(Math.max(0, end.length - periodParams.countBack));
          }
          if (!bars.length) { onResult([], { noData: true }); return; }
          var firstAll = all[0].time;
          onResult(bars, { noData: false });
          void firstAll;
        }, function (e) { onError(String(e && e.message ? e.message : e)); });
      },

      subscribeBars: function (symbolInfo, resolution, onTick, listenerGuid) {
        loadBars(symbolInfo.ticker, resolution).then(function (all) {
          subs[listenerGuid] = {
            ticker: symbolInfo.ticker,
            resolution: resolution,
            bar: all.length ? Object.assign({}, all[all.length - 1]) : null,
            onTick: onTick
          };
        });
      },

      unsubscribeBars: function (listenerGuid) { delete subs[listenerGuid]; }
    };

    // Live price from Flutter. Updates (or rolls) the last bar of every subscription.
    function tick(price, unixSeconds, dayVolume) {
      if (!(price > 0)) return;
      var nowMs = (unixSeconds || Date.now() / 1000) * 1000;
      Object.keys(subs).forEach(function (guid) {
        var s = subs[guid];
        var step = RES_SECONDS[s.resolution] * 1000;
        var bar = s.bar;
        if (!bar) {
          var t0 = Math.floor(nowMs / step) * step;
          bar = { time: t0, open: price, high: price, low: price, close: price, volume: 0 };
        } else if (nowMs >= bar.time + step) {
          var newTime = bar.time + Math.floor((nowMs - bar.time) / step) * step;
          bar = { time: newTime, open: price, high: price, low: price, close: price, volume: 0 };
        } else {
          bar = { time: bar.time, open: bar.open, high: Math.max(bar.high, price), low: Math.min(bar.low, price), close: price, volume: bar.volume };
        }
        if (s.resolution === '1D' || s.resolution === 'D') {
          if (dayVolume > bar.volume) bar.volume = dayVolume;
        }
        s.bar = bar;
        s.onTick(bar);
      });
    }

    return { feed: feed, reply: reply, tick: tick, _subs: subs };
  }

  var api = { createDatafeed: createDatafeed };
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.SahmiDatafeed = api;
})(typeof window !== 'undefined' ? window : globalThis);
