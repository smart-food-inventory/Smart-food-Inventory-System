import urllib.request
import cv2
import numpy as np
import pytesseract
import time
import re
import threading
from collections import Counter
from flask import Flask, jsonify, request
from flask_cors import CORS

# ========== CONFIG ==========
pytesseract.pytesseract.tesseract_cmd = r"C:\Program Files\Tesseract-OCR\tesseract.exe"
ESP32_URL = "http://192.168.4.37/capture"

app = Flask(__name__)
CORS(app)

# ========== FAST SETTINGS ==========
BURST_COUNT = 3              # ⚡ Reduced from 5 to 3
BURST_DELAY = 0.3            # ⚡ Reduced from 0.6 to 0.3 (super fast burst)
CAPTURE_DELAY = 0.5          # ⚡ Reduced from 2.2 to 0.5 (instant start)
MIN_TEXT_LEN = 6
CONFIDENCE_THRESHOLD = 1     # ⚡ Need only 1 match to accept (was 2)

# ========== CACHE (Reuse ESP32 connection) ==========
cached_image = None
cache_lock = threading.Lock()

# ========== DATE EXTRACTION (AGGRESSIVE) ==========
def extract_date(text):
    """Extract dates in ANY format"""
    patterns = [
        # ISO format: 2024-12-25
        r"\b\d{4}-\d{2}-\d{2}\b",
        # US format: 12/25/24 or 12/25/2024
        r"\b\d{1,2}/\d{1,2}/\d{2,4}\b",
        # EU format: 25-12-24 or 25-12-2024
        r"\b\d{1,2}-\d{1,2}-\d{2,4}\b",
        # Text month: 25 DEC 2024 or DEC 25 2024
        r"\b\d{1,2}\s(?:JAN|FEB|MAR|APR|MAY|JUN|JUL|AUG|SEP|OCT|NOV|DEC)\s\d{2,4}\b",
        r"\b(?:JAN|FEB|MAR|APR|MAY|JUN|JUL|AUG|SEP|OCT|NOV|DEC)\s\d{1,2}\s\d{2,4}\b",
        # Abbreviated: Jan, Feb, Mar, etc.
        r"\b\d{1,2}\s(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s\d{2,4}\b",
        r"\b(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s\d{1,2}\s\d{2,4}\b",
    ]

    for p in patterns:
        match = re.search(p, text, re.IGNORECASE)
        if match:
            return match.group()

    return None

# ========== LABEL DETECTION ==========
def detect_label(text):
    """Find expiration keywords"""
    t = text.upper()
    keywords = [
        "USE BY", "USED BY", "EXP", "EXPIRES", "EXPIRY",
        "BEST BY", "BEST BEFORE", "BB", "GUARANTEED FRESH",
        "BEST IF USED BY", "EXPIRATION"
    ]
    
    if any(x in t for x in keywords):
        return "EXPIRY"
    return None

# ========== GET IMAGE (FAST) ==========
def get_image_fast():
    """Get image from ESP32 with timeout"""
    try:
        req = urllib.request.Request(ESP32_URL, method='GET')
        with urllib.request.urlopen(req, timeout=2) as response:
            data = response.read()
        img = cv2.imdecode(np.frombuffer(data, np.uint8), cv2.IMREAD_COLOR)
        return img
    except Exception as e:
        print(f"[IMAGE] ❌ Error: {str(e)[:50]}")
        return None

# ========== CLEAN TEXT ==========
def clean_text(text):
    text = text.upper()
    text = re.sub(r'[^A-Z0-9/\-\s]', ' ', text)
    text = re.sub(r'\s+', ' ', text).strip()
    return text

# ========== SUPER FAST OCR ==========
def process_image_fast(img):
    """Ultra-optimized image processing"""
    if img is None:
        return None
    
    # Resize to smaller for faster processing
    img_small = cv2.resize(img, (320, 240))
    
    h, w, _ = img_small.shape
    
    # ROI (Region of Interest) - center area
    x1 = int(w * 0.15)
    y1 = int(h * 0.20)
    x2 = int(w * 0.85)
    y2 = int(h * 0.80)
    
    roi = img_small[y1:y2, x1:x2]
    
    # Convert to grayscale
    gray = cv2.cvtColor(roi, cv2.COLOR_BGR2GRAY)
    
    # CLAHE - boost contrast (FAST)
    clahe = cv2.createCLAHE(clipLimit=2.0, tileGridSize=(4, 4))
    enhanced = clahe.apply(gray)
    
    # Morphological operations (connect broken text)
    kernel = cv2.getStructuringElement(cv2.MORPH_RECT, (2, 2))
    processed = cv2.morphologyEx(enhanced, cv2.MORPH_CLOSE, kernel)
    
    # Threshold
    _, thresh = cv2.threshold(processed, 0, 255, cv2.THRESH_BINARY + cv2.THRESH_OTSU)
    
    # Try BOTH normal and inverted - use the one with better text
    try:
        text_normal = pytesseract.image_to_string(thresh, config="--psm 6 -c tessedit_char_blacklist=")
        text_inverted = pytesseract.image_to_string(cv2.bitwise_not(thresh), config="--psm 6 -c tessedit_char_blacklist=")
        
        # Use the one with more readable output
        text = text_normal if len(clean_text(text_normal)) > len(clean_text(text_inverted)) else text_inverted
    except:
        text = ""
    
    return clean_text(text)

# ========== HEALTH CHECK ==========
@app.route('/health', methods=['GET'])
def health():
    return jsonify({"status": "OK", "message": "Server is running"})

# ========== FAST OCR ENDPOINT ==========
@app.route('/ocr', methods=['POST'])
def ocr_scan():
    """Ultra-fast OCR scan - under 5 seconds"""
    try:
        print("\n" + "="*60)
        print("🔍 OCR REQUEST RECEIVED")
        print("="*60)
        
        start_time = time.time()
        
        burst_dates = []
        burst_labels = []
        all_texts = []
        attempts = 0

        # ========== FAST BURST CAPTURE ==========
        for i in range(BURST_COUNT):
            attempts += 1
            attempt_start = time.time()
            
            print(f"\n[OCR] ========== ATTEMPT {attempts}/{BURST_COUNT} ==========")
            
            # Get image
            print("[IMAGE] Fetching from ESP32...")
            img = get_image_fast()
            
            if img is None:
                print(f"[OCR] ❌ Attempt {attempts}: Failed to get image")
                continue
            
            print(f"[IMAGE] ✅ Got image: {img.shape}")
            
            # Process image
            print("[OCR] Processing...")
            text = process_image_fast(img)
            
            if len(text) >= MIN_TEXT_LEN:
                print(f"[OCR] Raw text: '{text}'")
                all_texts.append(text)
            else:
                print(f"[OCR] Text too short: '{text}'")
                continue
            
            # Extract date
            date = extract_date(text)
            if date:
                burst_dates.append(date)
                print(f"📅 [OCR] Found date: {date}")
            
            # Extract label
            label = detect_label(text)
            if label:
                burst_labels.append(label)
                print(f"🏷️  [OCR] Found label: {label}")
            
            elapsed = time.time() - attempt_start
            print(f"⏱️  [OCR] Attempt took {elapsed:.2f}s")
            
            # ⚡ Fast burst - minimal delay
            if i < BURST_COUNT - 1:
                time.sleep(BURST_DELAY)

        # ========== CONSENSUS ==========
        def get_stable(values):
            if not values:
                return None
            most = Counter(values).most_common(1)[0]
            if most[1] >= CONFIDENCE_THRESHOLD:
                return most[0]
            return None

        stable_date = get_stable(burst_dates)
        stable_label = get_stable(burst_labels)

        total_time = time.time() - start_time

        if stable_date:
            print(f"\n✅ SUCCESS!")
            print(f"📅 FINAL DATE: {stable_date}")
            print(f"⏱️  Total time: {total_time:.2f}s")
            print("="*60)
            
            return jsonify({
                "success": True,
                "date": stable_date,
                "label": stable_label or "EXPIRY",
                "attempts": attempts,
                "time": f"{total_time:.2f}s",
                "message": f"Found date: {stable_date}"
            })
        else:
            print(f"\n❌ NO DATE FOUND")
            print(f"⏱️  Total time: {total_time:.2f}s")
            print("="*60)
            
            return jsonify({
                "success": False,
                "date": None,
                "attempts": attempts,
                "time": f"{total_time:.2f}s",
                "message": "Could not find date. Try repositioning the label.",
                "debug_texts": all_texts[:3]
            }), 400

    except Exception as e:
        print(f"[OCR] ❌ EXCEPTION: {str(e)}")
        return jsonify({
            "success": False,
            "message": f"Error: {str(e)}"
        }), 500

# ========== START SERVER ==========
if __name__ == '__main__':
    print("="*60)
    print("🚀 STARTING FRIDGE OCR BACKEND (FAST MODE)")
    print("="*60)
    print(f"ESP32 URL: {ESP32_URL}")
    print(f"Tesseract: {pytesseract.pytesseract.tesseract_cmd}")
    print(f"Burst count: {BURST_COUNT} (fast)")
    print(f"Burst delay: {BURST_DELAY}s (fast)")
    print("="*60)
    print()
    
    app.run(host='0.0.0.0', port=5000, debug=False, threaded=True)
'''





























#last trial atttempt: basic attempt, alot of faults. manually outputs text







'''
