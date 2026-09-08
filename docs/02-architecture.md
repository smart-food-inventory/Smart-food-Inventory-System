# 02 — Architecture

## Component view

```
┌──────────────────── Capture device (EE) ────────────────────┐
│                                                              │
│  UART barcode scanner ──┐                                    │
│                         ├──► ESP32-S3 firmware ──► Wi-Fi     │
│  Arducam Mega 5MP ──────┘        │                           │
│                                  ├─ NVS scan queue (FR-11)   │
│                                  └─ LED / buzzer (FR-15)     │
└──────────────────────────────────┼───────────────────────────┘
                                   │ HTTPS multipart POST
                                   │ { gtin, jpeg, deviceId, ts }
                                   ▼
┌──────────────────────── Firebase (CS) ───────────────────────┐
│                                                               │
│  Cloud Function: ingestScan                                   │
│      ├─► Cloud Storage      (raw image, TTL 30 days)          │
│      ├─► productLookup()    → cache miss → Open Food Facts    │
│      ├─► ocrExtract()       → OCR service → raw text blocks   │
│      ├─► parseExpiry()      → decision tables → date + status │
│      └─► Firestore write    → households/{hid}/items/{iid}    │
│                                                               │
│  Firestore security rules  ── household isolation (FR-13)     │
└───────────────────────────────┬───────────────────────────────┘
                                │ realtime listener
                                ▼
┌────────────────────── Flutter app (CS) ──────────────────────┐
│  Inventory list · item detail · manual entry · confirm date   │
│  Local notification scheduler (FR-10)                         │
└───────────────────────────────────────────────────────────────┘
```

## Key architectural decisions

Record these as short ADRs so you can defend them. One decision per entry: context, decision, consequences.

### ADR-001 — OCR runs on a local backend, not on the device or in the cloud

**Context.** The ESP32-S3 can run small quantized models, but a 5MP frame must be downsampled heavily to fit an inference arena, and small printed date text does not survive that downsampling. Hosted OCR services cost money per call and expose no control over preprocessing, which is where most of the accuracy is won.
**Decision.** The ESP32 exposes a `/capture` endpoint. A Flask backend on a laptop pulls the frame, runs an OpenCV preprocessing stack and Tesseract locally, and returns a date. The device performs no text recognition.
**Consequences.** No per-call cost, no quota, and full control of the threshold and PSM sweep — which is what makes the 18-variant vote possible. The cost is that the system only works when that specific laptop is powered on and on the same network. Acceptable for a demonstrator; state it as a limitation in the report rather than letting a grader find it.

### ADR-002 — Date parsing is deterministic, not learned

**Context.** Printed dates appear in many formats and are often adjacent to manufacture dates or lot codes.
**Decision.** Parsing is a regex-plus-rules pipeline defined in `03-decision-tables.md`, tuned against a labeled corpus. No learned model in v1.
**Consequences.** Explainable and testable; every failure maps to a rule you can point at in the report. Coverage is limited to formats you enumerate, which is why the corpus exists.

### ADR-003 — Firestore is the integration boundary

**Context.** Two teams must work in parallel without blocking each other.
**Decision.** The document schema in `05-data-model.md` is the contract. The app reads Firestore and never talks to the device; the device writes only through `ingestScan`.
**Consequences.** Either team can develop against fake data. Schema changes need approval from both leads (enforced by CODEOWNERS).

### ADR-004 — Prefer confirmation over silent correctness

**Context.** A wrong expiry date silently entered is worse than no date, because the user trusts it.
**Decision.** Any date below the confidence threshold is stored with `status: NEEDS_CONFIRMATION` and surfaced in the app pre-filled for the user to accept or fix.
**Consequences.** More user taps, higher trustworthiness, and a cleaner accuracy story: precision is protected at the cost of recall.

## Failure behavior

| Failure | System response |
|---|---|
| Barcode decodes but product not found | Item created with GTIN only; app prompts for name/category |
| OCR returns no text | Item created with no date; app prompts for manual date |
| OCR returns text, no date matched | Same as above, raw text stored for debugging |
| Image upload fails | Firmware retries with backoff, then queues to NVS (FR-11) |
| Wi-Fi lost mid-session | Device enters OFFLINE state, keeps scanning to queue (FR-11, NFR-05) |
| OCR service quota exceeded | Function returns a typed error; item still created without a date |
