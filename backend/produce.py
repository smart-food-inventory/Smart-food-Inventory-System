"""POST /produce: look at a photo of fruit, vegetables or herbs.

The photo is shrunk to 512 px and sent to the same Azure deployment the date
reader uses (see cloud_ocr.py), with detail "low" so each photo costs about
85 image tokens. The model gives the name, how ripe it looks and storage tips.
When the name matches a USDA FoodKeeper produce entry, the fridge days come
from USDA instead of the model (foodkeeper_produce.json).

Without Azure, Google Vision names the item instead and the condition comes
from its colors (produce_vision.py). Azure errors also fall back to Vision.

Same photo twice = same answer from a small in-memory cache, no new API call.
Nothing is written to disk.
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import threading
import urllib.request
from collections import OrderedDict

import cv2
import numpy as np

import cloud_ocr
import produce_vision

MAX_SIDE = 512
JPEG_QUALITY = 80
MAX_OUTPUT_TOKENS = 350
CACHE_SIZE = 200

CATEGORIES = ('fruit', 'vegetable', 'herb', 'other')
CONDITIONS = ('fresh', 'ripe', 'overripe', 'spoiling', 'unknown')
PLACES = ('counter', 'fridge', 'pantry', 'freezer')

PROMPT = (
    'You look at one photo of a fruit, vegetable or herb for a home food-tracking app. '
    'Answer with a single JSON object and nothing else, with exactly these keys: '
    '"name" (common name, Title Case, e.g. "Banana"), '
    '"category" ("fruit", "vegetable", "herb", "other", or "none" if the photo does not show fresh produce), '
    '"condition" ("fresh", "ripe", "overripe", "spoiling" or "unknown"), '
    '"condition_note" (one short sentence about what you see: color, spots, mold, wilting), '
    '"confidence" (number 0 to 1), '
    '"where" (best place to keep it: "counter", "fridge", "pantry" or "freezer"), '
    '"tips" (2 to 4 short storage tips), '
    '"shelf_life_days" (object with integer days or null for "counter", "fridge", "freezer"), '
    '"use_within_days" (integer, days left for this item given how it looks now). '
    'Describe only what is visible. Mold, slime or a rotten smell means "spoiling". '
    'If it is not produce, use category "none" and name "None".'
)

_lock = threading.Lock()
_cache: OrderedDict = OrderedDict()


# ---- FoodKeeper
_FK_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'foodkeeper_produce.json')
_GENERIC = {'fruit', 'fruits', 'green', 'greens', 'whole', 'fresh', 'cut', 'egg', 'oil', 'soy',
            'protein', 'root', 'white', 'red', 'yellow', 'pickle', 'salad', 'baby', 'bagged'}
_entries = None


def _singular(w: str) -> str:
    if w.endswith('ies') and len(w) > 4:
        return w[:-3] + 'y'
    if w.endswith(('oes', 'ches', 'shes', 'xes')):
        return w[:-2]
    if w.endswith('s') and not w.endswith('ss') and len(w) > 3:
        return w[:-1]
    return w


def _words(text: str) -> list:
    return [_singular(w) for w in re.split(r'[^a-z]+', text.lower()) if len(w) > 1]


def _load_entries() -> list:
    """Each entry: (name-terms, keyword-terms, row). Terms are word tuples."""
    global _entries
    if _entries is None:
        with open(_FK_PATH, encoding='utf-8') as f:
            rows = json.load(f)['rows']
        _entries = []
        for row in rows:
            name_terms = {tuple(_words(p)) for p in re.split(r',| and ', row[0]) if _words(p)}
            kw_terms = {tuple(_words(p)) for p in row[3].split(',') if _words(p)}
            kw_terms -= name_terms
            drop = lambda ts: {t for t in ts if not (len(t) == 1 and t[0] in _GENERIC)}
            _entries.append((drop(name_terms), drop(kw_terms), row))
    return _entries


def _contains(words: list, term: tuple) -> bool:
    n = len(term)
    return any(tuple(words[i:i + n]) == term for i in range(len(words) - n + 1))


def foodkeeper_match(name: str):
    """USDA produce row for a food name, or None. Longest matching term wins."""
    words = _words(name)
    if not words:
        return None
    best, best_score = None, (0, 0, 0)
    for name_terms, kw_terms, row in _load_entries():
        for is_name, terms in ((1, name_terms), (0, kw_terms)):
            for t in terms:
                if _contains(words, t):
                    # Prefer longer terms, then a match on the entry's name,
                    # then entries without a subtitle (the plain version).
                    score = (len(t), is_name, 0 if row[1] else 1)
                    if score > best_score:
                        best, best_score = row, score
    return best


def _int_or_none(v):
    try:
        if v is None or isinstance(v, bool):
            return None
        n = int(round(float(v)))
    except (TypeError, ValueError):
        return None
    return n if 0 <= n <= 3650 else None


# ---- photo
def prepare_photo(raw: bytes):
    """(jpeg bytes at 512 px, base64) or None when raw is not a readable image."""
    img = cv2.imdecode(np.frombuffer(raw, np.uint8), cv2.IMREAD_COLOR)
    if img is None:
        return None
    h, w = img.shape[:2]
    scale = MAX_SIDE / max(h, w)
    if scale < 1:
        img = cv2.resize(img, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA)
    ok, jpg = cv2.imencode('.jpg', img, [cv2.IMWRITE_JPEG_QUALITY, JPEG_QUALITY])
    if not ok:
        return None
    return jpg.tobytes()


def _fail(error: str, message: str) -> dict:
    return {'ok': False, 'error': error, 'message': message}


def parse_json(text: str):
    """The model's JSON, even when it wrapped it in a code block or added words."""
    text = (text or '').strip()
    text = re.sub(r'^```(?:json)?|```$', '', text, flags=re.M).strip()
    try:
        obj = json.loads(text)
    except ValueError:
        a, b = text.find('{'), text.rfind('}')
        if a < 0 or b <= a:
            return None
        try:
            obj = json.loads(text[a:b + 1])
        except ValueError:
            return None
    return obj if isinstance(obj, dict) else None


def _ask(jpg: bytes, urlopen):
    import base64
    payload = {
        'temperature': 0,
        'max_completion_tokens': MAX_OUTPUT_TOKENS,
        'response_format': {'type': 'json_object'},
        'messages': [{'role': 'user', 'content': [
            {'type': 'text', 'text': PROMPT},
            {'type': 'image_url', 'image_url': {
                'url': 'data:image/jpeg;base64,' + base64.b64encode(jpg).decode('ascii'),
                'detail': 'low'}},
        ]}],
    }
    try:
        return cloud_ocr.chat(payload, urlopen)
    except cloud_ocr.CloudError as e:
        if e.code == 400 and 'response_format' in e.detail:
            print('  [PRODUCE] deployment rejected response_format, retrying without it', flush=True)
            payload.pop('response_format')
            return cloud_ocr.chat(payload, urlopen)
        raise


def _build(obj: dict, deployment: str) -> dict:
    name = str(obj.get('name') or '').strip()
    category = str(obj.get('category') or '').strip().lower()
    if not name or name.lower() == 'none' or category not in CATEGORIES:
        return _fail('not_produce', "That doesn't look like fruit, vegetables or herbs. "
                                    'Try a closer photo of the item.')
    try:
        confidence = max(0.0, min(1.0, float(obj.get('confidence'))))
    except (TypeError, ValueError):
        confidence = 0.5
    if confidence < 0.25:
        return _fail('unclear', 'The photo is too unclear to tell what this is. '
                                'Try better light and get closer.')
    condition = str(obj.get('condition') or '').lower()
    if condition not in CONDITIONS:
        condition = 'unknown'
    where = str(obj.get('where') or '').lower()
    if where not in PLACES:
        where = 'fridge'
    tips = obj.get('tips')
    tips = [str(t).strip() for t in tips if str(t).strip()][:4] if isinstance(tips, list) else []
    raw_life = obj.get('shelf_life_days') if isinstance(obj.get('shelf_life_days'), dict) else {}
    life = {k: _int_or_none(raw_life.get(k)) for k in ('counter', 'fridge', 'freezer')}
    use_within = _int_or_none(obj.get('use_within_days'))

    source = 'vision'
    row = foodkeeper_match(name)
    if row is not None:
        life['fridge'] = row[5]    # USDA max fridge days (FoodKeeper has no counter/freezer here)
        source = 'usda+vision'
    limit = life['counter' if where == 'pantry' else where]
    if use_within is not None and limit is not None:
        use_within = min(use_within, limit)

    return {
        'ok': True,
        'name': name.title() if name.islower() else name,
        'category': category,
        'condition': condition,
        'condition_note': str(obj.get('condition_note') or '').strip(),
        'confidence': round(confidence, 2),
        'storage': {'where': where, 'tips': tips},
        'shelf_life_days': life,
        'use_within_days': use_within,
        'source': source,
        'model': deployment,
        'cached': False,
    }


def identify(raw: bytes, urlopen=urllib.request.urlopen) -> dict:
    """Full /produce answer (a dict that is always JSON-ready)."""
    jpg = prepare_photo(raw)
    if jpg is None:
        return _fail('unclear', 'Could not read that photo. Try taking it again.')
    key = hashlib.sha256(jpg).hexdigest()
    with _lock:
        hit = _cache.get(key)
        if hit is not None:
            _cache.move_to_end(key)
            print('  [PRODUCE] cache hit', flush=True)
            return dict(hit, cached=True)

    if not cloud_ocr.openai_key():
        if cloud_ocr.vision_key():
            return _remember(key, produce_vision.identify(jpg, urlopen))
        return _fail('unavailable', 'Produce check is not set up on this server.')
    if not cloud_ocr.take_openai_slot():
        if cloud_ocr.vision_key():
            return _remember(key, produce_vision.identify(jpg, urlopen))
        return _fail('limit', 'Daily photo limit reached. Try again tomorrow.')
    try:
        data, deployment = _ask(jpg, urlopen)
    except cloud_ocr.CloudError as e:
        print(f'  [PRODUCE] {e}', flush=True)
        if cloud_ocr.vision_key():
            return _remember(key, produce_vision.identify(jpg, urlopen))
        return _fail('unavailable', 'The photo reader is not available right now. Try again soon.')
    try:
        content = data['choices'][0]['message']['content']
    except (KeyError, IndexError, TypeError):
        content = ''
    obj = parse_json(content)
    if obj is None:
        return _fail('unclear', 'Could not tell what this is. Try another photo.')
    result = _build(obj, deployment)
    print(f"  [PRODUCE] {result.get('name') or result.get('error')} "
          f"({result.get('source', '-')}, {deployment})", flush=True)
    return _remember(key, result)


def _remember(key: str, result: dict) -> dict:
    """Keep good answers so the same photo again costs nothing."""
    if result.get('ok'):
        print(f"  [PRODUCE] {result['name']} {result['condition']} ({result['model']})", flush=True)
        with _lock:
            _cache[key] = result
            while len(_cache) > CACHE_SIZE:
                _cache.popitem(last=False)
    return result
