"""Tests for the Google Vision produce check (urllib mocked, no network)."""
import io
import json
import urllib.error

import cv2
import numpy as np
import pytest

import cloud_ocr
import produce
import produce_vision as pv


class FakeResponse(io.BytesIO):
    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False


class Vision:
    """Fake Google Vision that answers every request with `res`."""

    def __init__(self, res):
        self.res = res
        self.calls = []

    def __call__(self, req, timeout=None):
        self.calls.append(json.loads(req.data))
        return FakeResponse(json.dumps({'responses': [self.res]}).encode())


def labels(*pairs):
    return [{'description': d, 'score': s} for d, s in pairs]


def obj(name, score=0.9, box=(0.1, 0.1, 0.9, 0.9)):
    x0, y0, x1, y1 = box
    return {'name': name, 'score': score, 'boundingPoly': {'normalizedVertices': [
        {'x': x0, 'y': y0}, {'x': x1, 'y': y0}, {'x': x1, 'y': y1}, {'x': x0, 'y': y1}]}}


def hsv_photo(h, s, v, spots=0.0, spot_hsv=(12, 200, 80), size=400):
    """A colored square on a white background, with `spots` share of it in spot_hsv."""
    img = np.full((size, size, 3), (0, 0, 255), np.uint8)   # white in HSV
    a, b = size // 10, size - size // 10
    img[a:b, a:b] = (h, s, v)
    if spots:
        rows = int((b - a) * spots)
        img[a:a + rows, a:b] = spot_hsv
    bgr = cv2.cvtColor(img, cv2.COLOR_HSV2BGR)
    return cv2.imencode('.jpg', bgr, [cv2.IMWRITE_JPEG_QUALITY, 95])[1].tobytes()


YELLOW = (27, 200, 230)
GREEN = (50, 200, 160)
RED = (2, 210, 180)

BANANA = {'localizedObjectAnnotations': [obj('Banana')],
          'labelAnnotations': labels(('Fruit', 0.95), ('Banana', 0.93), ('Natural foods', 0.9))}


@pytest.fixture(autouse=True)
def vision_only(monkeypatch):
    for k in ('AZURE_OPENAI_ENDPOINT', 'AZURE_OPENAI_API_KEY', 'OPENAI_API_KEY',
              'VISION_DAILY_LIMIT'):
        monkeypatch.delenv(k, raising=False)
    monkeypatch.setenv('GOOGLE_VISION_API_KEY', 'vision-key')
    cloud_ocr._vision_day, cloud_ocr._vision_count = '', 0
    produce._cache.clear()


def test_yellow_banana_is_ripe_with_usda_days():
    srv = Vision(BANANA)
    r = produce.identify(hsv_photo(*YELLOW), srv)
    assert r['ok'] and r['name'] == 'Banana' and r['category'] == 'fruit'
    assert r['condition'] == 'ripe'
    assert r['shelf_life_days']['fridge'] == 3 and r['use_within_days'] == 3
    assert r['state'] == 'whole' and 'fridge' in r['usda_spots']
    assert r['use_within']['whole']['fridge'] == 3 and r['ranges']['cut']['counter'] is None
    assert r['source'] == 'usda+vision' and r['model'] == 'google-vision'
    feats = {f['type'] for f in srv.calls[0]['requests'][0]['features']}
    assert feats == {'LABEL_DETECTION', 'OBJECT_LOCALIZATION'}


def test_green_banana_not_ripe_yet_on_counter():
    r = produce.identify(hsv_photo(*GREEN), Vision(BANANA))
    assert r['condition'] == 'fresh' and 'not ripe' in r['condition_note']
    assert r['storage']['where'] == 'counter'


def test_brown_spots_overripe():
    r = produce.identify(hsv_photo(*YELLOW, spots=0.25), Vision(BANANA))
    assert r['condition'] == 'overripe' and r['use_within_days'] <= 2


def test_mostly_brown_or_black_spoiling():
    r = produce.identify(hsv_photo(*YELLOW, spots=0.6, spot_hsv=(0, 0, 20)), Vision(BANANA))
    assert r['condition'] == 'spoiling' and r['use_within_days'] == 0
    assert 'mold' in r['storage']['tips'][0]


def test_vegetable_is_fresh_and_in_fridge():
    res = {'labelAnnotations': labels(('Vegetable', 0.97), ('Broccoli', 0.94))}
    r = produce.identify(hsv_photo(*GREEN), Vision(res))
    assert r['name'] == 'Broccoli' and r['category'] == 'vegetable'
    assert r['condition'] == 'fresh' and r['storage']['where'] == 'fridge'


def test_red_apple_from_label():
    res = {'labelAnnotations': labels(('Food', 0.98), ('Fruit', 0.96), ('Apple', 0.9),
                                      ('Red', 0.8))}
    r = produce.identify(hsv_photo(*RED), Vision(res))
    assert r['name'] == 'Apple' and r['condition'] == 'ripe'
    assert r['shelf_life_days']['fridge'] == 42


def test_naturally_dark_item_is_unknown():
    res = {'localizedObjectAnnotations': [obj('Potato')]}
    r = produce.identify(hsv_photo(15, 150, 110), Vision(res))
    assert r['condition'] == 'unknown' and r['storage']['where'] == 'pantry'


def test_generic_labels_only_is_unclear():
    res = {'labelAnnotations': labels(('Fruit', 0.95), ('Natural foods', 0.9))}
    r = produce.identify(hsv_photo(*YELLOW), Vision(res))
    assert r == {'ok': False, 'error': 'unclear', 'message': r['message']}


def test_not_produce():
    res = {'labelAnnotations': labels(('Bottle', 0.95), ('Drink', 0.9))}
    assert produce.identify(hsv_photo(*RED), Vision(res))['error'] == 'not_produce'


def test_low_score_names_ignored():
    res = {'labelAnnotations': labels(('Banana', 0.3), ('Bottle', 0.9))}
    assert produce.identify(hsv_photo(*YELLOW), Vision(res))['error'] == 'not_produce'


def test_same_photo_twice_uses_cache():
    srv = Vision(BANANA)
    photo = hsv_photo(*YELLOW)
    produce.identify(photo, srv)
    again = produce.identify(photo, srv)
    assert again['cached'] is True and len(srv.calls) == 1


def test_daily_limit_shared_with_dates(monkeypatch):
    monkeypatch.setenv('VISION_DAILY_LIMIT', '1')
    srv = Vision(BANANA)
    assert produce.identify(hsv_photo(*YELLOW), srv)['ok']
    assert produce.identify(hsv_photo(*GREEN), srv)['error'] == 'limit'


def test_vision_error_is_unavailable():
    r = produce.identify(hsv_photo(*YELLOW), Vision({'error': {'message': 'denied'}}))
    assert r['error'] == 'unavailable'


def test_no_keys_at_all(monkeypatch):
    monkeypatch.delenv('GOOGLE_VISION_API_KEY')
    assert produce.identify(hsv_photo(*YELLOW), Vision(BANANA))['error'] == 'unavailable'


def test_azure_failure_falls_back_to_vision(monkeypatch):
    monkeypatch.setenv('AZURE_OPENAI_ENDPOINT', 'https://prof.openai.azure.com/')
    monkeypatch.setenv('AZURE_OPENAI_API_KEY', 'bad')
    cloud_ocr._active = ''
    cloud_ocr._day, cloud_ocr._count = '', 0
    vision = Vision(BANANA)

    def route(req, timeout=None):
        if 'azure' in req.full_url:
            raise urllib.error.HTTPError(req.full_url, 401, 'no', {}, io.BytesIO(b'{}'))
        return vision(req, timeout)
    r = produce.identify(hsv_photo(*YELLOW), route)
    assert r['ok'] and r['model'] == 'google-vision'


def test_status_names_produce_reader(monkeypatch):
    assert cloud_ocr.status()['produce_reader'] == 'google_vision'
    monkeypatch.delenv('GOOGLE_VISION_API_KEY')
    assert cloud_ocr.status()['produce_reader'] is None
