// Copy this file to secrets.h (same folder) and fill in your real values.
// secrets.h is listed in .gitignore so it never gets pushed to GitHub.
#pragma once

#define SECRET_WIFI_SSID      "YOUR_WIFI_SSID"
#define SECRET_WIFI_PASSWORD  "YOUR_WIFI_PASSWORD"

// Firebase Realtime Database (no trailing slash)
#define SECRET_FB_DB_URL      "https://YOUR-PROJECT-default-rtdb.firebaseio.com"
#define SECRET_FB_API_KEY     "YOUR_FIREBASE_WEB_API_KEY"
// Email/password user created in Firebase Auth for the device
#define SECRET_FB_DEV_EMAIL   "YOUR_DEVICE_ACCOUNT_EMAIL"
#define SECRET_FB_DEV_PASS    "YOUR_DEVICE_ACCOUNT_PASSWORD"
// OCR server that reads expiration dates (backend/app.py, see backend/DEPLOY.md)
#define SECRET_OCR_URL "https://YOUR-OCR-SERVER/ocr"
#define SECRET_OCR_TOKEN ""  // same as OCR_TOKEN on the server; "" if not set
