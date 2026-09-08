# 01 — Requirements

Every requirement has a stable ID. Do not renumber them; if one is dropped, mark it `WITHDRAWN` and leave the ID in place. Issues, tests, and the traceability matrix all reference these IDs.

Priority: **M** must-have (demo fails without it), **S** should-have, **C** could-have if time allows.

## Functional requirements

| ID | Requirement | Priority | Owner |
|---|---|---|---|
| FR-01 | The device shall read a 1D barcode via the UART scanner and decode it to a GTIN string. | M | EE |
| FR-02 | The device shall capture a still image of the printed date region using the Arducam module. | M | EE |
| FR-03 | The device shall transmit the GTIN and the captured image to the cloud over an authenticated HTTPS request. | M | EE |
| FR-04 | The system shall resolve a GTIN to a product name, brand, and category using an external product database, with a local cache. | M | CS |
| FR-05 | The system shall extract text from a captured image using an OCR service. | M | CS |
| FR-06 | The system shall parse a candidate expiration date from OCR output and classify it as accepted, needs-confirmation, or rejected per `03-decision-tables.md`. | M | CS |
| FR-07 | The system shall persist an inventory item record containing product identity, expiry date, source of the date, and timestamps. | M | CS |
| FR-08 | The app shall display the household's inventory sorted by soonest expiry, with a visual status per item. | M | CS |
| FR-09 | The app shall allow a user to manually add, edit, and delete an item, including correcting a parsed date. | M | CS |
| FR-10 | The app shall notify the user about items entering the URGENT window. | S | CS |
| FR-11 | The device shall queue scans locally when the network is unavailable and upload them once connectivity returns. | S | EE |
| FR-12 | The app shall allow marking an item consumed, removing it from the active inventory while retaining it for waste statistics. | S | CS |
| FR-13 | The system shall isolate data by household; a user shall not be able to read another household's items. | M | CS |
| FR-14 | The app shall show a simple waste summary (items consumed vs. expired over a period). | C | CS |
| FR-15 | The device shall indicate scan outcome to the user locally (LED or buzzer) within 1 second of the scan. | S | EE |

## Non-functional requirements

| ID | Requirement | How it is measured | Priority |
|---|---|---|---|
| NFR-01 | End-to-end latency from barcode scan to item visible in the app shall be ≤ 8 s at the 95th percentile on the lab network. | Timed run of 20 scans, TC-E-03 | M |
| NFR-02 | Date parsing precision shall be ≥ 90% and recall ≥ 70% on the golden corpus. | TC-U-12, reported per build | M |
| NFR-03 | The system shall not exceed the Firebase free tier under demo load (≤ 500 scans/day). | Firebase usage dashboard | S |
| NFR-04 | Firestore security rules shall deny all cross-household reads and writes. | TC-I-05 rules unit tests | M |
| NFR-05 | The device shall recover from a Wi-Fi disconnection without a manual reset. | TC-E-05 | S |
| NFR-06 | App cold start to inventory list shall be ≤ 3 s on the demo device. | Manual timing, TC-E-06 | C |
| NFR-07 | No credentials shall appear in the repository or in client-side code. | CI secret scan job | M |

## Explicit non-goals

State these in the report. They protect you at the defense.

1. **The system does not make food-safety determinations.** It tracks printed dates. It does not judge whether food is safe to eat.
2. **No visual spoilage classification in v1.** If a freshness model is added, it is scoped to produce appearance and is labeled as an appearance estimate, never as a safety or expiry claim.
3. **No multi-item batch scanning.** One item per scan cycle.
4. **No nutrition tracking, recipes, or shopping lists.**

## Assumptions

- Products carry a scannable 1D barcode (EAN-13/UPC-A).
- The printed date is on a surface the user can present to the camera.
- A single household shares one account or one household ID.
- Network is available during normal operation; offline is a degraded mode (FR-11).
