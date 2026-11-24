"""Read the expiration date in a photo with a cloud service.

Two services, tried in this order (whichever has a key set):

1. OpenAI or Azure OpenAI. The model is asked for the expiration date only,
   so it can tell BEST BY apart from MFG / LOT codes. It answers with one
   line like "EXP 2026-11-07" (or "NONE"), which date_parser understands.
2. Google Cloud Vision (GOOGLE_VISION_API_KEY): returns all text in the photo.

Azure OpenAI (the class's resource):
    AZURE_OPENAI_ENDPOINT     https://<resource>.openai.azure.com/
    AZURE_OPENAI_API_KEY      the key from the Azure portal
    AZURE_OPENAI_DEPLOYMENT   deployment to try first (default gpt-4.1-mini)
    AZURE_OPENAI_FALLBACKS    optional, comma list tried next
    AZURE_OPENAI_API_VERSION  2024-12-01-preview (default)
After those it tries gpt-4.1-mini, gpt-4o-mini, model-router. A 404
(DeploymentNotFound) moves on to the next name and the first one that answers
is remembered. GET /ai/status shows what was tried (add ?probe=1 to test them).
Plain OpenAI instead: OPENAI_API_KEY (+ optional OPENAI_MODEL).

Keys come from environment variables (Render > Environment, or a Codespaces
secret). They are never stored in the code. Any failure raises RuntimeError
so the caller can fall back to the next service / Tesseract.

Spending limit: OPENAI_DAILY_LIMIT calls per day (default 100), shared by the
date reader and /produce. Past that, OpenAI is skipped until the next day
(UTC). The server log shows which model answered and how many tokens it used.
"""
from __future__ import annotations

import base64
import json
import os
import threading
import time
import urllib.error
import urllib.request
from urllib.parse import urlparse
from datetime import datetime, timezone

import cv2

TIMEOUT = 45   # seconds; the model router can take 20+ s when it picks a slow model

# ---- OpenAI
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
    """The deployment to try first (Azure) or the model name (plain OpenAI)."""
    if azure_endpoint():
        return _env('AZURE_OPENAI_DEPLOYMENT', DEFAULT_DEPLOYMENTS[0])
    return _env('OPENAI_MODEL', 'gpt-4.1-mini')


# Tried in this order after AZURE_OPENAI_DEPLOYMENT and AZURE_OPENAI_FALLBACKS.
DEFAULT_DEPLOYMENTS = ['gpt-4.1-mini', 'gpt-4o-mini', 'model-router']

PROBE_TTL = 600   # seconds; /ai/status?probe=1 results are reused for 10 minutes

_active = ''          # first deployment that answered; later calls go straight to it
_tried = {}           # deployment -> "ok" | "not_found" | "error: ..."
_probe_cache = {'at': 0.0, 'tried': None}
_now = time.time


class CloudError(RuntimeError):
    """A failed call. `code` is the HTTP status, or 0 when there was none."""

    def __init__(self, message: str, code: int = 0, detail: str = ''):
        super().__init__(message)
        self.code = code
        self.detail = detail


def deployment_candidates() -> list:
    """Deployments to try, in order, without repeats."""
    if not azure_endpoint():
        return [openai_model()]
    names = [_env('AZURE_OPENAI_DEPLOYMENT')]
    names += [n.strip() for n in _env('AZURE_OPENAI_FALLBACKS').split(',')]
    names += DEFAULT_DEPLOYMENTS
    out = []
    for n in names:
        if n and n not in out:
            out.append(n)
    return out


def active_deployment() -> str:
    return _active


def _openai_request(body: bytes, key: str, deployment: str = '') -> urllib.request.Request:
    """Azure OpenAI when AZURE_OPENAI_ENDPOINT is set, otherwise api.openai.com."""
    if azure_endpoint():
        url = (f'{azure_endpoint()}/openai/deployments/{deployment or openai_model()}/chat/completions'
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


def reads_today() -> int:
    today = datetime.now(timezone.utc).strftime('%Y-%m-%d')
    with _lock:
        return _count if today == _day else 0


def take_openai_slot() -> bool:
    """Count one OpenAI call against today's limit. False when it is used up.

    Shared by the expiration-date reader and /produce.
    """
    global _day, _count
    today = datetime.now(timezone.utc).strftime('%Y-%m-%d')
    with _lock:
        if today != _day:
            _day, _count = today, 0
        if _count >= openai_daily_limit():
            return False
        _count += 1
        return True


_take_openai_slot = take_openai_slot   # old name


def _post(deployment: str, payload: dict, key: str, urlopen) -> dict:
    payload = dict(payload, model=deployment)
    req = _openai_request(json.dumps(payload).encode('utf-8'), key, deployment)
    try:
        with urlopen(req, timeout=TIMEOUT) as resp:
            return json.load(resp)
    except urllib.error.HTTPError as e:
        detail = e.read()[:300].decode('utf-8', 'replace')
        raise CloudError(f'OpenAI HTTP {e.code}: {detail}', e.code, detail) from None
    except Exception as e:   # timeout, DNS, no network ...
        raise CloudError(f'OpenAI unreachable: {e}') from None


def _is_not_found(e: CloudError) -> bool:
    return e.code == 404 or 'DeploymentNotFound' in e.detail


def _ran_out_of_tokens(e: CloudError) -> bool:
    """The probe's tiny reply limit was too small for the model the router
    picked. The deployment exists and answered, so it counts as reachable."""
    d = e.detail.lower()
    return e.code == 400 and ('max_tokens' in d or 'output limit' in d)


def chat(payload: dict, urlopen=urllib.request.urlopen):
    """Send a chat request. Returns (reply json, deployment that answered).

    On Azure, a 404 / DeploymentNotFound moves on to the next candidate. The
    first deployment that answers is remembered, so later calls skip the misses.
    """
    global _active
    key = openai_key()
    if not key:
        raise CloudError('OPENAI_API_KEY is not set')
    names = deployment_candidates()
    if _active in names:
        names = [_active] + [n for n in names if n != _active]
    last = None
    for name in names:
        try:
            data = _post(name, payload, key, urlopen)
        except CloudError as e:
            if not _is_not_found(e):
                if e.code:
                    _tried[name] = f'error: HTTP {e.code}'
                raise
            _tried[name] = 'not_found'
            print(f'  [AI] deployment {name!r} not found, trying the next one', flush=True)
            if name == _active:
                _active = ''
            last = e
            continue
        _tried[name] = 'ok'
        if _active != name:
            _active = name
            print(f'  [AI] using deployment {name!r}', flush=True)
        usage = data.get('usage') or {}
        print(f"  [AI] {name} answered (model {data.get('model')}), tokens: "
              f"{usage.get('prompt_tokens')} in / {usage.get('completion_tokens')} out / "
              f"{usage.get('total_tokens')} total", flush=True)
        return data, name
    raise CloudError('No Azure deployment answered (' + ', '.join(names) + '): ' + str(last))


def probe(urlopen=urllib.request.urlopen, force: bool = False) -> dict:
    """One tiny text-only request per candidate. Cached for 10 minutes."""
    global _active
    if (not force and _probe_cache['tried'] is not None
            and _now() - _probe_cache['at'] < PROBE_TTL):
        return _probe_cache['tried']
    key = openai_key()
    result = {}
    for name in deployment_candidates():
        payload = {'max_completion_tokens': 1,
                   'messages': [{'role': 'user', 'content': 'Hi'}]}
        try:
            _post(name, payload, key, urlopen)
            ok = True
        except CloudError as e:
            ok = _ran_out_of_tokens(e)
            if not ok:
                result[name] = 'not_found' if _is_not_found(e) else 'error: ' + str(e)[:120]
        if ok:
            result[name] = 'ok'
            if not _active:
                _active = name
    _tried.update(result)
    _probe_cache.update(at=_now(), tried=result)
    return result


def status(do_probe: bool = False, urlopen=urllib.request.urlopen) -> dict:
    """What /ai/status returns. Never includes the key."""
    configured = bool(openai_key())
    ep = azure_endpoint()
    host = (urlparse(ep).hostname or '') if ep else ('api.openai.com' if configured else '')
    tried = dict(_tried)
    if do_probe and configured:
        tried = probe(urlopen)
    return {
        'configured': configured,
        'endpoint_host': host,
        'active_deployment': _active or None,
        'tried': tried,
        'reads_today': reads_today(),
        'daily_limit': openai_daily_limit(),
    }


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
    if not openai_key():
        raise RuntimeError('OPENAI_API_KEY is not set')
    if not take_openai_slot():
        raise RuntimeError(f'OpenAI daily limit reached ({openai_daily_limit()} photos)')
    payload = {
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
    }
    data, _name = chat(payload, urlopen)
    try:
        answer = (data['choices'][0]['message']['content'] or '').strip()
        answer = answer.strip('`').strip()   # some models wrap the answer in a code block
    except (KeyError, IndexError, TypeError):
        raise RuntimeError(f'OpenAI: unexpected reply {str(data)[:200]}') from None
    return '' if answer.upper().startswith('NONE') else answer


# ---- Google Vision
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


# ---- used by app.py
def is_configured() -> bool:
    return bool(openai_key() or api_key())


def read_text(img, urlopen=urllib.request.urlopen) -> str:
    """Text to search for the date: OpenAI first, then Google Vision."""
    errors = []
    if openai_key():
        try:
            text = read_text_openai(img, urlopen)
            print(f'  [PHOTO] OpenAI ({active_deployment() or openai_model()}): {text!r}')
            if text or not api_key():
                return text
        except RuntimeError as e:
            print(f'  [PHOTO] {e}')
            errors.append(str(e))
    if api_key():
        return read_text_vision(img, urlopen)
    raise RuntimeError('; '.join(errors) or
                       'GOOGLE_VISION_API_KEY / AZURE_OPENAI_API_KEY / OPENAI_API_KEY is not set')
