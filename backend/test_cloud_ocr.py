"""Tests for cloud_ocr with the Google API mocked out (no key or network needed)."""
import io
import json
import urllib.error

import numpy as np
import pytest

import cloud_ocr

IMG = np.full((40, 80, 3), 255, np.uint8)


class FakeResponse(io.BytesIO):
    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False


def fake_urlopen(payload):
    def _open(req, timeout):
        body = json.loads(req.data)
        assert body['requests'][0]['features'][0]['type'] == 'DOCUMENT_TEXT_DETECTION'
        assert 'key=test-key' in req.full_url
        return FakeResponse(json.dumps(payload).encode())
    return _open


def test_reads_full_text(monkeypatch):
    monkeypatch.setenv('GOOGLE_VISION_API_KEY', 'test-key')
    payload = {'responses': [{'fullTextAnnotation': {'text': 'BEST BY\nOCT 20 2026\n'}}]}
    assert cloud_ocr.read_text(IMG, urlopen=fake_urlopen(payload)) == 'BEST BY\nOCT 20 2026\n'


def test_no_text_is_empty_string(monkeypatch):
    monkeypatch.setenv('GOOGLE_VISION_API_KEY', 'test-key')
    assert cloud_ocr.read_text(IMG, urlopen=fake_urlopen({'responses': [{}]})) == ''


def test_missing_key_raises(monkeypatch):
    monkeypatch.delenv('GOOGLE_VISION_API_KEY', raising=False)
    assert not cloud_ocr.is_configured()
    with pytest.raises(RuntimeError, match='not set'):
        cloud_ocr.read_text(IMG)


def test_api_error_raises(monkeypatch):
    monkeypatch.setenv('GOOGLE_VISION_API_KEY', 'test-key')
    payload = {'responses': [{'error': {'message': 'API key not valid'}}]}
    with pytest.raises(RuntimeError, match='API key not valid'):
        cloud_ocr.read_text(IMG, urlopen=fake_urlopen(payload))


def test_network_failure_raises(monkeypatch):
    monkeypatch.setenv('GOOGLE_VISION_API_KEY', 'test-key')

    def boom(req, timeout):
        raise urllib.error.URLError('no route')
    with pytest.raises(RuntimeError, match='unreachable'):
        cloud_ocr.read_text(IMG, urlopen=boom)
