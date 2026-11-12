"""Read the expiration date in a photo with a cloud service.

Two services, tried in this order (whichever has a key set):

1. OpenAI or Azure OpenAI. The model is asked for the expiration date only,
   so it can tell BEST BY apart from MFG / LOT codes. It answers with one
   line like "EXP 2026-11-07" (or "NONE"), which date_parser understands.
2. Google Cloud Vision (GOOGLE_VISION_API_KEY): returns all text in the photo.

Azure OpenAI (the class's "model-router" deployment):
    AZURE_OPENAI_ENDPOINT     https://<resource>.openai.azure.com/
    AZURE_OPENAI_API_KEY      the key from the Azure portal
    AZURE_OPENAI_DEPLOYMENT   model-router (default)
    AZURE_OPENAI_API_VERSION  2024-12-01-preview (default)
Plain OpenAI instead: OPENAI_API_KEY (+ optional OPENAI_MODEL).

Keys come from environment variables (Render > Environment, or a Codespaces
secret). They are never stored in the code. Any failure raises RuntimeError
so the caller can fall back to the next service / Tesseract.

Spending limit: OPENAI_DAILY_LIMIT photos per day (default 100). Past that,
OpenAI is skipped until the next day (UTC). The server log shows which model
answered and how many tokens it used.
"""
from __future__ import annotations

import base64
import json
import os
import threading
import urllib.error
import urllib.request
from datetime import datetime, timezone

import cv2

TIMEOUT = 45   # seconds; the model router can take 20+ s when it picks a slow model

# ------------------------------------------------------------------ OpenAI
OPENAI_URL = 'https://api.openai.com/v1/chat/completions'


def _env(name: str, default: str = '') -> str:
    return os.environ.get(name, '').strip() or default


def azure_endpoint() -> str:
    return _env('AZURE_OPENAI_ENDPOINT').rstrip('/')


OPENAI_MAX_SIDE = 1024          # smaller photo = fewer tokens; dates stay readable

OPENAI_PROMPT = (
    'This is a photo of a food package. Find the EXPIRATION date printed on it '
    '(EXP, BEST BY, BEST IF USED BY, USE BY, SELL BY, BB, ENJOY BY, CADUCIDAD...). '
    'Ignore manufacture/packed/lot dates and codes. '
    'Read every digit one at a time and copy them exactly as printed; the year is easy to misread. '
    'Answer with exactly one line: EXP YYYY-MM-DD . '
    'If only month and year are printed, use the last day of that month. '
    'If the only date printed is a manufacture or packed date, answer exactly: MFG YYYY-MM-DD . '
    'If you cannot see any date, answer exactly: NONE'
)

_lock = threading.Lock()
_day = ''
_count = 0


def openai_key() -> str:
    if azure_endpoint():
        return _env('AZURE_OPENAI_API_KEY') or _env('OPENAI_API_KEY')
    return _env('OPENAI_API_KEY')


def openai_model() -> str:
    if azure_endpoint():
        return _env('AZURE_OPENAI_DEPLOYMENT', 'model-router')
    return _env('OPENAI_MODEL', 'gpt-6-luna')


def _openai_request(body: bytes, key: str) -> urllib.request.Request:
    """Azure OpenAI when AZURE_OPENAI_ENDPOINT is set, otherwise api.openai.com."""
    if azure_endpoint():
        url = (f'{azure_endpoint()}/openai/deployments/{openai_model()}/chat/completions'
               f"?api-version={_env('AZURE_OPENAI_API_VERSION', '2024-12-01-preview')}")
        headers = {'Content-Type': 'application/json', 'api-key': key}
    else:
        url = OPENAI_URL
        headers = {'Content-Type': 'application/json', 'Authorization': 'Bearer ' + key}
    return urllib.request.Request(url, data=body, headers=headers)


def openai_daily_limit() -> int:
    try:
        return int(os.environ.get('OPENAI_DAILY_LIMIT', '100'))
    except ValueError:
        return 100


def _take_openai_slot() -> bool:
    """Count one OpenAI call against today's limit. False when it is used up."""
    global _day, _count
    today = datetime.now(timezone.utc).strftime('%Y-%m-%d')
    with _lock:
        if today != _day:
            _day, _count = today, 0
        if _count >= openai_daily_limit():
            return False
        _count += 1
        return True


def _jpeg_b64(img, max_side: int, quality: int) -> str:
    h, w = img.shape[:2]
    scale = max_side / max(h, w)
    if scale < 1:
        img = cv2.resize(img, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA)
    ok, jpg = cv2.imencode('.jpg', img, [cv2.IMWRITE_JPEG_QUALITY, quality])
    if not ok:
        raise RuntimeError('Could not encode the photo')
    return base64.b64encode(jpg.tobytes()).decode('ascii')


def read_text_openai(img, urlopen=urllib.request.urlopen) -> str:
    key = openai_key()
    if not key:
        raise RuntimeError('OPENAI_API_KEY is not set')
    if not _take_openai_slot():
        raise RuntimeError(f'OpenAI daily limit reached ({openai_daily_limit()} photos)')
    body = json.dumps({
        'model': openai_model(),
        # Room for models that think before answering; the answer itself is one line.
        'max_completion_tokens': 1000,
        'messages': [{
            'role': 'user',
            'content': [
                {'type': 'text', 'text': OPENAI_PROMPT},
                {'type': 'image_url', 'image_url': {
                    'url': 'data:image/jpeg;base64,' + _jpeg_b64(img, OPENAI_MAX_SIDE, 85),
                    'detail': 'high',
                }},
            ],
        }],
    }).encode('utf-8')
    req = _openai_request(body, key)
    try:
        with urlopen(req, timeout=TIMEOUT) as resp:
            data = json.load(resp)
    except urllib.error.HTTPError as e:
        detail = e.read()[:300].decode('utf-8', 'replace')
        raise RuntimeError(f'OpenAI HTTP {e.code}: {detail}') from None
    except Exception as e:   # timeout, DNS, no network ...
        raise RuntimeError(f'OpenAI unreachable: {e}') from None
    try:
        answer = (data['choices'][0]['message']['content'] or '').strip()
        answer = answer.strip('`').strip()   # some models wrap the answer in a code block
        print(f"  [PHOTO] model used: {data.get('model')}, tokens: {(data.get('usage') or {}).get('total_tokens')}")
    except (KeyError, IndexError, TypeError):
        raise RuntimeError(f'OpenAI: unexpected reply {str(data)[:200]}') from None
    return '' if answer.upper().startswith('NONE') else answer


# ------------------------------------------------------------------ Google Vision
API_URL = 'https://vision.googleapis.com/v1/images:annotate?key={key}'


def api_key() -> str:
    return os.environ.get('GOOGLE_VISION_API_KEY', '').strip()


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


def read_text_vision(img, urlopen=urllib.request.urlopen) -> str:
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
    except Exception as e:
        raise RuntimeError(f'Vision API unreachable: {e}') from None

    result = (data.get('responses') or [{}])[0]
    if 'error' in result:
        raise RuntimeError(f"Vision API error: {result['error'].get('message')}")
    return result.get('fullTextAnnotation', {}).get('text', '')


# ------------------------------------------------------------------ used by app.py
def is_configured() -> bool:
    return bool(openai_key() or api_key())


def read_text(img, urlopen=urllib.request.urlopen) -> str:
    """Text to search for the date: OpenAI first, then Google Vision."""
    errors = []
    if openai_key():
        try:
            text = read_text_openai(img, urlopen)
            print(f'  [PHOTO] OpenAI ({openai_model()}): {text!r}')
            if text or not api_key():
                return text
        except RuntimeError as e:
            print(f'  [PHOTO] {e}')
            errors.append(str(e))
    if api_key():
        return read_text_vision(img, urlopen)
    raise RuntimeError('; '.join(errors) or
                       'GOOGLE_VISION_API_KEY / AZURE_OPENAI_API_KEY / OPENAI_API_KEY is not set')
