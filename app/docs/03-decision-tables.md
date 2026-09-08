# 03 — Decision Tables

These are the "truth tables" for the system's logic. Two kinds appear here:

- **Decision tables** — conditions across the top rows, one column per rule, actions marked with `X`. These specify behavior and double as test cases: every rule column is one test.
- **Boolean truth tables** — literal 0/1 tables for hardware-level gating. The main one lives in `04-firmware-state-machine.md`.

A `–` means the condition is irrelevant for that rule (already determined by an earlier condition). Collapsing irrelevant conditions is what turns 2^n rows into a readable table, and you should say so in your report.

---

## DT-1 — Scan outcome routing

What the system does with a completed scan, based on what it managed to recover. Implemented in `ingestScan`.

**Conditions**

- C1: Barcode decoded successfully
- C2: GTIN resolved to a known product
- C3: An expiry date was accepted or flagged for confirmation (see DT-2)

| | R1 | R2 | R3 | R4 | R5 | R6 |
|---|---|---|---|---|---|---|
| C1 Barcode decoded | Y | Y | Y | Y | N | N |
| C2 Product resolved | Y | Y | N | N | – | – |
| C3 Date recovered | Y | N | Y | N | Y | N |
| **Actions** | | | | | | |
| A1 Create item record | X | X | X | X | X | X |
| A2 Populate name/brand/category | X | X | | | | |
| A3 Populate expiry date | X | | X | | X | |
| A4 Store GTIN as key for later enrichment | | | X | X | | |
| A5 Flag `needsProduct` — app prompts for name | | | X | X | X | X |
| A6 Flag `needsDate` — app prompts for date | | X | | X | | X |
| A7 Success indication on device | X | X | X | X | | |
| A8 Partial indication on device (amber) | | | | | X | X |

Full enumeration would be 2^3 = 8 rows. Rules R5 and R6 each absorb two, because when no barcode is decoded there is nothing to resolve, so C2 cannot vary. 4 + 2·2 = 8. State that arithmetic in the report; graders look for it.

**Note on R1.** Even the fully successful path may carry `status: NEEDS_CONFIRMATION` from DT-2. "Date recovered" means a candidate exists, not that it is trusted.

---

## DT-2 — Expiry date candidate acceptance

Applied to each date-like candidate found in the OCR text. Implemented in `parseExpiry`. This table is where NFR-02 is won or lost.

**Conditions**

- C1: Candidate matches a known date format (see format list below)
- C2: OCR confidence for the matched region ≥ `CONF_THRESHOLD` (start at 0.70)
- C3: Date is plausible — not more than `MAX_FUTURE_YEARS` (5) ahead, not more than `MAX_PAST_YEARS` (2) behind capture date
- C4: A nearby label keyword indicates an expiry date (`EXP`, `BEST BY`, `BB`, `USE BY`, `SELL BY`)
- C5: A nearby label keyword indicates a non-expiry date (`MFG`, `MFD`, `PKD`, `PACKED`, `LOT`)

| | R1 | R2 | R3 | R4 | R5 | R6 | R7 |
|---|---|---|---|---|---|---|---|
| C1 Format matched | Y | Y | Y | Y | Y | Y | N |
| C2 Confidence ≥ threshold | Y | Y | N | N | – | – | – |
| C3 Plausible range | Y | Y | Y | Y | N | – | – |
| C4 Expiry keyword near | Y | N | Y | N | – | – | – |
| C5 Non-expiry keyword near | N | N | N | N | – | Y | – |
| **Actions** | | | | | | | |
| A1 Accept, `status: CONFIRMED` | X | | | | | | |
| A2 Accept, `status: NEEDS_CONFIRMATION` | | X | X | X | | | |
| A3 Reject candidate | | | | | X | X | X |
| A4 Store as `manufactureDate` (not expiry) | | | | | | X | |
| A5 Record rejection reason for debugging | | | | | X | X | X |

**Reading it:** only R1 — right format, confident, plausible, and explicitly labeled as an expiry — is auto-trusted. Everything else that is plausible goes to the user pre-filled. This is ADR-004 made concrete, and it is why precision can hit 90% while recall sits lower.

**If multiple candidates survive**, rank by: explicit expiry keyword, then latest date, then highest confidence. A package showing both MFG and EXP will usually yield the later date as the expiry — but the keyword rule outranks recency, because "MFG 2026-01" printed below "EXP 2025-12" does happen on rotated packaging.

**Date formats to support** (each needs a corpus example and a unit test):

| Format | Example | Note |
|---|---|---|
| `DD/MM/YYYY`, `DD-MM-YYYY` | `14/03/2027` | Ambiguous with US order — see below |
| `MM/DD/YYYY` | `03/14/2027` | Resolve by locale setting + day > 12 heuristic |
| `YYYY-MM-DD` | `2027-03-14` | Unambiguous, prefer |
| `DD MMM YYYY` | `14 MAR 2027` | Month names, also `MAR 14 2027` |
| `MMM YYYY` | `MAR 2027` | Month precision only; store as last day of month, mark `precision: MONTH` |
| `MM/YY`, `MM-YY` | `03/27` | Two-digit year; window to 2000–2099 |
| Julian / lot codes | `7073` | **Out of scope in v1.** Detect and reject explicitly. |

Ambiguous `DD/MM` vs `MM/DD` where both components are ≤ 12 is unresolvable from the image alone. Rule: if the first component is > 12 the order is DD/MM; if the second is > 12 it is MM/DD; if neither, use the household locale setting and downgrade to `NEEDS_CONFIRMATION`. Document this — it is a genuine limitation, not a bug.

---

## DT-3 — Item status classification

Pure function of expiry date and item state. Drives the app's badge colors (FR-08) and notifications (FR-10).

Let `d = daysUntil(expiryDate)` relative to local midnight.

| Condition | Status | App badge | Notify? |
|---|---|---|---|
| `consumed == true` | `CONSUMED` | grey, hidden from active list | No |
| `expiryDate == null` | `UNKNOWN` | grey with "add date" affordance | No |
| `d < 0` | `EXPIRED` | red | Once, on the day it flips |
| `0 ≤ d ≤ 2` | `URGENT` | orange | Yes, daily at the configured hour |
| `3 ≤ d ≤ 7` | `SOON` | yellow | Once, on entering the window |
| `d > 7` | `FRESH` | green | No |

Evaluate top to bottom; the first matching row wins. `CONSUMED` outranks everything, which is why it is first — an item consumed after expiry should not keep firing notifications.

Boundary values are exactly what to test: `d = -1, 0, 2, 3, 7, 8`. See TC-U-20.

---

## DT-4 — Device transmission and queueing

Implemented in firmware. Supports FR-11 and NFR-05.

**Conditions**

- C1: Wi-Fi associated and has an IP
- C2: Upload returned HTTP 2xx
- C3: Local queue has space (`QUEUE_MAX` = 20 scans)

| | R1 | R2 | R3 | R4 | R5 |
|---|---|---|---|---|---|
| C1 Network up | Y | Y | Y | N | N |
| C2 Upload succeeded | Y | N | N | – | – |
| C3 Queue has space | – | Y | N | Y | N |
| **Actions** | | | | | |
| A1 Mark scan complete, green indication | X | | | | |
| A2 Retry with backoff (3 attempts) | | X | X | | |
| A3 Enqueue to NVS | | X | | X | |
| A4 Amber indication (queued) | | X | | X | |
| A5 Red indication (dropped) | | | X | | X |
| A6 Drop oldest queued scan, enqueue new | | | X | | X |
| A7 Enter OFFLINE state | | | | X | X |

A6 makes the queue a ring buffer: the newest scan is the most likely to matter to the user standing at the counter. If your team prefers to reject the new scan instead, change the table and say why — either choice is defensible, an undocumented choice is not.
