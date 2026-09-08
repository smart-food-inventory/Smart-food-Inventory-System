#!/usr/bin/env bash
# Seed the GitHub backlog from docs/08-user-stories.md.
#
# Requires the GitHub CLI, authenticated:  gh auth login
# Run once, from the repo root:            bash scripts/seed-issues.sh
#
# Creates labels, milestones, and one issue per user story. Re-running will
# create duplicates, so run it once and edit in the UI afterwards.

set -euo pipefail

echo "Creating labels..."
create_label () { gh label create "$1" --color "$2" --description "$3" --force; }

create_label "area:firmware"   "0E8A16" "ESP32-S3 firmware"
create_label "area:app"        "1D76DB" "Flutter application"
create_label "area:backend"    "5319E7" "Flask OCR backend"
create_label "area:docs"       "BFDADC" "Documentation"
create_label "type:feature"    "A2EEEF" "New capability"
create_label "type:bug"        "D73A4A" "Something is broken"
create_label "type:chore"      "FEF2C0" "Setup, tooling, enablers"
create_label "type:research"   "D4C5F9" "Spike or investigation"
create_label "priority:p0"     "B60205" "Blocks the demo"
create_label "priority:p1"     "FBCA04" "Important"
create_label "priority:p2"     "C2E0C6" "Nice to have"
create_label "blocked"         "000000" "Waiting on something else"
create_label "good-first-task" "7057FF" "Small and self-contained"

echo "Creating milestones..."
for m in "M2 Vertical slice" "M3 OCR path" "M4 Feature complete" "M5 Freeze" "M6 Demo"; do
  gh api "repos/{owner}/{repo}/milestones" -f title="$m" --silent 2>/dev/null || echo "  $m already exists"
done

echo "Creating issues..."
# story | labels | milestone
issue () {
  gh issue create --title "$1" --body "$2" --label "$3" --milestone "$4"
}

issue "US-01 Scan barcode and capture date image in one motion" \
  "As Priya, I want to scan a product's barcode and photograph its date in one motion, so that logging an item is faster than writing it on the whiteboard.

Requirements: FR-01, FR-02
Spec: docs/08-user-stories.md, docs/04-firmware-state-machine.md
Estimate: 5" \
  "area:firmware,type:feature,priority:p0" "M2 Vertical slice"

issue "US-03 Device sends scans to the household account" \
  "As Sam, I want the device to send scans to our household's account automatically.

Requirements: FR-03
Spec: docs/05-data-model.md
Estimate: 3" \
  "area:firmware,type:feature,priority:p0" "M2 Vertical slice"

issue "US-05 Scanned items show real product name and brand" \
  "As Priya, I want a scanned item to show up with its real product name and brand.

Requirements: FR-04
Spec: DT-1 in docs/03-decision-tables.md
Estimate: 3" \
  "area:backend,type:feature,priority:p0" "M2 Vertical slice"

issue "US-12 Inventory list ordered by soonest expiry" \
  "As Marco, I want to see what is closest to expiring at a glance.

Requirements: FR-08
Spec: DT-3 in docs/03-decision-tables.md
Estimate: 3" \
  "area:app,type:feature,priority:p0" "M2 Vertical slice"

issue "US-21 Create household account and connect the device" \
  "As Sam, I want to create a household account and connect the device to it.

Requirements: FR-13
Estimate: 5" \
  "area:app,type:feature,priority:p0" "M2 Vertical slice"

issue "US-08 Read the printed expiry date automatically" \
  "As Priya, I want the printed date read automatically.

Requirements: FR-05, FR-06
Spec: DT-2 in docs/03-decision-tables.md
Estimate: 8 — SPLIT before starting into: OCR call, format matching, candidate ranking, plausibility rules, threshold tuning.
Blocked by: golden corpus" \
  "area:backend,type:feature,priority:p0" "M3 OCR path"

issue "US-09 Ask for confirmation on low-confidence dates" \
  "As Priya, I want the system to ask me to confirm a date it is unsure about rather than guessing.

Requirements: FR-06
Spec: DT-2 rules R2-R4, ADR-004
Estimate: 3" \
  "area:app,type:feature,priority:p0" "M3 OCR path"

issue "US-10 Do not mistake manufacture dates for expiry dates" \
  "As Priya, I want the system not to read MFG as EXP.

Requirements: FR-06
Spec: DT-2 rule R6. Test: TC-U-05
Estimate: 2" \
  "area:backend,type:feature,priority:p0" "M3 OCR path"

issue "CHORE Build the golden corpus (100 labeled date photos)" \
  "Blocks US-08 and NFR-02. See docs/06-test-plan.md.

Target: 100 images across print methods, surfaces, lighting, and every format in DT-2. Include ~15 with both MFG and EXP, and ~10 deliberately unreadable. Split 70/30 tuning/holdout and do not look at the holdout while tuning.

START THIS IN WEEK 1." \
  "area:backend,type:chore,priority:p0" "M3 OCR path"

issue "CHORE Firebase project, emulator config, and CI green" \
  "Set up the Firebase project, local emulator suite, and get all CI jobs passing on an empty scaffold.

See .github/workflows/ci.yml" \
  "area:backend,type:chore,priority:p0" "M2 Vertical slice"

issue "CHORE Firmware host-test harness for the state machine" \
  "Pure-logic tests that run in CI without hardware. Covers all 20 rows of the transition table and the 16-row SCAN_EN truth table.

Spec: docs/04-firmware-state-machine.md. Tests: TC-U-30, TC-U-31" \
  "area:firmware,type:chore,priority:p1" "M2 Vertical slice"

echo
echo "Done. Remaining stories (US-02, US-04, US-06, US-07, US-11, US-13 through US-20,"
echo "US-22, US-23, US-24, US-25, US-26) are in docs/08-user-stories.md — add them as"
echo "you pull them into a milestone, so the board reflects real work rather than a wish list."
