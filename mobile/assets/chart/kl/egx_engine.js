/*
 * EGX Adaptive Engine (EGX-AE) — JS port of the published Pine v6 indicator
 * https://www.tradingview.com/script/13q7XnVv-EGX-Adaptive-Engine/
 *
 * Same pipeline as the Pine: regime detection (ADX + ATR rank + Hurst +
 * realized vol + drawdown) -> five indicator categories -> per-regime static
 * weights -> dampened score 0-100 -> EMA(3) smoothing -> 62/70/38 thresholds
 * with 4-point hysteresis -> confidence, ATR/structure stop and two targets.
 *
 * Differences from the Pine, deliberate and small:
 *  - percentrank windows are bounded by the history we have (the app loads
 *    ~300 daily bars, the Pine uses up to 500).
 *  - no chart-timeframe dependence: it always runs on daily candles.
 */
(function (global) {
  'use strict';

  // ---------------------------------------------------------------- helpers
  function isNum(v) { return typeof v === 'number' && isFinite(v); }
  function nz(v, d) { return isNum(v) ? v : (d === undefined ? 0 : d); }
  function clip(x, lo, hi) {
    if (lo === undefined) lo = -1;
    if (hi === undefined) hi = 1;
    return x < lo ? lo : (x > hi ? hi : x);
  }
  function th(x) {
    var y = Math.max(-20, Math.min(20, x));
    var e = Math.exp(2 * y);
    return (e - 1) / (e + 1);
  }
  function contrarian(x, lo, hi) { return clip(-(x - (lo + hi) / 2) / ((hi - lo) / 2)); }
  function sgn(x) { return x > 0 ? 1 : (x < 0 ? -1 : 0); }
  function avg(a, b) { return (a + b) / 2; }

  function highest(src, n, offset) {
    offset = offset || 0;
    var out = new Array(src.length).fill(null);
    for (var i = 0; i < src.length; i++) {
      var end = i - offset, start = end - n + 1;
      if (start < 0) continue;
      var m = -Infinity;
      for (var j = start; j <= end; j++) { var v = src[j]; if (isNum(v) && v > m) m = v; }
      if (m !== -Infinity) out[i] = m;
    }
    return out;
  }
  function lowest(src, n, offset) {
    offset = offset || 0;
    var out = new Array(src.length).fill(null);
    for (var i = 0; i < src.length; i++) {
      var end = i - offset, start = end - n + 1;
      if (start < 0) continue;
      var m = Infinity;
      for (var j = start; j <= end; j++) { var v = src[j]; if (isNum(v) && v < m) m = v; }
      if (m !== Infinity) out[i] = m;
    }
    return out;
  }
  function sma(src, n) {
    var out = new Array(src.length).fill(null), sum = 0, cnt = 0;
    for (var i = 0; i < src.length; i++) {
      var v = src[i];
      if (isNum(v)) { sum += v; cnt++; }
      if (i >= n) { var old = src[i - n]; if (isNum(old)) { sum -= old; cnt--; } }
      if (cnt === n) out[i] = sum / n;
    }
    return out;
  }
  function ema(src, n) {
    var out = new Array(src.length).fill(null), k = 2 / (n + 1), seed = [], prev = null;
    for (var i = 0; i < src.length; i++) {
      var v = src[i];
      if (!isNum(v)) { out[i] = prev; continue; }
      if (prev === null) {
        seed.push(v);
        if (seed.length === n) {
          var s = 0; for (var j = 0; j < n; j++) s += seed[j];
          prev = s / n; out[i] = prev;
        }
        continue;
      }
      prev = v * k + prev * (1 - k);
      out[i] = prev;
    }
    return out;
  }
  function rma(src, n) {
    var out = new Array(src.length).fill(null), seed = [], prev = null;
    for (var i = 0; i < src.length; i++) {
      var v = src[i];
      if (!isNum(v)) { out[i] = prev; continue; }
      if (prev === null) {
        seed.push(v);
        if (seed.length === n) {
          var s = 0; for (var j = 0; j < n; j++) s += seed[j];
          prev = s / n; out[i] = prev;
        }
        continue;
      }
      prev = (prev * (n - 1) + v) / n;
      out[i] = prev;
    }
    return out;
  }
  function wma(src, n) {
    var out = new Array(src.length).fill(null);
    for (var i = 0; i < src.length; i++) {
      if (i < n - 1) continue;
      var s = 0, w = 0, ok = true;
      for (var j = 0; j < n; j++) {
        var v = src[i - j];
        if (!isNum(v)) { ok = false; break; }
        s += v * (n - j); w += (n - j);
      }
      if (ok) out[i] = s / w;
    }
    return out;
  }
  function variance(src, n) {
    var out = new Array(src.length).fill(null);
    for (var i = 0; i < src.length; i++) {
      if (i < n - 1) continue;
      var s = 0, c = 0;
      for (var j = i - n + 1; j <= i; j++) { if (isNum(src[j])) { s += src[j]; c++; } }
      if (c < n) continue;
      var m = s / c, ss = 0;
      for (var k = i - n + 1; k <= i; k++) ss += (src[k] - m) * (src[k] - m);
      out[i] = ss / c;
    }
    return out;
  }
  function stdev(src, n) {
    var v = variance(src, n);
    return v.map(function (x) { return isNum(x) ? Math.sqrt(x) : null; });
  }
  function percentrank(src, n) {
    var out = new Array(src.length).fill(null);
    for (var i = 1; i < src.length; i++) {
      if (!isNum(src[i])) continue;
      var start = Math.max(0, i - n + 1), count = 0, len = 0;
      for (var j = start; j < i; j++) {
        if (!isNum(src[j])) continue;
        len++;
        if (src[j] < src[i]) count++;
      }
      if (len > 0) out[i] = (count / len) * 100;
    }
    return out;
  }
  function median(src, n) {
    var out = new Array(src.length).fill(null);
    for (var i = 0; i < src.length; i++) {
      if (i < n - 1) continue;
      var w = [];
      for (var j = i - n + 1; j <= i; j++) if (isNum(src[j])) w.push(src[j]);
      if (w.length < n) continue;
      w.sort(function (a, b) { return a - b; });
      var m = Math.floor(w.length / 2);
      out[i] = w.length % 2 ? w[m] : (w[m - 1] + w[m]) / 2;
    }
    return out;
  }
  function rollingSum(src, n) {
    var out = new Array(src.length).fill(null), sum = 0, cnt = 0;
    for (var i = 0; i < src.length; i++) {
      var v = src[i];
      if (isNum(v)) { sum += v; cnt++; }
      if (i >= n) { var old = src[i - n]; if (isNum(old)) { sum -= old; cnt--; } }
      if (cnt === n) out[i] = sum;
    }
    return out;
  }

  // ------------------------------------------------------------- indicators
  function trueRange(b) {
    var out = new Array(b.length).fill(null);
    for (var i = 0; i < b.length; i++) {
      if (i === 0) { out[i] = b[i].high - b[i].low; continue; }
      var pc = b[i - 1].close;
      out[i] = Math.max(b[i].high - b[i].low, Math.abs(b[i].high - pc), Math.abs(b[i].low - pc));
    }
    return out;
  }

  function dmi(bars, diLen, adxLen) {
    var plusDM = [], minusDM = [], tr = trueRange(bars);
    for (var i = 0; i < bars.length; i++) {
      if (i === 0) { plusDM.push(0); minusDM.push(0); continue; }
      var up = bars[i].high - bars[i - 1].high;
      var down = bars[i - 1].low - bars[i].low;
      plusDM.push(up > down && up > 0 ? up : 0);
      minusDM.push(down > up && down > 0 ? down : 0);
    }
    var trRma = rma(tr, diLen);
    var pRma = rma(plusDM, diLen), mRma = rma(minusDM, diLen);
    var diP = [], diM = [], dx = [];
    for (var k = 0; k < bars.length; k++) {
      var t = trRma[k];
      diP.push(isNum(t) && t > 0 ? 100 * pRma[k] / t : null);
      diM.push(isNum(t) && t > 0 ? 100 * mRma[k] / t : null);
      var a = diP[k], bb = diM[k];
      dx.push(isNum(a) && isNum(bb) && (a + bb) !== 0 ? 100 * Math.abs(a - bb) / (a + bb) : null);
    }
    return { diP: diP, diM: diM, adx: rma(dx, adxLen) };
  }

  function supertrend(bars, factor, period) {
    var atr = rma(trueRange(bars), period);
    var line = new Array(bars.length).fill(null);
    var dir = new Array(bars.length).fill(null);
    var prevUp = null, prevDn = null, prevTrend = 1, prevLine = null;
    for (var i = 0; i < bars.length; i++) {
      var a = atr[i];
      if (!isNum(a)) continue;
      var hl2 = (bars[i].high + bars[i].low) / 2;
      var up = hl2 - factor * a;
      var dn = hl2 + factor * a;
      var up1 = prevUp === null ? up : prevUp;
      var dn1 = prevDn === null ? dn : prevDn;
      var pc = i > 0 ? bars[i - 1].close : bars[i].close;
      up = pc > up1 ? Math.max(up, up1) : up;
      dn = pc < dn1 ? Math.min(dn, dn1) : dn;
      var trend = prevTrend;
      if (trend === -1 && bars[i].close > dn1) trend = 1;
      else if (trend === 1 && bars[i].close < up1) trend = -1;
      // Pine: direction -1 = uptrend (price above the line), 1 = downtrend.
      var dirPine = trend === 1 ? -1 : 1;
      line[i] = trend === 1 ? up : dn;
      dir[i] = dirPine;
      prevUp = up; prevDn = dn; prevTrend = trend; prevLine = line[i];
    }
    return { line: line, dir: dir };
  }

  function sar(bars, af0, step, afMax) {
    var out = new Array(bars.length).fill(null);
    if (bars.length < 3) return out;
    var up = bars[1].close > bars[0].close;
    var ep = up ? bars[1].high : bars[1].low;
    var af = af0;
    var p = up ? bars[0].low : bars[0].high;
    out[1] = p;
    for (var i = 2; i < bars.length; i++) {
      p = p + af * (ep - p);
      if (up) {
        if (bars[i].low < p) { up = false; p = ep; ep = bars[i].low; af = af0; }
        else if (bars[i].high > ep) { ep = bars[i].high; af = Math.min(af + step, afMax); }
      } else {
        if (bars[i].high > p) { up = true; p = ep; ep = bars[i].high; af = af0; }
        else if (bars[i].low < ep) { ep = bars[i].low; af = Math.min(af + step, afMax); }
      }
      out[i] = p;
    }
    return out;
  }

  function rsi(src, n) {
    var gains = [], losses = [];
    for (var i = 0; i < src.length; i++) {
      if (i === 0) { gains.push(0); losses.push(0); continue; }
      var d = src[i] - src[i - 1];
      gains.push(d > 0 ? d : 0);
      losses.push(d < 0 ? -d : 0);
    }
    var ag = rma(gains, n), al = rma(losses, n), out = new Array(src.length).fill(null);
    for (var k = 0; k < src.length; k++) {
      if (!isNum(ag[k]) || !isNum(al[k])) continue;
      out[k] = al[k] === 0 ? 100 : 100 - 100 / (1 + ag[k] / al[k]);
    }
    return out;
  }

  function mfi(bars, n) {
    var pos = [], neg = [];
    for (var i = 0; i < bars.length; i++) {
      var tp = (bars[i].high + bars[i].low + bars[i].close) / 3;
      if (i === 0) { pos.push(0); neg.push(0); continue; }
      var ptp = (bars[i - 1].high + bars[i - 1].low + bars[i - 1].close) / 3;
      var flow = tp * (bars[i].volume || 0);
      pos.push(tp > ptp ? flow : 0);
      neg.push(tp < ptp ? flow : 0);
    }
    var ps = rollingSum(pos, n), ns = rollingSum(neg, n), out = new Array(bars.length).fill(null);
    for (var k = 0; k < bars.length; k++) {
      if (!isNum(ps[k]) || !isNum(ns[k])) continue;
      out[k] = ns[k] === 0 ? 100 : 100 - 100 / (1 + ps[k] / ns[k]);
    }
    return out;
  }

  function cci(bars, n) {
    var tp = bars.map(function (b) { return (b.high + b.low + b.close) / 3; });
    var ma = sma(tp, n), out = new Array(bars.length).fill(null);
    for (var i = 0; i < bars.length; i++) {
      if (!isNum(ma[i])) continue;
      var dev = 0;
      for (var j = i - n + 1; j <= i; j++) dev += Math.abs(tp[j] - ma[i]);
      dev /= n;
      out[i] = dev === 0 ? 0 : (tp[i] - ma[i]) / (0.015 * dev);
    }
    return out;
  }

  function obv(bars) {
    var out = [0];
    for (var i = 1; i < bars.length; i++) {
      var d = bars[i].close - bars[i - 1].close;
      out.push(out[i - 1] + (d > 0 ? 1 : d < 0 ? -1 : 0) * (bars[i].volume || 0));
    }
    return out;
  }

  // pivots confirmed `right` bars later (Pine ta.pivothigh / ta.pivotlow)
  function pivots(bars, left, right) {
    var ph = new Array(bars.length).fill(null), pl = new Array(bars.length).fill(null);
    for (var i = left + right; i < bars.length; i++) {
      var c = i - right, isH = true, isL = true;
      for (var j = c - left; j <= c + right; j++) {
        if (j === c) continue;
        if (bars[j].high >= bars[c].high) isH = false;
        if (bars[j].low <= bars[c].low) isL = false;
      }
      if (isH) ph[i] = bars[c].high;
      if (isL) pl[i] = bars[c].low;
    }
    return { ph: ph, pl: pl };
  }

  // ---------------------------------------------------------------- analyze
  var LIQ_FULL = 3000000;
  var WEIGHTS = {
    0: { t: 0.35, m: 0.25, r: 0.05, v: 0.15, s: 0.20 },
    1: { t: 0.10, m: 0.10, r: 0.40, v: 0.15, s: 0.25 },
    2: { t: 0.20, m: 0.15, r: 0.15, v: 0.20, s: 0.30 },
    3: { t: 0.30, m: 0.10, r: 0.10, v: 0.20, s: 0.30 }
  };
  var DAMPEN = [1.0, 1.0, 0.70, 0.50];
  var STOP_MULT = [2.0, 1.5, 2.5, 3.0];
  var REGIME_NAME = ['TRENDING', 'RANGING', 'VOLATILE', 'CRISIS'];
  var REGIME_AR = ['اتجاهي', 'عرضي', 'عالي التقلب', 'أزمة'];

  function analyze(rawBars) {
    var bars = rawBars.filter(function (b) {
      return b && isNum(b.high) && isNum(b.low) && isNum(b.close);
    });
    var n = bars.length;
    if (n < 60) return { ok: false, reason: 'not enough bars', bars: n };

    var close = bars.map(function (b) { return b.close; });
    var high = bars.map(function (b) { return b.high; });
    var low = bars.map(function (b) { return b.low; });
    var vol = bars.map(function (b) { return b.volume || 0; });

    var atrV = rma(trueRange(bars), 14);
    var sma50 = sma(close, 50), sma200 = sma(close, 200);
    var ema12 = ema(close, 12), ema26 = ema(close, 26), wma20 = wma(close, 20);
    var d = dmi(bars, 14, 14);

    var tenkan = new Array(n).fill(null), kijun = new Array(n).fill(null), sbRaw = new Array(n).fill(null);
    var h9 = highest(high, 9), l9 = lowest(low, 9);
    var h26 = highest(high, 26), l26 = lowest(low, 26);
    var h52 = highest(high, 52), l52 = lowest(low, 52);
    for (var i = 0; i < n; i++) {
      if (isNum(h9[i]) && isNum(l9[i])) tenkan[i] = avg(h9[i], l9[i]);
      if (isNum(h26[i]) && isNum(l26[i])) kijun[i] = avg(h26[i], l26[i]);
      if (isNum(h52[i]) && isNum(l52[i])) sbRaw[i] = avg(h52[i], l52[i]);
    }
    var saRaw = new Array(n).fill(null);
    for (var i2 = 0; i2 < n; i2++) if (isNum(tenkan[i2]) && isNum(kijun[i2])) saRaw[i2] = avg(tenkan[i2], kijun[i2]);
    var spanA = new Array(n).fill(null), spanB = new Array(n).fill(null);
    for (var i3 = 26; i3 < n; i3++) { spanA[i3] = saRaw[i3 - 26]; spanB[i3] = sbRaw[i3 - 26]; }

    var st = supertrend(bars, 3.0, 10);
    var sarV = sar(bars, 0.02, 0.02, 0.2);
    var rsiV = rsi(close, 14);
    var macdLine = new Array(n).fill(null), macdSig = new Array(n).fill(null), macdHist = new Array(n).fill(null);
    for (var i4 = 0; i4 < n; i4++) {
      if (isNum(ema12[i4]) && isNum(ema26[i4])) macdLine[i4] = ema12[i4] - ema26[i4];
    }
    macdSig = ema(macdLine, 9);
    for (var i5 = 0; i5 < n; i5++) {
      if (isNum(macdLine[i5]) && isNum(macdSig[i5])) macdHist[i5] = macdLine[i5] - macdSig[i5];
    }
    var rocV = new Array(n).fill(null);
    for (var i6 = 12; i6 < n; i6++) if (close[i6 - 12]) rocV[i6] = 100 * (close[i6] / close[i6 - 12] - 1);
    var stochRaw = new Array(n).fill(null);
    var hh14 = highest(high, 14), ll14 = lowest(low, 14);
    for (var i7 = 0; i7 < n; i7++) {
      if (!isNum(hh14[i7]) || !isNum(ll14[i7])) continue;
      var rng14 = hh14[i7] - ll14[i7];
      stochRaw[i7] = rng14 === 0 ? 50 : 100 * (close[i7] - ll14[i7]) / rng14;
    }
    var stK = sma(stochRaw, 3);
    var wprV = new Array(n).fill(null);
    for (var i8 = 0; i8 < n; i8++) {
      if (!isNum(hh14[i8]) || !isNum(ll14[i8])) continue;
      var r14 = hh14[i8] - ll14[i8];
      wprV[i8] = r14 === 0 ? -50 : -100 * (hh14[i8] - close[i8]) / r14;
    }
    var cciV = cci(bars, 20);
    var bbM = sma(close, 20), bbDev = stdev(close, 20);
    var pctB = new Array(n).fill(null), bwV = new Array(n).fill(null);
    for (var i9 = 0; i9 < n; i9++) {
      if (!isNum(bbM[i9]) || !isNum(bbDev[i9])) continue;
      var upB = bbM[i9] + 2 * bbDev[i9], loB = bbM[i9] - 2 * bbDev[i9];
      var width = upB - loB;
      pctB[i9] = width !== 0 ? (close[i9] - loB) / width : 0.5;
      bwV[i9] = bbM[i9] !== 0 ? width / bbM[i9] : 0;
    }
    var obvV = obv(bars), obvEma = ema(obvV, 20);
    var avgVol = sma(vol, 20);
    var mfiV = mfi(bars, 14);
    var mfm = [], mfv = [];
    for (var i10 = 0; i10 < n; i10++) {
      var hl = high[i10] - low[i10];
      var m = hl === 0 ? 0 : ((close[i10] - low[i10]) - (high[i10] - close[i10])) / hl;
      mfm.push(m);
      mfv.push(m * (vol[i10] || 0));
    }
    var sumVol = rollingSum(vol, 20), sumMfv = rollingSum(mfv, 20);
    var cmfV = new Array(n).fill(null), vwapV = new Array(n).fill(null);
    var hlc3 = bars.map(function (b) { return (b.high + b.low + b.close) / 3; });
    var tpVol = hlc3.map(function (v, idx) { return v * (vol[idx] || 0); });
    var sumTpVol = rollingSum(tpVol, 20);
    for (var i11 = 0; i11 < n; i11++) {
      if (isNum(sumVol[i11]) && sumVol[i11] !== 0) {
        cmfV[i11] = sumMfv[i11] / sumVol[i11];
        vwapV[i11] = sumTpVol[i11] / sumVol[i11];
      } else if (isNum(sumVol[i11])) {
        cmfV[i11] = 0; vwapV[i11] = close[i11];
      }
    }

    // swing S/R with 120-bar expiry
    var pv = pivots(bars, 5, 5);
    var resArr = new Array(n).fill(null), supArr = new Array(n).fill(null);
    var resIdx = new Array(n).fill(null), supIdx = new Array(n).fill(null);
    var res = null, sup = null, resBar = null, supBar = null;
    for (var i12 = 0; i12 < n; i12++) {
      if (isNum(pv.ph[i12])) { res = pv.ph[i12]; resBar = i12; }
      if (isNum(pv.pl[i12])) { sup = pv.pl[i12]; supBar = i12; }
      if (resBar !== null && i12 - resBar > 120) res = null;
      if (supBar !== null && i12 - supBar > 120) sup = null;
      resArr[i12] = res; supArr[i12] = sup; resIdx[i12] = resBar; supIdx[i12] = supBar;
    }
    var donHi = highest(high, 55, 1), donLo = lowest(low, 55, 1);

    // regime inputs
    var atrPct = new Array(n).fill(null);
    for (var i13 = 0; i13 < n; i13++) if (isNum(atrV[i13]) && close[i13]) atrPct[i13] = atrV[i13] / close[i13];
    var atrRank = percentrank(atrPct, 500);
    var ret1 = new Array(n).fill(null);
    for (var i14 = 1; i14 < n; i14++) if (close[i14 - 1] > 0) ret1[i14] = Math.log(close[i14] / close[i14 - 1]);
    var rv20 = stdev(ret1, 20).map(function (v) { return isNum(v) ? v * Math.sqrt(250) : null; });
    var volRank = percentrank(rv20, 500);
    var hh250 = highest(close, 250);
    var ddV = new Array(n).fill(null);
    for (var i15 = 0; i15 < n; i15++) if (isNum(hh250[i15]) && hh250[i15] !== 0) ddV[i15] = close[i15] / hh250[i15] - 1;
    var ret5 = new Array(n).fill(null);
    for (var i16 = 5; i16 < n; i16++) if (close[i16 - 5]) ret5[i16] = close[i16] / close[i16 - 5] - 1;
    var bwRank = percentrank(bwV, 250);
    var retQ = new Array(n).fill(null);
    for (var i17 = 10; i17 < n; i17++) if (close[i17 - 10] > 0) retQ[i17] = Math.log(close[i17] / close[i17 - 10]);
    var varQ = variance(retQ, 120), var1 = variance(ret1, 120);
    var hurstArr = new Array(n).fill(null);
    for (var i18 = 0; i18 < n; i18++) {
      if (isNum(varQ[i18]) && isNum(var1[i18]) && varQ[i18] > 0 && var1[i18] > 0) {
        hurstArr[i18] = clip(0.5 * Math.log(varQ[i18] / var1[i18]) / Math.log(10), 0, 1);
      }
    }
    var medVal = median(bars.map(function (b) { return b.close * (b.volume || 0); }), 60);

    // -------------------------------------------------- per-bar score series
    var startAt = 0;
    for (var s = 0; s < n; s++) {
      if (isNum(sma50[s]) && isNum(atrV[s]) && isNum(d.adx[s]) && isNum(rsiV[s])) { startAt = s; break; }
    }
    if (n - startAt < 30) startAt = Math.max(0, n - 30);

    var scoreSeries = new Array(n).fill(null);
    var sigSeries = new Array(n).fill(0);
    var rawSeries = new Array(n).fill(null);
    var marks = [];
    var sigState = 0, scoreEma = null;
    var last = null;

    for (var t = startAt; t < n; t++) {
      var c = close[t];
      // trend
      var t1 = isNum(sma50[t]) ? th((c / sma50[t] - 1) / 0.06) : 0;
      var t2 = (isNum(sma50[t]) && isNum(sma200[t])) ? th((sma50[t] / sma200[t] - 1) / 0.08) : 0;
      var t3 = (isNum(ema12[t]) && isNum(ema26[t])) ? th((ema12[t] / ema26[t] - 1) / 0.03) : 0;
      var t4 = isNum(wma20[t]) ? th((c / wma20[t] - 1) / 0.04) : 0;
      var t5 = (isNum(d.diP[t]) && isNum(d.diM[t]) && isNum(d.adx[t])) ? sgn(d.diP[t] - d.diM[t]) * clip(d.adx[t] / 40, 0, 1) : 0;
      var cloudPos = 0;
      if (isNum(spanA[t]) && isNum(spanB[t])) {
        var cTop = Math.max(spanA[t], spanB[t]), cBot = Math.min(spanA[t], spanB[t]);
        cloudPos = c > cTop ? 1 : (c < cBot ? -1 : 0);
      }
      var t6 = (0.7 * cloudPos) + (0.3 * ((isNum(tenkan[t]) && isNum(kijun[t])) ? sgn(tenkan[t] - kijun[t]) : 0));
      var t7 = isNum(st.dir[t]) ? (st.dir[t] < 0 ? 1 : -1) : 0;
      var t8 = isNum(sarV[t]) ? (c > sarV[t] ? 1 : -1) : 0;
      var cTrend = (t1 + t2 + t3 + t4 + t5 + t6 + t7 + t8) / 8;

      // momentum
      var m1 = (isNum(atrV[t]) && atrV[t] > 0 && isNum(macdHist[t])) ? th(macdHist[t] / (0.5 * atrV[t])) : 0;
      var m2 = isNum(rocV[t]) ? th(rocV[t] / 12) : 0;
      var m3 = isNum(rsiV[t]) ? clip((rsiV[t] - 50) / 20) : 0;
      var cMom = (m1 + m2 + m3) / 3;

      // mean reversion
      var r1 = isNum(rsiV[t]) ? contrarian(rsiV[t], 30, 70) : 0;
      var r2 = isNum(stK[t]) ? contrarian(stK[t], 20, 80) : 0;
      var r3 = isNum(wprV[t]) ? contrarian(wprV[t], -80, -20) : 0;
      var r4 = isNum(cciV[t]) ? contrarian(cciV[t], -100, 100) : 0;
      var r5 = isNum(pctB[t]) ? contrarian(pctB[t], 0.05, 0.95) : 0;
      var cRev = (r1 + r2 + r3 + r4 + r5) / 5;

      // volume
      var v1 = (isNum(avgVol[t]) && avgVol[t] > 0 && isNum(obvEma[t])) ? th((obvV[t] - obvEma[t]) / (3 * avgVol[t])) : 0;
      var v2 = isNum(cmfV[t]) ? clip(cmfV[t] * 4) : 0;
      var v3 = isNum(mfiV[t]) ? clip((mfiV[t] - 50) / 30) : 0;
      var v4 = isNum(vwapV[t]) ? th((c / vwapV[t] - 1) / 0.04) : 0;
      var cVol = (v1 + v2 + v3 + v4) / 4;

      // structure
      var s1 = 0;
      if (isNum(resArr[t]) && isNum(supArr[t])) {
        var rg = resArr[t] - supArr[t];
        s1 = c > resArr[t] ? 0.8 : (c < supArr[t] ? -0.8 : (rg > 0 ? clip(0.6 * (1 - 2 * (c - supArr[t]) / rg), -0.6, 0.6) : 0));
      }
      var dRaw = (isNum(donHi[t]) && c > donHi[t]) ? 1 : ((isNum(donLo[t]) && c < donLo[t]) ? -1 : 0);
      var s2 = isNum(s2Prev) ? s2Prev + (2 / 6) * (dRaw - s2Prev) : dRaw;
      var s2Prev = s2;
      var cStruct = (s1 + nz(s2)) / 2;

      // regime at this bar
      var adxT = nz(d.adx[t]), hvT = nz(hurstArr[t], 0.5);
      var vrT = nz(volRank[t]), arT = nz(atrRank[t]);
      var ddT = nz(ddV[t], 0), r5T = nz(ret5[t], 0), bwRT = nz(bwRank[t]);
      var isCrisis = (vrT >= 95 && (ddT <= -0.25 || r5T <= -0.12)) || r5T <= -0.18;
      var isVol = vrT > 85 || arT > 85;
      var isTrend = adxT >= 25 || (adxT >= 20 && hvT > 0.55);
      var regime = isCrisis ? 3 : (isVol ? 2 : (isTrend ? 0 : 1));
      var w = WEIGHTS[regime];
      var dampen = DAMPEN[regime];
      var lfT = isNum(medVal[t]) ? clip(0.5 + 0.5 * medVal[t] / LIQ_FULL, 0.5, 1) : 0.5;

      var rawS = w.t * cTrend + w.m * cMom + w.r * cRev + w.v * cVol + w.s * cStruct;
      rawS = rawS * dampen * (0.6 + 0.4 * lfT);
      rawSeries[t] = rawS;

      var sc = clip(50 + 50 * rawS, 0, 100);
      scoreEma = scoreEma === null ? sc : scoreEma + (2 / (3 + 1)) * (sc - scoreEma);
      var score = scoreEma;
      scoreSeries[t] = score;

      var buyLim = regime === 3 ? 70 : 62;
      var prevSig = sigState;
      if (score >= buyLim) sigState = 1;
      else if (score <= 38) sigState = -1;
      else if (sigState === 1 && score < buyLim - 4) sigState = 0;
      else if (sigState === -1 && score > 38 + 4) sigState = 0;
      sigSeries[t] = sigState;
      if (sigState === 1 && prevSig !== 1) marks.push({ index: t, type: 'buy' });
      if (sigState === -1 && prevSig !== -1) marks.push({ index: t, type: 'sell' });

      last = {
        index: t, regime: regime, weights: w, dampen: dampen, lf: lfT,
        cats: { trend: cTrend, mom: cMom, rev: cRev, vol: cVol, struct: cStruct },
        rawS: rawS, score: score, sig: sigState,
        adx: adxT, hurst: hvT, volRank: vrT, atrRank: arT, dd: ddT, ret5: r5T,
        sideways: adxT < 18 && bwRT < 35, squeeze: bwRT < 10,
        clarity: regime === 0 ? clip((adxT - 18) / 20, 0.3, 1.0)
          : regime === 1 ? clip((25 - adxT) / 12, 0.3, 1.0)
            : regime === 2 ? clip((Math.max(vrT, arT) / 100 - 0.7) / 0.3, 0.3, 1.0) : 0.5,
        atr: nz(atrV[t]), res: resArr[t], sup: supArr[t], resIdx: resIdx[t], supIdx: supIdx[t],
        medVal: nz(medVal[t]), close: c
      };
    }

    if (!last) return { ok: false, reason: 'no score', bars: n };

    // confidence
    var dirS = sgn(last.rawS);
    var agree = 0;
    var cats = last.cats, w = last.weights;
    if (sgn(cats.trend) === dirS) agree += w.t;
    if (sgn(cats.mom) === dirS) agree += w.m;
    if (sgn(cats.rev) === dirS) agree += w.r;
    if (sgn(cats.vol) === dirS) agree += w.v;
    if (sgn(cats.struct) === dirS) agree += w.s;
    var conv = last.sig !== 0 ? Math.min(Math.abs(last.rawS) * 2, 1) : 1 - Math.min(Math.abs(last.rawS) * 2, 1);
    var conf = 100 * clip(0.45 * agree + 0.30 * conv + 0.25 * last.clarity, 0, 1) * last.lf;

    // trade plan (last bar)
    var c0 = last.close, atr0 = last.atr;
    var illiquid = last.medVal < LIQ_FULL / 3;
    var mult = STOP_MULT[last.regime] * (illiquid ? 1.2 : 1.0);
    var isSell = last.sig === -1;
    var stopL = c0 - mult * atr0;
    var srStop = isNum(last.sup) ? last.sup - 0.25 * atr0 : null;
    var stopLong = (isNum(srStop) && srStop > stopL && srStop < c0 - 0.75 * atr0) ? srStop : stopL;
    var stopPx = isSell ? c0 + mult * atr0 : stopLong;
    var riskPx = Math.abs(c0 - stopPx);
    var t1Long = (isNum(last.res) && last.res - c0 >= 1.2 * riskPx) ? last.res : c0 + 1.5 * riskPx;
    var t1Px = isSell ? c0 - 1.5 * riskPx : t1Long;
    var t2Px = isSell ? c0 - 3.0 * riskPx : c0 + 3.0 * riskPx;
    var rr = riskPx > 0 ? Math.abs(t1Px - c0) / riskPx : null;

    var sigText = last.sig === 1 ? (last.score >= 75 ? 'STRONG BUY' : 'BUY')
      : last.sig === -1 ? (last.score <= 25 ? 'STRONG SELL' : 'SELL/EXIT') : 'HOLD';
    var sigAr = last.sig === 1 ? (last.score >= 75 ? 'شراء قوي' : 'شراء')
      : last.sig === -1 ? (last.score <= 25 ? 'بيع قوي' : 'بيع') : 'انتظار';

    return {
      ok: true,
      bars: n,
      lastIndex: last.index,
      score: last.score,
      sig: last.sig,
      sigText: sigText,
      sigAr: sigAr,
      conf: conf,
      regime: {
        code: last.regime, name: REGIME_NAME[last.regime], ar: REGIME_AR[last.regime],
        sideways: last.sideways, squeeze: last.squeeze, clarity: last.clarity
      },
      adx: last.adx, hurst: last.hurst, volRank: last.volRank, atrRank: last.atrRank,
      dd: last.dd, ret5: last.ret5,
      cats: last.cats, weights: last.weights, dampen: last.dampen, lf: last.lf,
      levels: {
        entry: c0, stop: stopPx, t1: t1Px, t2: t2Px, rr: rr,
        res: last.res, sup: last.sup, resIdx: last.resIdx, supIdx: last.supIdx,
        illiquid: illiquid, medVal: last.medVal, atr: atr0
      },
      marks: marks,
      scoreSeries: scoreSeries,
      sigSeries: sigSeries
    };
  }

  global.EGXAE = { analyze: analyze };
})(window);
