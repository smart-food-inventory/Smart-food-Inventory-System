"""Tests for the date reader in cloud_ocr with Azure mocked out (no key or network needed)."""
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


def fake_azure(answer):
    """Azure chat completions that always answers `answer`."""
    def _open(req, timeout):
        assert '/openai/deployments/' in req.full_url
        assert req.headers.get('Api-key') == 'test-key'
        body = json.loads(req.data)
        assert body['messages'][0]['content'][1]['type'] == 'image_url'
        reply = {'model': 'gpt-4.1-mini', 'choices': [{'message': {'content': answer}}],
                 'usage': {'prompt_tokens': 10, 'completion_tokens': 5, 'total_tokens': 15}}
        return FakeResponse(json.dumps(reply).encode())
    return _open


@pytest.fixture(autouse=True)
def azure(monkeypatch):
    for k in ('AZURE_OPENAI_DEPLOYMENT', 'AZURE_OPENAI_FALLBACKS', 'OPENAI_API_KEY',
              'OPENAI_DAILY_LIMIT'):
        monkeypatch.delenv(k, raising=False)
    monkeypatch.setenv('AZURE_OPENAI_ENDPOINT', 'https://class.openai.azure.com/')
    monkeypatch.setenv('AZURE_OPENAI_API_KEY', 'test-key')
    cloud_ocr._active = ''
    cloud_ocr._tried.clear()
    cloud_ocr._day, cloud_ocr._count = '', 0


def test_reads_the_date_line():
    assert cloud_ocr.read_text(IMG, urlopen=fake_azure('EXP 2026-10-20')) == 'EXP 2026-10-20'


def test_none_is_empty_string():
    assert cloud_ocr.read_text(IMG, urlopen=fake_azure('NONE')) == ''


def test_missing_key_raises(monkeypatch):
    monkeypatch.delenv('AZURE_OPENAI_API_KEY', raising=False)
    monkeypatch.delenv('AZURE_OPENAI_ENDPOINT', raising=False)
    assert not cloud_ocr.is_configured()
    with pytest.raises(RuntimeError, match='not set'):
        cloud_ocr.read_text(IMG)


def test_google_vision_key_is_ignored(monkeypatch):
    monkeypatch.delenv('AZURE_OPENAI_API_KEY', raising=False)
    monkeypatch.delenv('AZURE_OPENAI_ENDPOINT', raising=False)
    monkeypatch.setenv('GOOGLE_VISION_API_KEY', 'old-key')
    assert not cloud_ocr.is_configured()


def test_network_failure_raises():
    def boom(req, timeout):
        raise urllib.error.URLError('no route')
    with pytest.raises(RuntimeError, match='unreachable'):
        cloud_ocr.read_text(IMG, urlopen=boom)
