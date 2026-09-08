# 07 — Traceability Matrix

Every requirement maps to a user story (doc 08), a design element, and at least one test. A requirement with no test is a requirement you cannot claim you met.

Update this table in the same PR that implements a requirement. Reviewers check it.

## Functional

| Req | Story | Design | Tests | Status |
|---|---|---|---|---|
| FR-01 | US-01 | 04 `BARCODE_WAIT`, UART framing | TC-U-32, TC-E-01 | ☐ |
| FR-02 | US-01, US-04 | 04 `CAPTURE` | TC-E-01, TC-E-02, HIL | ☐ |
| FR-03 | US-03 | 05 device→cloud contract | TC-I-01, TC-E-01 | ☐ |
| FR-04 | US-05, US-06, US-07 | 02 `productLookup`, 05 `products/` cache | TC-I-02, TC-I-07 | ☐ |
| FR-05 | US-08 | 02 `ocrExtract`, ADR-001 | TC-I-01, TC-I-04 | ☐ |
| FR-06 | US-08, US-09, US-10 | **DT-2** | TC-U-01…TC-U-12 | ☐ |
| FR-07 | US-17 | 05 item schema | TC-I-01, TC-I-03 | ☐ |
| FR-08 | US-12, US-13 | **DT-3**, app inventory list | TC-U-20a–f, TC-E-01 | ☐ |
| FR-09 | US-11, US-14, US-16 | App manual entry form | TC-E-04, TC-E-08 | ☐ |
| FR-10 | US-18, US-19, US-20 | **DT-3** notify column | TC-U-21, TC-E-07 | ☐ |
| FR-11 | US-24, US-25 | **DT-4**, 04 `OFFLINE` | TC-U-33, TC-U-34, TC-E-05 | ☐ |
| FR-12 | US-15 | 05 `consumed` field | TC-U-21 | ☐ |
| FR-13 | US-21, US-22, US-23 | 05 security rules | TC-I-05, TC-I-06 | ☐ |
| FR-14 | US-26 | App waste summary | _no test yet_ | ☐ |
| FR-15 | US-02 | **DT-1** A7/A8, **DT-4** indications | TC-U-30, HIL | ☐ |

## Non-functional

| Req | Design | Tests | Status |
|---|---|---|---|
| NFR-01 | 04 timing budget | TC-E-03 | ☐ |
| NFR-02 | **DT-2** thresholds, golden corpus | TC-U-12 (holdout) | ☐ |
| NFR-03 | 02 caching, image TTL | Firebase usage dashboard, weekly check | ☐ |
| NFR-04 | 05 security rules | TC-I-05, TC-I-06 | ☐ |
| NFR-05 | **DT-4**, 04 `OFFLINE` transitions | TC-E-05 | ☐ |
| NFR-06 | App startup path | TC-E-06 | ☐ |
| NFR-07 | `.gitignore`, CI secret-scan job | CI `secrets-scan` | ☐ |

## Gaps to close

- FR-14 has no test. Either write one or demote it to a documented non-goal before the freeze.
- NFR-03 is monitored, not tested. Assign one person to check the usage dashboard weekly and log it in the milestone issue.
- Decision table DT-1 rules R5 and R6 are only covered end to end (TC-E-04). Add unit tests at the `ingestScan` level so a regression is caught in CI rather than by hand.

## How to use this in the report

The matrix is usually its own appendix. In the body, cite it once: state that every must-have requirement traces to at least one automated or scripted test, and point at the gaps section as evidence you tracked what was not covered rather than hiding it. Graders reward the gaps section more than a table of all checkmarks.
