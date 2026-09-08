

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
ESP32_URL = "http://192.168.4.37/capture"
socket.setdefaulttimeout(5)

app = Flask(__name__)
CORS(app)

# ========== SETTINGS ==========
SCALE = 0.4
CAPTURE_DELAY = 1.5
BURST_COUNT = 5
BURST_DELAY = 0.5
MIN_TEXT_LEN = 4
CONFIDENCE_THRESHOLD = 2

# ========== DATE EXTRACTION ==========
def extract_date(text):
    """Extract dates in multiple formats"""
    patterns = [
        # ISO format: 2024-12-25
        r"\b\d{4}-\d{2}-\d{2}\b",
        # DD/MM/YYYY or MM/DD/YYYY
        r"\b\d{1,2}/\d{1,2}/\d{2,4}\b",
        # DD-MM-YYYY or MM-DD-YYYY
        r"\b\d{1,2}-\d{1,2}-\d{2,4}\b",
        # Month DD YYYY: JAN 25 2024 or JANUARY 25 2024
        r"\b(?:JAN|FEB|MAR|APR|MAY|JUN|JUL|AUG|SEP|OCT|NOV|DEC)[A-Z]*\s+\d{1,2}\s+\d{2,4}\b",
        # DD Month YYYY: 25 JAN 2024
        r"\b\d{1,2}\s+(?:JAN|FEB|MAR|APR|MAY|JUN|JUL|AUG|SEP|OCT|NOV|DEC)[A-Z]*\s+\d{2,4}\b",
        # Abbreviated: JAN 25 2024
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
        "USE BY", "USED BY", "USEBY",
        "EXP", "EXPIR", "EXPIRES", "EXPIRY",
        "BEST BY", "BEST BEFORE", "BESTBY",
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
        img = cv2.imdecode(np.frombuffer(data, np.uint8), cv2.IMREAD_COLOR)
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
    """Clean and normalize OCR output"""
    text = text.upper()
    text = re.sub(r'[^A-Z0-9/\-\s]', ' ', text)
    text = re.sub(r'\s+', ' ', text).strip()
    return text

# ========== PROCESS IMAGE ==========
def process_image(img):
    """Apply aggressive image processing for better OCR"""
    try:
        h, w, _ = img.shape

        # Extract ROI (Region of Interest)
        x1 = int(w * 0.15)
        y1 = int(h * 0.20)
        x2 = int(w * 0.85)
        y2 = int(h * 0.80)

        roi = img[y1:y2, x1:x2]
        print(f"[OCR] ROI extracted: {roi.shape[0]}x{roi.shape[1]}")

        # Convert to grayscale
        gray = cv2.cvtColor(roi, cv2.COLOR_BGR2GRAY)

        # Denoise (FastNlMeansDenoising - compatible with all OpenCV versions)
        denoised = cv2.fastNlMeansDenoising(gray, None, h=10, templateWindowSize=7, searchWindowSize=21)

        # CLAHE - boost contrast in dark areas
        clahe = cv2.createCLAHE(clipLimit=3.0, tileGridSize=(8, 8))
        enhanced = clahe.apply(denoised)

        # Bilateral filter - smooth while keeping edges
        bilateral = cv2.bilateralFilter(enhanced, 9, 75, 75)

        # Adaptive Threshold - works with varying lighting
        thresh_adaptive = cv2.adaptiveThreshold(bilateral, 255, cv2.ADAPTIVE_THRESH_GAUSSIAN_C, cv2.THRESH_BINARY, 11, 2)

        # Otsu Threshold - for comparison
        _, thresh_otsu = cv2.threshold(bilateral, 0, 255, cv2.THRESH_BINARY + cv2.THRESH_OTSU)

        # Morphological operations to clean up
        kernel = cv2.getStructuringElement(cv2.MORPH_RECT, (2, 2))
        thresh_adaptive = cv2.morphologyEx(thresh_adaptive, cv2.MORPH_CLOSE, kernel, iterations=1)
        thresh_otsu = cv2.morphologyEx(thresh_otsu, cv2.MORPH_CLOSE, kernel, iterations=1)

        # Try inverted version too
        thresh_adaptive_inv = cv2.bitwise_not(thresh_adaptive)
        thresh_otsu_inv = cv2.bitwise_not(thresh_otsu)

        return {
            'roi': roi,
            'gray': gray,
            'enhanced': enhanced,
            'bilateral': bilateral,
            'thresh_adaptive': thresh_adaptive,
            'thresh_otsu': thresh_otsu,
            'thresh_adaptive_inv': thresh_adaptive_inv,
            'thresh_otsu_inv': thresh_otsu_inv,
            'full_img': img,
            'roi_coords': (x1, y1, x2, y2)
        }

    except Exception as e:
        print(f"[OCR] ❌ ERROR: {str(e)}")
        return None

# ========== OCR WITH MULTIPLE THRESHOLDS ==========
def ocr_image(processed):
    """Try multiple threshold versions and pick best result"""
    results = []

    thresholds = [
        ('adaptive', processed['thresh_adaptive']),
        ('adaptive_inv', processed['thresh_adaptive_inv']),
        ('otsu', processed['thresh_otsu']),
        ('otsu_inv', processed['thresh_otsu_inv']),
    ]

    for name, thresh in thresholds:
        try:
            text = pytesseract.image_to_string(thresh, config="--psm 6")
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
                        print(f"      🏷️  Label: {label}")

        except Exception as e:
            print(f"[OCR] ❌ {name} failed: {str(e)}")

    return results

# ========== HEALTH CHECK ==========
@app.route('/health', methods=['GET'])
def health():
    return jsonify({"status": "OK", "message": "Server is running"})

# ========== TEST ESP32 ==========
@app.route('/test-esp32', methods=['GET'])
def test_esp32():
    try:
        img = get_image()
        if img is None:
            return jsonify({"status": "ERROR", "message": "Could not connect to ESP32"}), 500

        return jsonify({
            "status": "OK",
            "message": "ESP32 connected",
            "image_shape": list(img.shape)
        })
    except Exception as e:
        return jsonify({"status": "ERROR", "message": str(e)}), 500

# ========== MAIN OCR ENDPOINT ==========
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

            # Process image
            processed = process_image(img)

            if processed is None:
                print(f"[OCR] Attempt {attempts}: ❌ Failed to process image\n")
                continue

            # Try OCR with multiple thresholds
            results = ocr_image(processed)

            # Collect all found dates and labels
            for result in results:
                if result['date']:
                    burst_dates.append(result['date'])
                if result['label']:
                    burst_labels.append(result['label'])

            time.sleep(BURST_DELAY)

        # ========== CONSENSUS FILTER ==========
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
            print(f"✅ FINAL DATE: {stable_date}")
            if stable_label:
                print(f"🏷️  LABEL: {stable_label}")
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
                "message": "Could not find date. Try repositioning the label closer to camera."
            }), 400

    except Exception as e:
        print(f"[OCR] ❌ ERROR: {str(e)}")
        return jsonify({
            "success": False,
            "message": f"Error: {str(e)}"
        }), 500

# ========== START SERVER ==========
if __name__ == '__main__':
    print("\n" + "="*60)
    print("🚀 STARTING FRIDGE OCR BACKEND")
    print("="*60)
    print(f"ESP32 Camera URL: {ESP32_URL}")
    print(f"Tesseract Path: {pytesseract.pytesseract.tesseract_cmd}")
    print("Server will run on: http://0.0.0.0:5000")
    print("\n✅ To test:")
    print("   1. http://YOUR_PC_IP:5000/health")
    print("   2. http://YOUR_PC_IP:5000/test-esp32")
    print("   3. POST to http://YOUR_PC_IP:5000/ocr")
    print("\n⏹️  Press CTRL+C to stop server")
    print("="*60 + "\n")

    app.run(host='0.0.0.0', port=5000, debug=False)
'''














#quick but innacurate

'''
