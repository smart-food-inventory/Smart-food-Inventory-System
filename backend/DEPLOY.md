# Hosting the OCR server

Until now the OCR server only ran on one laptop (`172.20.10.2:5000`), so the
phone and the ESP32 had to be on that one Wi-Fi network, and the web app could
not call it (a browser blocks plain `http://` calls from an `https://` page).
Hosting it gives it one HTTPS address that works from any network.

## Deploy on Render (free)

1. Sign in at render.com with GitHub and give it access to this repo.
2. **New → Blueprint**, pick this repo. Render reads `render.yaml` and builds
   `backend/Dockerfile`.
3. When it asks for environment variables:
   - `GOOGLE_VISION_API_KEY`: the Vision key you already use (optional, but
     it reads shiny and dot-matrix labels much better than Tesseract).
   - `OCR_TOKEN`: any long random string (optional). If set, the app and the
     ESP32 must send the same value.
4. When it is live, open `https://<your-service>.onrender.com/health`. It
   should say `"Server is running"`.

The free plan sleeps after 15 minutes without requests. The first scan after
that takes about a minute while it wakes up. Open `/health` a minute before a
demo.

The same Dockerfile runs on Google Cloud Run or Railway if you prefer those.

## Point the app at it

```bash
cd app
flutter build web --dart-define=OCR_URL=https://<your-service>.onrender.com/ocr \
                  --dart-define=OCR_TOKEN=<same token, or leave this out>
flutter build apk  --dart-define=OCR_URL=https://<your-service>.onrender.com/ocr \
                  --dart-define=OCR_TOKEN=<same token, or leave this out>
```

## Point the ESP32 at it

In `firmware/main_terminal/secrets.h`:

```c
#define SECRET_OCR_URL "https://<your-service>.onrender.com/ocr"
#define SECRET_OCR_TOKEN ""   // or the same OCR_TOKEN
```

## Run it locally (laptop with the ESP32, as before)

```bash
cd backend
python app.py
```

Without `ESP32_URL=none`, a request with no photo still pulls frames from the
ESP32's `/capture` like before.
