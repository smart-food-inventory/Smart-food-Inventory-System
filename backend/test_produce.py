"""Tests for the Azure deployment fallback, /ai/status and /produce (urllib mocked)."""
import io
import json
import urllib.error

import cv2
import numpy as np
import pytest

import cloud_ocr
import produce

IMG = np.full((40, 80, 3), 255, np.uint8)


def photo_bytes(shade=200, size=(900, 600)):
    img = np.full((size[1], size[0], 3), shade, np.uint8)
    return cv2.imencode('.jpg', img)[1].tobytes()


class FakeResponse(io.BytesIO):
    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False


def http_error(code, body='{"error":{"code":"DeploymentNotFound"}}'):
    return urllib.error.HTTPError('http://x', code, 'err', {}, io.BytesIO(body.encode()))


def reply(obj, model='gpt-4.1-mini-2025-04-14'):
    content = obj if isinstance(obj, str) else json.dumps(obj)
    return {'model': model, 'choices': [{'message': {'content': content}}],
            'usage': {'prompt_tokens': 100, 'completion_tokens': 50, 'total_tokens': 150}}


BANANA = {'name': 'banana', 'category': 'fruit', 'condition': 'ripe',
          'condition_note': 'Yellow with a few brown spots.', 'confidence': 0.86,
          'where': 'counter', 'tips': ['Keep it away from other fruit.', 'Peel before freezing.'],
          'shelf_life_days': {'counter': 3, 'fridge': 7, 'freezer': 90}, 'use_within_days': 9}


class Server:
    """Fake Azure: `good` is the set of deployments that exist."""

    def __init__(self, good, answer=None, reject_format=False):
        self.good = set(good)
        self.answer = answer if answer is not None else reply(BANANA)
        self.reject_format = reject_format
        self.calls = []   # (deployment, body)

    def __call__(self, req, timeout=None):
        name = req.full_url.split('/deployments/')[1].split('/')[0]
        body = json.loads(req.data)
        self.calls.append((name, body))
        if name not in self.good:
            raise http_error(404)
        if self.reject_format and 'response_format' in body:
            raise http_error(400, '{"error":{"message":"response_format is not supported"}}')
        return FakeResponse(json.dumps(self.answer).encode())

    def names(self):
        return [c[0] for c in self.calls]


@pytest.fixture(autouse=True)
def clean(monkeypatch):
    for k in ('AZURE_OPENAI_DEPLOYMENT', 'AZURE_OPENAI_FALLBACKS', 'OPENAI_API_KEY',
              'OPENAI_MODEL', 'OPENAI_DAILY_LIMIT'):
        monkeypatch.delenv(k, raising=False)
    monkeypatch.setenv('AZURE_OPENAI_ENDPOINT', 'https://prof-res.openai.azure.com/')
    monkeypatch.setenv('AZURE_OPENAI_API_KEY', 'super-secret-key')
    cloud_ocr._active = ''
    cloud_ocr._tried.clear()
    cloud_ocr._probe_cache.update(at=0.0, tried=None)
    cloud_ocr._day, cloud_ocr._count = '', 0
    produce._cache.clear()


# ---- fallback
def test_candidates_order_and_dedupe(monkeypatch):
    monkeypatch.setenv('AZURE_OPENAI_DEPLOYMENT', 'gpt-4o-mini')
    monkeypatch.setenv('AZURE_OPENAI_FALLBACKS', 'my-one, gpt-4.1-mini ,')
    assert cloud_ocr.deployment_candidates() == [
        'gpt-4o-mini', 'my-one', 'gpt-4.1-mini', 'model-router']


def test_default_candidates():
    assert cloud_ocr.deployment_candidates() == ['gpt-4.1-mini', 'gpt-4o-mini', 'model-router']


def test_falls_back_on_404_and_remembers(monkeypatch):
    monkeypatch.setenv('AZURE_OPENAI_DEPLOYMENT', 'gpt-4.1-mini')
    srv = Server(good={'model-router'})
    assert cloud_ocr.read_text_openai(IMG, urlopen=srv) == '{"name": "banana", "category": "fruit", ' \
        '"condition": "ripe", "condition_note": "Yellow with a few brown spots.", "confidence": 0.86, ' \
        '"where": "counter", "tips": ["Keep it away from other fruit.", "Peel before freezing."], ' \
        '"shelf_life_days": {"counter": 3, "fridge": 7, "freezer": 90}, "use_within_days": 9}'
    assert srv.names() == ['gpt-4.1-mini', 'gpt-4o-mini', 'model-router']
    assert cloud_ocr.active_deployment() == 'model-router'
    srv.calls.clear()
    cloud_ocr.read_text_openai(IMG, urlopen=srv)
    assert srv.names() == ['model-router']   # straight to the one that works


def test_active_deployment_that_disappears_is_retried_from_list():
    srv = Server(good={'gpt-4o-mini'})
    cloud_ocr.chat({'messages': []}, srv)
    assert cloud_ocr.active_deployment() == 'gpt-4o-mini'
    srv.good = {'model-router'}
    srv.calls.clear()
    _data, name = cloud_ocr.chat({'messages': []}, srv)
    assert name == 'model-router'
    assert srv.names()[0] == 'gpt-4o-mini'


def test_all_missing_raises():
    with pytest.raises(RuntimeError, match='No Azure deployment answered'):
        cloud_ocr.chat({'messages': []}, Server(good=set()))


def test_auth_error_does_not_try_others():
    def denied(req, timeout=None):
        raise http_error(401, '{"error":"bad key"}')
    with pytest.raises(cloud_ocr.CloudError) as e:
        cloud_ocr.chat({'messages': []}, denied)
    assert e.value.code == 401


def test_slot_shared_with_limit(monkeypatch):
    monkeypatch.setenv('OPENAI_DAILY_LIMIT', '1')
    srv = Server(good={'gpt-4.1-mini'})
    cloud_ocr.read_text_openai(IMG, urlopen=srv)
    with pytest.raises(RuntimeError, match='daily limit'):
        cloud_ocr.read_text_openai(IMG, urlopen=srv)
    assert produce.identify(photo_bytes(), srv)['error'] == 'limit'


# ---- /ai/status
@pytest.fixture
def client():
    import app as server
    return server.app.test_client()


def test_status_hides_key(client):
    r = client.get('/ai/status')
    body = r.get_data(as_text=True)
    assert 'super-secret-key' not in body
    data = r.get_json()
    assert data['configured'] is True
    assert data['endpoint_host'] == 'prof-res.openai.azure.com'
    assert data['active_deployment'] is None
    assert data['daily_limit'] == 100 and data['reads_today'] == 0


def test_status_not_configured(monkeypatch, client):
    monkeypatch.delenv('AZURE_OPENAI_API_KEY')
    monkeypatch.delenv('AZURE_OPENAI_ENDPOINT')
    data = client.get('/ai/status').get_json()
    assert data['configured'] is False


def test_probe_reports_each_deployment_and_caches(monkeypatch):
    srv = Server(good={'gpt-4o-mini'})
    first = cloud_ocr.status(True, srv)
    assert first['tried'] == {'gpt-4.1-mini': 'not_found', 'gpt-4o-mini': 'ok', 'model-router': 'not_found'}
    assert first['active_deployment'] == 'gpt-4o-mini'
    assert all(c[1]['max_completion_tokens'] == 1 and isinstance(c[1]['messages'][0]['content'], str)
               for c in srv.calls)
    n = len(srv.calls)
    cloud_ocr.status(True, srv)
    assert len(srv.calls) == n   # cached
    clock = [cloud_ocr._now() + 601]
    monkeypatch.setattr(cloud_ocr, '_now', lambda: clock[0])
    cloud_ocr.status(True, srv)
    assert len(srv.calls) == n + 3


def test_probe_counts_a_model_router_token_limit_as_ok(monkeypatch):
    # model-router can pick a model that needs more than the probe's 1 token
    # and answers 400; the deployment is there, so it is reachable.
    def router(req, timeout=None):
        name = req.full_url.split('/deployments/')[1].split('/')[0]
        if name != 'model-router-team':
            raise http_error(404)
        raise http_error(400, '{"error":{"message":"Could not finish the message because '
                              'max_tokens or model output limit was reached."}}')
    monkeypatch.setenv('AZURE_OPENAI_DEPLOYMENT', 'model-router-team')
    data = cloud_ocr.status(True, router)
    assert data['tried']['model-router-team'] == 'ok'
    assert data['active_deployment'] == 'model-router-team'


def test_probe_still_reports_other_400s():
    def bad(req, timeout=None):
        raise http_error(400, '{"error":{"message":"Invalid api-version"}}')
    data = cloud_ocr.status(True, bad)
    assert data['tried']['gpt-4.1-mini'].startswith('error: OpenAI HTTP 400')
    assert data['active_deployment'] is None


def test_probe_flag_reaches_status(monkeypatch, client):
    seen = []
    monkeypatch.setattr(cloud_ocr, 'status', lambda do_probe=False, **kw: seen.append(do_probe) or {})
    client.get('/ai/status')
    client.get('/ai/status?probe=1')
    assert seen == [False, True]


# ---- /produce
def test_produce_happy_path():
    srv = Server(good={'gpt-4.1-mini'})
    out = produce.identify(photo_bytes(), srv)
    assert out['ok'] is True
    assert out['name'] == 'Banana' and out['category'] == 'fruit'
    assert out['model'] == 'gpt-4.1-mini' and out['cached'] is False
    assert out['source'] == 'usda+vision'
    assert out['storage']['where'] == 'counter'
    body = srv.calls[0][1]
    assert body['temperature'] == 0
    assert body['response_format'] == {'type': 'json_object'}
    assert body['max_completion_tokens'] <= 400
    img = body['messages'][0]['content'][1]['image_url']
    assert img['detail'] == 'high'
    import base64
    jpg = base64.b64decode(img['url'].split(',', 1)[1])
    h, w = cv2.imdecode(np.frombuffer(jpg, np.uint8), cv2.IMREAD_COLOR).shape[:2]
    assert max(h, w) == 512


def test_produce_cache_hit_makes_no_call():
    srv = Server(good={'gpt-4.1-mini'})
    raw = photo_bytes()
    produce.identify(raw, srv)
    again = produce.identify(raw, srv)
    assert again['cached'] is True and again['ok'] is True
    assert len(srv.calls) == 1
    assert cloud_ocr.reads_today() == 1


def test_cache_is_bounded(monkeypatch):
    monkeypatch.setattr(produce, 'CACHE_SIZE', 2)
    srv = Server(good={'gpt-4.1-mini'})
    for shade in (10, 100, 200):
        produce.identify(photo_bytes(shade), srv)
    assert len(produce._cache) == 2


def test_not_produce():
    srv = Server(good={'gpt-4.1-mini'}, answer=reply({'name': 'None', 'category': 'none', 'confidence': 0.9}))
    out = produce.identify(photo_bytes(), srv)
    assert out['ok'] is False and out['error'] == 'not_produce' and out['message']


def test_unclear_when_low_confidence_or_bad_json():
    low = Server(good={'gpt-4.1-mini'}, answer=reply(dict(BANANA, confidence=0.1)))
    assert produce.identify(photo_bytes(1), low)['error'] == 'unclear'
    junk = Server(good={'gpt-4.1-mini'}, answer=reply('sorry, no idea'))
    assert produce.identify(photo_bytes(2), junk)['error'] == 'unclear'


def test_unreadable_photo():
    assert produce.identify(b'not an image', Server(good=set()))['error'] == 'unclear'


def test_limit(monkeypatch):
    monkeypatch.setenv('OPENAI_DAILY_LIMIT', '0')
    srv = Server(good={'gpt-4.1-mini'})
    out = produce.identify(photo_bytes(), srv)
    assert out['ok'] is False and out['error'] == 'limit'
    assert srv.calls == []


def test_unavailable_when_no_deployment_or_no_key(monkeypatch):
    assert produce.identify(photo_bytes(), Server(good=set()))['error'] == 'unavailable'
    monkeypatch.delenv('AZURE_OPENAI_API_KEY')
    assert produce.identify(photo_bytes(5), Server(good=set()))['error'] == 'unavailable'


def test_retries_without_response_format():
    text = 'Here you go:\n```json\n' + json.dumps(BANANA) + '\n```'
    srv = Server(good={'gpt-4.1-mini'}, answer=reply(text), reject_format=True)
    out = produce.identify(photo_bytes(), srv)
    assert out['ok'] is True and out['name'] == 'Banana'
    assert len(srv.calls) == 2
    assert 'response_format' in srv.calls[0][1] and 'response_format' not in srv.calls[1][1]


def test_photo_detail_can_be_lowered(monkeypatch):
    monkeypatch.setenv('PRODUCE_DETAIL', 'low')
    srv = Server(good={'gpt-4.1-mini'})
    produce.identify(photo_bytes(), srv)
    assert srv.calls[0][1]['messages'][0]['content'][1]['image_url']['detail'] == 'low'
    monkeypatch.setenv('PRODUCE_DETAIL', 'nonsense')
    assert produce.photo_detail() == 'high'


def scan(**answer):
    produce._cache.clear()      # the same test photo every time
    obj = dict(BANANA, **answer)
    return produce.identify(photo_bytes(), Server(good={'gpt-4.1-mini'}, answer=reply(obj)))


def test_foodkeeper_overrides_the_model():
    # Model guessed 10 days in the fridge; USDA says strawberries keep 2-3.
    out = scan(name='Strawberries', where='fridge', use_within_days=10,
               shelf_life_days={'counter': 1, 'fridge': 7, 'freezer': 240})
    assert out['source'] == 'usda+vision'
    assert out['shelf_life_days'] == {'counter': 1, 'fridge': 3, 'freezer': 360}
    assert out['use_within_days'] == 2           # ripe: middle of 2-3
    assert out['usda_spots'] == ['fridge', 'freezer']


def test_the_model_saying_three_days_no_longer_sticks():
    out = scan(name='Carrots', category='vegetable', condition='fresh', where='fridge',
               use_within_days=3, shelf_life_days={'counter': 3, 'fridge': 3, 'freezer': None})
    assert out['use_within_days'] == 21          # USDA: 2-3 weeks, fresh gets the full time
    out = scan(name='Pineapple', condition='fresh', where='fridge', use_within_days=3)
    assert out['use_within_days'] == 7           # USDA: 5-7 days


def test_ripe_fruit_that_ripens_first_keeps_the_full_usda_time():
    out = scan(name='Pineapple', condition='ripe', where='fridge', use_within_days=3)
    assert out['ripen_first'] is True
    assert out['use_within']['whole'] == {'counter': 2, 'fridge': 7, 'freezer': 360}


def test_unripe_fruit_on_the_counter_gets_time_to_ripen():
    out = scan(name='Pineapple', condition='fresh', where='counter', use_within_days=5)
    assert out['use_within_days'] == 5           # 2 days once ripe + ripening time
    out = scan(name='Pineapple', condition='fresh', where='counter', use_within_days=40)
    assert out['use_within_days'] == 9           # never more than a week past USDA


@pytest.mark.parametrize('condition,days', [
    ('fresh', 42), ('ripe', 35), ('unknown', 35), ('overripe', 2), ('spoiling', 0),
])
def test_condition_moves_the_days(condition, days):
    out = scan(name='Apples', condition=condition, where='fridge', use_within_days=99)
    assert out['use_within']['whole']['fridge'] == days


def test_cut_produce_goes_in_the_fridge_for_a_few_days():
    out = scan(name='Pineapple', condition='fresh', where='fridge', state='cut')
    assert out['state'] == 'cut'
    assert out['ranges']['cut'] == {'counter': None, 'fridge': [1, 3], 'freezer': [300, 360]}
    assert out['use_within']['cut'] == {'counter': None, 'fridge': 3, 'freezer': 360}
    assert out['use_within_days'] == 3
    # Whole stays available so the app can switch back without a new scan.
    assert out['use_within']['whole']['fridge'] == 7


def test_cut_never_outlasts_whole():
    out = scan(name='Raspberries', condition='fresh', where='fridge', state='cut')
    whole, cut = out['ranges']['whole']['fridge'], out['ranges']['cut']['fridge']
    assert cut[1] <= whole[1] and cut[0] <= whole[0]


def test_unknown_state_means_whole():
    assert scan(state='sliced?')['state'] == 'whole'


def test_usda_gap_uses_the_model_for_that_place_only():
    # USDA has no counter time for bananas (only "until ripe").
    out = scan(name='Banana', condition='ripe', where='counter', use_within_days=4,
               shelf_life_days={'counter': 5, 'fridge': 9, 'freezer': 90})
    assert out['usda_spots'] == ['fridge', 'freezer']
    assert out['use_within']['whole']['counter'] == 4
    assert out['use_within']['whole']['fridge'] == 3     # USDA, not the model's 9


def test_no_foodkeeper_match_keeps_vision_numbers():
    odd = dict(BANANA, name='Zzyzx Fruit', where='fridge', use_within_days=5)
    out = produce.identify(photo_bytes(), Server(good={'gpt-4.1-mini'}, answer=reply(odd)))
    assert out['source'] == 'vision'
    assert out['shelf_life_days']['fridge'] == 7
    assert out['use_within_days'] == 5
    assert out['usda_spots'] == []


@pytest.mark.parametrize('name,fridge', [
    ('Banana', 3), ('Red Bell Pepper', 14), ('Baby Spinach', 7), ('Cherry Tomatoes', 5),
    ('Cherries', 3), ('Pear', 5), ('Potato', 14), ('Green Beans', 5), ('Fresh Basil', 10),
])
def test_foodkeeper_names(name, fridge):
    row = produce.foodkeeper_match(name)
    assert row is not None and row[5] == fridge, (name, row)


def test_foodkeeper_no_match():
    assert produce.foodkeeper_match('Chocolate Cake') is None


# ---- HTTP route
def test_produce_route(monkeypatch, client):
    srv = Server(good={'gpt-4.1-mini'})
    real = produce.identify
    monkeypatch.setattr(produce, 'identify', lambda raw: real(raw, srv))
    r = client.post('/produce', data={'image': (io.BytesIO(photo_bytes()), 'a.jpg')},
                    content_type='multipart/form-data')
    assert r.status_code == 200 and r.get_json()['ok'] is True
    r = client.post('/produce', data=photo_bytes(7), content_type='image/jpeg')
    assert r.get_json()['ok'] is True
    assert client.post('/produce').status_code == 400
