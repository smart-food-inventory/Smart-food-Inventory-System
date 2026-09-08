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
ESP32_URL = "http://172.20.10.7/capture"
socket.setdefaulttimeout(5)

app = Flask(__name__)
CORS(app)

# ========== SETTINGS ==========
BURST_COUNT = 3
BURST_DELAY = 0.3
MIN_TEXT_LEN = 4
CONFIDENCE_THRESHOLD = 1

# ========== GLOBAL ROI SETTINGS ==========
ROI_LEFT_PERCENT = 0.31000000000000005
ROI_TOP_PERCENT = 0.04999999999999999
ROI_WIDTH_PERCENT = 0.56
ROI_HEIGHT_PERCENT = 0.7200000000000002


'''
'''
Current ROI Settings:
ROI_LEFT_PERCENT = 0.31000000000000005
ROI_TOP_PERCENT = 0.04999999999999999
ROI_WIDTH_PERCENT = 0.56
ROI_HEIGHT_PERCENT = 0.7200000000000002
'''
'''


# ========== AGGRESSIVE DATE EXTRACTION ==========
def extract_date(text):
    """Extract ONLY valid dates - ignore garbage"""
    
    # Clean up text first - remove excessive spaces/garbage
    text = text.upper().strip()
    
    # Priority 1: Look for known date patterns with keywords
    priority_patterns = [
        # "BEST BY: 25 AUG 2026" format
        r"(?:BEST\s+(?:BY|BEFORE)|USED\s+BY|USE\s+BY|SELL\s+BY)[\s:]*(\d{1,2})\s+([A-Z]{3})\s+(\d{4})",
        # "25-AUG-2026" format
        r"(\d{1,2})\s*-\s*([A-Z]{3})\s*-\s*(\d{4})",
        # "25/08/2026" or "08/25/2026"
        r"(\d{1,2})\s*[/-]\s*(\d{1,2})\s*[/-]\s*(\d{4})",
        # "2026-08-25"
        r"(\d{4})\s*-\s*(\d{1,2})\s*-\s*(\d{1,2})",
    ]
    
    for pattern in priority_patterns:
        match = re.search(pattern, text)
        if match:
            print(f"[DATE] ✅ Matched pattern: {pattern[:40]}")
            return match.group(0)
    
    return None

# ========== SMART TEXT EXTRACTION ==========
def extract_smart_text(text):
    """Filter out garbage, keep only meaningful words"""
    text = text.upper()
    
    # Split into words
    words = re.findall(r'\b[A-Z]+\b', text)
    
    # Keywords we care about
    important_keywords = [
        'BEST', 'USED', 'USE', 'SELL', 'CONSUME',
        'BY', 'BEFORE',
        'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN',
        'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC',
        'GUARANTEED', 'FRESH', 'UNTIL', 'EXPIR'
    ]
    
    # Filter to keep only important words + numbers
    filtered = []
    for word in words:
        if word in important_keywords or word.isdigit():
            filtered.append(word)
    
    return ' '.join(filtered)

# ========== LABEL DETECTION ==========
def detect_label(text):
    """Detect expiry keywords"""
    t = text.upper()
    keywords = [
        "USE BY", "USED BY", "USEBY",
        "BEST BY", "BEST BEFORE",
        "SELL BY",
        "GUARANTEED FRESH"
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

# ========== PROCESS IMAGE ==========
def process_image(img):
    """Image processing with focused ROI"""
    try:
        h, w, _ = img.shape

        # Calculate ROI
        roi_left = int(w * ROI_LEFT_PERCENT)
        roi_top = int(h * ROI_TOP_PERCENT)
        roi_width = int(w * ROI_WIDTH_PERCENT)
        roi_height = int(h * ROI_HEIGHT_PERCENT)
        
        roi_right = min(roi_left + roi_width, w)
        roi_bottom = min(roi_top + roi_height, h)
        
        roi = img[roi_top:roi_bottom, roi_left:roi_right]

        # Convert to grayscale
        gray = cv2.cvtColor(roi, cv2.COLOR_BGR2GRAY)

        # ===== PROCESSING =====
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
        }

    except Exception as e:
        print(f"[PROCESS] ❌ {str(e)}")
        return None

# ========== OCR WITH SMART FILTERING ==========
def ocr_image(processed):
    """OCR with intelligent filtering"""
    all_results = []

    for name, thresh in processed.items():
        if name.startswith('thresh'):
            try:
                raw_text = pytesseract.image_to_string(thresh, config="--psm 6 --oem 3")
                
                # ===== SMART FILTERING =====
                smart_text = extract_smart_text(raw_text)
                date = extract_date(smart_text)
                label = detect_label(smart_text)

                if date:
                    print(f"[OCR] 📅 FOUND DATE: {date}")
                    print(f"      Smart text: {smart_text[:80]}")
                    all_results.append({'date': date, 'label': label, 'score': 2})

                elif label:
                    print(f"[OCR] 🏷️  Found label: {label}")
                    print(f"      Smart text: {smart_text[:80]}")
                    all_results.append({'date': None, 'label': label, 'score': 1})

            except Exception as e:
                print(f"[OCR] Error with {name}: {str(e)[:30]}")

    return all_results

# ========== ENDPOINTS ==========
@app.route('/health', methods=['GET'])
def health():
    return jsonify({"status": "OK"})

@app.route('/ocr', methods=['POST'])
def ocr_scan():
    try:
        all_dates = []
        all_labels = []
        attempt_count = 0

        print("\n" + "="*60)
        print("🔍 OCR SCAN STARTED")
        print("="*60)

        for attempt in range(BURST_COUNT):
            attempt_count += 1
            print(f"\n[ATTEMPT {attempt_count}/{BURST_COUNT}]")
            
            img = get_image()
            if img is None:
                print("❌ Failed to get image")
                continue

            processed = process_image(img)
            if processed is None:
                print("❌ Failed to process image")
                continue

            results = ocr_image(processed)

            for result in results:
                if result['date']:
                    all_dates.append(result['date'])
                    print(f"✅ Collected date: {result['date']}")
                
                if result['label']:
                    all_labels.append(result['label'])

            time.sleep(BURST_DELAY)

        # ===== GET BEST RESULT =====
        print("\n" + "="*60)
        print(f"RESULTS from {attempt_count} attempts:")
        print(f"  Dates found: {all_dates}")
        print(f"  Labels found: {all_labels}")

        if all_dates:
            # Most common date wins
            best_date = Counter(all_dates).most_common(1)[0][0]
            print(f"✅ FINAL DATE: {best_date}")
            print("="*60 + "\n")
            
            return jsonify({
                "success": True,
                "date": best_date,
                "message": f"Found: {best_date}"
            })
        else:
            print(f"❌ NO VALID DATE FOUND")
            print("="*60 + "\n")
            
            return jsonify({
                "success": False,
                "message": "Could not find valid expiration date"
            }), 400

    except Exception as e:
        print(f"[OCR] ❌ EXCEPTION: {str(e)}")
        return jsonify({"success": False, "message": str(e)}), 500

# ========== START ==========
if __name__ == '__main__':
    print("\n" + "="*60)
    print("🚀 OCR Backend - SMART DATE FILTERING")
    print("="*60 + "\n")
    
    app.run(host='0.0.0.0', port=5000, debug=False, threaded=True)
'''

























''' CLOSE TO FINALE   !!!!!!!!! adjustments, bugs fixed, and green box with voided background
