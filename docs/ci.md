# CI

Config: `.github/workflows/ci.yml`. It runs on every push to `main` and `dev`
and on every pull request. A normal run takes about 2 minutes (the firmware
job can take a bit longer the first time because it downloads the ESP32 core).

New pushes to a PR cancel the older run of that PR. Runs on `main` are never
cancelled, so every merged commit gets its own result.

## Jobs

**Flutter app** - `flutter pub get`, `dart format` check, `flutter analyze`,
`flutter test --coverage`. Coverage is uploaded as an artifact.
- Format fails: run `dart format lib test` in `app/` and commit.
- Analyze fails: fix the warnings it prints (infos do not fail the job).
- Test fails: run the failing test locally, the log names the file.

**OCR backend (Python)** - installs tesseract and the requirements (Python
3.11, same as `backend/Dockerfile`), runs `ruff` (advisory only, never fails),
then `pytest -q`, then checks that `app.py` imports.
- Tests fail: reproduce locally with the commands below.
- Import fails: usually a missing package in `requirements.txt`.

**Firmware compile (Arduino)** - compiles the four sketches in `firmware/` for
the ESP32-S3 (`esp32:esp32:esp32s3`) with arduino-cli. Board options follow the
comments in the sketches: OPI PSRAM for the terminal and the screens, Huge APP
partition for the screens, PSRAM off for the sensor node. `secrets.h` is
gitignored, so the job copies `secrets.example.h` to `secrets.h` before
compiling.
- This job is `continue-on-error`: a red cross does not block a merge. The
  ESP32 core is pinned to 3.3.0. The runner installs the latest Arducam_Mega
  (3.0.0), which has `return SPI.begin();` inside a void function, so
  main_terminal is compiled with `-fpermissive` to let that through as a
  warning. The Arduino IDE on our PCs builds it without this. Library versions
  are not pinned, so it may break when one of them updates, and it has not run
  on a clean runner long enough to trust yet. Once it has been green for a while, remove
  `continue-on-error: true`.
- If it fails, open the log of the sketch that failed. Compare with the
  Arduino IDE: a missing library goes in the `libraries:` list of the matrix, a
  new `#include "something.h"` file must be committed.
- Libraries it installs: Arducam_Mega, Adafruit BME680 Library, LovyanGFX,
  ArduinoJson. If you add an `#include <...>` for a new library, add it there.

**Secret scan** - fails if any of these is tracked by git:
- a `secrets.h` file (`secrets.example.h` is fine)
- a `*serviceAccount*.json` or `*-firebase-adminsdk-*.json` file
- a private key block, `private_key_id`, a service account `client_email`
- something that looks like an OpenAI key (`sk-` plus 20+ characters) or an
  `AZURE_OPENAI_API_KEY=` with a value

Firebase client API keys (`AIza...`) are not flagged on purpose: they ship in
every mobile app and are protected by the database rules.
If it fails: remove the secret from the repo, then rotate the key. Deleting
the file in a new commit is not enough because it stays in git history.

## Running the same checks locally

```
# Flutter app
cd app
flutter pub get
dart format --output=none --set-exit-if-changed lib test
flutter analyze --no-fatal-infos
flutter test --coverage

# Backend
cd backend
pip install -r requirements.txt pytest ruff
ruff check .
python -m pytest -q

# Firmware: open the sketch in the Arduino IDE with the board settings from
# the top of the .ino file, or use arduino-cli with the same FQBN as the job.
```
