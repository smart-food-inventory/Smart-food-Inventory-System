# 07 — Traceability Matrix

Every requirement maps to a user story (doc 08), a design element, and at least one test. A requirement with no test is a requirement you cannot claim you met.

Update this table in the same PR that implements a requirement. Reviewers check it.

Status key: ✅ built and merged · 🔶 built, PR open · ◐ partly built · ☐ not started. "Built" means the code is in; the Tests column still says which test proves it. Updated 2026-11-12.

## Functional

| Req | Story | Design | Tests | Status |
|---|---|---|---|---|
| FR-01 | US-01 | 04 `BARCODE_WAIT`, UART framing | TC-U-32, TC-E-01 | ✅ #41, #42 |
| FR-02 | US-01, US-04 | 04 `CAPTURE` | TC-E-01, TC-E-02, HIL | ✅ #41 (device camera) |
| FR-03 | US-03 | 05 device→cloud contract | TC-I-01, TC-E-01 | ✅ #42 (fridge screen signs in, HTTPS) |
| FR-04 | US-05, US-06, US-07 | 02 `productLookup`, 05 `products/` cache | TC-I-02, TC-I-07 | ◐ phone remembers products for 30 days (#54, `product_cache_test.dart`); the fridge screen still looks up every scan |
| FR-05 | US-08 | 02 `ocrExtract`, ADR-001 | TC-I-01, TC-I-04 | ✅ #44, #46, #47, #48 |
| FR-06 | US-08, US-09, US-10 | **DT-2** | TC-U-01…TC-U-12 | ✅ #44 (manufacture-only dates rejected), `backend/test_date_parser.py` |
| FR-07 | US-17 | 05 item schema | TC-I-01, TC-I-03 | ✅ |
| FR-08 | US-12, US-13 | **DT-3**, app inventory list | TC-U-20a–f, TC-E-01 | ✅ #38, `fridge_view_test.dart` |
| FR-09 | US-11, US-14, US-16 | App manual entry form | TC-E-04, TC-E-08 | ✅ #39, #45, #55 (name box when no barcode scans) |
| FR-10 | US-18, US-19, US-20 | **DT-3** notify column | TC-U-21, TC-E-07 | ✅ #51, `reminders_test.dart` |
| FR-11 | US-24, US-25 | **DT-4**, 04 `OFFLINE` | TC-U-33, TC-U-34, TC-E-05 | ✅ #49, `offline_sync_test.dart` |
| FR-12 | US-15 | 05 `consumed` field | TC-U-21 | ✅ #52 (`history/`), `waste_test.dart` |
| FR-13 | US-21, US-22, US-23 | 05 security rules | TC-I-05, TC-I-06 | ✅ #50 (households, invite codes, rules) |
| FR-14 | US-26 | App waste summary | `waste_test.dart` | ✅ #52 |
| FR-15 | US-02 | **DT-1** A7/A8, **DT-4** indications | TC-U-30, HIL | ◐ main terminal LED; 1 s timing not measured |

## Non-functional

| Req | Design | Tests | Status |
|---|---|---|---|
| NFR-01 | 04 timing budget | TC-E-03 | ☐ not measured |
| NFR-02 | **DT-2** thresholds, golden corpus | TC-U-12 (holdout) | ☐ not measured |
| NFR-03 | 02 caching, image TTL | Firebase usage dashboard, weekly check | ☐ |
| NFR-04 | 05 security rules | TC-I-05, TC-I-06 | ◐ #50 rules live; no emulator tests yet |
| NFR-05 | **DT-4**, 04 `OFFLINE` transitions | TC-E-05 | ✅ #49 (fridge screen outbox, reconnect) |
| NFR-06 | App startup path | TC-E-06 | ☐ not measured |
| NFR-07 | `.gitignore`, CI secret-scan job | CI `secrets-scan` | ✅ |

## Gaps to close

- **FR-04 cache:** the phone now remembers products (#54). The fridge screen still asks Open Food Facts on every scan; a shared `products/{barcode}` cache in Firebase would cover it too, but needs a rules change.
- **NFR-04 tests:** the household rules (#50) have no automated tests. Rules unit tests against the Firebase emulator (TC-I-05, TC-I-06) would prove a stranger can't read a household or join with an expired code.
- **Timing (NFR-01, NFR-06, FR-15):** nobody has run the timed checks yet. Twenty timed scans on the demo network cover NFR-01 and FR-15 in one sitting.
- **NFR-02:** the label corpus and its precision/recall numbers aren't in the repo.
- **NFR-03** is monitored, not tested. Assign one person to check the usage dashboard weekly and log it in the milestone issue.
- **Hardware checks still owed** for features merged on 2026-11-12: an airplane-mode test of #49 on a phone and on the fridge screen, two phones sharing a household for #50, and a real 9 am reminder for #51. These need an Android build, and the Android SDK isn't installed on the build PC yet.
- ~~DT-1 R5 and R6 only covered end to end.~~ Done in #55: `scan_outcomes_test.dart` drives the Add Item screen through all six DT-1 rules in CI. (There is no `ingestScan` cloud function; the app carries out DT-1 itself.) The device-side A7/A8 indications are still checked on hardware.

## How to use this in the report

The matrix is usually its own appendix. In the body, cite it once: state that every must-have requirement traces to at least one automated or scripted test, and point at the gaps section as evidence you tracked what was not covered rather than hiding it. Graders reward the gaps section more than a table of all checkmarks.
