"""Copy to config.py and edit. config.py is gitignored; this file is not.

Every address that changes between networks or machines lives here and nowhere
else. app.py should import from this module and print the values at startup,
so a wrong address is visible immediately instead of after a 5-second timeout.
"""
import os

# The ESP32's capture endpoint. Changes every time DHCP reassigns.
# Prefer an mDNS name (http://fridge.local/capture) or a static DHCP lease.
ESP32_URL = os.environ.get("ESP32_URL", "http://172.20.10.7/capture")

# Full path to the Tesseract binary. Windows needs the explicit path.
TESSERACT_CMD = os.environ.get(
    "TESSERACT_CMD",
    r"C:\Program Files\Tesseract-OCR\tesseract.exe",
)

# Where this backend listens. The Flutter app must point at this host:port.
HOST = "0.0.0.0"
PORT = 5000

# --- OCR tuning (see docs/09-code-review.md) ---
CAPTURE_DELAY = 0.3
BURST_COUNT = 6
BURST_DELAY = 0.10
MIN_TEXT_LEN = 4

# Frames that must agree on the same date, NOT OCR passes.
# Passes over one frame make correlated errors; frames are independent samples.
FRAME_AGREEMENT_THRESHOLD = 2
EARLY_EXIT_HITS = 6

# Reject dates outside this window relative to capture date (DT-2 rule R5).
MAX_FUTURE_YEARS = 5
MAX_PAST_YEARS = 2

# Debug window uses cv2.imshow, which is unreliable off the main thread.
# Keep False for anything you demo.
SHOW_DEBUG_WINDOW = False

ROI_LEFT_PERCENT = 0.33
ROI_TOP_PERCENT = 0.05
ROI_WIDTH_PERCENT = 0.46
ROI_HEIGHT_PERCENT = 0.64
