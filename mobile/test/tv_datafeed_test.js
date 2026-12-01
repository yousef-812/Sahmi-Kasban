// node mobile/test/tv_datafeed_test.js : exercises datafeed.js with a fake bridge.
const assert = require('assert');
const { createDatafeed } = require('../assets/chart/tv/datafeed.js');
const posted = [];
const df = createDatafeed({ post: (m) => posted.push(JSON.parse(m)) });
const DAY = 86400;
const base = 1764547200; // some day start
const candles = [0, 1, 2].map((i) => ({ time: base + i * DAY, open: 10 + i, high: 12 + i, low: 9 + i, close: 11 + i, volume: 1000 }));
const info = { ticker: 'COMI' };
(async () => {
  const got = new Promise((res) => df.feed.getBars(info, '1D', { from: base - DAY, to: base + 5 * DAY, countBack: 2 }, (b, m) => res({ b, m }), assert.fail));
  await new Promise((r) => setTimeout(r, 0));
  assert.strictEqual(posted[0].type, 'candles');
  assert.strictEqual(posted[0].params.interval, '1d');
  df.reply(posted[0].id, JSON.stringify({ candles }));
  const { b, m } = await got;
  assert.strictEqual(b.length, 3); assert.strictEqual(b[0].time, base * 1000); assert.strictEqual(m.noData, false);
  // window before all data -> noData
  const empty = await new Promise((res) => df.feed.getBars(info, '1D', { from: 0, to: base - 10 * DAY, countBack: 0 }, (b2, m2) => res({ b2, m2 }), assert.fail));
  assert.strictEqual(empty.m2.noData, true);
  // live tick updates the last bar
  const ticks = [];
  df.feed.subscribeBars(info, '1D', (bar) => ticks.push(bar), 'g1');
  await new Promise((r) => setTimeout(r, 0));
  df.tick(20, base + 2 * DAY + 3600, 5000);
  assert.strictEqual(ticks[0].time, (base + 2 * DAY) * 1000); assert.strictEqual(ticks[0].close, 20); assert.strictEqual(ticks[0].high, 20); assert.strictEqual(ticks[0].volume, 5000);
  df.tick(8, base + 2 * DAY + 7200, 6000); assert.strictEqual(ticks[1].low, 8);
  // next day rolls a new bar
  df.tick(9, base + 3 * DAY + 100, 100); assert.strictEqual(ticks[2].time, (base + 3 * DAY) * 1000); assert.strictEqual(ticks[2].open, 9);
  df.feed.unsubscribeBars('g1'); df.tick(1, base + 4 * DAY, 1); assert.strictEqual(ticks.length, 3);
  // error path
  const err = new Promise((res) => df.feed.getBars(info, '5', { from: 0, to: 9e9, countBack: 1 }, assert.fail, res));
  await new Promise((r) => setTimeout(r, 0));
  df.reply(posted[posted.length - 1].id, JSON.stringify({ error: 'boom' }));
  assert.strictEqual(await err, 'boom');
  console.log('datafeed tests ok');
})().catch((e) => { console.error(e); process.exit(1); });
