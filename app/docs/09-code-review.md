# 09 — Review of the Current Code

Reviewed: `main.dart` (4,877 lines), `app.py` (3,259 lines), `firebase_options.dart`. Ordered by what will hurt you soonest, not by severity in the abstract.

---

## BLOCKER 1 — Both source files are concatenated version histories

`app.py` contains **seven** complete copies of the backend, one after another. `main.dart` contains **five** complete copies of the app. Each copy has its own imports, its own function definitions, its own entry point.

This is not a style problem. It changes what runs.

**`app.py` executes version 1, not version 7.** Python runs top to bottom. Line 318 is the first `if __name__ == '__main__':`, and it calls `app.run()`, which blocks forever. Execution never reaches line 351. Everything after it — the parallel OCR, the burst voting, the ROI viewer, all the work in versions 2 through 7 — is defined nowhere and runs never. If you have been testing this file directly, you have been testing your oldest backend.

**`main.dart` does not compile at all.** Dart does not allow a class to be declared twice in one library. `SmartFridgeApp`, `WelcomeScreen`, `HomeShell`, `FridgeScreen`, `AddItemScreen`, `ShoppingListScreen`, and `CalendarScreen` are each declared five times. `flutter run` will fail on the first duplicate.

If you have working copies elsewhere and these uploads are just pasted-together history, the fix is still the same and still urgent: this is what version control is for. Seven versions of a file in one file is a git log written by hand, badly, with no way to diff, revert, or see what changed between attempts.

**Recovered for you.** Both files are split back into their versions in `recovered/`. `app_py/v7.py` and `main_dart/v5.dart` are your current work. Five of the seven Python versions parse cleanly; `v3.py` and `v6.py` fail on a docstring that runs across a boundary, which is a splitting artifact on two obsolete versions and not worth repairing.

**Do this first, today.** It takes twenty minutes:

```bash
cd <repo>
mkdir -p functions app/lib
cp recovered/app_py/v7.py       functions/app.py
cp recovered/main_dart/v5.dart  app/lib/main.dart
git add -A && git commit -m "chore: recover current versions from concatenated files"
# then commit the old versions once, separately, so the history exists:
mkdir -p archive && cp -r recovered/ archive/
git add archive && git commit -m "chore: archive prior iterations for reference"
```

After this, every change is a commit. Nobody pastes a new version below the old one ever again.

---

## BLOCKER 2 — Hardcoded hotspot IP addresses

| Location | Value |
|---|---|
| `app.py` | `ESP32_URL = "http://172.20.10.7/capture"` |
| `main.dart` | `http://172.20.10.2:5000/ocr` |
| `app.py` | `tesseract_cmd = r"C:\Program Files\Tesseract-OCR\tesseract.exe"` |

`172.20.10.x` is the iPhone personal-hotspot subnet. Those addresses are handed out by DHCP and change when a device reconnects. Your system currently requires three devices — ESP32, laptop, phone — to be on that one hotspot, with two of them holding the exact addresses they held the day you wrote these lines.

This will break on demo day. Not might. The hotspot will hand the ESP32 `.9` instead of `.7`, and you will be debugging DHCP in front of your advisor.

Minimum fix, worth doing this week:

- Pull all three values into one `config.py` / `--config` file, and print them at startup so a wrong value is visible in the first two seconds instead of after a five-second timeout.
- Put the backend URL in the Flutter app behind a settings screen or a `--dart-define`, so you can change it without a rebuild.
- Reserve static DHCP leases on whatever router you demo on, or have the ESP32 advertise itself over mDNS as `fridge.local` so the laptop resolves it by name.
- The Tesseract path makes the backend runnable on exactly one laptop. Read it from an env var with the Windows path as a fallback.

Have a written fallback plan for the demo network. Campus Wi-Fi with a captive portal will not let three devices talk to each other.

---

## BLOCKER 3 — The database is open

`firebase_options.dart` shows Realtime Database (`databaseURL` is present) and the app writes to `fridge_items` and `shopping_cart` at the root with no authentication anywhere in the code.

First, the thing people get wrong: **the `AIza...` keys in that file are not secrets.** Firebase client API keys are project identifiers that ship inside every Android and iOS app; anyone can extract them from your APK. Committing that file is normal and expected. Your security does not come from hiding the key.

It comes from the Rules tab, and that is what I cannot see. **Go check it now.** If your Realtime Database rules still say `".read": true, ".write": true` — the default when you pick test mode — then anyone holding that file can read, modify, and delete your entire database from a browser. Test mode also expires after 30 days and silently starts denying everything, which is a fun bug to hit the week before the demo.

This means FR-13 and NFR-04 are unimplemented, and US-21 through US-23 have not been started. That is fine for where you are, but it should be a p0 issue on the board, not a surprise at the defense when someone asks how you handle multiple households.

Also: `iosBundleId: 'com.example.myFirstApp'` is the FlutterFire placeholder. Change it before you build for iOS.

---

## The architecture you actually built

My earlier docs assumed Firestore and Cloud Functions. You built Realtime Database plus a Flask server running Tesseract on a laptop. I was wrong about your design, not you — and I have corrected docs 02 and 05 to describe what exists.

For the record, your choice is defensible and you should defend it rather than apologize for it: local Tesseract means no per-call cost, no cloud quota, no vendor dependency, and complete control over preprocessing, which is where nearly all of your accuracy comes from. Cloud OCR would have given you none of that tuning.

The honest tradeoff, which belongs in your report: the system only works when a specific laptop is powered on and on the same network. That is acceptable for a demonstrator and unacceptable for a product. Say so yourselves before a grader says it for you.

```
ESP32-S3 ──HTTP GET /capture──► Flask backend (laptop, Tesseract)
                                      │
Flutter app ──POST /ocr───────────────┘
     │
     └──► Firebase Realtime Database  ──►  fridge_items/, shopping_cart/
     └──► Open Food Facts API (called directly from the client)
```

---

## The OCR pipeline is good work

Before the criticism: `v7.py` is the strongest part of this project and you are underselling it.

Six threshold variants (adaptive, Otsu, mean, and all three inverted) crossed with three Tesseract PSM modes gives 18 OCR passes per frame, fired in parallel through a `ThreadPoolExecutor` so wall time is roughly one pass. Up to six frames are captured in a burst, and the results are combined by majority vote with an early exit once one date is seen enough times. The ROI is cropped and 2× upscaled before CLAHE and an unsharp mask.

That is a real consensus architecture, and "we vote across 18 preprocessing variants and up to 6 frames" is a far better sentence in a report than "we called an OCR API." The comment noting you replaced `fastNlMeansDenoising` and `bilateralFilter` with a Gaussian blur and unsharp mask for a large speedup at similar quality is exactly the kind of engineering tradeoff the rubric is looking for. Measure it and put the number in the report.

---

## Parser gaps, ranked

These map to the decision tables in doc 03. Each is a small change with a real accuracy payoff.

### P1 — Nothing rejects a manufacture date (DT-2 rule R6)

`detect_label()` searches for expiry keywords and returns `"EXPIRY"` or `None`. Nothing anywhere looks for `MFG`, `MFD`, `PKD`, `PACKED`, or `LOT`, and nothing uses the label to reject a candidate — the label is reported alongside the date but never gates it. Worse, `/ocr` returns `"label": stable_label or "EXPIRY"`, so an unlabeled date is **reported as an expiry date by default**.

A package printed `MFG 03 2026` with no expiry date will confidently return `2026-03-xx` as the expiry. That is the single most likely way this demo embarrasses you, because canned and packaged goods carry manufacture dates constantly.

Fix: add a `MFG_KEYWORDS` list, and when a non-expiry keyword sits near the matched date and no expiry keyword does, reject the candidate and return it as `manufacture_date` instead. An afternoon of work.

### P1 — No plausibility window (DT-2 rule R5)

`normalize_date` validates `2000 <= year <= 2099` and nothing else. A lot code that happens to parse, or a manufacture date from three years ago, passes validation and is returned as an expiry.

Fix: reject anything more than ~5 years in the future or ~2 years in the past relative to capture date. Ten lines, and it kills a whole class of false positives.

### P2 — Bare six-digit numbers are treated as dates

`r'\b(\d{6})\b'` in `DATE_PATTERNS` interprets any six-digit run as `MMDDYY`. Lot codes, batch numbers, and plant codes are very often six digits. This pattern is a false-positive generator, and combined with the two gaps above it has nothing downstream to catch it.

Fix: only accept a bare six-digit match when an expiry keyword appears nearby, or drop the pattern and measure what you lose on the corpus.

### P2 — First match wins instead of best match

`extract_date` loops patterns and `return raw` on the first hit. Pattern order, plus whatever order Tesseract emitted the text in, silently decides the answer. On a package showing both MFG and EXP, whichever the OCR happened to output first wins.

Fix: collect all candidates, then rank — explicit expiry keyword first, then latest date, then most vote support. This is DT-2's ranking rule and it is what makes the MFG fix actually bite.

### P2 — The confidence threshold is much weaker than it looks

`CONFIDENCE_THRESHOLD = 2` means a date is accepted once two OCR passes agree. But those passes are up to 108 reads (6 frames × 18 variants) of largely the same image, and preprocessing variants of one frame make **correlated** errors — if Otsu misreads a smudged `8` as `3`, Otsu-inverted very likely does too. Two agreeing passes out of 108 correlated reads is close to no evidence at all.

Fix: count agreement at the **frame** level, not the pass level. Require the same normalized date to win the vote in at least 2 of N separate frames. Frames are genuinely independent samples — different noise, slightly different focus. Then tune the threshold on your corpus and report the curve. That analysis is a strong figure for the report.

### P3 — DD/MM vs MM/DD is guessed silently

`if int(a) > 12: day = a else: month = a` is the right heuristic, but when both components are ≤ 12 it silently assumes US order with no locale setting and no flag on the result. `03/04/2027` is either March 4th or April 3rd and the image cannot tell you which.

Fix: keep the heuristic, and when it had to guess, return the date with a `needs_confirmation` flag so the app asks. This is DT-2 rule R2 and ADR-004.

### Small note in your favor

`fix_ocr_chars` only rewrites tokens that are ≥ 75% digits, which protects `SEP` from becoming `5EP`. That guard is easy to forget and you got it right.

---

## Backend issues

**`cv2.imshow` runs inside a Flask request thread.** `show_debug()` is called from `ocr_image()`, which runs inside the `/ocr` handler, and `cv2.destroyWindow` is called there too. OpenCV's GUI functions are not thread-safe and are unreliable off the main thread — this can hang or crash the process mid-request. Keep it for development, but set `SHOW_DEBUG_WINDOW = False` for anything you demo, and make it a command-line flag rather than a constant you have to remember to edit.

**No latency budget.** `/ocr` sleeps 0.3s, then loops up to 6 frames, each doing a network fetch plus 18 Tesseract calls. Nothing bounds the total. Log the elapsed time you are already computing against NFR-01's 8-second target and see where you actually land — you have the instrumentation, you just aren't checking it against a number.

**`host='0.0.0.0'` with no auth** exposes `/ocr` to everyone on the network. On a lab hotspot the risk is near zero, but note it as a known limitation rather than leaving it unmentioned.

---

## Flutter issues

**`daysLeft` returns 0 on a parse failure**, and 0 means "expires today," which renders as the most urgent state. An item with a malformed or missing date displays as an emergency. Return a nullable and render a distinct UNKNOWN state — DT-3 already defines one.

**`"PENDING"` as a sentinel in the `expiration` field** means that field now holds either a date or a status. It works, but it will bite you the first time something calls `DateTime.parse` on it. A separate `needsDate: true` boolean is cleaner and matches doc 05.

**Open Food Facts is called directly from the client with no cache.** Every scan of the same product is a fresh network round trip, it fails silently offline, and there is no way to reuse a name a user typed for an unrecognized barcode. Cache results under a `products/{barcode}` node — that is US-07 and it is nearly free once the node exists.

**Fullness is stored as its display string** (`"🌕 Full"`). Storing presentation as data means a UI change becomes a database migration. Store `0..3` or an enum name and map to the emoji at render time.

---

## Priority order

| When | What | Effort |
|---|---|---|
| Today | Split the files, commit the current versions, stop appending | 20 min |
| Today | Check the Realtime Database rules tab | 5 min |
| This week | All three hardcoded addresses into one config, printed at startup | 1-2 h |
| This week | MFG/PKD/LOT rejection + plausibility window | half a day |
| This week | Candidate ranking instead of first-match-wins | half a day |
| Before M3 | Frame-level voting, threshold tuned on the corpus | 1-2 days |
| Before M3 | UNKNOWN state for unparseable dates in the app | 1 h |
| Before M4 | Auth and household scoping (US-21..23, FR-13) | 3-5 days |

The first two cost half an hour together and remove the two ways this project can lose work or lose data. Do them before writing another line of features.
