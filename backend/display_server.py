    
#NEW SCRIPT BELOW changes made, strict scroll check, retry before giveup
#bottom limit recheck. build coordinates based on ends

#Another attempt:

import threading, queue, time, struct, io, base64, logging, socket
import numpy as np
from PIL import Image
from flask import Flask, request, Response, abort
from werkzeug.serving import WSGIRequestHandler
from playwright.sync_api import sync_playwright

URL = "https://lettnce.github.io/test_output/"
W, H = 800, 480
KB_Y = 260                 # keyboard top on the panel (must match sketch)
KEY = "change-me"          # must match the CrowPanel sketch

HTTP_PORT = 8080
DISCOVERY_PORT = 8099      # the panel broadcasts here to find this PC

FIXED_TOP = 0              # px of fixed bar at the top (AppBar). Flutter default = 56
FIXED_BOTTOM = 0           # px of fixed bar at the bottom (nav bar). 0 if none
LEAD = 400                 # how many px ahead of your finger to pre-render
CB = 2048                  # page cache rows -- must match the sketch
MAXROWS = 480              # max page rows sent per response

WSGIRequestHandler.protocol_version = "HTTP/1.1"
logging.getLogger("werkzeug").setLevel(logging.ERROR)

app = Flask(__name__)
cond = threading.Condition()
slock = threading.Lock()
state = {"seq": 0, "kb": False, "amax": -1, "bg": 0xFFFFFF, "epoch": 0}
want = {"T": 0, "dir": 0}
actions = queue.Queue()

Sc = np.zeros((CB, W), dtype=np.uint16)        # page cache (page rows mod CB)
Sabs = np.full(CB, -1, dtype=np.int64)         # which page row each slot holds
dirty = np.zeros(CB, dtype=bool)               # rows the panel still needs
fx = {"top": np.zeros((max(FIXED_TOP, 1), W), np.uint16),
      "bot": np.zeros((max(FIXED_BOTTOM, 1), W), np.uint16),
      "top_dirty": True, "bot_dirty": True}

JS_KB = """() => {
  const e = document.activeElement;
  if (!e) return false;
  if (e.isContentEditable) return true;
  if (e.tagName === 'TEXTAREA') return true;
  if (e.tagName === 'INPUT') {
    return !['checkbox','radio','button','submit','range','color','file','image','reset'].includes(e.type);
  }
  return false;
}"""
JS_RAF = "() => new Promise(r => requestAnimationFrame(() => r()))"

def to565(img):
    a = np.asarray(img, dtype=np.uint16)
    return ((a[..., 0] & 0xF8) << 8) | ((a[..., 1] & 0xFC) << 3) | (a[..., 2] >> 3)

PAD565 = int(((0x1C & 0xF8) << 8) | ((0x1C & 0xFC) << 3) | (0x1C >> 3))

def dominant_rgb(tile):
    s = tile[::6, ::6]
    vals, counts = np.unique(s, return_counts=True)
    v = int(vals[counts.argmax()])
    r = ((v >> 11) & 31) * 255 // 31
    g = ((v >> 5) & 63) * 255 // 63
    b = (v & 31) * 255 // 31
    return (r << 16) | (g << 8) | b

# ---------------------------------------------------------------- scroll detection
WTS = (np.random.RandomState(7).randint(1, 2**31 - 1, size=W).astype(np.uint64)
       * np.uint64(0x9E3779B1))

def row_hashes(x):
    return (x.astype(np.uint64) * WTS).sum(axis=1, dtype=np.uint64)

def vote_shift(prev, cur):
    hp, hc = row_hashes(prev), row_hashes(cur)
    up, ip, cp = np.unique(hp, return_index=True, return_counts=True)
    uc, ic, cc = np.unique(hc, return_index=True, return_counts=True)
    mp, mc = cp == 1, cc == 1
    common, ap, ac = np.intersect1d(up[mp], uc[mc], assume_unique=True, return_indices=True)
    if common.size < 6:
        return None
    shifts = ip[mp][ap] - ic[mc][ac]
    vals, counts = np.unique(shifts, return_counts=True)
    best = int(counts.argmax())
    if counts[best] < max(6, int(0.5 * common.size)):
        return None
    return int(vals[best])

def match_frac(prev, cur, s):
    """Fraction of rows where cur[y] == prev[y+s]."""
    n = cur.shape[0]
    a = abs(s)
    if a >= n:
        return 0.0
    if s >= 0:
        x, y = cur[:n - a], prev[a:]
    else:
        x, y = cur[a:], prev[:n - a]
    return float((x == y).all(axis=1).mean())

def detect_shift(prev, cur, d):
    """How far did the page really scroll? Every candidate is verified against the actual rows."""
    if prev is None or prev.shape != cur.shape:
        return d
    if np.array_equal(prev, cur):
        return 0
    if match_frac(prev, cur, d) >= 0.6:           # moved as asked (some rows may be animating)
        return d
    s = vote_shift(prev, cur)
    if s is not None and match_frac(prev, cur, s) >= 0.6:
        return s
    if match_frac(prev, cur, 0) >= 0.9:           # basically the same picture: did not move
        return 0
    return d

# ---------------------------------------------------------------- browser
class Browser:
    def __init__(self, page, cdp):
        self.page, self.cdp = page, cdp
        self.A = 0                 # page row at the top of the scroll area
        self.amax = None           # bottom of page, once discovered
        self.amax_t = 0.0
        self.scale = 1.0           # px scrolled per wheel unit (self-calibrating)
        self.kb = False
        self.prev = None
        self.top_fail = 0

    def vh(self):
        return (KB_Y if self.kb else H - FIXED_BOTTOM) - FIXED_TOP

    def settle(self):
        try:
            self.page.evaluate(JS_RAF)
        except Exception:
            pass

    def grab(self):
        try:
            r = self.cdp.send("Page.captureScreenshot", {"format": "png", "optimizeForSpeed": True})
            png = base64.b64decode(r["data"])
        except Exception:
            png = self.page.screenshot(type="png")
        f = to565(Image.open(io.BytesIO(png)).convert("RGB"))
        if f.shape[0] < H:
            full = np.full((H, W), PAD565, dtype=np.uint16)
            full[:f.shape[0]] = f
            f = full
        return f

    def clamp(self, t):
        t = max(0, int(t))
        if self.amax is not None:
            t = min(t, self.amax)
        return t

    def reset_cache(self):
        with slock:
            Sabs[:] = -1
            dirty[:] = False
            fx["top_dirty"] = fx["bot_dirty"] = True
        with cond:
            state["epoch"] += 1
        self.amax = None
        self.top_fail = 0

    def hard_reset(self):
        """Scroll the real page to the top and rebuild all coordinates from scratch."""
        print("[scroll] hard reset: scrolling to the top")
        same, prev = 0, None
        for _ in range(60):
            try:
                self.page.mouse.move(W // 2, FIXED_TOP + self.vh() // 2)
                self.page.mouse.wheel(0, -3000)
            except Exception:
                break
            self.settle()
            time.sleep(0.06)
            f = self.grab()
            tile = f[FIXED_TOP:FIXED_TOP + self.vh()]
            if prev is not None and np.array_equal(tile, prev):
                same += 1
                if same >= 2:
                    break
            else:
                same = 0
            prev = tile
        self.A = 0
        self.scale = 1.0
        self.prev = None
        self.reset_cache()

    def cycle(self, target=None):
        """Optionally scroll one step toward target, then capture and store a tile."""
        d = 0
        wheel = 0.0
        if target is not None:
            d = self.clamp(target) - self.A
            step = max(64, self.vh() - 48)
            d = max(-step, min(step, d))
        if d != 0:
            wheel = d / self.scale
            try:
                self.page.mouse.move(W // 2, FIXED_TOP + self.vh() // 2)
                self.page.mouse.wheel(0, wheel)
            except Exception as e:
                print("wheel error:", e)
            self.settle()

        f = self.grab()
        tile = f[FIXED_TOP:FIXED_TOP + self.vh()]

        if d != 0 and self.prev is not None:
            s = detect_shift(self.prev, tile, d)
            tries = 0
            while tries < 3 and abs(s) < abs(d) - 2:      # moved less than asked: page may just be slow
                time.sleep(0.08 * (tries + 1))
                self.settle()
                f = self.grab()
                tile = f[FIXED_TOP:FIXED_TOP + self.vh()]
                s2 = detect_shift(self.prev, tile, d)
                if abs(s2) > abs(s):
                    s = s2
                tries += 1

            full_step = abs(s) >= abs(d) - 2
            if full_step and abs(wheel) >= 20 and s * wheel > 0:
                obs = s / wheel
                if 0.5 <= obs <= 2.0:
                    self.scale = min(2.0, max(0.5, 0.7 * self.scale + 0.3 * obs))

            self.A = max(0, self.A + s)
            if full_step:
                self.top_fail = 0
            elif d > 0:                                   # confirmed after retries: bottom of the page
                self.top_fail = 0
                self.amax = self.A
                self.amax_t = time.time()
            elif self.A <= 2:                             # reached the top
                self.A = 0
                self.top_fail = 0
            else:                                         # wanted up, could not: page may have changed
                self.top_fail += 1
                if self.top_fail >= 3:
                    print("[scroll] cannot go up but expected room - re-basing to the top")
                    self.A = 0
                    self.reset_cache()
        if self.A < 0:
            self.A = 0

        self.prev = tile.copy()
        self.publish(f, tile)
        return d != 0

    def publish(self, f, tile):
        n = tile.shape[0]
        rows = self.A + np.arange(n)
        slots = rows % CB
        with slock:
            changed = (Sabs[slots] != rows) | (Sc[slots] != tile).any(axis=1)
            Sc[slots] = tile
            Sabs[slots] = rows
            dirty[slots] |= changed
            if FIXED_TOP:
                top = f[:FIXED_TOP]
                if not np.array_equal(top, fx["top"]):
                    fx["top"] = top.copy()
                    fx["top_dirty"] = True
            if FIXED_BOTTOM and not self.kb:
                bot = f[H - FIXED_BOTTOM:]
                if not np.array_equal(bot, fx["bot"]):
                    fx["bot"] = bot.copy()
                    fx["bot_dirty"] = True
        bg = dominant_rgb(tile)
        with cond:
            state["kb"] = self.kb
            state["amax"] = -1 if self.amax is None else self.amax
            state["bg"] = bg
            state["seq"] += 1
            cond.notify_all()

    def handle(self, ev):
        if ev[0] == "tap":
            x, y, t = ev[1], ev[2], ev[3]
            for _ in range(40):                           # bring the browser to where the panel is
                goal = self.clamp(t)
                if self.A == goal:
                    break
                before = self.A
                self.cycle(goal)
                if self.A == before:
                    break
            try:
                self.page.mouse.click(x, y)
            except Exception as e:
                print("click error:", e)
            self.settle()
            self.amax = None
            self.top_fail = 0
        elif ev[0] == "key":
            c = ev[1]
            try:
                if c == 8:
                    self.page.keyboard.press("Backspace")
                elif c == 13:
                    self.page.keyboard.press("Enter")
                elif c == 27:
                    self.page.evaluate("document.activeElement && document.activeElement.blur()")
                else:
                    self.page.keyboard.type(chr(c))
            except Exception as e:
                print("key error:", e)
            self.settle()
        elif ev[0] == "reset":
            self.hard_reset()

def prefetch_target(br, T, dr):
    if dr > 0:
        return T + LEAD if br.A < T + LEAD else br.A
    if dr < 0:
        return max(0, T - LEAD) if br.A > T - LEAD else br.A
    return T

def browser_loop():
    with sync_playwright() as p:
        browser = p.chromium.launch(args=[
            "--disable-smooth-scrolling",
            "--disable-background-timer-throttling",
            "--disable-renderer-backgrounding",
            "--disable-backgrounding-occluded-windows",
        ])
        page = browser.new_page(viewport={"width": W, "height": H}, device_scale_factor=1)
        cdp = page.context.new_cdp_session(page)
        page.goto(URL, wait_until="load")
        br = Browser(page, cdp)
        last_kb_check = 0.0

        while True:
            acted = False
            while True:
                try:
                    ev = actions.get_nowait()
                except queue.Empty:
                    break
                br.handle(ev)
                acted = True

            now = time.time()
            if acted or now - last_kb_check > 0.4:
                last_kb_check = now
                try:
                    kbw = bool(page.evaluate(JS_KB))
                except Exception:
                    kbw = br.kb
                if kbw != br.kb:
                    br.kb = kbw
                    page.set_viewport_size({"width": W, "height": KB_Y if kbw else H})
                    br.prev = None
                    br.amax = None
                    if kbw:
                        try:
                            page.evaluate("document.activeElement.scrollIntoView({block:'center'})")
                        except Exception:
                            pass
                    with slock:
                        fx["bot_dirty"] = True

            # the "bottom of page" limit must never latch: re-test it while the user keeps pushing
            if (br.amax is not None and want["dir"] > 0 and want["T"] >= br.amax - 4
                    and time.time() - br.amax_t > 1.5):
                br.amax = None

            br.cycle(prefetch_target(br, want["T"], want["dir"]))

# ---------------------------------------------------------------- encoding
def rle(sub):
    h, w = sub.shape
    a = sub.ravel()
    brk = np.empty(a.size, dtype=bool)
    brk[0] = True
    brk[1:] = a[1:] != a[:-1]
    brk[::w] = True
    starts = np.flatnonzero(brk)
    lens = np.diff(np.append(starts, a.size))
    out = np.empty((starts.size, 2), dtype="<u2")
    out[:, 0] = lens
    out[:, 1] = a[starts]
    return out.tobytes()

def encode_rect(arr, x, y, kind, swap):
    sub = np.ascontiguousarray(arr)
    h, w = sub.shape
    if swap:
        sub = ((sub << 8) | (sub >> 8)).astype(np.uint16)
    r = rle(sub)
    if len(r) < w * h * 2:
        comp, payload = 1, r
    else:
        comp, payload = 0, sub.astype("<u2").tobytes()
    return struct.pack("<HiHHHI", x, y, w, h, comp | (kind << 8), len(payload)) + payload

def collect_rects(swap, t, kb):
    jobs = []
    with slock:
        if FIXED_TOP and fx["top_dirty"]:
            jobs.append((fx["top"].copy(), 0, 0, 0))
            fx["top_dirty"] = False
        if FIXED_BOTTOM and not kb and fx["bot_dirty"]:
            jobs.append((fx["bot"].copy(), 0, H - FIXED_BOTTOM, 0))
            fx["bot_dirty"] = False
        idx = np.flatnonzero(dirty)
        if idx.size:
            rows = Sabs[idx]
            ok = rows >= 0
            idx, rows = idx[ok], rows[ok]
            if rows.size:
                vh = (KB_Y if kb else H - FIXED_BOTTOM) - FIXED_TOP
                order = np.argsort(np.abs(rows - (t + vh // 2)), kind="stable")[:MAXROWS]
                sel = np.sort(rows[order])
                for g in np.split(sel, np.flatnonzero(np.diff(sel) != 1) + 1):
                    slots = g % CB
                    jobs.append((Sc[slots], 0, int(g[0]), 1))
                    dirty[slots] = False
    return [encode_rect(a, x, y, kind, swap) for a, x, y, kind in jobs]

# ---------------------------------------------------------------- HTTP
@app.before_request
def check_key():
    if request.args.get("k") != KEY:
        abort(403)

@app.route("/sync")
def sync():
    a = request.args
    t = int(a.get("t", 0))
    want["T"], want["dir"] = t, int(a.get("dir", 0))
    wait = min(int(a.get("wait", 0)), 2000) / 1000.0
    swap = a.get("sw") == "1"
    if a.get("boot") == "1":
        actions.put(("reset",))                        # panel just (re)started: begin from a clean state
    if a.get("full") == "1":
        with slock:
            dirty[:] = Sabs >= 0
            fx["top_dirty"] = fx["bot_dirty"] = True

    deadline = time.time() + wait
    while True:
        with cond:
            kb = state["kb"]
        rects = collect_rects(swap, t, kb)
        if rects:
            break
        left = deadline - time.time()
        if left <= 0:
            break
        with cond:
            cond.wait(min(left, 0.02))

    with cond:
        hdr = {"X-Kb": "1" if state["kb"] else "0", "X-Bg": str(state["bg"]),
               "X-Max": str(state["amax"]), "X-Ft": str(FIXED_TOP),
               "X-Fb": str(FIXED_BOTTOM), "X-Ep": str(state["epoch"])}
    body = struct.pack("<H", len(rects)) + b"".join(rects)
    return Response(body, mimetype="application/octet-stream", headers=hdr)

@app.route("/tap")
def tap():
    a = request.args
    t = int(a.get("t", 0))
    want["T"] = t
    actions.put(("tap", int(a["x"]), int(a["y"]), t))
    return "ok"

@app.route("/key")
def key():
    want["T"] = int(request.args.get("t", want["T"]))
    actions.put(("key", int(request.args["c"])))
    return "ok"

@app.route("/reset")
def reset():
    actions.put(("reset",))
    return "ok"

# ---------------------------------------------------------------- discovery
def lan_ip():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(("8.8.8.8", 80))
        return s.getsockname()[0]
    except Exception:
        return "unknown"
    finally:
        s.close()

def discovery_loop():
    """Answers the panel's broadcast 'FRIDGE?' so it can find this PC on any WiFi."""
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(("", DISCOVERY_PORT))
    while True:
        try:
            data, addr = s.recvfrom(256)
            if data.startswith(b"FRIDGE?"):
                s.sendto(f"FRIDGE:{HTTP_PORT}".encode(), addr)
        except Exception as e:
            print("discovery error:", e)
            time.sleep(1)

if __name__ == "__main__":
    threading.Thread(target=browser_loop, daemon=True).start()
    threading.Thread(target=discovery_loop, daemon=True).start()
    print(f"Server up on {lan_ip()}:{HTTP_PORT}  (discovery on UDP {DISCOVERY_PORT})")
    app.run(host="0.0.0.0", port=HTTP_PORT, threaded=True)