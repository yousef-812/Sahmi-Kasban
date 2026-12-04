# Visual smoke test: needs candle fixtures /tmp/klt/c_<interval>.json and playwright+chrome.
import threading,http.server,socketserver,functools,json,time,sys,random
from playwright.sync_api import sync_playwright
class Q(http.server.SimpleHTTPRequestHandler):
    def log_message(self,*a):pass
socketserver.TCPServer.allow_reuse_address=True
srv=socketserver.ThreadingTCPServer(("127.0.0.1",8098),functools.partial(Q,directory="/tmp/Sahmi-Kasban/mobile/assets/chart/kl"))
threading.Thread(target=srv.serve_forever,daemon=True).start()
fx={k:open("/tmp/klt/c_%s.json"%k).read() for k in ["1d","5m","15m","30m","1m"]}
errs=[]
def run(name,vw,vh,dsf,theme):
    with sync_playwright() as p:
        b=p.chromium.launch(executable_path="/usr/bin/google-chrome",headless=True,args=["--no-sandbox","--use-gl=swiftshader","--enable-unsafe-swiftshader"])
        ctx=b.new_context(viewport={"width":vw,"height":vh},device_scale_factor=dsf,has_touch=(vw<600))
        pg=ctx.new_page()
        pg.on("pageerror",lambda e:errs.append(str(e)[:200]))
        pg.on("console",lambda m:errs.append(m.text[:200]) if m.type=="error" else None)
        def post(s):
            m=json.loads(s)
            if m["type"]=="candles":
                pg.evaluate("([i,d])=>window.sahmiBridgeReply(i,d)",[m["id"],fx[m["params"]["interval"]]])
        pg.expose_function("__sahmiPost",post)
        pg.goto("http://127.0.0.1:8098/index.html");time.sleep(1)
        pg.evaluate("t=>window.sahmiStart('COMI',t)",theme);time.sleep(2)
        pg.screenshot(path="/tmp/klt/shots/%s_1_plain.png"%name)
        for lab in ["MA","بولنجر","حجم","RSI","MACD"]:
            pg.get_by_role("button",name=lab,exact=True).click();time.sleep(.5)
        # live ticks (simulated random walk from last close; market is closed today)
        last=json.loads(fx["1d"])["candles"][-1]["close"];px=last;now=int(time.time())
        for i in range(12):
            px=round(px*(1+random.uniform(-.004,.005)),2);pg.evaluate("a=>window.sahmiTick(a[0],a[1],a[2])",[px,now+i,800000+i*5000]);time.sleep(.1)
        time.sleep(1)
        pg.screenshot(path="/tmp/klt/shots/%s_2_indicators.png"%name)
        # draw: horizontal line + trend line + fib via clicks on chart area
        box=pg.locator("#chart").bounding_box();x0=box["x"];y0=box["y"];w=box["width"];h=box["height"]
        def draw(btn,pts):
            pg.get_by_role("button",name=btn,exact=True).click();time.sleep(.3)
            for (fx_,fy_) in pts:
                pg.mouse.click(x0+w*fx_,y0+h*fy_);time.sleep(.25)
        draw("أفقي",[(0.5,0.3)])
        draw("اتجاه",[(0.3,0.55),(0.7,0.35)])
        draw("فيبو",[(0.4,0.2),(0.8,0.45)])
        draw("مستطيل",[(0.15,0.15),(0.35,0.3)])
        time.sleep(1)
        pg.screenshot(path="/tmp/klt/shots/%s_3_drawings.png"%name)
        pg.get_by_role("button",name="5د",exact=True).click();time.sleep(2)
        pg.screenshot(path="/tmp/klt/shots/%s_4_5min.png"%name)
        b.close()
run("phone",390,844,2,"dark")
run("phone_light",390,844,2,"light") if len(sys.argv)>1 else None
print("errors:",errs[:6])
