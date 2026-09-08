#         Another attempt..i liked the 3 segment window/attempt count but very slow, reduces response time heavily.
import urllib.request
import cv2
import numpy as np
import pytesseract
import time
import re
import socket
from collections import Counter
from flask import Flask, jsonify, request
from flask_cors import CORS

# ========== CONFIG ==========
pytesseract.pytesseract.tesseract_cmd = r"C:\Program Files\Tesseract-OCR\tesseract.exe"
ESP32_URL = "http://192.168.4.64/capture"
socket.setdefaulttimeout(5)

app = Flask(__name__)
CORS(app)

# ========== SETTINGS ==========
SCALE = 0.4
CAPTURE_DELAY = 0.5          # reduced from 1.0 — faster first grab
BURST_COUNT = 5              # same burst count, but each attempt is richer
BURST_DELAY = 0.2            # reduced from 0.3
MIN_TEXT_LEN = 4
CONFIDENCE_THRESHOLD = 2

# ========== DEBUG WINDOW ==========
SHOW_DEBUG_WINDOW = True     # toggle to show/hide the OCR-view window

# ========== FIXED ROI SETTINGS ==========
ROI_LEFT_PERCENT   = 0.33000000000000007
ROI_TOP_PERCENT    = 0.04999999999999999
ROI_WIDTH_PERCENT  = 0.45999999999999996
ROI_HEIGHT_PERCENT = 0.6400000000000001

# ========== OCR CHARACTER CORRECTION ==========
# Common OCR mis-reads that break date parsing
OCR_FIXES = {
    'O': '0',   # letter O → digit 0
    'I': '1',   # letter I → digit 1  (applied only inside digit runs)
    'l': '1',
    'B': '8',
    'S': '5',
    'G': '6',
    'Z': '2',
    'T': '7',
}

def fix_ocr_chars(text):
    """
    Fix common OCR mis-reads ONLY within what looks like digit clusters,
    so we don't corrupt the keyword labels.
    """
    def _fix_token(tok):
        # Only fix tokens that are mostly digits/slashes/dashes (date-like)
        stripped = re.sub(r'[/\-]', '', tok)
        digit_ratio = sum(c.isdigit() for c in stripped) / max(len(stripped), 1)
        if digit_ratio >= 0.5:
            return ''.join(OCR_FIXES.get(c, c) for c in tok)
        return tok

    tokens = text.split()
    return ' '.join(_fix_token(t) for t in tokens)

# ========== DATE NORMALIZATION ==========
MONTH_MAP = {
    'JAN': '01', 'FEB': '02', 'MAR': '03', 'APR': '04',
    'MAY': '05', 'JUN': '06', 'JUL': '07', 'AUG': '08',
    'SEP': '09', 'OCT': '10', 'NOV': '11', 'DEC': '12',
}

def normalize_date(date_str):
    """
    Convert any matched date into YYYY-MM-DD for consensus comparison.
    This means '05/12/26', '12-05-2026', 'MAY 12 2026' all collapse
    to the same key, so the Counter actually hits CONFIDENCE_THRESHOLD.
    """
    if not date_str:
        return None

    s = date_str.upper().strip()

    # ISO already  YYYY-MM-DD
    m = re.match(r'^(\d{4})-(\d{2})-(\d{2})$', s)
    if m:
        return s

    # Month-name variants  e.g. MAY 12 2026  /  12 MAY 2026  /  MAY 12 26
    m = re.match(
        r'^(?:(\d{1,2})\s+)?([A-Z]{3})[A-Z]*\s+(\d{1,2})\s+(\d{2,4})$', s
    )
    if m:
        day1, mon, day2, yr = m.groups()
        day = day1 if day1 else day2
        yr  = ('20' + yr) if len(yr) == 2 else yr
        return f"{yr}-{MONTH_MAP.get(mon, '??')}-{int(day):02d}"

    # Numeric  MM/DD/YY  DD-MM-YYYY  etc.
    m = re.match(r'^(\d{1,2})[/\-](\d{1,2})[/\-](\d{2,4})$', s)
    if m:
        a, b, yr = m.groups()
        yr = ('20' + yr) if len(yr) == 2 else yr
        # Heuristic: if a > 12, it must be the day
        if int(a) > 12:
            return f"{yr}-{int(b):02d}-{int(a):02d}"
        return f"{yr}-{int(a):02d}-{int(b):02d}"

    return s   # fallback — return as-is

# ========== DATE EXTRACTION ==========
def extract_date(text):
    """Extract dates in multiple formats, with OCR-char fix applied first."""

    text = fix_ocr_chars(text)

    patterns = [
        r"\b\d{4}-\d{2}-\d{2}\b",
        r"\b\d{1,2}/\d{1,2}/\d{2,4}\b",
        r"\b\d{1,2}-\d{1,2}-\d{2,4}\b",
        r"\b(?:JAN|FEB|MAR|APR|MAY|JUN|JUL|AUG|SEP|OCT|NOV|DEC)[A-Z]*\s+\d{1,2}\s+\d{2,4}\b",
        r"\b\d{1,2}\s+(?:JAN|FEB|MAR|APR|MAY|JUN|JUL|AUG|SEP|OCT|NOV|DEC)[A-Z]*\s+\d{2,4}\b",
        r"\b(?:JAN|FEB|MAR|APR|MAY|JUN|JUL|AUG|SEP|OCT|NOV|DEC)\s+\d{1,2}\s+\d{4}\b",
        # compact formats: 0512026 → unlikely; MMDDYY blocks
        r"\b\d{6}\b",    # catch MMDDYY / DDMMYY as last resort
    ]

    for p in patterns:
        match = re.search(p, text)
        if match:
            raw = match.group()
            # Expand 6-digit blobs  MMDDYY → MM/DD/YY
            if re.fullmatch(r'\d{6}', raw):
                raw = f"{raw[0:2]}/{raw[2:4]}/{raw[4:6]}"
            return raw

    return None

# ========== LABEL DETECTION ==========
def detect_label(text):
    """Detect expiry date keywords."""

    t = text.upper()

    keywords = [
        "USE BY", "USED BY", "USEBY",
        "EXP", "EXPIR", "EXPIRES", "EXPIRY",
        "BEST BY", "BEST BEFORE", "BESTBY", "BB",
        "GUARANTEED FRESH", "SELL BY", "CONSUME BY",
    ]

    if any(x in t for x in keywords):
        return "EXPIRY"

    return None

# ========== GET IMAGE ==========
def get_image():
    """Fetch image from ESP32."""

    try:
        data = urllib.request.urlopen(ESP32_URL, timeout=5).read()
        img  = cv2.imdecode(np.frombuffer(data, np.uint8), cv2.IMREAD_COLOR)

        if img is None:
            print("[IMAGE] ❌ Failed to decode image")
            return None

        return img

    except socket.timeout:
        print("[IMAGE] ❌ Socket timeout")
        return None

    except Exception as e:
        print(f"[IMAGE] ❌ Error: {str(e)}")
        return None

# ========== CLEAN OCR TEXT ==========
def clean_text(text):
    """Clean OCR output."""

    text = text.upper()
    text = re.sub(r'[^A-Z0-9/\-\s]', ' ', text)
    text = re.sub(r'\s+', ' ', text).strip()

    return text

# ========== PROCESS IMAGE ==========
def process_image(img):
    """
    ROI-only processing.
    KEY CHANGE: the ROI is upscaled 2× before all processing —
    this alone dramatically improves Tesseract accuracy on small text.
    """

    try:
        h, w, _ = img.shape

        # ===== ROI COORDINATES =====
        roi_left   = int(w * ROI_LEFT_PERCENT)
        roi_top    = int(h * ROI_TOP_PERCENT)
        roi_width  = int(w * ROI_WIDTH_PERCENT)
        roi_height = int(h * ROI_HEIGHT_PERCENT)

        roi_right  = min(roi_left + roi_width,  w)
        roi_bottom = min(roi_top  + roi_height, h)

        roi = img[roi_top:roi_bottom, roi_left:roi_right]

        # ===== UPSCALE 2× — most impactful accuracy boost =====
        roi = cv2.resize(roi, None, fx=2.0, fy=2.0,
                         interpolation=cv2.INTER_CUBIC)

        print(f"[OCR] ROI upscaled to: {roi.shape[0]}x{roi.shape[1]}")

        # ===== GRAYSCALE =====
        gray = cv2.cvtColor(roi, cv2.COLOR_BGR2GRAY)

        # ===== DENOISE =====
        denoised = cv2.fastNlMeansDenoising(
            gray, None, h=10, templateWindowSize=7, searchWindowSize=21
        )

        # ===== CLAHE =====
        clahe    = cv2.createCLAHE(clipLimit=4.0, tileGridSize=(8, 8))
        enhanced = clahe.apply(denoised)

        # ===== BILATERAL FILTER =====
        bilateral = cv2.bilateralFilter(enhanced, 9, 75, 75)

        # ===== SHARPEN =====
        kernel    = cv2.getStructuringElement(cv2.MORPH_RECT, (1, 1))
        sharpened = cv2.morphologyEx(bilateral, cv2.MORPH_GRADIENT, kernel)
        sharpened = cv2.add(bilateral, sharpened)

        # ===== THRESHOLDS =====
        _, thresh_otsu = cv2.threshold(
            sharpened, 0, 255, cv2.THRESH_BINARY + cv2.THRESH_OTSU
        )

        thresh_adaptive = cv2.adaptiveThreshold(
            sharpened, 255,
            cv2.ADAPTIVE_THRESH_GAUSSIAN_C,
            cv2.THRESH_BINARY,
            11, 2
        )

        # ===== EXTRA: Sauvola-style local threshold via mean window =====
        # Good for uneven lighting from the arducam
        thresh_mean = cv2.adaptiveThreshold(
            sharpened, 255,
            cv2.ADAPTIVE_THRESH_MEAN_C,
            cv2.THRESH_BINARY,
            15, 8
        )

        # ===== MORPH CLEANUP =====
        kernel = cv2.getStructuringElement(cv2.MORPH_RECT, (2, 2))

        for t in [thresh_otsu, thresh_adaptive, thresh_mean]:
            cv2.morphologyEx(t, cv2.MORPH_CLOSE, kernel,
                             dst=t, iterations=1)

        return {
            'roi':               roi,
            'gray':              gray,
            'enhanced':          enhanced,
            'bilateral':         bilateral,
            'thresh_adaptive':   thresh_adaptive,
            'thresh_otsu':       thresh_otsu,
            'thresh_mean':       thresh_mean,
            'thresh_adaptive_inv': cv2.bitwise_not(thresh_adaptive),
            'thresh_otsu_inv':     cv2.bitwise_not(thresh_otsu),
            'thresh_mean_inv':     cv2.bitwise_not(thresh_mean),
            'full_img':          img,
            'roi_coords':        (roi_left, roi_top, roi_right, roi_bottom),
        }

    except Exception as e:
        print(f"[OCR] ❌ ERROR in process_image: {str(e)}")
        return None

# ========== SHOW DEBUG WINDOW ==========
def show_debug(processed, attempt_num, live_text=""):
    """
    Display a small window with the processed (OCR-view) images side-by-side.
    Includes a live text strip at the bottom showing what OCR just read.
    Does NOT interfere with the viewer mode window.
    """
    if not SHOW_DEBUG_WINDOW:
        return

    try:
        # Pick three representative views
        views = [
            ("Adaptive",  processed['thresh_adaptive']),
            ("Otsu",      processed['thresh_otsu']),
            ("Mean",      processed['thresh_mean']),
        ]

        panels = []
        target_h = 200  # fixed height for side-by-side strip

        for label, img in views:
            # Resize to target height, keep aspect
            scale  = target_h / img.shape[0]
            w_new  = int(img.shape[1] * scale)
            resized = cv2.resize(img, (w_new, target_h),
                                  interpolation=cv2.INTER_AREA)

            # Convert to BGR so we can draw coloured text
            bgr = cv2.cvtColor(resized, cv2.COLOR_GRAY2BGR)

            cv2.putText(bgr, label, (6, 18),
                        cv2.FONT_HERSHEY_SIMPLEX, 0.55, (0, 220, 0), 1)

            # Thin divider line
            divider = np.zeros((target_h, 3, 3), dtype=np.uint8)
            divider[:] = (40, 40, 40)
            panels.append(bgr)
            panels.append(divider)

        strip = np.hstack(panels[:-1])  # drop trailing divider

        # Text bar at bottom
        bar_h   = 36
        bar     = np.zeros((bar_h, strip.shape[1], 3), dtype=np.uint8)
        display = live_text[:100] if live_text else "—"

        cv2.putText(bar,
                    f"Attempt {attempt_num}  |  OCR: {display}",
                    (8, 24),
                    cv2.FONT_HERSHEY_SIMPLEX, 0.50,
                    (0, 200, 255), 1)

        debug_img = np.vstack([strip, bar])

        cv2.imshow("OCR Debug View", debug_img)
        cv2.waitKey(1)   # non-blocking

    except Exception as e:
        print(f"[DEBUG] Window error (non-fatal): {e}")

# ========== OCR ==========
def ocr_image(processed, attempt_num=1):
    """
    Try all threshold variants across multiple PSM modes.
    PSM 6  = uniform block of text   (original)
    PSM 7  = single text line        (great for one-liner date stamps)
    PSM 11 = sparse text             (catches floating digits)
    """

    results = []

    thresholds = [
        ('adaptive',      processed['thresh_adaptive']),
        ('adaptive_inv',  processed['thresh_adaptive_inv']),
        ('otsu',          processed['thresh_otsu']),
        ('otsu_inv',      processed['thresh_otsu_inv']),
        ('mean',          processed['thresh_mean']),
        ('mean_inv',      processed['thresh_mean_inv']),
    ]

    psm_modes = [6, 7, 11]   # was only 6

    best_text_for_debug = ""

    for psm in psm_modes:
        config = f"--psm {psm} --oem 3"

        for name, thresh in thresholds:

            try:
                raw   = pytesseract.image_to_string(thresh, config=config)
                text  = clean_text(raw)

                if len(text) < MIN_TEXT_LEN:
                    continue

                date  = extract_date(text)
                label = detect_label(text)

                # Keep the richest raw text for the debug window
                if len(text) > len(best_text_for_debug):
                    best_text_for_debug = text

                results.append({
                    'method': f"{name}_psm{psm}",
                    'text':   text,
                    'date':   date,
                    'label':  label,
                    'normalized_date': normalize_date(date),
                })

                if date or label:
                    print(f"[OCR] ✅  {name}/psm{psm}: {text[:80]}")
                    if date:
                        print(f"      📅 Date raw: {date}  →  norm: {normalize_date(date)}")
                    if label:
                        print(f"      🏷️  Label: {label}")

            except Exception as e:
                print(f"[OCR] ❌ {name}/psm{psm} failed: {str(e)}")

    # Update debug window with what OCR read this attempt
    show_debug(processed, attempt_num, best_text_for_debug)

    return results

# ========== VIEWER MODE ==========  ← UNTOUCHED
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

# ========== HEALTH ==========
@app.route('/health', methods=['GET'])
def health():
    return jsonify({"status": "OK", "message": "Server is running"})

# ========== TEST ESP32 ==========
@app.route('/test-esp32', methods=['GET'])
def test_esp32():

    try:
        img = get_image()

        if img is None:
            return jsonify({
                "status": "ERROR",
                "message": "Could not connect to ESP32"
            }), 500

        return jsonify({
            "status": "OK",
            "message": "ESP32 connected",
            "image_shape": list(img.shape)
        })

    except Exception as e:
        return jsonify({"status": "ERROR", "message": str(e)}), 500

# ========== VIEWER ENDPOINT ==========
@app.route('/viewer', methods=['GET'])
def start_viewer():
    viewer_mode()
    return jsonify({"status": "Viewer closed"})

# ========== OCR ENDPOINT ==========
@app.route('/ocr', methods=['POST'])
def ocr_scan():

    try:
        print("\n" + "="*60)
        print("🔍 OCR REQUEST RECEIVED")
        print("="*60 + "\n")

        time.sleep(CAPTURE_DELAY)

        # Normalized dates for consensus  (key = YYYY-MM-DD, value = count)
        burst_norm_dates  = []
        burst_raw_dates   = {}   # norm → one representative raw string
        burst_labels      = []
        attempts          = 0

        for i in range(BURST_COUNT):

            attempts += 1

            print(f"[OCR] ========== ATTEMPT {attempts}/{BURST_COUNT} ==========")

            img = get_image()

            if img is None:
                print(f"[OCR] Attempt {attempts}: ❌ Failed to get image\n")
                continue

            print(f"[IMAGE] ✅ Got image: {img.shape}")

            processed = process_image(img)

            if processed is None:
                print(f"[OCR] Attempt {attempts}: ❌ Failed processing\n")
                continue

            results = ocr_image(processed, attempt_num=attempts)

            for result in results:

                if result['normalized_date']:
                    norm = result['normalized_date']
                    burst_norm_dates.append(norm)

                    # Store one readable raw string per norm key
                    if norm not in burst_raw_dates:
                        burst_raw_dates[norm] = result['date']

                if result['label']:
                    burst_labels.append(result['label'])

            time.sleep(BURST_DELAY)

        # ===== CONSENSUS FILTER (on normalized dates) =====
        def get_stable(values):
            if not values:
                return None
            most = Counter(values).most_common(1)[0]
            if most[1] >= CONFIDENCE_THRESHOLD:
                return most[0]
            return None

        stable_norm  = get_stable(burst_norm_dates)
        stable_date  = burst_raw_dates.get(stable_norm) if stable_norm else None
        stable_label = get_stable(burst_labels)

        # Close the debug window after all attempts
        if SHOW_DEBUG_WINDOW:
            cv2.destroyWindow("OCR Debug View")

        print(f"\n[OCR] All attempts completed:")
        print(f"      Norm dates: {Counter(burst_norm_dates).most_common()}")
        print(f"      Labels:     {burst_labels}\n")

        if stable_date:

            print("="*60)
            print(f"✅ STABLE OUTPUT DATE: {stable_date}  ({stable_norm})")
            if stable_label:
                print(f"🏷️  LABEL: {stable_label}")
            print("="*60 + "\n")

            return jsonify({
                "success":  True,
                "date":     stable_date,
                "date_normalized": stable_norm,
                "label":    stable_label or "EXPIRY",
                "attempts": attempts,
                "message":  f"Found date: {stable_date}"
            })

        else:

            print("="*60)
            print(f"❌ NO DATE FOUND after {attempts} attempts")
            print("="*60 + "\n")

            return jsonify({
                "success":  False,
                "date":     None,
                "attempts": attempts,
                "message":  "Could not find date. Try repositioning item."
            }), 400

    except Exception as e:

        print(f"[OCR] ❌ ERROR: {str(e)}")

        return jsonify({
            "success": False,
            "message": f"Error: {str(e)}"
        }), 500

# ========== START ==========
if __name__ == '__main__':

    print("\n" + "="*60)
    print("🚀 STARTING FRIDGE OCR BACKEND")
    print("="*60)

    print(f"ESP32 Camera URL: {ESP32_URL}")
    print(f"Tesseract Path:   {pytesseract.pytesseract.tesseract_cmd}")

    print("\n✅ OPTIONS:")
    print("   python app.py viewer")
    print("   OR")
    print("   http://localhost:5000/viewer")
    print("   POST -> http://localhost:5000/ocr")

    print("="*60 + "\n")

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
'''





























#Last final attempt


