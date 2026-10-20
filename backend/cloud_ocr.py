"""Read the text in a photo with Google Cloud Vision.

Google's OCR is trained on real-world photos, so it copes with what
Tesseract cannot: dot-matrix and inkjet dates, shiny or colored packaging
(chip bags), curved surfaces, sideways text and uneven lighting.

The API key comes from the GOOGLE_VISION_API_KEY environment variable
(in a Codespace: a Codespaces secret). It is never stored in the code.
Any failure raises RuntimeError so the caller can fall back to Tesseract.
"""
from __future__ import annotations

import base64
import json
import os
import urllib.error
import urllib.request

import cv2

API_URL = 'https://vision.googleapis.com/v1/images:annotate?key={key}'
TIMEOUT = 15   # seconds


def api_key() -> str:
    return os.environ.get('GOOGLE_VISION_API_KEY', '').strip()


def is_configured() -> bool:
    return bool(api_key())


def build_request(img) -> bytes:
    """JSON body for one DOCUMENT_TEXT_DETECTION request (dense text mode)."""
    ok, jpg = cv2.imencode('.jpg', img, [cv2.IMWRITE_JPEG_QUALITY, 90])
    if not ok:
        raise RuntimeError('Could not encode the photo')
    return json.dumps({'requests': [{
        'image': {'content': base64.b64encode(jpg.tobytes()).decode('ascii')},
        'features': [{'type': 'DOCUMENT_TEXT_DETECTION'}],
        'imageContext': {'languageHints': ['en', 'es']},
    }]}).encode('utf-8')


def read_text(img, urlopen=urllib.request.urlopen) -> str:
    """All text Vision finds in a BGR image (lines joined with newlines)."""
    key = api_key()
    if not key:
        raise RuntimeError('GOOGLE_VISION_API_KEY is not set')
    req = urllib.request.Request(API_URL.format(key=key), data=build_request(img),
                                 headers={'Content-Type': 'application/json'})
    try:
        with urlopen(req, timeout=TIMEOUT) as resp:
            data = json.load(resp)
    except urllib.error.HTTPError as e:
        detail = e.read()[:300].decode('utf-8', 'replace')
        raise RuntimeError(f'Vision API HTTP {e.code}: {detail}') from None
    except Exception as e:   # timeout, DNS, no network ...
        raise RuntimeError(f'Vision API unreachable: {e}') from None

    result = (data.get('responses') or [{}])[0]
    if 'error' in result:
        raise RuntimeError(f"Vision API error: {result['error'].get('message')}")
    return result.get('fullTextAnnotation', {}).get('text', '')
