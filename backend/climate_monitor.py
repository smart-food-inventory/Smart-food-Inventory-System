#!/usr/bin/env python3
# Smart Fridge brain: climate analysis, door/power/food-safety alerts,
# vegetable-drawer expiry alerts, hourly rollups, 5-day retention.
import os, sys, time, datetime, statistics, traceback
from collections import deque

import firebase_admin
from firebase_admin import credentials, db

# ===================== CONFIG =====================
DB_URL      = "https://fridgeinventory-7a9b0-default-rtdb.firebaseio.com"
SERVICE_KEY = "serviceAccountKeyFirebase.json"
# The household (users/<householdId>) this monitor watches. It is the uid of the
# account that owns the fridge in the app. Set it before starting:
#   FRIDGE_HOUSEHOLD=<uid> python3 climate_monitor.py
HOUSEHOLD   = os.environ.get("FRIDGE_HOUSEHOLD", "").strip()

RETENTION_SEC    = 5 * 24 * 3600
POLL_SEC         = 10
OFFLINE_SEC      = 180          # no sensor data for 3 min -> alert
WARN_C           = 5.0          # above this is outside safe fridge range (~41F)
DANGER_C         = 8.0
FREEZE_C         = 0.0          # veggies freeze near here
UNSAFE_SEC       = 2 * 3600     # food-safety "2 hour rule"
NOT_COOLING_SEC  = 30 * 60
DOOR_DT          = 1.2          # C above baseline -> door opened
DOOR_DH          = 5.0          # %RH above baseline -> door opened
DOOR_DT_CLOSE    = 0.7
DOOR_DH_CLOSE    = 3.0
DOOR_ALERT_SEC   = 300          # open this long -> alert
ENABLE_GAS_ALERT = True

VEG_LOCATIONS = {"veggie", "veg", "vegetable", "vegetables", "crisper", "drawer"}
VEG_WORDS = ["lettuce", "spinach", "kale", "arugula", "carrot", "celery", "broccoli",
             "cauliflower", "cucumber", "pepper", "cabbage", "cilantro", "parsley",
             "herb", "zucchini", "squash", "asparagus", "mushroom", "greens",
             "salad", "radish", "beet", "green onion", "scallion", "pea", "bean"]
SHELF_DAYS = {"lettuce": 7, "spinach": 5, "kale": 7, "arugula": 5, "carrot": 21,
              "celery": 14, "broccoli": 7, "cauliflower": 7, "cucumber": 7,
              "pepper": 10, "cabbage": 21, "cilantro": 7, "parsley": 7,
              "mushroom": 7, "zucchini": 7, "asparagus": 5, "strawberr": 5,
              "blueberr": 7, "salad": 5}

# ===================== STATE =====================
samples = deque()                # (ts, temp, hum, pressure, gas)
latest = {}
last_latest_ts = 0
door = {"state": "closed", "since": 0, "bt": 0.0, "bh": 0.0}
above_since = None
below_since = None
alerts_cache = {}

def home(path=""):
    """Path inside the household, e.g. home("/fridge_items")."""
    return f"/users/{HOUSEHOLD}{path}"

def climate_base():
    """Where the 30-minute windows are: the household's own path, or the old
    shared /bme until the boards are reflashed."""
    own = home("/climate")
    if db.reference(own + "/history").order_by_key().limit_to_first(1).get():
        return own
    return "/bme"

def now_ts():
    return int(time.time())

def med(v):
    return statistics.median(v)

def safe(fn):
    try:
        fn()
    except Exception:
        traceback.print_exc()

# ===================== ALERTS / EVENTS =====================
def set_alert(key, severity, msg, **extra):
    now = now_ts()
    old = alerts_cache.get(key)
    if old and old["severity"] == severity and old["msg"] == msg:
        return
    if old and old["severity"] == severity and now - old["_w"] < 60:
        return                                        # don't rewrite more than once a minute
    rec = {"severity": severity, "msg": msg, "type": key.split("_")[0],
           "since": old["since"] if old else now, "ts": now}
    rec.update(extra)
    db.reference(home(f"/monitor/alerts/{key}")).set(rec)
    alerts_cache[key] = dict(rec, _w=now)
    print(f"[ALERT:{severity}] {msg}")

def clear_alert(key):
    if key in alerts_cache:
        db.reference(home(f"/monitor/alerts/{key}")).delete()
        del alerts_cache[key]

def event(kind, msg):
    ts = now_ts()
    db.reference(home(f"/monitor/events/{ts}_{kind}")).set({"kind": kind, "msg": msg, "ts": ts})
    print(f"[EVENT] {kind}: {msg}")

# ===================== DATA IN =====================
def seed():
    start = now_ts() - 3 * 3600
    recs = db.reference(climate_base() + "/history").order_by_key().start_at(str(start)).get() or {}
    for k in sorted(recs):
        r = recs[k]
        if isinstance(r, dict) and "t" in r and "h" in r:
            samples.append((int(r.get("ts", k)), float(r["t"]), float(r["h"]),
                            float(r.get("p", 0)), float(r.get("g", 0))))
    print(f"seeded {len(samples)} samples")

def poll_latest():
    global latest, last_latest_ts
    d = db.reference("/bme/latest").get()
    if isinstance(d, dict) and "ts" in d and "t" in d and "h" in d:
        latest = d
        if d["ts"] != last_latest_ts:
            last_latest_ts = d["ts"]
            samples.append((d["ts"], float(d["t"]), float(d["h"]),
                            float(d.get("p", 0)), float(d.get("g", 0))))
    cutoff = now_ts() - 3 * 3600
    while samples and samples[0][0] < cutoff:
        samples.popleft()

def window(now, a, b):
    return [s for s in samples if now - a <= s[0] <= now - b]

def slope_per_min(points):
    n = len(points)
    if n < 6:
        return None
    mx = sum(p[0] for p in points) / n
    my = sum(p[1] for p in points) / n
    den = sum((p[0] - mx) ** 2 for p in points)
    if den == 0:
        return None
    return sum((p[0] - mx) * (p[1] - my) for p in points) / den * 60.0

# ===================== CLIMATE ANALYSIS =====================
def analyze():
    global above_since, below_since
    now = now_ts()

    age = now - last_latest_ts if last_latest_ts else 10 ** 9
    if age > OFFLINE_SEC:
        set_alert("sensor", "high",
                  f"No data from the fridge sensor for {min(age // 60, 9999)} min (sensor power or WiFi?)")
        return
    clear_alert("sensor")

    cur = window(now, 90, 0)
    if len(cur) < 3:
        return
    ct = med([s[1] for s in cur])
    ch = med([s[2] for s in cur])

    # ---- door: spike vs a rolling baseline, then watch the recovery ----
    if door["state"] == "closed":
        base = window(now, 3600, 300)
        if len(base) >= 20:
            bt = med([s[1] for s in base])
            bh = med([s[2] for s in base])
            if ct - bt >= DOOR_DT or ch - bh >= DOOR_DH:
                door.update(state="open", since=now, bt=bt, bh=bh)
                event("door_open", f"Door opened (temp +{ct - bt:.1f}C, humidity +{ch - bh:.1f}%)")
    else:
        dur = now - door["since"]
        sl = slope_per_min([(s[0], s[1]) for s in window(now, 240, 0)])
        recovered = (ct - door["bt"] <= DOOR_DT_CLOSE) and (ch - door["bh"] <= DOOR_DH_CLOSE)
        cooling_down = sl is not None and sl < -0.03 and dur > 120
        if recovered or cooling_down:
            door["state"] = "closed"
            event("door_closed", f"Door closed after about {dur // 60} min {dur % 60} s")
            clear_alert("door")
        elif dur >= DOOR_ALERT_SEC:
            set_alert("door", "high",
                      f"Fridge warmer than normal for {dur // 60} min - door ajar?")

    # ---- cooling failure / power outage / food safety ----
    if ct >= WARN_C:
        if above_since is None:
            above_since = now
    elif ct < WARN_C - 0.5:
        above_since = None
    dur_above = (now - above_since) if above_since else 0

    if dur_above >= UNSAFE_SEC:
        set_alert("cooling", "critical",
                  f"FOOD SAFETY: fridge above {WARN_C:.0f}C for {dur_above / 3600:.1f} h "
                  f"(now {ct:.1f}C). Perishables may be unsafe.")
    elif ct >= DANGER_C:
        set_alert("cooling", "high", f"Fridge is at {ct:.1f}C - danger zone")
    elif dur_above >= NOT_COOLING_SEC and door["state"] == "closed":
        set_alert("cooling", "high",
                  f"Fridge not cooling: above {WARN_C:.0f}C for {dur_above // 60} min - possible power outage")
    else:
        clear_alert("cooling")

    # ---- near freezing (veggies) ----
    if ct <= FREEZE_C:
        if below_since is None:
            below_since = now
    elif ct > FREEZE_C + 0.5:
        below_since = None
    if below_since and now - below_since >= 900:
        set_alert("freeze", "medium", f"Fridge at {ct:.1f}C - produce may freeze")
    else:
        clear_alert("freeze")

    # ---- gas resistance dropping vs earlier baseline (possible spoilage smell) ----
    if ENABLE_GAS_ALERT:
        recent_g = [s[4] for s in window(now, 1800, 0) if s[4] > 0]
        base_g = [s[4] for s in window(now, 3 * 3600, 3600) if s[4] > 0]
        if len(recent_g) >= 20 and len(base_g) >= 60:
            ratio = med(recent_g) / med(base_g)
            if ratio < 0.6:
                set_alert("air", "low",
                          f"Air quality in the fridge dropped {int((1 - ratio) * 100)}% - something may be spoiling")
            elif ratio > 0.8:
                clear_alert("air")

# ===================== ITEMS / EXPIRY =====================
def parse_date(s):
    if not s or not isinstance(s, str):
        return None
    s = s.strip()
    for fmt in ("%Y-%m-%d", "%m/%d/%Y", "%m/%d/%y", "%d-%b-%Y", "%b %d, %Y", "%B %d, %Y"):
        try:
            return datetime.datetime.strptime(s, fmt).date()
        except ValueError:
            pass
    return None

def is_veg(item):
    if str(item.get("location", "")).lower() in VEG_LOCATIONS:
        return True
    name = str(item.get("name", "")).lower()
    return any(w in name for w in VEG_WORDS)

def shelf_guess(item):
    added = item.get("added")
    if not isinstance(added, (int, float)):
        return None
    name = str(item.get("name", "")).lower()
    for word, days in SHELF_DAYS.items():
        if word in name:
            return datetime.date.fromtimestamp(added) + datetime.timedelta(days=days)
    return None

def check_items():
    items = db.reference(home("/fridge_items")).get()
    today = datetime.date.today()
    desired = {}
    if isinstance(items, dict):
        for key, it in items.items():
            if not isinstance(it, dict):
                continue
            name = str(it.get("name", "item"))
            exp = parse_date(it.get("expiration"))
            estimated = False
            if exp is None:
                exp = shelf_guess(it)
                estimated = exp is not None
            if exp is None:
                continue
            left = (exp - today).days
            veg = is_veg(it)
            tag = " (estimated)" if estimated else ""
            if left < 0:
                sev, msg = "high", f"{name} expired {-left} day(s) ago{tag}"
            elif left == 0:
                sev, msg = "high", f"{name} expires today{tag}"
            elif left == 1:
                sev, msg = ("high" if veg else "medium"), f"{name} expires tomorrow{tag}"
            elif veg and left <= 3:
                sev, msg = "medium", f"{name} (veggie drawer) expires in {left} days{tag}"
            else:
                continue
            if veg:
                msg = "🥬 " + msg
            desired[f"exp_{key}"] = (sev, msg, key)

    rank = {"high": 0, "medium": 1, "low": 2}
    keep = sorted(desired.items(), key=lambda kv: rank[kv[1][0]])[:25]
    keep_keys = set()
    for k, (sev, msg, item_key) in keep:
        set_alert(k, sev, msg, item=item_key)
        keep_keys.add(k)
    for k in [k for k in alerts_cache if k.startswith("exp_") and k not in keep_keys]:
        clear_alert(k)

# ===================== ROLLUPS / RETENTION / STATUS =====================
def rollup_hourly():
    start = (now_ts() // 3600) * 3600 - 6 * 3600
    base = climate_base()
    recs = db.reference(base + "/history").order_by_key().start_at(str(start)).get() or {}
    buckets = {}
    for k, r in recs.items():
        if isinstance(r, dict) and "t" in r and "h" in r:
            ts = int(r.get("ts", k))
            buckets.setdefault(ts // 3600 * 3600, []).append(r)
    updates = {}
    for b, rs in buckets.items():
        n = len(rs)
        updates[str(b)] = {
            "ts": b, "n": n,
            "t":  round(sum(r["t"] for r in rs) / n, 2),
            "tx": round(max(r.get("tx", r["t"]) for r in rs), 2),
            "tn": round(min(r.get("tn", r["t"]) for r in rs), 2),
            "h":  round(sum(r["h"] for r in rs) / n, 1),
            "hx": round(max(r.get("hx", r["h"]) for r in rs), 1),
            "p":  round(sum(r.get("p", 0) for r in rs) / n, 1),
            "g":  round(sum(r.get("g", 0) for r in rs) / n, 1),
        }
    if updates:
        db.reference(base + "/hourly").update(updates)

def prune():
    cutoff = str(now_ts() - RETENTION_SEC)
    base = climate_base()
    for path in (base + "/history", base + "/hourly", home("/monitor/events")):
        ref = db.reference(path)
        while True:
            old = ref.order_by_key().end_at(cutoff).limit_to_first(500).get()
            if not old:
                break
            ref.update({k: None for k in old})
            if len(old) < 500:
                break

def write_status():
    now = now_ts()
    age = now - last_latest_ts if last_latest_ts else None
    db.reference(home("/monitor/status")).set({
        "ts": now,
        "sensor": "offline" if (age is None or age > OFFLINE_SEC) else "online",
        "door": door["state"],
        "temp": latest.get("t", 0),
        "hum": latest.get("h", 0),
        "alerts": len(alerts_cache),
    })

# ===================== MAIN =====================
def main():
    if not HOUSEHOLD:
        sys.exit("Set FRIDGE_HOUSEHOLD to the household id (the owner's uid) first.")
    firebase_admin.initialize_app(credentials.Certificate(SERVICE_KEY), {"databaseURL": DB_URL})
    db.reference(home("/monitor/alerts")).delete()          # clean slate; alerts are rebuilt from live data
    safe(seed)
    t_items = t_hourly = t_prune = t_status = 0
    print("Climate monitor running")
    while True:
        now = time.time()
        safe(poll_latest)
        safe(analyze)
        if now >= t_items:
            safe(check_items);   t_items = now + 900
        if now >= t_hourly:
            safe(rollup_hourly); t_hourly = now + 3600
        if now >= t_prune:
            safe(prune);         t_prune = now + 3600
        if now >= t_status:
            safe(write_status);  t_status = now + 30
        time.sleep(POLL_SEC)

if __name__ == "__main__":
    main()