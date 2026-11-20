# 05 — Data Model and Contract

**This file is the integration contract between the three subsystems.** Changing it requires approval from both team leads (enforced by `CODEOWNERS`). If you need a field, open a PR against this file first, then implement.

## Current app storage

The app stores data in Firebase **Realtime Database** (not Firestore). A household is named after the account that created it (its `householdId` is that person's uid), so someone who never shares keeps their data exactly where it always was:

```
users/{householdId}/fridge_items/{itemId}
  name: string
  fullness: string     // "🌕 Full" | "🌔 3/4" | "🌓 1/2" | "🌒 1/4" | "🌑 Empty"
  expiration: string   // "YYYY-MM-DD", or "" when it still needs a date
  type: string         // "barcode" | "produce" | "leftovers"
  barcode: string      // "" when the item was not scanned

users/{householdId}/shopping_cart/{itemId}
  name: string

users/{householdId}/devices/{deviceId}
  linkedAt: number     // fridge screens linked to this household

users/{householdId}/profile/name   // the creator's display name
users/{householdId}/invite         // the household's current invite code
users/{householdId}/members/{uid}  // everyone else who shares it (#5, #20)
  code: string         // the invite code they joined with
  name: string
  joinedAt: number

memberships/{uid}: string          // householdId this person has joined
invites/{code}                     // 6 characters, no 0/O/1/I/L
  household: string
  expires: number      // ms since epoch, 24 hours after it was made

devices/{deviceId}/owner: string   // householdId the fridge screen shows
```

**Joining:** someone in the household makes a code (`invites/{code}`). The person joining writes `users/{householdId}/members/{their uid}` with that code, which the rules only allow while the code exists, points at that household and hasn't expired. Their own items move into the household, then `memberships/{their uid}` points at it. **Leaving** removes both entries; the items stay with the household. The creator can remove members; a removed member's app notices it can no longer read the household and goes back to its own space.

**Rules** (`database.rules.json`): the creator, the members, and any fridge screen linked to the household can read and write `users/{householdId}`. Nobody else can. Anyone in the household can link or unlink a fridge screen.

There is no shared `fridge_items` at the top level any more (it used to be readable and writable by every signed-in user, #63). Items are only written by the app and by the fridge screen, both under `users/{householdId}/fridge_items`. The main terminal does not write items; it hands the scanned barcode to the fridge screen over UART. The old top-level `status`, `alerts` and `events` read rules are gone too; nothing in the app reads them.

The climate monitor script (`backend/climate_monitor.py`, runs with the Firebase admin key, so the rules do not apply to it) watches one household, set with `FRIDGE_HOUSEHOLD=<householdId>`. It reads that household's `fridge_items` and writes its output under `users/{householdId}/monitor/`:

```
users/{householdId}/monitor/alerts/{key}      // severity, msg, type, since, ts
users/{householdId}/monitor/events/{ts}_{kind}
users/{householdId}/monitor/status            // ts, sensor, door, temp, hum, alerts
```

### Fridge climate (System 2 → System 1 → app)

System 2 (BME688 sensor) sends a reading to System 1 (main terminal) over ESP-NOW every few seconds; the EE team sets that rate. System 1 averages them and makes **one record per 30-minute window** (`AVG_WINDOW_SEC` in `main_terminal.ino`), keeping up to 20 hours of windows while offline. The main terminal does not write to Firebase itself: it sends each finished window to the fridge screen over UART (`CLIMATE:<ts>,<t>,<tx>,<tn>,<h>,<hx>,<p>,<g>,<n>`). The screen is linked to a household, so it saves the record under that household and answers `CLIMATE_OK:<ts>`; the terminal keeps the window and sends it again until that answer comes. The screen deletes windows older than two weeks.

```
users/{householdId}/climate/history/{windowStart}   // seconds since epoch, start of the 30-min window
  ts: number    // same as the key
  t:  number    // average temperature, °C
  tx: number    // highest temperature in the window, °C
  tn: number    // lowest
  h:  number    // average relative humidity, %
  hx: number    // highest humidity
  p:  number    // average pressure, hPa
  g:  number    // average gas resistance, kΩ
  n:  number    // readings averaged
```

Only the household (creator, members) and the fridge screens linked to it can read and write this, because it sits under `users/{householdId}`. The rules also check that each record has `ts`, `t` and `h` and a 10-digit key (#62).

**Legacy path:** firmware from before #62 wrote the same records to the shared `bme/history` (and optionally `bme/latest`), readable by every signed-in user and writable only by the old terminal account. The app reads the household path first and falls back to `bme/history` while the household has no windows, so the demo keeps working until the boards are reflashed. Remove the `bme` rules and the fallback after that. Older records under `bme/history` are one-minute averages; the app handles both.

**App** (`lib/utils/climate.dart`, `widgets/fridge_conditions.dart`): reads the last 60 windows and applies the USDA rule: a fridge should be at 40 °F (4.4 °C) or below, and perishable food held above 40 °F for more than 2 hours should be thrown out. Time above 40 °F is added up over the last 24 hours. Which items are perishable comes from the USDA FoodKeeper fridge storage table (FSIS, public domain), bundled as `app/assets/foodkeeper_fridge.json`.

## Firestore structure

```
households/{householdId}
    name: string
    memberUids: string[]
    locale: string                 // "en-US" | "en-GB" — resolves DD/MM vs MM/DD (DT-2)
    notifyHour: number             // 0-23, local time for FR-10
    createdAt: timestamp

households/{householdId}/items/{itemId}
    gtin: string | null
    name: string | null
    brand: string | null
    category: string | null
    expiryDate: timestamp | null
    expiryPrecision: "DAY" | "MONTH" | null
    expiryStatus: "CONFIRMED" | "NEEDS_CONFIRMATION" | "MANUAL" | "NONE"
    expirySource: "OCR" | "USER" | "NONE"
    manufactureDate: timestamp | null      // DT-2 R6
    quantity: number                       // default 1
    consumed: boolean                      // FR-12
    consumedAt: timestamp | null
    needsProduct: boolean                  // DT-1 A5
    needsDate: boolean                     // DT-1 A6
    imagePath: string | null               // Cloud Storage path
    deviceId: string | null
    createdAt: timestamp
    updatedAt: timestamp

households/{householdId}/items/{itemId}/debug/ocr
    rawText: string
    candidates: [{ text, parsedDate, confidence, rule, accepted, reason }]
    ocrLatencyMs: number

products/{gtin}                    // shared lookup cache, readable by all authed users
    name: string
    brand: string
    category: string
    source: "openfoodfacts" | "manual"
    fetchedAt: timestamp

devices/{deviceId}
    householdId: string
    lastSeenAt: timestamp
    firmwareVersion: string
```

`expiryStatus` values map directly to DT-2 actions: `CONFIRMED` from A1, `NEEDS_CONFIRMATION` from A2, `MANUAL` when a user typed it, `NONE` when there is no date.

The `debug/ocr` subcollection is what lets you compute NFR-02 against real traffic instead of only the corpus. Keep it; strip it before any public demo if you are worried about clutter.

## Device → cloud request

`POST https://<region>-<project>.cloudfunctions.net/ingestScan`

Headers:
```
Authorization: Bearer <device token>
Content-Type: multipart/form-data
```

Parts:

| Part | Type | Required | Notes |
|---|---|---|---|
| `gtin` | text | no | Absent when the barcode did not decode (DT-1 R5/R6) |
| `deviceId` | text | yes | Maps to a household via `devices/{deviceId}` |
| `capturedAt` | text | yes | ISO 8601 UTC, from the SNTP-synced clock |
| `image` | file | no | JPEG, ≤ 512 KB. Absent means barcode-only scan |
| `queued` | text | no | `"true"` when replayed from the offline queue |

Response `200`:
```json
{ "itemId": "abc123", "needsProduct": false, "needsDate": true, "status": "NEEDS_CONFIRMATION" }
```

Response `4xx/5xx`: firmware treats any non-2xx as an upload failure and enters DT-4 R2.

The firmware must not parse the response body beyond checking the status code. Everything the user needs to see arrives through the app.

## Firestore security rules sketch

Satisfies FR-13 and NFR-04. Test these with the rules emulator (TC-I-05), not by clicking around.

```
rules_version = '2';
service cloud.firestore {
  match /databases/{db}/documents {

    function isMember(hid) {
      return request.auth != null
        && request.auth.uid in get(/databases/$(db)/documents/households/$(hid)).data.memberUids;
    }

    match /households/{hid} {
      allow read, update: if isMember(hid);
      allow create: if request.auth != null;

      match /items/{itemId} {
        allow read, write: if isMember(hid);
        match /debug/{doc} {
          allow read: if isMember(hid);
          allow write: if false;      // Cloud Functions only, via Admin SDK
        }
      }
    }

    match /products/{gtin} {
      allow read: if request.auth != null;
      allow write: if false;          // Cloud Functions only
    }

    match /devices/{deviceId} {
      allow read, write: if false;    // Cloud Functions only
    }
  }
}
```

## Versioning

Add `schemaVersion: 1` to every item document from day one. When you change the shape mid-semester — and you will — you can migrate instead of wiping the database the week before the demo.
