# Visual smoke test for the in-app chart page (mobile/assets/chart/kl).
#
# Prep, once: save real API candles as /tmp/c_<TICKER>.json (1d) and
# /tmp/c_<TICKER>_<interval>.json, e.g.
#   curl -H "Authorization: Bearer <token>" #     https://sahmi-kasban.fly.dev/api/v1/market/candles/COMI?interval=1d -o /tmp/c_COMI.json
# Then: HOME=/home/sandbox PYTHONPATH= <venv>/bin/python tools/kl_chart_visual_test.py
# Screenshots land in /tmp/klt/shots/.
import threading, http.server, socketserver, functools, json, time, sys, random
from playwright.sync_api import sync_playwright

DIR = "/tmp/Sahmi-Kasban/mobile/assets/chart/kl"

class Q(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *a):
        pass

socketserver.TCPServer.allow_reuse_address = True
srv = socketserver.ThreadingTCPServer(("127.0.0.1", 8099), functools.partial(Q, directory=DIR))
threading.Thread(target=srv.serve_forever, daemon=True).start()

def load(p):
    return open(p).read()

FX = {
    "1d": load("/tmp/c_COMI.json"),
    "5m": load("/tmp/c_COMI_5m.json"),
    "15m": load("/tmp/c_COMI_15m.json"),
    "30m": load("/tmp/c_COMI_15m.json"),
    "1m": load("/tmp/c_COMI_5m.json"),
}

errs = []

def run(name, vw, vh, dsf, theme, expand=True):
    with sync_playwright() as p:
        b = p.chromium.launch(executable_path="/usr/bin/google-chrome", headless=True,
                              args=["--no-sandbox", "--use-gl=swiftshader", "--enable-unsafe-swiftshader"])
        ctx = b.new_context(viewport={"width": vw, "height": vh}, device_scale_factor=dsf, has_touch=(vw < 600))
        pg = ctx.new_page()
        pg.on("pageerror", lambda e: errs.append("PAGEERROR " + str(e)[:300]))
        pg.on("console", lambda m: errs.append("CONSOLE " + m.text[:200]) if m.type == "error" else None)

        def post(s):
            m = json.loads(s)
            if m["type"] == "candles":
                interval = m["params"].get("interval", "1d")
                pg.evaluate("([i,d])=>window.sahmiBridgeReply(i,d)", [m["id"], FX.get(interval, FX["1d"])])
        pg.expose_function("__sahmiPost", post)
        pg.goto("http://127.0.0.1:8099/index.html")
        time.sleep(1)
        pg.evaluate("t=>window.sahmiStart('COMI',t)", theme)
        time.sleep(3)
        pg.screenshot(path="/tmp/klt/shots/%s_1_chart.png" % name)
        if expand:
            try:
                pg.click("#ae-h", timeout=3000)
            except Exception as e:
                errs.append("click panel: %s" % str(e)[:120])
            time.sleep(0.7)
            pg.screenshot(path="/tmp/klt/shots/%s_2_panel.png" % name)
        # live ticks
        last = json.loads(FX["1d"])["candles"][-1]["close"]
        px = last
        now = int(time.time())
        for i in range(8):
            px = round(px * (1 + random.uniform(-.003, .004)), 2)
            pg.evaluate("a=>window.sahmiTick(a[0],a[1],a[2])", [px, now + i, 800000 + i * 5000])
            time.sleep(0.15)
        time.sleep(1)
        pg.screenshot(path="/tmp/klt/shots/%s_3_ticks.png" % name)
        info = pg.evaluate("()=>{const r=window.EGXAE?null:null; return document.getElementById('ae-b').innerText.slice(0,400);}")
        print("panel text:", info.replace("\n", " | ")[:400])
        # zoom out to show BUY/SELL markers
        pg.evaluate("()=>{window.sahmiChart.setBarSpace(4); window.sahmiChart.scrollToDataIndex(235);}")
        time.sleep(1.5)
        pg.screenshot(path="/tmp/klt/shots/%s_5_marks.png" % name)
        # 5 minute period, engine must stay on daily numbers and redraw
        pg.get_by_role("button", name="5د", exact=True).click()
        time.sleep(3)
        pg.screenshot(path="/tmp/klt/shots/%s_4_5min.png" % name)
        b.close()

run("ae_phone", 390, 844, 2, "dark")
print("errors:", errs[:8])
