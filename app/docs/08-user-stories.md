# 08 — User Stories

Requirements (doc 01) say what the system must do. User stories say who wants it and why. Keep both: the FR table is what you test against, the stories are what you plan and demo with. Every story here carries the FR ID it serves, so the traceability chain runs story → requirement → decision table → test.

## Personas

**Priya, 34 — the scanner.** Does most of the grocery shopping for a household of four. Unpacks bags on the counter and would scan items then, if it takes seconds rather than minutes. Has thrown out half a bag of spinach more than once and finds it genuinely annoying. Not technical, will not troubleshoot.

**Marco, 27 — the checker.** Lives in the same household, never touches the device. Opens the app while standing in a grocery aisle to see whether they already have eggs, or while deciding what to cook. Wants the answer in one glance.

**Sam, 21 — the setup person.** The one person in the household who will connect the device to Wi-Fi and create the account. Roughly your own technical level. Does this once and then behaves like Priya.

Name your personas after nobody real, and put a sentence about each in the report. Graders notice when the personas are used to justify decisions instead of just decorating page 3.

## Epics

| ID | Epic | Requirements |
|---|---|---|
| E1 | Capture an item | FR-01, FR-02, FR-03, FR-15 |
| E2 | Know what the product is | FR-04 |
| E3 | Know when it expires | FR-05, FR-06 |
| E4 | See and manage the inventory | FR-07, FR-08, FR-09, FR-12 |
| E5 | Be warned in time | FR-10 |
| E6 | Household setup and privacy | FR-13 |
| E7 | Keep working when things break | FR-11 |
| E8 | Understand the waste | FR-14 |

## Stories

Estimates are relative points: **1** trivial, **2** a day, **3** a couple of days, **5** most of a week, **8** split it before starting.

### E1 — Capture an item

**US-01** (FR-01, FR-02, 5) — As Priya, I want to scan a product's barcode and photograph its date in one motion, so that logging an item is faster than writing it on the fridge whiteboard.

```
Given the device indicator is green
When I present a barcode to the scanner
Then the camera captures within 1 second and the indicator confirms the capture
And the whole interaction takes under 5 seconds of my attention
```

**US-02** (FR-15, 2) — As Priya, I want the device to tell me immediately whether a scan worked, so that I am not stuck watching my phone to find out.

- Green: scan uploaded and understood (DT-1 R1)
- Amber: scan recorded but something needs my input later (R2–R6)
- Red: scan failed, try again
- Indication appears within 1 s of the scan completing

**US-03** (FR-03, 3) — As Sam, I want the device to send scans to our household's account automatically, so that nobody has to pair anything after the initial setup.

**US-04** (FR-02, 3) — As Priya, I want to scan an item whose date is on a curved or shiny surface, so that cans and foil packets work and not only cardboard boxes. *Acceptance: the 10 reference products in the HIL checklist include at least 3 curved or foil surfaces, and all 10 produce either a correct date or an amber prompt — never a silently wrong date.*

### E2 — Know what the product is

**US-05** (FR-04, 3) — As Priya, I want a scanned item to show up with its real product name and brand, so that my inventory reads like a shopping list rather than a list of numbers.

**US-06** (FR-04, 2) — As Priya, I want to name an item myself when the system does not recognize the barcode, so that store-brand and local products still get tracked.

```
Given I scanned a barcode that is not in the product database
When I open the app
Then the item appears in a "needs details" section with the barcode shown
And when I enter a name and category, the item joins the main inventory
```

**US-07** (FR-04, 2) — As Priya, I want the name I typed to be reused the next time I scan that same barcode, so that I only correct each product once.

### E3 — Know when it expires

**US-08** (FR-05, FR-06, 8) — As Priya, I want the printed date read automatically, so that I do not have to squint at tiny ink on a box and type it in. *This is the project's core technical story. Split it: OCR call, format matching, candidate ranking, plausibility rules, threshold tuning.*

**US-09** (FR-06, 3) — As Priya, I want the system to ask me to confirm a date it is unsure about, rather than guessing, so that I can trust the dates I do see.

```
Given the parser found a plausible date but confidence was low or the label was ambiguous
When I open the app
Then the item shows the date pre-filled with a "confirm?" prompt
And accepting takes one tap
```

**US-10** (FR-06, 2) — As Priya, I want the system not to mistake a manufacture date for an expiry date, so that I am not told fresh food expired last year. *Maps directly to DT-2 R6.*

**US-11** (FR-09, 2) — As Priya, I want to correct a wrong date in two taps, so that a parsing mistake costs me seconds instead of making me distrust the whole app.

### E4 — See and manage the inventory

**US-12** (FR-08, 3) — As Marco, I want to open the app and immediately see what is closest to expiring, so that I can decide what to cook without reading a whole list.

```
Given the household has items with various expiry dates
When I open the app
Then items are ordered soonest-expiring first
And each row shows a color status (DT-3) I can read without tapping in
```

**US-13** (FR-08, 2) — As Marco, I want to search or filter the inventory, so that I can check whether we already have eggs while standing in the store.

**US-14** (FR-09, 3) — As Priya, I want to add an item by hand, so that produce, bakery items, and anything without a barcode can still be tracked.

**US-15** (FR-12, 2) — As Priya, I want to mark something as eaten, so that my inventory reflects what is actually in the fridge and stops nagging me about it.

**US-16** (FR-09, 1) — As Priya, I want to delete an item I added by mistake, so that a bad scan does not live in my list forever.

**US-17** (FR-07, FR-08, 2) — As Marco, I want the list to update on my phone when Priya scans something, so that we are not looking at different inventories.

### E5 — Be warned in time

**US-18** (FR-10, 3) — As Priya, I want a notification about food that is about to go bad, so that I find out while I can still cook it rather than when I open the drawer.

```
Given an item enters the URGENT window (DT-3, 0-2 days)
When the household's configured notify hour arrives
Then I receive one notification naming the item
And I do not receive a second notification for the same item on the same day
```

**US-19** (FR-10, 2) — As Marco, I want to choose when notifications arrive, so that the app does not wake me at 6am about yogurt.

**US-20** (FR-10, 1) — As Marco, I want to turn notifications off entirely, so that I can use the app without being interrupted.

### E6 — Household setup and privacy

**US-21** (FR-13, 5) — As Sam, I want to create a household account and connect the device to it, so that our data is ours and setup happens once.

**US-22** (FR-13, 3) — As Sam, I want to invite Marco to our household, so that everyone sees the same inventory without sharing a password.

**US-23** (FR-13, 2) — As Priya, I want to be confident nobody outside my household can see what food we have, so that I am not broadcasting our habits. *Non-negotiable, tested by TC-I-05.*

### E7 — Keep working when things break

**US-24** (FR-11, 5) — As Priya, I want to keep scanning while the Wi-Fi is down, so that a router hiccup does not mean re-scanning an entire grocery haul.

```
Given the device has lost network connectivity
When I scan items
Then the device indicates amber and stores the scans locally
And when connectivity returns, the stored scans upload without any action from me
```

**US-25** (FR-11, 2) — As Priya, I want to know when scans are still waiting to upload, so that I do not assume something was logged when it was not.

### E8 — Understand the waste

**US-26** (FR-14, 3) — As Priya, I want to see how much food we ate versus threw away, so that I can tell whether this whole system is actually helping. *Could-have. Cut this before cutting anything above it.*

## Not user stories

These are technical enablers. They belong in the backlog as tasks, not dressed up as stories — writing "As a developer, I want a CI pipeline" fools nobody and courses often call it out.

- Set up the Firebase project, emulator config, and CI
- Build the golden corpus (doc 06)
- Define and freeze the Firestore schema (doc 05)
- Firmware host-test harness for the state machine
- Instrument the timing budget for NFR-01

Track them as `type:chore` issues with the same rigor. The corpus in particular blocks US-08, which is the story the entire project is judged on.

## Release plan

| Release | Stories | Demoable outcome |
|---|---|---|
| **M2 Vertical slice** | US-01, US-03, US-05, US-12, US-21 | Scan a box, its real name appears in the app |
| **M3 OCR path** | US-08, US-09, US-10, US-11, US-02 | Date is read automatically, low-confidence ones get confirmed |
| **US-04 buys credibility here — a curved can working on stage is worth more than three list features.** | | |
| **M4 Feature complete** | US-06, US-07, US-13, US-14, US-15, US-16, US-17, US-18, US-19, US-22, US-24, US-25 | Full loop, offline-tolerant, notifications firing |
| **M5 Freeze** | US-20, US-23 verification, US-26 if time | No new features; bug fixes and rehearsal |

If you fall behind, cut from E8 first, then E5's configurability (US-19, US-20), then US-13. Do not cut US-09 or US-11 to save time — an app that shows confidently wrong dates demos worse than one that asks a question.

## Demo script

Order the demo to match the story arc, not the architecture. Nobody wants to watch you explain Firestore first.

1. Priya's problem: hold up the spinach. Thirty seconds, no slides.
2. Scan a clean box → item appears named and dated. (US-01, US-05, US-08)
3. Scan the curved can → amber, confirm in the app in one tap. Say out loud that this is deliberate. (US-04, US-09)
4. Show an URGENT item and the notification that fired. (US-18)
5. Unplug the router. Scan anyway. Plug it back in. Watch it drain. (US-24)
6. Then, and only then, the architecture diagram and the accuracy numbers.

Step 3 is the one that separates a good defense from a shaky one. Teams that hide their uncertainty handling get asked about it anyway; teams that lead with it look like engineers.
