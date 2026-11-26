"""Produce check with Google Cloud Vision, used when no Azure model is set up.

Google Vision names what is in the photo (label detection and object
localization). The name is matched to a USDA FoodKeeper produce entry, which
gives the category and the fridge days. Vision does not judge ripeness, so the
condition comes from the colors of the item itself, measured here with OpenCV:
how much of it is brown or very dark (bruises, spots, rot) and how much is
still green (unripe bananas, tomatoes, mangoes ...).

That color rule is a rough guide, not a safety check. Items that are dark or
brown by nature (avocados, potatoes, plums ...) get "unknown" instead of a
guess.
"""
from __future__ import annotations

import base64
import json
import urllib.error
import urllib.request

import cv2
import numpy as np

import cloud_ocr

MIN_SCORE = 0.5      # Vision confidence needed to use a name
MIN_PIXELS = 0.05    # share of the crop that must look like the item, not background

# Vision labels that say "this is produce" without saying which kind.
PRODUCE_WORDS = {'fruit', 'vegetable', 'produce', 'natural foods', 'leaf vegetable',
                 'root vegetable', 'citrus', 'berry', 'herb', 'superfood', 'whole food',
                 'local food', 'seedless fruit', 'accessory fruit', 'plant', 'food'}

# Brown, purple or black by nature: spots can't be told apart from the skin.
NATURALLY_DARK = {'avocado', 'eggplant', 'blueberry', 'blackberry', 'boysenberry', 'currant',
                  'grape', 'plum', 'cherry', 'date', 'coconut', 'kiwi', 'potato', 'onion',
                  'garlic', 'ginger', 'taro', 'yuca', 'cassava', 'mushroom', 'tamarind',
                  'beet', 'rutabaga', 'cranberry', 'pomegranate', 'turnip', 'radish'}

# Ripen from green on the counter.
RIPEN_FROM_GREEN = {'banana', 'plantain', 'mango', 'papaya', 'peach', 'nectarine', 'pear',
                    'tomato', 'apricot', 'guava'}

KEEP_IN_PANTRY = {'potato', 'onion', 'garlic', 'pumpkin', 'winter', 'yuca', 'cassava', 'taro'}


def _words(text: str) -> set:
    import produce
    return set(produce._words(text))


def ask_vision(jpg: bytes, urlopen=urllib.request.urlopen) -> dict:
    """Google Vision's labels and objects for one photo (the raw response)."""
    key = cloud_ocr.vision_key()
    body = json.dumps({'requests': [{
        'image': {'content': base64.b64encode(jpg).decode('ascii')},
        'features': [{'type': 'OBJECT_LOCALIZATION', 'maxResults': 10},
                     {'type': 'LABEL_DETECTION', 'maxResults': 15}],
    }]}).encode('utf-8')
    req = urllib.request.Request(f'{cloud_ocr.VISION_URL}?key={key}', data=body,
                                 headers={'Content-Type': 'application/json'})
    try:
        with urlopen(req, timeout=cloud_ocr.TIMEOUT) as resp:
            data = json.load(resp)
    except urllib.error.HTTPError as e:
        detail = e.read()[:300].decode('utf-8', 'replace')
        raise RuntimeError(f'Vision HTTP {e.code}: {detail}') from None
    except Exception as e:   # timeout, DNS, no network ...
        raise RuntimeError(f'Vision unreachable: {e}') from None
    try:
        res = data['responses'][0]
    except (KeyError, IndexError, TypeError):
        raise RuntimeError(f'Vision: unexpected reply {str(data)[:200]}') from None
    if 'error' in res:
        raise RuntimeError('Vision error: ' + str(res['error'].get('message', res['error'])))
    return res


def pick_name(res: dict):
    """(name, score, USDA row, box or None) for the best produce match, or None.

    Objects come first because they also give a box around the item; then
    labels, highest score first."""
    import produce
    candidates = []
    for o in res.get('localizedObjectAnnotations') or []:
        verts = (o.get('boundingPoly') or {}).get('normalizedVertices') or []
        candidates.append((o.get('name', ''), float(o.get('score', 0)), verts))
    labels = sorted(res.get('labelAnnotations') or [], key=lambda l: -float(l.get('score', 0)))
    for l in labels:
        candidates.append((l.get('description', ''), float(l.get('score', 0)), None))
    for name, score, verts in candidates:
        if score < MIN_SCORE or name.strip().lower() in PRODUCE_WORDS:
            continue
        row = produce.foodkeeper_match(name)
        if row is not None:
            return name.strip(), score, row, verts or None
    return None


def looks_like_produce(res: dict) -> bool:
    names = [l.get('description', '') for l in res.get('labelAnnotations') or []]
    names += [o.get('name', '') for o in res.get('localizedObjectAnnotations') or []]
    return any(n.strip().lower() in PRODUCE_WORDS - {'food', 'plant'} for n in names)


def crop(img, verts):
    """The item's box when Vision gave one, else the middle 70% of the photo."""
    h, w = img.shape[:2]
    if verts:
        xs = [float(v.get('x', 0)) for v in verts]
        ys = [float(v.get('y', 0)) for v in verts]
        x0, x1 = int(max(0, min(xs)) * w), int(min(1, max(xs)) * w)
        y0, y1 = int(max(0, min(ys)) * h), int(min(1, max(ys)) * h)
        if x1 - x0 > 8 and y1 - y0 > 8:
            return img[y0:y1, x0:x1]
    return img[int(h * .15):int(h * .85), int(w * .15):int(w * .85)]


def color_shares(img) -> dict:
    """Shares of the item that are brown, very dark and green.

    Background is left out: grey or white (low color, bright) pixels, like a
    plate, the fridge shelf or a counter."""
    hsv = cv2.cvtColor(img, cv2.COLOR_BGR2HSV)
    hue, sat, val = hsv[..., 0].astype(int), hsv[..., 1].astype(int), hsv[..., 2].astype(int)
    item = ~(((sat < 40) & (val > 150)) | (val > 250))
    n = int(item.sum())
    total = hue.size or 1
    if n < total * MIN_PIXELS:
        return {'item': n / total, 'brown': 0.0, 'dark': 0.0, 'green': 0.0}
    dark = item & (val < 45)
    brown = item & ~dark & (hue >= 5) & (hue <= 22) & (sat > 60) & (val < 130)
    green = item & ~dark & (hue >= 33) & (hue <= 85) & (sat > 60)
    return {'item': n / total, 'brown': brown.sum() / n, 'dark': dark.sum() / n,
            'green': green.sum() / n}


def judge(words: set, category: str, shares: dict):
    """(condition, note) from the colors."""
    if shares['item'] < MIN_PIXELS:
        return 'unknown', "Couldn't see enough of the item to judge it."
    if words & NATURALLY_DARK:
        return 'unknown', ("Its natural color hides spots in a photo. "
                           'Check for soft spots, mold or a bad smell.')
    spots = shares['brown'] + shares['dark']
    pct = int(round(spots * 100))
    if spots > 0.35:
        return 'spoiling', f'About {pct}% of it looks brown or dark. Check for mold or mushy spots.'
    if spots > 0.15:
        return 'overripe', f'About {pct}% of it looks brown or dark. Use it soon.'
    if words & RIPEN_FROM_GREEN and shares['green'] > 0.35:
        return 'fresh', 'Still mostly green, so it is not ripe yet.'
    if category == 'fruit':
        return 'ripe', 'Good color with few brown or dark spots.'
    return 'fresh', 'Good color with few brown or dark spots.'


def _where(words: set, condition: str, ripen_first: bool = False) -> str:
    if words & KEEP_IN_PANTRY:
        return 'pantry'
    if (ripen_first or words & RIPEN_FROM_GREEN) and condition == 'fresh':
        return 'counter'
    return 'fridge'


TIPS = {
    'counter': ['Leave it on the counter until it is ripe, then move it to the fridge.',
                'Keep it away from other fruit if you want it to ripen slower.'],
    'pantry': ['Keep it somewhere cool, dry and dark.', "Don't wash it until you use it."],
    'fridge': ["Keep it in the crisper drawer.", "Wash it right before eating, not before storing."],
}


def build(res: dict, img) -> dict:
    """The /produce answer from a Vision response and the (512 px) photo."""
    import produce
    pick = pick_name(res)
    if pick is None:
        if looks_like_produce(res):
            return produce._fail('unclear', "It looks like produce, but I couldn't tell which "
                                            'kind. Try a closer photo of one item.')
        return produce._fail('not_produce', "That doesn't look like fruit, vegetables or herbs. "
                                            'Try a closer photo of the item.')
    name, score, row, verts = pick
    words = _words(name) | _words(row[0])
    group = row[2].lower()
    category = 'herb' if row[0] == 'Herbs' else 'fruit' if 'fruit' in group else 'vegetable'
    shares = color_shares(crop(img, verts))
    if not verts:
        # No box around the item: a dark counter or shelf would read as rot,
        # so only brown counts.
        shares['dark'] = 0.0
    condition, note = judge(words, category, shares)
    plan = produce.plan_days(row, condition, {}, None, 'fridge')
    where = _where(words, condition, plan['ripen_first'])
    spot = 'counter' if where == 'pantry' else where
    use_within = plan['use_within']['whole'].get(spot)
    if use_within is None:
        use_within = plan['use_within']['whole'].get('fridge')
    tips = list(TIPS[where])
    if condition in ('overripe', 'spoiling'):
        tips.insert(0, 'Cut off soft or brown parts; throw it out if you see mold.')
    return {
        'ok': True,
        'name': name.title() if name.islower() else name,
        'category': category,
        'condition': condition,
        'condition_note': note,
        'confidence': round(max(0.0, min(1.0, score)), 2),
        'storage': {'where': where, 'tips': tips[:4]},
        'state': 'whole',
        'shelf_life_days': {k: (r[1] if r else None) for k, r in plan['ranges']['whole'].items()},
        'use_within_days': use_within,
        'use_within': plan['use_within'],
        'ranges': plan['ranges'],
        'ripen_first': plan['ripen_first'],
        'usda_spots': plan['usda_spots'],
        'source': 'usda+vision',
        'model': 'google-vision',
        'cached': False,
    }


def identify(jpg: bytes, urlopen=urllib.request.urlopen) -> dict:
    import produce
    if not cloud_ocr.take_vision_slot():
        return produce._fail('limit', 'Daily photo limit reached. Try again tomorrow.')
    try:
        res = ask_vision(jpg, urlopen)
    except RuntimeError as e:
        print(f'  [PRODUCE] {e}', flush=True)
        return produce._fail('unavailable', 'The photo reader is not available right now. '
                                            'Try again soon.')
    img = cv2.imdecode(np.frombuffer(jpg, np.uint8), cv2.IMREAD_COLOR)
    return build(res, img)
