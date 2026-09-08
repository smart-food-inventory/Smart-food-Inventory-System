# 06 — Test Plan

## Strategy

Test where the logic actually lives. The valuable tests here are the date parser (pure function, huge input space) and the firmware state machine (pure function, fully enumerable). Everything else gets light coverage.

| Level | Scope | Tool | Runs |
|---|---|---|---|
| Unit — cloud | `parseExpiry`, `productLookup`, status classification | Jest (or pytest) | Every PR, CI |
| Unit — firmware | Transition function, UART framing, queue ring buffer | Unity / CTest on host | Every PR, CI |
| Unit — app | Models, date formatting, status → badge mapping | `flutter test` | Every PR, CI |
| Widget — app | Inventory list, item detail, manual-entry form | `flutter test` | Every PR, CI |
| Integration — cloud | Functions + Firestore + rules | Firebase emulator suite | Every PR, CI |
| Integration — app | App against emulator with seeded data | `integration_test` | Nightly / manual |
| Hardware-in-the-loop | Real device, real scanner, real camera | Manual checklist | Weekly + before each milestone |
| End-to-end | Scan a physical product, see it in the app | Manual, scripted | Before each milestone |
| Acceptance | Demo script, run start to finish | Manual, timed | Twice before demo day |

Coverage target: 80% on `functions/src/parsing/` and the firmware state machine. Do not chase a global percentage — it rewards testing getters.

## The golden corpus

The single highest-value artifact your team will build. Start collecting in week 1, before any parser exists.

```
corpus/
  labeled/
    0001.jpg
    0001.json     { "expiry": "2027-03-14", "precision": "DAY", "format": "DD MMM YYYY",
                    "surface": "curved-foil", "print": "dot-matrix", "notes": "MFG also present" }
    ...
  index.csv       one row per image, for quick stats
```

Target 100 images minimum, spread across: printing methods (inkjet, dot-matrix, embossed, laser), surfaces (flat carton, curved can, crinkled foil, plastic film), lighting conditions, formats from the DT-2 table, and at least 15 images that contain both MFG and EXP dates. Include roughly 10 deliberately unreadable images — the correct answer for those is "reject," and a parser that never rejects anything is broken.

Split 70/30 into tuning and holdout. **Do not look at the holdout set while tuning thresholds.** Report NFR-02 numbers on the holdout only. This is the difference between "we measured our accuracy" and "we tuned until the number looked good," and a good grader will ask which one you did.

Metrics reported per build:

```
precision = accepted-and-correct / accepted
recall    = accepted-and-correct / images-with-a-readable-date
rejection accuracy = correctly-rejected / should-be-rejected
```

## Representative test cases

IDs are referenced by `07-traceability.md`.

### Unit — date parsing

| ID | Input | Expected |
|---|---|---|
| TC-U-01 | `"EXP 14 MAR 2027"`, conf 0.95 | Accept, `2027-03-14`, `CONFIRMED` (DT-2 R1) |
| TC-U-02 | `"14 MAR 2027"`, conf 0.95, no keyword | Accept, `NEEDS_CONFIRMATION` (R2) |
| TC-U-03 | `"EXP 14 MAR 2027"`, conf 0.55 | Accept, `NEEDS_CONFIRMATION` (R3) |
| TC-U-04 | `"EXP 14 MAR 2099"` | Reject, reason `IMPLAUSIBLE_FUTURE` (R5) |
| TC-U-05 | `"MFG 14 MAR 2027"` | Reject as expiry, store `manufactureDate` (R6) |
| TC-U-06 | `"LOT 7073B"` | Reject, reason `NO_FORMAT_MATCH` (R7) |
| TC-U-07 | `"MFG 01/2026  EXP 01/2027"` | Returns `2027-01-31`, `precision: MONTH` |
| TC-U-08 | `"03/04/2027"`, locale `en-US` | `2027-03-04`, `NEEDS_CONFIRMATION` (ambiguous) |
| TC-U-09 | `"25/04/2027"`, locale `en-US` | `2027-04-25` — day > 12 forces DD/MM |
| TC-U-10 | `""` (no OCR text) | Reject, reason `NO_TEXT` |
| TC-U-11 | Two valid candidates, one keyworded | Keyworded one wins regardless of recency |
| TC-U-12 | Full holdout corpus | precision ≥ 0.90, recall ≥ 0.70 (NFR-02) |

### Unit — status classification (DT-3 boundaries)

| ID | `d` | Expected |
|---|---|---|
| TC-U-20a | −1 | `EXPIRED` |
| TC-U-20b | 0 | `URGENT` |
| TC-U-20c | 2 | `URGENT` |
| TC-U-20d | 3 | `SOON` |
| TC-U-20e | 7 | `SOON` |
| TC-U-20f | 8 | `FRESH` |
| TC-U-21 | `consumed = true`, `d = −5` | `CONSUMED`, no notification |

### Unit — firmware

| ID | Scenario | Expected |
|---|---|---|
| TC-U-30 | Each of the 20 rows in the transition table | Correct target state and action |
| TC-U-31 | `SCAN_EN` for all 16 truth-table rows | Matches `S · C · W · T` |
| TC-U-32 | UART frame with bad checksum | Discarded, stays in `BARCODE_WAIT` until timeout |
| TC-U-33 | Enqueue 21 scans with `QUEUE_MAX` 20 | Oldest dropped, newest retained (DT-4 A6) |
| TC-U-34 | Power loss simulation with 5 queued scans | All 5 survive in NVS after restart |

### Integration

| ID | Scenario | Expected |
|---|---|---|
| TC-I-01 | `ingestScan` with GTIN + image, mocked OCR | Item created per DT-1 R1 |
| TC-I-02 | `ingestScan` with unknown GTIN | Item created, `needsProduct: true` (R3/R4) |
| TC-I-03 | `ingestScan` with no image part | Item created, `needsDate: true` (R2) |
| TC-I-04 | OCR service returns 5xx | Item still created, no date, error logged |
| TC-I-05 | User A reads household B's items | Permission denied (FR-13, NFR-04) |
| TC-I-06 | Client attempts write to `products/` | Permission denied |
| TC-I-07 | Same GTIN scanned twice | Second lookup served from cache, no external call |

### End-to-end and hardware-in-the-loop

| ID | Scenario | Expected |
|---|---|---|
| TC-E-01 | Scan a cereal box (clear flat date) | Item appears with correct date, `CONFIRMED` |
| TC-E-02 | Scan a curved can (embossed date) | Item appears; date either correct or `NEEDS_CONFIRMATION` — never silently wrong |
| TC-E-03 | 20 consecutive scans, timed | 95th percentile ≤ 8 s (NFR-01) |
| TC-E-04 | Scan an item with no barcode | Manual-entry prompt appears (DT-1 R5/R6) |
| TC-E-05 | Pull the router mid-session, restore after 2 min | Device queues, then drains without reset (FR-11, NFR-05) |
| TC-E-06 | App cold start on demo device | Inventory visible ≤ 3 s (NFR-06) |
| TC-E-07 | Set an item to expire tomorrow, wait for notify hour | Notification fires (FR-10) |
| TC-E-08 | Correct a wrong parsed date in the app | Persists, `expirySource: USER`, survives restart |

## HIL checklist

Run before every milestone. Paste the filled copy into the milestone issue.

```
[ ] Device boots to green within 30 s from cold
[ ] Scanner reads all 10 reference barcodes
[ ] Camera produces a sharp image at the fixture distance
[ ] 10 reference products scan end to end
[ ] Offline queue drains after reconnect
[ ] Battery/supply holds through a 30-scan session
[ ] Serial log has no repeated errors or watchdog resets
[ ] App shows every scanned item with correct status color
```

## Demo-day rehearsal

Run the full acceptance script twice on the real demo network, not the lab network. Campus Wi-Fi with a captive portal has broken more senior project demos than any bug. Have a phone hotspot configured as a fallback, and record a backup video of a successful run.
