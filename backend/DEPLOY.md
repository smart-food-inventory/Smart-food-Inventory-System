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
   - `AZURE_OPENAI_ENDPOINT`, `AZURE_OPENAI_API_KEY`: the professor's Azure
     OpenAI resource (`https://<resource>.openai.azure.com/` and its key).
     This reads the expiration dates and checks produce photos.
   - `AZURE_OPENAI_DEPLOYMENT`: the deployment name to try first, e.g.
     `gpt-4.1-mini`. A deployment is a name chosen in Azure, not the model
     name, and we can't see the professor's list.
   - `AZURE_OPENAI_FALLBACKS` (optional): comma list of other deployment
     names to try next, e.g. `gpt-4o-mini,model-router`.
   - `OPENAI_DAILY_LIMIT` (optional, default 100): max AI calls per day,
     counted together for dates and produce photos.
   - `PRODUCE_DETAIL` (optional, default `high`): how closely the AI looks
     at produce photos. `high` is about 255 image tokens a photo and judges
     ripeness better; `low` is about 85.
   - `OCR_TOKEN`: any long random string (optional). If set, the app and the
     ESP32 must send the same value (`/ocr` and `/produce`).
   - Google Vision was removed; the date reader and /produce only use Azure.
4. When it is live, open `https://<your-service>.onrender.com/health`. It
   should say `"Server is running"`.

### If the AI part seems off

Open `https://<your-service>.onrender.com/ai/status`. It shows which
deployment answered, what was tried (`ok`, `not_found`, `error: ...`), how
many calls were used today and the daily limit. It never shows the key.
Add `?probe=1` to send one tiny text-only request to every candidate
deployment and see which ones exist (cached for 10 minutes, almost free).
If a deployment returns `not_found`, the server just moves to the next name
and remembers the first one that works until it restarts.

`POST /produce` takes a photo of fruit or vegetables (multipart field
`image`, or the raw JPEG) and returns the name, how ripe it looks, whether
it's whole or cut, storage tips and how many days it keeps. The AI only says
what it sees; the days come from the USDA FoodKeeper list
(`foodkeeper_produce.json`, counter, fridge and freezer) when the name
matches, moved toward the short end if it looks ripe or overripe. Cut
produce gets 1-3 days in the fridge. The answer has the days for whole and
cut in each place (`use_within`), so the app can switch without a new scan.
The AI's own guess is only used where USDA has no number. The photo is
shrunk to 512 px first and repeated photos are answered from memory.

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
