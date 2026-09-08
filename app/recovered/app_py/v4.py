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
ESP32_URL = "http://192.168.4.55/capture"
socket.setdefaulttimeout(5)

app = Flask(__name__)
CORS(app)

# ========== SETTINGS ==========
BURST_COUNT = 3
BURST_DELAY = 0.3
MIN_TEXT_LEN = 4
CONFIDENCE_THRESHOLD = 1

# ========== GLOBAL ROI SETTINGS (ADJUST THESE) ==========
ROI_LEFT_PERCENT = 0.33000000000000007      # % from left edge
ROI_TOP_PERCENT = 0.04999999999999999       # % from top edge
ROI_WIDTH_PERCENT = 0.45999999999999996   # % of total width
ROI_HEIGHT_PERCENT = 0.6400000000000001     # % of total height

# ========== DATE EXTRACTION ==========
def extract_date(text):
    """Extract dates in multiple formats"""
    patterns = [
        r"\b\d{4}-\d{2}-\d{2}\b",
        r"\b\d{1,2}/\d{1,2}/\d{2,4}\b",
        r"\b\d{1,2}-\d{1,2}-\d{2,4}\b",
        r"\b(?:JAN|FEB|MAR|APR|MAY|JUN|JUL|AUG|SEP|OCT|NOV|DEC)[A-Z]*\s+\d{1,2}\s+\d{2,4}\b",
        r"\b\d{1,2}\s+(?:JAN|FEB|MAR|APR|MAY|JUN|JUL|AUG|SEP|OCT|NOV|DEC)[A-Z]*\s+\d{2,4}\b",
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
        "USE BY", "USED BY", "USEBY",
        "EXP", "EXPIR",
        "BEST BY", "BEST BEFORE",
        "SELL BY",
    ]
    return "EXPIRY" if any(x in t for x in keywords) else None

# ========== GET IMAGE ==========
def get_image():
    """Fetch image from ESP32"""
    try:
        data = urllib.request.urlopen(ESP32_URL, timeout=5).read()
        img = cv2.imdecode(np.frombuffer(data, np.uint8), cv2.IMREAD_COLOR)
        return img if img is not None else None
    except Exception as e:
        print(f"[IMAGE] ❌ {str(e)[:50]}")
        return None

# ========== CLEAN TEXT ==========
def clean_text(text):
    """Clean OCR output"""
    text = text.upper()
    text = re.sub(r'[^A-Z0-9/\-\s]', ' ', text)
    text = re.sub(r'\s+', ' ', text).strip()
    return text

# ========== PROCESS IMAGE (OPTIMIZED) ==========
def process_image(img):
    """Fast image processing with focused ROI"""
    try:
        h, w, _ = img.shape

        # ===== CALCULATE ROI =====
        roi_left = int(w * ROI_LEFT_PERCENT)
        roi_top = int(h * ROI_TOP_PERCENT)
        roi_width = int(w * ROI_WIDTH_PERCENT)
        roi_height = int(h * ROI_HEIGHT_PERCENT)
        
        roi_right = min(roi_left + roi_width, w)
        roi_bottom = min(roi_top + roi_height, h)
        
        roi = img[roi_top:roi_bottom, roi_left:roi_right]

        # Convert to grayscale
        gray = cv2.cvtColor(roi, cv2.COLOR_BGR2GRAY)

        # ===== AGGRESSIVE PROCESSING =====
        denoised = cv2.fastNlMeansDenoising(gray, None, h=8, templateWindowSize=7, searchWindowSize=21)

        clahe = cv2.createCLAHE(clipLimit=4.0, tileGridSize=(8, 8))
        enhanced = clahe.apply(denoised)

        bilateral = cv2.bilateralFilter(enhanced, 9, 75, 75)

        kernel = cv2.getStructuringElement(cv2.MORPH_RECT, (1, 1))
        sharpened = cv2.morphologyEx(bilateral, cv2.MORPH_GRADIENT, kernel)
        sharpened = cv2.add(bilateral, sharpened)

        _, thresh_otsu = cv2.threshold(sharpened, 0, 255, cv2.THRESH_BINARY + cv2.THRESH_OTSU)
        thresh_adaptive = cv2.adaptiveThreshold(sharpened, 255, cv2.ADAPTIVE_THRESH_GAUSSIAN_C, cv2.THRESH_BINARY, 11, 2)

        kernel = cv2.getStructuringElement(cv2.MORPH_RECT, (2, 2))
        thresh_otsu = cv2.morphologyEx(thresh_otsu, cv2.MORPH_CLOSE, kernel, iterations=1)
        thresh_adaptive = cv2.morphologyEx(thresh_adaptive, cv2.MORPH_CLOSE, kernel, iterations=1)

        return {
            'thresh_otsu': thresh_otsu,
            'thresh_otsu_inv': cv2.bitwise_not(thresh_otsu),
            'thresh_adaptive': thresh_adaptive,
            'thresh_adaptive_inv': cv2.bitwise_not(thresh_adaptive),
            'roi_coords': (roi_left, roi_top, roi_right, roi_bottom),
            'full_img': img,
            'roi': roi,
        }

    except Exception as e:
        print(f"[PROCESS] ❌ {str(e)}")
        return None

# ========== OCR WITH MULTIPLE ATTEMPTS ==========
def ocr_image(processed):
    """Try all threshold versions and return best"""
    best_results = []

    for name, thresh in processed.items():
        if name.startswith('thresh'):
            try:
                text = pytesseract.image_to_string(thresh, config="--psm 6 --oem 3")
                text = clean_text(text)

                if len(text) >= MIN_TEXT_LEN:
                    date = extract_date(text)
                    label = detect_label(text)

                    if date or label:
                        best_results.append({'date': date, 'label': label})
                        print(f"Found: {text[:60]}")

            except:
                pass

    return best_results

# ========== VIEWER MODE (PRESS 'Q' TO QUIT) ==========
def viewer_mode():
    """Real-time viewer with FIXED ROI box"""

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

        # ===== CALCULATE ROI =====
        roi_left = int(w * ROI_LEFT_PERCENT)
        roi_top = int(h * ROI_TOP_PERCENT)
        roi_width = int(w * ROI_WIDTH_PERCENT)
        roi_height = int(h * ROI_HEIGHT_PERCENT)

        roi_right = min(roi_left + roi_width, w)
        roi_bottom = min(roi_top + roi_height, h)

        # ===== BLACK OUT EVERYTHING OUTSIDE ROI =====
        display_img = np.zeros_like(img)

        # Keep ONLY ROI visible
        display_img[roi_top:roi_bottom, roi_left:roi_right] = \
            img[roi_top:roi_bottom, roi_left:roi_right]

        # Draw green ROI box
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

        # ===== SHOW VIEWER =====
        cv2.imshow("ROI Viewer", display_img)

        # ===== KEYBOARD =====
        key = cv2.waitKey(100) & 0xFF

        if key == ord('q'):
            print("\n✅ Exiting viewer mode")
            break

    cv2.destroyAllWindows()





# ========== ENDPOINTS ==========
@app.route('/health', methods=['GET'])
def health():
    return jsonify({"status": "OK"})

@app.route('/viewer', methods=['GET'])
def start_viewer():
    """Start viewer mode"""
    viewer_mode()
    return jsonify({"status": "Viewer closed"})

@app.route('/ocr', methods=['POST'])
def ocr_scan():
    try:
        all_dates = []
        all_labels = []

        for attempt in range(BURST_COUNT):
            img = get_image()
            if img is None:
                continue

            processed = process_image(img)
            if processed is None:
                continue

            results = ocr_image(processed)

            for result in results:
                if result['date']:
                    all_dates.append(result['date'])
                if result['label']:
                    all_labels.append(result['label'])

            time.sleep(BURST_DELAY)

        if all_dates:
            stable_date = Counter(all_dates).most_common(1)[0][0]
            return jsonify({
                "success": True,
                "date": stable_date,
                "message": f"Found: {stable_date}"
            })
        else:
            return jsonify({
                "success": False,
                "message": "Could not find expiration date"
            }), 400

    except Exception as e:
        return jsonify({"success": False, "message": str(e)}), 500

# ========== START ==========
if __name__ == '__main__':
    print("\n" + "="*60)
    print("🚀 OCR Backend")
    print("="*60)
    print("\n📹 To start VIEWER MODE:")
    print("   Run in another terminal: python app.py viewer")
    print("\nOr visit: http://localhost:5000/viewer\n")
    
    # Check if running in viewer mode
    import sys
    if len(sys.argv) > 1 and sys.argv[1] == "viewer":
        viewer_mode()
    else:
        app.run(host='0.0.0.0', port=5000, debug=False, threaded=True)
'''






































'''
             #PRESENTABLE SAMPLE for midterm era.. needs more to it. not fully integrated
