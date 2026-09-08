#!/usr/bin/env bash
# Runs the Smart Fridge Flutter app in a browser.
# Works in a fresh GitHub Codespace: installs the Flutter SDK if missing.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PORT="${1:-3000}"

if ! command -v flutter >/dev/null 2>&1; then
  if [ ! -d "$HOME/flutter" ]; then
    echo "==> Flutter SDK not found. Installing (takes a few minutes)..."
    git clone https://github.com/flutter/flutter.git -b stable --depth 1 "$HOME/flutter"
    grep -q 'flutter/bin' "$HOME/.bashrc" 2>/dev/null || \
      echo 'export PATH="$HOME/flutter/bin:$PATH"' >> "$HOME/.bashrc"
  fi
  export PATH="$HOME/flutter/bin:$PATH"
fi

echo "==> $(flutter --version | head -1)"

if [ ! -f "$REPO_ROOT/app/lib/firebase_options.dart" ]; then
  echo "ERROR: app/lib/firebase_options.dart is missing. The app cannot start." >&2
  exit 1
fi

if command -v lsof >/dev/null 2>&1; then
  lsof -ti:"$PORT" | xargs -r kill -9 2>/dev/null || true
fi

cd "$REPO_ROOT/app"
flutter pub get
echo "==> Starting on port $PORT. Open the forwarded URL from the PORTS tab."
exec flutter run -d web-server --web-hostname 0.0.0.0 --web-port "$PORT"
