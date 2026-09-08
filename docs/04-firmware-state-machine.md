# 04 — Firmware State Machine and Readiness Logic

Owner: EE team. This document is the firmware's specification; the host-side unit tests in CI test the transition function against it directly.

## Scan-enable truth table

The device only accepts a scan when all four subsystems report ready. This is a literal boolean truth table over four inputs, `SCAN_EN = S · C · W · T`.

| # | S scanner ready | C camera ready | W Wi-Fi up | T time synced | SCAN_EN | Indicator |
|---|---|---|---|---|---|---|
| 0 | 0 | 0 | 0 | 0 | 0 | red, fast blink |
| 1 | 0 | 0 | 0 | 1 | 0 | red |
| 2 | 0 | 0 | 1 | 0 | 0 | red |
| 3 | 0 | 0 | 1 | 1 | 0 | red |
| 4 | 0 | 1 | 0 | 0 | 0 | red |
| 5 | 0 | 1 | 0 | 1 | 0 | red |
| 6 | 0 | 1 | 1 | 0 | 0 | red |
| 7 | 0 | 1 | 1 | 1 | 0 | red |
| 8 | 1 | 0 | 0 | 0 | 0 | red |
| 9 | 1 | 0 | 0 | 1 | 0 | red |
| 10 | 1 | 0 | 1 | 0 | 0 | red |
| 11 | 1 | 0 | 1 | 1 | 0 | red |
| 12 | 1 | 1 | 0 | 0 | 0 | amber (offline capable) |
| 13 | 1 | 1 | 0 | 1 | 0* | amber (offline capable) |
| 14 | 1 | 1 | 1 | 0 | 0 | amber, waiting for SNTP |
| 15 | 1 | 1 | 1 | 1 | 1 | green |

`SCAN_EN = S · C · W · T` — a plain four-input AND.

**Row 13 asterisk.** If FR-11 (offline queueing) is implemented, scanning is permitted with `W = 0` provided `S · C · T = 1`, because a synced clock lets a queued scan carry a trustworthy capture timestamp. The gate then becomes:

```
SCAN_EN      = S · C · T · (W + Q)
```

where `Q` = queue has space. Without a synced clock, a queued scan cannot be timestamped, so `T` stays mandatory in both variants. Implement one form, delete the other from your report, and keep the reasoning.

**Simplified from 16 rows to 1 product term.** Worth showing the Karnaugh map or the algebraic reduction in the EE half of the report — it is a two-line result but it is exactly the kind of thing the rubric wants to see.

## States

| State | Meaning | Entry action |
|---|---|---|
| `BOOT` | Power-on | Init NVS, GPIO, UART |
| `SELF_TEST` | Verify scanner and camera respond | Probe both; set S and C flags |
| `CONNECTING` | Joining Wi-Fi, then SNTP sync | Set W, then T |
| `IDLE` | Ready, waiting for a barcode | Green indicator if `SCAN_EN` |
| `BARCODE_WAIT` | Barcode frame arriving on UART | Start frame timeout |
| `CAPTURE` | Taking the date photo | Trigger Arducam, hold for exposure |
| `UPLOAD` | Sending GTIN + JPEG | Start HTTP client, backoff on failure |
| `OFFLINE` | No network, queueing locally | Amber indicator, keep accepting scans |
| `FAULT` | Scanner or camera unrecoverable | Red indicator, log, allow watchdog reset |

## Transition table

| From | Event | Guard | To | Action |
|---|---|---|---|---|
| `BOOT` | init complete | — | `SELF_TEST` | — |
| `SELF_TEST` | probes pass | `S · C` | `CONNECTING` | — |
| `SELF_TEST` | probe fails | `S' + C'` | `FAULT` | log which subsystem |
| `CONNECTING` | got IP and SNTP | `W · T` | `IDLE` | green |
| `CONNECTING` | timeout (30 s) | — | `OFFLINE` | amber |
| `IDLE` | UART bytes received | `SCAN_EN` | `BARCODE_WAIT` | start frame timer |
| `BARCODE_WAIT` | valid frame + checksum | — | `CAPTURE` | store GTIN |
| `BARCODE_WAIT` | frame timeout (500 ms) | — | `IDLE` | flush UART buffer |
| `CAPTURE` | image buffered | — | `UPLOAD` | — |
| `CAPTURE` | camera error | — | `FAULT` | — |
| `UPLOAD` | HTTP 2xx | — | `IDLE` | DT-4 R1 |
| `UPLOAD` | failure after 3 retries | queue space | `IDLE` | DT-4 R2, enqueue |
| `UPLOAD` | network lost | — | `OFFLINE` | DT-4 R4 |
| `OFFLINE` | network restored | `W · T` | `IDLE` | drain queue oldest-first |
| `OFFLINE` | UART bytes received | `S · C · T · Q` | `BARCODE_WAIT` | offline scan path |
| `FAULT` | operator reset | — | `BOOT` | — |

Every row here is one host-side unit test. Nine states and twenty transitions is a reasonable spec to test exhaustively, and "we tested every transition in the table" is a strong sentence in a report.

## Timing budget

Supports NFR-01 (≤ 8 s end to end, 95th percentile).

| Segment | Budget |
|---|---|
| Barcode decode + UART frame | 300 ms |
| Camera trigger to buffered JPEG | 800 ms |
| JPEG transfer over Wi-Fi | 1500 ms |
| Cloud: storage write + product lookup | 1200 ms |
| Cloud: OCR round trip | 2500 ms |
| Cloud: parse + Firestore write | 400 ms |
| Firestore listener to rendered row | 500 ms |
| **Total** | **7.2 s** (0.8 s headroom) |

OCR is the largest single term and the one you do not control. If NFR-01 is missed, measure per-segment before optimizing anything — instrument each boundary with a timestamp and log it.
