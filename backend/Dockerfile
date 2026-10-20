# OCR server (app.py) for an HTTPS host such as Render, Railway or Cloud Run.
# Build from the backend folder:  docker build -t fridge-ocr backend
FROM python:3.11-slim

RUN apt-get update \
 && apt-get install -y --no-install-recommends tesseract-ocr libgl1 libglib2.0-0 \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /srv
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt gunicorn

COPY . .

# No screen on a server, and no ESP32 on its network: the phone app and the
# ESP32 send the photo themselves.
ENV SHOW_DEBUG_WINDOW=0 \
    ESP32_URL=none \
    PORT=8080

# One worker keeps memory low; threads let a slow OCR request not block /health.
CMD gunicorn --bind 0.0.0.0:${PORT} --workers 1 --threads 4 --timeout 120 app:app
