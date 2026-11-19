#Last final attempt

import urllib.request
import cv2
import numpy as np
import pytesseract
import time
import re
import os
import shutil
import date_parser  # expiration date formats (backend/date_parser.py)
import photo_ocr    # phone photos: find, crop, rotate the label
import cloud_ocr     # Azure OpenAI reader + deployment fallback (see cloud_ocr.py)
import produce       # POST /produce: fruit / vegetable photo check
import socket
from collections import Counter
from concurrent.futures import ThreadPoolExecutor, as_completed
from flask import Flask, jsonify, request
from flask_cors import CORS


# ************ Configuration ***********
# Tesseract: $TESSERACT_CMD, else whatever is on PATH (Linux/Codespace),
# else the default Windows install location.
pytesseract.pytesseract.tesseract_cmd = (
    os.environ.get("TESSERACT_CMD")
    or shutil.which("tesseract")
    or r"C:\Program Files\Tesseract-OCR\tesseract.exe"
)
ESP32_URL = os.environ.get("ESP32_URL", "http://172.20.10.7/capture")       #CHANGE BASED ON WHAT ARDUINO SENDS OUT
socket.setdefaulttimeout(5)

app = Flask(__name__)
# Optional shared token for a hosted server. When OCR_TOKEN is set, POST /ocr and /produce
# must send the same value in the X-OCR-Token header (app and ESP32 do).
OCR_TOKEN = os.environ.get("OCR_TOKEN", "").strip()
app.config["MAX_CONTENT_LENGTH"] = 10 * 1024 * 1024  # 10 MB photos at most


@app.before_request
def _check_ocr_token():
    if OCR_TOKEN and request.path in ("/ocr", "/produce") and request.method == "POST":
        if request.headers.get("X-OCR-Token", "") != OCR_TOKEN:
            return jsonify({"success": False, "message": "Missing or wrong OCR token"}), 401
CORS(app)

# ********** Settings, important ***************
SCALE            = 0.4
CAPTURE_DELAY    = 0.3       # brief settle before first grab
BURST_COUNT      = 6         # max attempts before giving up
BURST_DELAY      = 0.10      # gap between grabs
MIN_TEXT_LEN     = 4
CONFIDENCE_THRESHOLD  = 2    # minimum hits to accept a date at end of burst !!!
EARLY_EXIT_HITS       = 6    # stop immediately once a date is seen this many times !!

# ********** Debug window **************
# Set SHOW_DEBUG_WINDOW=0 where there is no screen (Codespace, server).
SHOW_DEBUG_WINDOW = os.environ.get("SHOW_DEBUG_WINDOW", "1") == "1"

# ************ ROI Window(adjustable..seperate code found perfect settings! )******
ROI_LEFT_PERCENT   = 0.33000000000000007
ROI_TOP_PERCENT    = 0.04999999999999999
ROI_WIDTH_PERCENT  = 0.45999999999999996
ROI_HEIGHT_PERCENT = 0.6400000000000001

# *********** OCR character correction possible conditions *************
OCR_FIXES = {
    'O': '0', 'o': '0',
    'I': '1', 'l': '1',
    'B': '8', 'S': '5',
    'G': '6', 'Z': '2',
}

def fix_ocr_chars(text):
    """Fix OCR mis-reads only inside digit-heavy tokens (protects month names)."""
    def _fix(tok):
        core = re.sub(r'[/\-\.]', '', tok)
        if not core:
            return tok
        if sum(c.isdigit() for c in core) / len(core) >= 0.75:
            return ''.join(OCR_FIXES.get(c, c) for c in tok)
        return tok
    return ' '.join(_fix(t) for t in text.split())

# *********** Date normalization **********
MONTH_MAP = {
    'JAN': '01', 'FEB': '02', 'MAR': '03', 'APR': '04',
    'MAY': '05', 'JUN': '06', 'JUL': '07', 'AUG': '08',
    'SEP': '09', 'OCT': '10', 'NOV': '11', 'DEC': '12',
}

def normalize_date(date_str):
    """Convert detected dates into strict YYYY-MM-DD format only."""
    if not date_str:
        return None

    s = date_str.upper().strip()

    # Replace separators with spaces
    s_sp = re.sub(r'[/\-\.]', ' ', s).strip()
    parts = s_sp.split()

    # ------------ "ISO" FORMAT: YYYY MM DD ------------------
    m = re.match(r'^(\d{4})\s(\d{1,2})\s(\d{1,2})$', s_sp)
    if m:
        year  = int(m.group(1))
        month = int(m.group(2))
        day   = int(m.group(3))

        if 1 <= month <= 12 and 1 <= day <= 31:
            return f"{year:04d}-{month:02d}-{day:02d}"


    # ************** MONTH NAME FORMATS *****************
    month_idx = next((i for i, p in enumerate(parts) if p[:3] in MONTH_MAP), None)

    if month_idx is not None:
        mon = int(MONTH_MAP[parts[month_idx][:3]])
        others = [p for i, p in enumerate(parts) if i != month_idx]

        if len(others) == 2:
            a, b = others

            # determining year
            if len(a) == 4:
                year = int(a)
                day = int(b)
            elif len(b) == 4:
                year = int(b)
                day = int(a)
            else:
                # 2-digit year condition
                if int(b) > 31:
                    year = int("20" + b)
                    day = int(a)
                else:
                    year = int("20" + a)
                    day = int(b)

            if 1 <= mon <= 12 and 1 <= day <= 31:
                return f"{year:04d}-{mon:02d}-{day:02d}"

        # Reject incomplete dates like (MAY 2026?)
        return None

    # PURE NUMERIC DATES
    nums = re.findall(r'\d+', s)

    if len(nums) >= 3:
        a, b, c = nums[0], nums[1], nums[2]

        # YYYY MM DD
        if len(a) == 4:
            year = int(a)
            month = int(b)
            day = int(c)

        # MM DD YYYY  or DD MM YYYY
        elif len(c) == 4:
            year = int(c)

            if int(a) > 12:
                day = int(a)
                month = int(b)
            else:
                month = int(a)
                day = int(b)

        # MM DD YY or DD MM YY
        else:
            year = int("20" + c)

            if int(a) > 12:
                day = int(a)
                month = int(b)
            else:
                month = int(a)
                day = int(b)

        # Validate
        if (
            1 <= month <= 12 and
            1 <= day <= 31 and
            2000 <= year <= 2099
        ):
            return f"{year:04d}-{month:02d}-{day:02d}"

    # REJECT PARTIAL DATES
    return None



# ************** Label detection ***************
_MONTH_RE = r'(?:JAN|FEB|MAR|APR|MAY|JUN|JUL|AUG|SEP|OCT|NOV|DEC)[A-Z]*'

DATE_PATTERNS = [
    r'\b(\d{4}[-/\.]\d{2}[-/\.]\d{2})\b',                                          # ISO
    r'\b(\d{1,2}[/\-\.]\d{1,2}[/\-\.]\d{2,4})\b',                                 # numeric sep
    r'\b(\d{1,2}[\s\-\./]+' + _MONTH_RE + r'[\s\-\./]+\d{2,4})\b',                # DD MON YY(YY)
    r'\b(' + _MONTH_RE + r'[\s\-\./]+\d{1,2}[\s\-\./]+\d{2,4})\b',                # MON DD YY(YY)
    r'\b(' + _MONTH_RE + r'[\s\-\./]+\d{2,4})\b',                                  # MON YY
    r'\b(\d{6})\b',                                                                  # MMDDYY compact
    r'\b(\d{2}/\d{2})\b',                                                            # MM/YY partial
]

def extract_date(text):
    """Try every pattern on raw text, dot-normalised text, and dash-normalised text."""
    candidates = [text, text.replace('.', '/'), text.replace('.', '-')]
    for candidate in candidates:
        candidate = fix_ocr_chars(candidate)
        for pat in DATE_PATTERNS:
            m = re.search(pat, candidate)
            if m:
                raw = m.group(1).strip()
                if re.fullmatch(r'\d{6}', raw):
                    month = int(raw[0:2])
                    day   = int(raw[2:4])
                    year  = int("20" + raw[4:6])

                    if 1 <= month <= 12 and 1 <= day <= 31:
                        raw = f"{year:04d}-{month:02d}-{day:02d}"
                return raw
    return None

# ******************** Detects Label **********************
def detect_label(text):
    t = text.upper()
    keywords = [
        "USE BY", "USED BY", "USEBY",
        "EXP", "EXPIR", "EXPIRES", "EXPIRY",
        "BEST BY", "BEST BEFORE", "BESTBY", "BB",
        "GUARANTEED FRESH", "SELL BY", "CONSUME BY",
    ]
    return "EXPIRY" if any(x in t for x in keywords) else None

# *************** Gets image ****************
def get_image():
    try:
        data = urllib.request.urlopen(ESP32_URL, timeout=5).read()
        img  = cv2.imdecode(np.frombuffer(data, np.uint8), cv2.IMREAD_COLOR)
        if img is None:
            print("  [IMAGE] ❌ Failed to decode")
            return None
        return img
    except socket.timeout:
        print("  [IMAGE] ❌ Socket timeout")
        return None
    except Exception as e:
        print(f"  [IMAGE] ❌ {e}")
        return None

# ***************** Clean OCR text ******************
def clean_text(text):
    """Keep letters, digits and date separators (/ - . space). Dots preserved."""
    text = text.upper()
    text = re.sub(r'[^A-Z0-9/\-\.\s]', ' ', text)   # dots kept
    text = re.sub(r'\s+', ' ', text).strip()
    return text

# ************** Image processing! *****************
def process_image(img, use_roi=True):
    """
    ROI upscaled 2× then run through fast filter stack.
    fastNlMeansDenoising and bilateralFilter are replaced with GaussianBlur
    + unsharp mask — same quality benefit, ~50× faster.
    Produces 6 threshold variants (same set as the original script).
    """
    try:
        h, w, _ = img.shape

        roi_left   = int(w * ROI_LEFT_PERCENT)
        roi_top    = int(h * ROI_TOP_PERCENT)
        roi_right  = min(roi_left + int(w * ROI_WIDTH_PERCENT), w)
        roi_bottom = min(roi_top  + int(h * ROI_HEIGHT_PERCENT), h)

        # Phone photos are already aimed at the date: use the whole image.

        roi = img[roi_top:roi_bottom, roi_left:roi_right] if use_roi else img

        # 2× upscale — Tesseract require for small printed text
        # Phone photos are already large: only enlarge the small ESP32 crop.
        if use_roi:
            roi = cv2.resize(roi, None, fx=2.0, fy=2.0, interpolation=cv2.INTER_CUBIC)

        print(f"  [PROCESS] ROI upscaled → {roi.shape[1]}×{roi.shape[0]}")

        gray = cv2.cvtColor(roi, cv2.COLOR_BGR2GRAY)

        # Fast denoise: GaussianBlur replaces fastNlMeansDenoising (saves time per attempt)
        blurred = cv2.GaussianBlur(gray, (3, 3), 0)

        # CLAHE — goes against arducam uneven lighting, still very fast
        clahe    = cv2.createCLAHE(clipLimit=4.0, tileGridSize=(8, 8))
        enhanced = clahe.apply(blurred)

        # Unsharp mask replace bilateralFilter + morphology sharpen (efficiency change)
        sharp_blur = cv2.GaussianBlur(enhanced, (0, 0), 2)
        sharpened  = cv2.addWeighted(enhanced, 1.5, sharp_blur, -0.5, 0)

        #  3 threshold variants + their inverses  
        thresh_otsu_raw = cv2.threshold(
            sharpened, 0, 255, cv2.THRESH_BINARY + cv2.THRESH_OTSU
        )[1]

        thresh_adaptive = cv2.adaptiveThreshold(
            sharpened, 255,
            cv2.ADAPTIVE_THRESH_GAUSSIAN_C,
            cv2.THRESH_BINARY, 11, 2
        )

        thresh_mean = cv2.adaptiveThreshold(
            sharpened, 255,
            cv2.ADAPTIVE_THRESH_MEAN_C,
            cv2.THRESH_BINARY, 15, 8
        )

        # Morph close cleans up speckle (fast — small kernel)
        k = cv2.getStructuringElement(cv2.MORPH_RECT, (2, 2))
        thresh_otsu     = cv2.morphologyEx(thresh_otsu_raw, cv2.MORPH_CLOSE, k)
        thresh_adaptive = cv2.morphologyEx(thresh_adaptive, cv2.MORPH_CLOSE, k)
        thresh_mean     = cv2.morphologyEx(thresh_mean,     cv2.MORPH_CLOSE, k)

        return {
            'roi':               roi,
            'enhanced':          enhanced,
            'thresh_adaptive':   thresh_adaptive,
            'thresh_otsu':       thresh_otsu,
            'thresh_mean':       thresh_mean,
            'thresh_adaptive_inv': cv2.bitwise_not(thresh_adaptive),
            'thresh_otsu_inv':     cv2.bitwise_not(thresh_otsu),
            'thresh_mean_inv':     cv2.bitwise_not(thresh_mean),
            'roi_coords':        (roi_left, roi_top, roi_right, roi_bottom),
        }

    except Exception as e:
        print(f"  [PROCESS] ❌ {e}")
        return None

# ************** Single OCR ************************
def _ocr_worker(variant_name, thresh, psm):
    """
    One Tesseract call — designed to run inside a thread.
    Always returns a result dict so the caller can log everything,
    even empty / no-date reads.
    """
    try:
        raw   = pytesseract.image_to_string(thresh, config=f"--psm {psm} --oem 3")
        clean = clean_text(raw)
        date  = date_parser.extract_date(clean)  if len(clean) >= MIN_TEXT_LEN else None
        label = date_parser.detect_label(clean)  if len(clean) >= MIN_TEXT_LEN else None
        return {
            'variant':         variant_name,
            'psm':             psm,
            'raw':             raw.strip(),
            'clean':           clean,
            'date':            date,
            'label':           label,
            'normalized_date': date_parser.normalize_date(date),
            'has_text':        len(clean) >= MIN_TEXT_LEN,
        }
    except Exception as e:
        return {
            'variant': variant_name, 'psm': psm,
            'raw': '', 'clean': '', 'date': None, 'label': None,
            'normalized_date': None, 'has_text': False, 'error': str(e),
        }

# ******************* Parallel OCR ******************
def ocr_image(processed, attempt_num=1):
    """
    6 threshold variants × 3 PSM modes = 18 calls, all fired in parallel.
    Wall time ≈ one single Tesseract call instead of 18×.
    Every result is printed — hits AND misses — so you can see exactly
    what Tesseract is reading vs what the date patterns are catching.
    """
    thresholds = [
        ('adaptive',     processed['thresh_adaptive']),
        ('adaptive_inv', processed['thresh_adaptive_inv']),
        ('otsu',         processed['thresh_otsu']),
        ('otsu_inv',     processed['thresh_otsu_inv']),
        ('mean',         processed['thresh_mean']),
        ('mean_inv',     processed['thresh_mean_inv']),
    ]
    psm_modes = [6, 7, 11]   # block / single-line / sparse

    jobs    = [(name, thr, psm) for name, thr in thresholds for psm in psm_modes]
    results = []

    with ThreadPoolExecutor(max_workers=len(jobs)) as pool:
        futures = {pool.submit(_ocr_worker, name, thr, psm): (name, psm)
                   for name, thr, psm in jobs}
        for f in as_completed(futures):
            results.append(f.result())

    # ************* Prints each trial ******
    results.sort(key=lambda r: (r['variant'], r['psm']))
    print(f"\n  {'─'*60}")
    print(f"  ATTEMPT {attempt_num} — all {len(results)} OCR passes:")
    print(f"  {'─'*60}")

    for r in results:
        tag = f"  [{r['variant']}/psm{r['psm']}]"
        if r.get('error'):
            print(f"{tag} ERROR: {r['error']}")
            continue
        raw_prev   = r['raw'][:55].replace('\n', '↵') if r['raw']   else '(empty)'
        clean_prev = r['clean'][:55]                   if r['clean'] else '(empty)'
        if r['date']:
            print(f"{tag}")
            print(f"    RAW  : {raw_prev}")
            print(f"    CLEAN: {clean_prev}")
            print(f"    DATE : {r['date']}  →  norm: {r['normalized_date']}")
            if r['label']:
                print(f"    LABEL: {r['label']}")
        elif r['has_text']:
            print(f"{tag}  no-date  | {clean_prev}")
        else:
            print(f"{tag}  (no readable text)")

    print(f"  {'─'*60}\n")
    show_debug(processed, attempt_num, results)
    return results

# ***************** Debug window with viewer setups ****************
def show_debug(processed, attempt_num, results):
    if not SHOW_DEBUG_WINDOW:
        return
    try:
        views = [
            ("Adaptive",  processed['thresh_adaptive']),
            ("Otsu",      processed['thresh_otsu']),
            ("Mean",      processed['thresh_mean']),
        ]
        panels  = []
        target_h = 200
        for label, img in views:
            scale   = target_h / img.shape[0]
            resized = cv2.resize(img, (int(img.shape[1] * scale), target_h),
                                 interpolation=cv2.INTER_AREA)
            bgr = cv2.cvtColor(resized, cv2.COLOR_GRAY2BGR)
            cv2.putText(bgr, label, (6, 18),
                        cv2.FONT_HERSHEY_SIMPLEX, 0.55, (0, 220, 0), 1)
            divider = np.full((target_h, 3, 3), 40, dtype=np.uint8)
            panels += [bgr, divider]

        strip = np.hstack(panels[:-1])

        dates = [r['date'] for r in results if r.get('date')]
        best  = Counter(dates).most_common(1)[0][0] if dates else "no date yet"

        texts = list(dict.fromkeys(
            r['clean'][:45] for r in results if r.get('has_text') and r['clean']
        ))
        preview = " | ".join(texts[:3])

        bar1 = np.zeros((30, strip.shape[1], 3), dtype=np.uint8)
        bar2 = np.zeros((26, strip.shape[1], 3), dtype=np.uint8)
        cv2.putText(bar1, f"Attempt {attempt_num}  |  DATE: {best}",
                    (8, 20), cv2.FONT_HERSHEY_SIMPLEX, 0.52, (0, 220, 255), 1)
        cv2.putText(bar2, f"OCR: {preview}",
                    (8, 18), cv2.FONT_HERSHEY_SIMPLEX, 0.44, (180, 180, 180), 1)

        cv2.imshow("OCR Debug View", np.vstack([strip, bar1, bar2]))
        cv2.waitKey(1)

    except Exception as e:
        print(f"  [DEBUG] non-fatal: {e}")

# ************** Viewer mode with ROI box *******************
def viewer_mode():
    """Real-time viewer with fixed ROI"""

    print("\n" + "="*60)
    print("📹 VIEWER MODE")
    print("="*60)
    print("CONTROLS:")
    print("  Q - Quit")
    print("="*60 + "\n")

    while True:

        img = get_image()

        if img is None:
            print("[VIEWER] No image from ESP32")
            time.sleep(1)
            continue

        h, w, _ = img.shape

        roi_left   = int(w * ROI_LEFT_PERCENT)
        roi_top    = int(h * ROI_TOP_PERCENT)
        roi_width  = int(w * ROI_WIDTH_PERCENT)
        roi_height = int(h * ROI_HEIGHT_PERCENT)

        roi_right  = min(roi_left + roi_width,  w)
        roi_bottom = min(roi_top  + roi_height, h)

        display_img = np.zeros_like(img)

        display_img[
            roi_top:roi_bottom,
            roi_left:roi_right
        ] = img[
            roi_top:roi_bottom,
            roi_left:roi_right
        ]

        cv2.rectangle(
            display_img,
            (roi_left, roi_top),
            (roi_right, roi_bottom),
            (0, 255, 0), 3
        )

        cv2.putText(
            display_img,
            "Press Q to quit",
            (10, 30),
            cv2.FONT_HERSHEY_SIMPLEX,
            0.7,
            (0, 255, 0), 2
        )

        cv2.imshow("ROI Viewer", display_img)

        key = cv2.waitKey(100) & 0xFF

        if key == ord('q'):
            print("\n✅ Exiting viewer mode")
            break

    cv2.destroyAllWindows()

# **************** health ******************
@app.route('/health', methods=['GET'])
def health():
    return jsonify({"status": "OK", "message": "Server is running"})

@app.route('/ai/status', methods=['GET'])
def ai_status():
    """Which Azure deployment works. ?probe=1 pings each candidate (cached 10 min)."""
    return jsonify(cloud_ocr.status(request.args.get('probe') == '1'))


@app.route('/produce', methods=['POST'])
def produce_photo():
    """Name and storage advice for a photo of fruit, vegetables or herbs."""
    f = request.files.get('image')
    raw = f.read() if f is not None else request.get_data()
    if not raw:
        return jsonify({"ok": False, "error": "unclear", "message": "No photo was sent."}), 400
    try:
        return jsonify(produce.identify(raw))
    except Exception as e:   # a real crash, not a model problem
        print(f"[PRODUCE] crashed: {e}", flush=True)
        return jsonify({"ok": False, "error": "unavailable", "message": "Something went wrong."}), 500


# *********** Test ESP32 **************
@app.route('/test-esp32', methods=['GET'])
def test_esp32():
    try:
        img = get_image()
        if img is None:
            return jsonify({"status": "ERROR", "message": "Could not connect to ESP32"}), 500
        return jsonify({"status": "OK", "message": "ESP32 connected",
                        "image_shape": list(img.shape)})
    except Exception as e:
        return jsonify({"status": "ERROR", "message": str(e)}), 500

# *********** Viewer endpoint ***********
@app.route('/viewer', methods=['GET'])
def start_viewer():
    viewer_mode()
    return jsonify({"status": "Viewer closed"})

# ********** OCR Endpoint **********
UPLOAD_MAX_SIDE = 1600   # Vision reads small print better at higher resolution


PHOTO_OCR_TIMEOUT = 25   # seconds per Tesseract run on a phone photo


def ocr_photo(img):
    """Read the expiration date from a phone photo.

    1. The cloud reader (cloud_ocr.py: Azure OpenAI, OpenAI or Google Vision)
       when a key is set: handles colored/shiny packaging, dot-matrix print
       and sideways text.
    2. Tesseract on cropped text patches (photo_ocr.py) if no cloud reader is
       set up or the cloud call fails.
    The photo is only held in memory; nothing is written to disk.
    """
    found, texts, source = None, [], None
    cloud_answered = False
    started = time.time()
    if cloud_ocr.is_configured():
        try:
            text = cloud_ocr.read_text(img)
            cloud_answered = True
            texts.append(text.replace('\n', ' / '))
            found = date_parser.find_expiration(text)
            source = 'google_vision'
            print(f"  [PHOTO] Vision: {text.replace(chr(10), ' / ')[:120]!r} -> {found} "
                  f"({time.time() - started:.1f}s)", flush=True)
        except RuntimeError as e:
            print(f"  [PHOTO] Vision failed, using Tesseract: {e} "
                  f"({time.time() - started:.1f}s)", flush=True)
    # Tesseract is slow on a hosted server, so it only runs when the cloud
    # reader could not answer at all. A cloud answer of "no date" is trusted.
    if found is None and not cloud_answered:
        tess_found, tess_texts = photo_ocr.read_photo(img)
        texts += tess_texts
        if tess_found is not None:
            found, source = tess_found, 'tesseract'

    text = ' | '.join(texts)
    has_text = len(text) >= MIN_TEXT_LEN
    return [{
        'variant': source or 'none', 'psm': 0, 'raw': text, 'clean': text,
        'date': found.raw if found else None,
        'label': date_parser.detect_label(text) if has_text else None,
        'normalized_date': found.iso if found else None,
        'has_text': has_text,
    }]


def _uploaded_image():
    """Photo sent by the app as multipart field 'image', or None.

    None means no photo was sent, so /ocr captures from the ESP32 as before.
    """
    f = request.files.get('image')
    if f is None:
        return None
    img = cv2.imdecode(np.frombuffer(f.read(), np.uint8), cv2.IMREAD_COLOR)
    if img is None:
        raise ValueError("Could not read the uploaded photo")
    h, w = img.shape[:2]
    scale = UPLOAD_MAX_SIDE / max(h, w)
    if scale < 1:
        img = cv2.resize(img, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA)
    return img


@app.route('/ocr', methods=['POST'])
def ocr_scan():

    try:
        print("\n" + "="*62)
        print("🔍 OCR REQUEST RECEIVED !")
        print("="*62 + "\n")

        t_start = time.time()
        uploaded = _uploaded_image()   # None -> use the ESP32 camera
        if uploaded is None:
            time.sleep(CAPTURE_DELAY)   # a photo from the app needs no settle time

        burst_norm_dates = []
        burst_raw_dates  = {}
        burst_labels     = []
        all_clean_texts  = []
        attempts         = 0

        # A hosted server has no ESP32 on its network to pull from (ESP32_URL=none).
        if uploaded is None and not ESP32_URL.startswith("http"):
            return jsonify({"success": False,
                            "message": "This server cannot reach the fridge camera. "
                                       "Take a photo with the phone instead."}), 400

        # One photo from the app needs one pass; the ESP32 gets a burst.

        for i in range(1 if uploaded is not None else BURST_COUNT):

            attempts += 1
            t_attempt = time.time()
            print(f"[OCR] ------------ ATTEMPT {attempts}/{BURST_COUNT} ----------")

            img = uploaded if uploaded is not None else get_image()
            if img is None:
                print(f"  ❌ No image from ESP32\n")
                continue

            print(f"  ✅ Image: {img.shape}")

            # Only the ESP32 frames go through the Tesseract pre-processing;
            # a phone photo is read by the cloud model as it is.
            processed = True if uploaded is not None else process_image(img)
            if processed is None:
                print(f"  ❌ Processing failed\n")
                continue

            results = (ocr_photo(img) if uploaded is not None

                       else ocr_image(processed, attempt_num=attempts))

            # ── Collect this attempt's results ──
            dates_this_attempt = []
            for r in results:
                if r.get('has_text') and r['clean']:
                    all_clean_texts.append(r['clean'])
                if r['normalized_date']:
                    norm = r['normalized_date']
                    burst_norm_dates.append(norm)
                    dates_this_attempt.append(norm)
                    if norm not in burst_raw_dates:
                        burst_raw_dates[norm] = r['date']
                if r['label']:
                    burst_labels.append(r['label'])

            elapsed_ms = (time.time() - t_attempt) * 1000
            date_summary = Counter(dates_this_attempt).most_common()
            print(f"  Attempt {attempts} done — {elapsed_ms:.0f}ms")
            print(f"  Dates this attempt : {date_summary if date_summary else 'none'}")
            print(f"  Running date tally : {Counter(burst_norm_dates).most_common()}\n")

            # ── EARLY EXIT — date seen EARLY_EXIT_HITS times ──
            if burst_norm_dates:
                top_norm, top_count = Counter(burst_norm_dates).most_common(1)[0]
                if top_count >= EARLY_EXIT_HITS:
                    print(f"  🏁 EARLY EXIT — '{top_norm}' confirmed {top_count}× "
                          f"(threshold: {EARLY_EXIT_HITS})\n")
                    break

            if i < BURST_COUNT - 1:
                time.sleep(BURST_DELAY)

        # **************** Confidencee ***********************
        stable_norm  = None
        stable_date  = None
        stable_label = None

        if burst_norm_dates:
            top_norm, top_count = Counter(burst_norm_dates).most_common(1)[0]
            needed = 1 if uploaded is not None else CONFIDENCE_THRESHOLD
            if top_count >= needed:
                stable_norm = top_norm
                stable_date = burst_raw_dates.get(top_norm)

        if burst_labels:
            stable_label = Counter(burst_labels).most_common(1)[0][0]

        if SHOW_DEBUG_WINDOW:
            cv2.destroyWindow("OCR Debug View")

        elapsed = time.time() - t_start

        # A label that only shows a manufacture date gets its own message (#17).
        mfg_only = (not stable_date and
                    date_parser.only_manufacture_date(' | '.join(all_clean_texts)))

        # ********* Final summary 
        print("="*62)
        print(f"  SUMMARY  ({elapsed:.2f}s | {attempts} attempt(s))")
        print(f"  All norm dates  : {Counter(burst_norm_dates).most_common()}")
        print(f"  Unique texts    : {len(set(all_clean_texts))}")
        if stable_date:
            print(f"  ✅ RESULT → {stable_date}  ({stable_norm})")
            if stable_label:
                print(f"  🏷️  LABEL  → {stable_label}")
        else:
            print("  ❌ NO DATE FOUND")
            for t in list(dict.fromkeys(all_clean_texts))[:6]:
                print(f"    text seen: {t}")
        print("="*62 + "\n")

        if stable_date:
            return jsonify({
                "success":         True,
                "date":            stable_norm,
                "date_normalized": stable_norm,
                "label":           stable_label or "EXPIRY",
                "attempts":        attempts,
                "elapsed_seconds": round(elapsed, 2),
                "message":         f"Found date: {stable_date}",
            })
        else:
            return jsonify({
                "success":         False,
                "date":            None,
                "attempts":        attempts,
                "elapsed_seconds": round(elapsed, 2),
                "texts_seen":      list(dict.fromkeys(all_clean_texts))[:8],
                "mfg_only":        mfg_only,
                "message":         ("Only a manufacture date was found. Please enter the expiration date."
                                   if mfg_only else "Could not find date. Try repositioning item."),
            }), 400

    except Exception as e:
        print(f"[OCR] ❌ ERROR: {e}")
        return jsonify({"success": False, "message": f"Error: {e}"}), 500

# *************** Start, this will display through command window***************** 
if __name__ == '__main__':

    print("\n" + "="*62)
    print("🚀 STARTING FRIDGE OCR BACKEND")
    print("="*62)
    print(f"  ESP32 URL  : {ESP32_URL}")
    print(f"  Tesseract  : {pytesseract.pytesseract.tesseract_cmd}")
    print(f"  Burst max  : {BURST_COUNT} attempts")
    print(f"  Early exit : {EARLY_EXIT_HITS} hits on same date")
    print()
    print("  python app.py viewer   → live ROI viewer")
    print("  POST /ocr              → run a scan")
    print("="*62 + "\n")

    import sys

    if len(sys.argv) > 1 and sys.argv[1] == "viewer":
        viewer_mode()
    else:
        app.run(
            host='0.0.0.0',
            port=5000,
            debug=False,
            threaded=True
        )

#personal NOtes: this python segment, runs by the windows command

#windows[Windows + R] >>"cmd" >> type "cd desktop\ocr_test" (my personal file foolder path) >> then run "Python ocr_test.py"

#OCR is now active, it uses http://<IP ADDRESS>/Capture to pull temporary images
