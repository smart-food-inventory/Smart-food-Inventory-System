"""Run the OCR server and the Flutter web app together, for testing in a Codespace.

    cd app && flutter build web --dart-define=OCR_URL=/ocr && cd ..
    python3 backend/dev_server.py

Then open the forwarded port 5000 (Ports tab). The app and /ocr share one
address, so the port can stay private. On the laptop with the ESP32, keep
running app.py as before.
"""
import os

os.environ.setdefault('SHOW_DEBUG_WINDOW', '0')   # no screen in a Codespace

from flask import send_from_directory  # noqa: E402

import app as server  # noqa: E402

WEB = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', 'app', 'build', 'web'))


@server.app.route('/', defaults={'path': 'index.html'})
@server.app.route('/<path:path>')
def web_app(path):
    """Serve the built Flutter web app; unknown paths fall back to index.html."""
    if not os.path.isfile(os.path.join(WEB, path)):
        path = 'index.html'
    return send_from_directory(WEB, path)


if __name__ == '__main__':
    print(f'Serving app from {WEB}')
    server.app.run(host='0.0.0.0', port=5000, debug=False)
