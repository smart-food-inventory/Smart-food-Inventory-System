             #PRESENTABLE SAMPLE for midterm era.. needs more to it. not fully integrated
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
CAPTURE_DELAY = 1.0      #change from 1.0
BURST_COUNT = 5          #Change from 5
BURST_DELAY = 0.3          #change from 0.3
MIN_TEXT_LEN = 4            
CONFIDENCE_THRESHOLD = 2

# ========== FIXED ROI SETTINGS ==========
ROI_LEFT_PERCENT = 0.33000000000000007
ROI_TOP_PERCENT = 0.04999999999999999
ROI_WIDTH_PERCENT = 0.45999999999999996
ROI_HEIGHT_PERCENT = 0.6400000000000001

# ========== DATE EXTRACTION ==========
def extract_date(text):
    """Extract dates in multiple formats"""

    patterns = [
        r"\b\d{4}-\d{2}-\d{2}\b",
        r"\b\d{1,2}/\d{1,2}/\d{2,4}\b",
        r"\b\d{1,2}-\d{1,2}-\d{2,4}\b",
        r"\b(?:JAN|FEB|MAR|APR|MAY|JUN|JUL|AUG|SEP|OCT|NOV|DEC)[A-Z]*\s+\d{1,2}\s+\d{2,4}\b",
        r"\b\d{1,2}\s+(?:JAN|FEB|MAR|APR|MAY|JUN|JUL|AUG|SEP|OCT|NOV|DEC)[A-Z]*\s+\d{2,4}\b",
        r"\b(?:JAN|FEB|MAR|APR|MAY|JUN|JUL|AUG|SEP|OCT|NOV|DEC)\s+\d{1,2}\s+\d{4}\b",
    ]

    for p in patterns:
        match = re.search(p, text)
        if match:
            return match.group()

    return None

# ========== LABEL DETECTION ==========
def detect_label(text):
    """Detect expiry date keywords"""

    t = text.upper()

    keywords = [
        "USE BY",
        "USED BY",
        "USEBY",
        "EXP",
        "EXPIR",
        "EXPIRES",
        "EXPIRY",
        "BEST BY",
        "BEST BEFORE",
        "BESTBY",
        "BB",
        "GUARANTEED FRESH",
        "SELL BY",
        "CONSUME BY",
    ]

    if any(x in t for x in keywords):
        return "EXPIRY"

    return None

# ========== GET IMAGE ==========
def get_image():
    """Fetch image from ESP32"""

    try:
        data = urllib.request.urlopen(ESP32_URL, timeout=5).read()

        img = cv2.imdecode(
            np.frombuffer(data, np.uint8),
            cv2.IMREAD_COLOR
        )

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
    """Clean OCR output"""

    text = text.upper()
    text = re.sub(r'[^A-Z0-9/\-\s]', ' ', text)
    text = re.sub(r'\s+', ' ', text).strip()

    return text

# ========== PROCESS IMAGE ==========
def process_image(img):
    """Aggressive ROI-only processing"""

    try:
        h, w, _ = img.shape

        # ===== ROI COORDINATES =====
        roi_left = int(w * ROI_LEFT_PERCENT)
        roi_top = int(h * ROI_TOP_PERCENT)
        roi_width = int(w * ROI_WIDTH_PERCENT)
        roi_height = int(h * ROI_HEIGHT_PERCENT)

        roi_right = min(roi_left + roi_width, w)
        roi_bottom = min(roi_top + roi_height, h)

        # ===== ROI ONLY =====
        roi = img[roi_top:roi_bottom, roi_left:roi_right]

        print(f"[OCR] ROI extracted: {roi.shape[0]}x{roi.shape[1]}")

        # ===== GRAYSCALE =====
        gray = cv2.cvtColor(roi, cv2.COLOR_BGR2GRAY)

        # ===== DENOISE =====
        denoised = cv2.fastNlMeansDenoising(
            gray,
            None,
            h=10,
            templateWindowSize=7,
            searchWindowSize=21
        )

        # ===== CLAHE =====
        clahe = cv2.createCLAHE(
            clipLimit=4.0,
            tileGridSize=(8, 8)
        )

        enhanced = clahe.apply(denoised)

        # ===== BILATERAL FILTER =====
        bilateral = cv2.bilateralFilter(
            enhanced,
            9,
            75,
            75
        )

        # ===== SHARPEN =====
        kernel = cv2.getStructuringElement(
            cv2.MORPH_RECT,
            (1, 1)
        )

        sharpened = cv2.morphologyEx(
            bilateral,
            cv2.MORPH_GRADIENT,
            kernel
        )

        sharpened = cv2.add(
            bilateral,
            sharpened
        )

        # ===== THRESHOLDS =====
        _, thresh_otsu = cv2.threshold(
            sharpened,
            0,
            255,
            cv2.THRESH_BINARY + cv2.THRESH_OTSU
        )

        thresh_adaptive = cv2.adaptiveThreshold(
            sharpened,
            255,
            cv2.ADAPTIVE_THRESH_GAUSSIAN_C,
            cv2.THRESH_BINARY,
            11,
            2
        )

        # ===== MORPH CLEANUP =====
        kernel = cv2.getStructuringElement(
            cv2.MORPH_RECT,
            (2, 2)
        )

        thresh_otsu = cv2.morphologyEx(
            thresh_otsu,
            cv2.MORPH_CLOSE,
            kernel,
            iterations=1
        )

        thresh_adaptive = cv2.morphologyEx(
            thresh_adaptive,
            cv2.MORPH_CLOSE,
            kernel,
            iterations=1
        )

        return {
            'roi': roi,
            'gray': gray,
            'enhanced': enhanced,
            'bilateral': bilateral,
            'thresh_adaptive': thresh_adaptive,
            'thresh_otsu': thresh_otsu,
            'thresh_adaptive_inv': cv2.bitwise_not(thresh_adaptive),
            'thresh_otsu_inv': cv2.bitwise_not(thresh_otsu),
            'full_img': img,
            'roi_coords': (
                roi_left,
                roi_top,
                roi_right,
                roi_bottom
            )
        }

    except Exception as e:
        print(f"[OCR] ❌ ERROR: {str(e)}")
        return None

# ========== OCR ==========
def ocr_image(processed):
    """Try all threshold methods"""

    results = []

    thresholds = [
        ('adaptive', processed['thresh_adaptive']),
        ('adaptive_inv', processed['thresh_adaptive_inv']),
        ('otsu', processed['thresh_otsu']),
        ('otsu_inv', processed['thresh_otsu_inv']),
    ]

    for name, thresh in thresholds:

        try:
            text = pytesseract.image_to_string(
                thresh,
                config="--psm 6 --oem 3"            #was 6 and 3
            )

            text = clean_text(text)

            if len(text) >= MIN_TEXT_LEN:

                date = extract_date(text)
                label = detect_label(text)

                results.append({
                    'method': name,
                    'text': text,
                    'date': date,
                    'label': label,
                    'score': 1 if date else 0
                })

                if date or label:
                    print(f"[OCR] ✅ {name}: {text[:80]}")

                    if date:
                        print(f"      📅 Date: {date}")

                    if label:
                        print(f"      🏷️ Label: {label}")

        except Exception as e:
            print(f"[OCR] ❌ {name} failed: {str(e)}")

    return results

# ========== VIEWER MODE ==========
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

        # ===== ROI =====
        roi_left = int(w * ROI_LEFT_PERCENT)
        roi_top = int(h * ROI_TOP_PERCENT)
        roi_width = int(w * ROI_WIDTH_PERCENT)
        roi_height = int(h * ROI_HEIGHT_PERCENT)

        roi_right = min(roi_left + roi_width, w)
        roi_bottom = min(roi_top + roi_height, h)

        # ===== BLACK OUT EVERYTHING ELSE =====
        display_img = np.zeros_like(img)

        display_img[
            roi_top:roi_bottom,
            roi_left:roi_right
        ] = img[
            roi_top:roi_bottom,
            roi_left:roi_right
        ]

        # ===== GREEN BOX =====
        cv2.rectangle(
            display_img,
            (roi_left, roi_top),
            (roi_right, roi_bottom),
            (0, 255, 0),
            3
        )

        cv2.putText(
            display_img,
            "Press Q to quit",
            (10, 30),
            cv2.FONT_HERSHEY_SIMPLEX,
            0.7,
            (0, 255, 0),
            2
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
    return jsonify({
        "status": "OK",
        "message": "Server is running"
    })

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
        return jsonify({
            "status": "ERROR",
            "message": str(e)
        }), 500

# ========== VIEWER ENDPOINT ==========
@app.route('/viewer', methods=['GET'])
def start_viewer():

    viewer_mode()

    return jsonify({
        "status": "Viewer closed"
    })

# ========== OCR ENDPOINT ==========
@app.route('/ocr', methods=['POST'])
def ocr_scan():

    try:
        print("\n" + "="*60)
        print("🔍 OCR REQUEST RECEIVED")
        print("="*60 + "\n")

        time.sleep(CAPTURE_DELAY)

        burst_dates = []
        burst_labels = []
        attempts = 0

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

            results = ocr_image(processed)

            for result in results:

                if result['date']:
                    burst_dates.append(result['date'])

                if result['label']:
                    burst_labels.append(result['label'])

            time.sleep(BURST_DELAY)

        # ===== CONSENSUS FILTER =====
        def get_stable(values):

            if not values:
                return None

            most = Counter(values).most_common(1)[0]

            if most[1] >= CONFIDENCE_THRESHOLD:
                return most[0]

            return None

        stable_date = get_stable(burst_dates)
        stable_label = get_stable(burst_labels)

        print(f"\n[OCR] All attempts completed:")
        print(f"      Dates found: {burst_dates}")
        print(f"      Labels found: {burst_labels}\n")

        if stable_date:

            print("="*60)
            print(f"✅ STABLE OUTPUT DATE: {stable_date}")

            if stable_label:
                print(f"🏷️ LABEL: {stable_label}")

            print("="*60 + "\n")

            return jsonify({
                "success": True,
                "date": stable_date,
                "label": stable_label or "EXPIRY",
                "attempts": attempts,
                "message": f"Found date: {stable_date}"
            })

        else:

            print("="*60)
            print(f"❌ NO DATE FOUND after {attempts} attempts")
            print("="*60 + "\n")

            return jsonify({
                "success": False,
                "date": None,
                "attempts": attempts,
                "message": "Could not find date. Try repositioning item."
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
    print(f"Tesseract Path: {pytesseract.pytesseract.tesseract_cmd}")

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
















































'''
#         Another attempt..i liked the 3 segment window/attempt count but very slow, reduces response time heavily.
