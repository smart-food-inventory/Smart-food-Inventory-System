"""Tests for the Google Vision date reader in cloud_ocr (no key or network needed)."""
import io
import json
import urllib.error
from datetime import date

import numpy as np
import pytest

import cloud_ocr
import date_parser

IMG = np.full((40, 80, 3), 255, np.uint8)


class FakeResponse(io.BytesIO):
    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False


def fake_vision(response):
    """images:annotate that always answers with `response`."""
    def _open(req, timeout):
        assert req.full_url.startswith('https://vision.googleapis.com/v1/images:annotate')
        assert 'key=test-key' in req.full_url
        body = json.loads(req.data)
        r = body['requests'][0]
        assert r['features'][0]['type'] == 'DOCUMENT_TEXT_DETECTION'
        assert r['image']['content']
        return FakeResponse(json.dumps({'responses': [response]}).encode())
    return _open


def text_reply(text):
    return fake_vision({'fullTextAnnotation': {'text': text}})


@pytest.fixture(autouse=True)
def vision(monkeypatch):
    for k in ('AZURE_OPENAI_ENDPOINT', 'AZURE_OPENAI_API_KEY', 'OPENAI_API_KEY',
              'VISION_DAILY_LIMIT'):
        monkeypatch.delenv(k, raising=False)
    monkeypatch.setenv('GOOGLE_VISION_API_KEY', 'test-key')
    cloud_ocr._vision_day, cloud_ocr._vision_count = '', 0


def test_reads_full_text():
    assert cloud_ocr.read_text(IMG, urlopen=text_reply('BEST BY\nOCT 20 2026\n')) == 'BEST BY\nOCT 20 2026\n'


def test_no_text_is_empty_string():
    assert cloud_ocr.read_text(IMG, urlopen=fake_vision({})) == ''


def test_missing_key_raises(monkeypatch):
    monkeypatch.delenv('GOOGLE_VISION_API_KEY')
    assert not cloud_ocr.is_configured()
    with pytest.raises(RuntimeError, match='not set'):
        cloud_ocr.read_text(IMG)


def test_azure_key_alone_does_not_enable_dates(monkeypatch):
    monkeypatch.delenv('GOOGLE_VISION_API_KEY')
    monkeypatch.setenv('AZURE_OPENAI_ENDPOINT', 'https://class.openai.azure.com/')
    monkeypatch.setenv('AZURE_OPENAI_API_KEY', 'azure-key')
    assert not cloud_ocr.is_configured()


def test_api_error_raises():
    with pytest.raises(RuntimeError, match='billing'):
        cloud_ocr.read_text(IMG, urlopen=fake_vision(
            {'error': {'message': 'This API method requires billing to be enabled'}}))


def test_http_error_raises():
    def denied(req, timeout):
        raise urllib.error.HTTPError(req.full_url, 403, 'Forbidden', {},
                                     io.BytesIO(b'API key not valid'))
    with pytest.raises(RuntimeError, match='HTTP 403'):
        cloud_ocr.read_text(IMG, urlopen=denied)


def test_network_failure_raises():
    def boom(req, timeout):
        raise urllib.error.URLError('no route')
    with pytest.raises(RuntimeError, match='unreachable'):
        cloud_ocr.read_text(IMG, urlopen=boom)


def test_daily_limit(monkeypatch):
    monkeypatch.setenv('VISION_DAILY_LIMIT', '2')
    srv = text_reply('EXP 10/20/26')
    cloud_ocr.read_text(IMG, urlopen=srv)
    cloud_ocr.read_text(IMG, urlopen=srv)
    assert cloud_ocr.vision_reads_today() == 2
    with pytest.raises(RuntimeError, match='daily limit'):
        cloud_ocr.read_text(IMG, urlopen=srv)


def test_status_shows_vision_without_key():
    data = cloud_ocr.status()
    assert data['date_reader'] == 'google_vision'
    assert data['vision_configured'] is True
    assert 'test-key' not in json.dumps(data)


@pytest.mark.parametrize('label, expected', [
    # Full Vision text from busy labels: the expiration date wins over LOT/MFG.
    ('LOT 2611 0423\nPACKED ON 09/02/26\nBEST BY\nNOV 07 2026\nNET WT 8 OZ', '2026-11-07'),
    ('MFG 2026-08-01\nEXP 2027-02-01\nL2614A', '2027-02-01'),
    ('USE BY 12/15/26 12:41 A3', '2026-12-15'),
])
def test_vision_text_gives_expiration(label, expected):
    text = cloud_ocr.read_text(IMG, urlopen=text_reply(label))
    found = date_parser.find_expiration(text, today=date(2026, 12, 1))
    assert found is not None and found.iso == expected
