"""Find the expiration date printed on a food label.

Takes the OCR text from one photo and returns the expiration date as
YYYY-MM-DD. Handles the formats grocery labels actually use:

  keywords    EXP, EXPIRES, USE BY, BEST BY, BEST BEFORE, BEST IF USED BY,
              BB, SELL BY, ENJOY BY, FRESH THRU, CAD, CONSUMIR ANTES ...
  numeric     10/20/2026  10-20-26  10.20.26  10 20 26
              20/10/2026 (read day-first only when the first number is > 12)
  ISO         2026-10-20  2026/10/20  20261020
  compact     102026 (MMDDYY)  10202026 (MMDDYYYY)
  names       OCT 20 2026  20 OCT 2026  OCT 20, 26  20OCT26  OCTOBER 20TH 2026
              2026 OCT 20
  month/year  OCT 2026  10/2026  10/26  -> last day of that month
  Spanish     ENE, ABR, AGO, SET, DIC month names
  Julian      26293 (year 2026, day 293), used only when nothing else is found

Dates next to MFG / PACKED / PROD / LOT are manufacture dates and are never
returned as the expiration date.

Pure Python with no OCR imports, so it can be unit tested on its own.
"""
from __future__ import annotations

import calendar
import re
from dataclasses import dataclass
from datetime import date, timedelta

# ------------------------------------------------------------------ words
MONTHS = {
    'JAN': 1, 'ENE': 1, 'FEB': 2, 'MAR': 3, 'APR': 4, 'ABR': 4, 'AVR': 4,
    'MAY': 5, 'JUN': 6, 'JUL': 7, 'AUG': 8, 'AGO': 8, 'SEP': 9, 'SET': 9,
    'OCT': 10, 'NOV': 11, 'DEC': 12, 'DIC': 12,
}
# Full or partial month names: OCT, OCT., OCTOBER, SEPT ...
MON = r'(?<![A-Z])(' + '|'.join(MONTHS) + r')[A-Z]*\.?'

EXPIRY_WORDS = [
    'BEST IF USED BY', 'BEST IF USED BEFORE', 'BEST BEFORE', 'BEST BY',
    'BESTBY', 'USE BY', 'USED BY', 'USE-BY', 'USEBY', 'SELL BY', 'SELLBY',
    'CONSUME BY', 'ENJOY BY', 'FRESH THRU', 'FRESH THROUGH', 'FRESH UNTIL',
    'GUARANTEED FRESH', 'EXPIRATION', 'EXPIRES', 'EXPIRY', 'EXPIRE', 'EXPIR',
    'EXP', 'BB', 'BBE', 'CONSUMIR ANTES', 'CADUCIDAD', 'CAD', 'VENCE',
]
MFG_WORDS = [
    'MANUFACTURED', 'PACKED ON', 'PACKED', 'PACK DATE', 'PRODUCED',
    'PROD', 'MFG', 'MFD', 'PKD', 'MADE ON', 'LOT', 'ELABORADO', 'FAB',
]


def _word_re(words):
    parts = sorted(words, key=len, reverse=True)
    body = '|'.join(re.escape(w).replace(r'\ ', r'\s*') for w in parts)
    return re.compile(r'(?<![A-Z])(?:' + body + r')(?![A-Z])')


EXPIRY_RE = _word_re(EXPIRY_WORDS)
MFG_RE = _word_re(MFG_WORDS)

# How far before a date (in characters) a keyword still counts as its label.
KEYWORD_WINDOW = 30

# ------------------------------------------------------------- OCR cleanup
OCR_FIXES = {'O': '0', 'Q': '0', 'I': '1', 'L': '1', '|': '1',
             'B': '8', 'S': '5', 'G': '6', 'Z': '2'}


def _fix_ocr_chars(text: str) -> str:
    """Fix letter/digit mix-ups only inside digit-heavy tokens.

    "1O/2O/26" becomes "10/20/26", but month names such as "OCT" are left
    alone because they are not mostly digits.
    """
    def fix(tok: str) -> str:
        core = re.sub(r'[\/\-\.,:]', '', tok)
        if len(core) < 2:
            return tok
        digits = sum(c.isdigit() for c in core)
        if digits / len(core) >= 0.6:
            return ''.join(OCR_FIXES.get(c, c) for c in tok)
        return tok

    return ' '.join(fix(t) for t in text.split())


def _prepare(text: str) -> str:
    t = text.upper().replace('\n', ' ')
    t = re.sub(r'[‐-―]', '-', t)          # unicode dashes
    t = re.sub(r'(?<=[A-Z])[:;](?=\S)', ': ', t)     # "EXP:10/20" -> "EXP: 10/20"
    t = _fix_ocr_chars(t)
    # Digits misread inside month names: 0CT -> OCT, N0V -> NOV ...
    for bad, good in MONTH_OCR_FIXES.items():
        t = re.sub(r'(?<![A-Z0-9])' + bad + r'(?=[A-Z\s\.\d]|$)', good, t)
    return t


MONTH_OCR_FIXES = {'0CT': 'OCT', 'N0V': 'NOV', '5EP': 'SEP', 'AU6': 'AUG',
                   'JU1': 'JUL', 'A6O': 'AGO', 'A60': 'AGO'}


# ---------------------------------------------------------------- results
@dataclass
class DateMatch:
    iso: str            # YYYY-MM-DD
    raw: str            # the text that was read, as printed
    kind: str | None    # 'EXPIRY', 'MFG' or None when unlabeled
    fmt: str            # which format matched
    ambiguous: bool = False   # e.g. 05/06/26 could be May 6 or June 5


# Higher = more trustworthy shape of date.
FORMAT_RANK = {
    'iso': 40, 'month_name': 40, 'numeric': 30, 'compact8': 25,
    'month_year': 20, 'compact6': 10, 'julian': 0,
}

# --------------------------------------------------------------- helpers


def _year(y: str) -> int:
    n = int(y)
    return n + 2000 if n < 100 else n


def _make(y, m, d):
    try:
        return date(y, m, d)
    except ValueError:
        return None


def _end_of_month(y, m):
    if not 1 <= m <= 12:
        return None
    return date(y, m, calendar.monthrange(y, m)[1])


def _plausible(d: date | None, today: date, years_back: int = 3) -> bool:
    return (d is not None
            and today - timedelta(days=years_back * 366) <= d <= today + timedelta(days=10 * 366))


# A date printed right after EXP / BEST BY is trusted even when it is long
# past (an old box really is expired). Unlabeled dates must be recent.
LABELED_YEARS_BACK = 30


def _plausible_yy(yy: int, today: date) -> bool:
    """Is a 2-digit number likely a year on a label (last year .. +10)?"""
    return today.year - 1 <= 2000 + yy <= today.year + 10


def _infer_year(m, d, today):
    """Month and day with no year: the next time that date comes around."""
    for y in (today.year, today.year + 1):
        cand = _make(y, m, d)
        if cand and cand >= today - timedelta(days=60):
            return cand
    return None


def _day_month(a: int, b: int):
    """Order two numbers as (month, day). US month-first unless impossible."""
    if a > 12 and b <= 12:
        return b, a, False
    return a, b, (a <= 12 and b <= 12 and a != b)


# ---------------------------------------------------------------- patterns
SEP = r'\s*[\/\-\.]\s*'
NB = r'(?<![\d\/\-\.])'      # not preceded by a digit or separator
NA = r'(?![\d\/\-\.]?\d)'    # not followed by more date digits


def _p_iso(m, today):
    return _make(int(m[1]), int(m[2]), int(m[3])), False


def _p_month_name_dy(m, today):
    mon, d, y = MONTHS[m[1]], int(m[2]), m[3]
    if y is None:
        return _infer_year(mon, d, today), False
    return _make(_year(y), mon, d), False


def _p_month_name_d_mon_y(m, today):
    return _make(_year(m[3]), MONTHS[m[2]], int(m[1])), False


def _p_month_name_y_mon_d(m, today):
    return _make(int(m[1]), MONTHS[m[2]], int(m[3])), False


def _p_mon_two_digits(m, today):
    """OCT 26: a year when it looks like one, otherwise a day."""
    mon, n = MONTHS[m[1]], int(m[2])
    if _plausible_yy(n, today):
        return _end_of_month(2000 + n, mon), False
    if 1 <= n <= 31:
        return _infer_year(mon, n, today), False
    return None, False


def _p_mon_year4(m, today):
    return _end_of_month(int(m[2]), MONTHS[m[1]]), False


def _p_numeric(m, today):
    mon, d, amb = _day_month(int(m[1]), int(m[3]))
    return _make(_year(m[4]), mon, d), amb


def _p_numeric_spaces(m, today):
    mon, d, amb = _day_month(int(m[1]), int(m[2]))
    return _make(_year(m[3]), mon, d), amb


def _p_month_year(m, today):
    mon, y = int(m[1]), m[2]
    if len(y) == 2 and not _plausible_yy(int(y), today):
        return None, False
    return _end_of_month(_year(y), mon), False


def _p_compact8(m, today):
    mon, d, amb = _day_month(int(m[1]), int(m[2]))
    return _make(int(m[3]), mon, d), amb


def _p_compact6(m, today):
    mon, d, amb = _day_month(int(m[1]), int(m[2]))
    return _make(_year(m[3]), mon, d), amb


def _p_julian(m, today):
    y, doy = 2000 + int(m[1]), int(m[2])
    if not 1 <= doy <= 366:
        return None, False
    return _make(y, 1, 1) + timedelta(days=doy - 1), False


# (format name, regex, converter). Order matters: earlier patterns claim
# their text first, so full dates win over the pieces inside them.
PATTERNS = [
    ('iso', NB + r'(20\d{2})' + SEP + r'(\d{1,2})' + SEP + r'(\d{1,2})' + NA, _p_iso),
    ('iso', NB + r'(20\d{2})(0[1-9]|1[0-2])(0[1-9]|[12]\d|3[01])' + NA, _p_iso),
    ('month_name', NB + r'(\d{1,2})(?:ST|ND|RD|TH)?\s*[\/\-\.]?\s*' + MON + r'\s*[,\/\-\.]?\s*(20\d{2}|\d{2})' + NA, _p_month_name_d_mon_y),
    ('month_name', NB + r'(20\d{2})\s*[\/\-\.]?\s*' + MON + r'\s*[\/\-\.]?\s*(\d{1,2})' + NA, _p_month_name_y_mon_d),
    # OCT 2026 must be tried before OCT 20 26, or "OCT2026" reads as Oct 20.
    ('month_year', MON + r'\s*[,\/\-\.]?\s*(20\d{2})' + NA, _p_mon_year4),
    ('month_name', MON + r'\s*[\/\-\.]?\s*(\d{1,2})(?:ST|ND|RD|TH)?\s*[,\/\-\.]?\s*(20\d{2}|\d{2})' + NA, _p_month_name_dy),
    ('month_year', MON + r'\s*[\/\-\.]?\s*(\d{2})' + NA, _p_mon_two_digits),
    ('numeric', NB + r'(\d{1,2})\s*([\/\-\.])\s*(\d{1,2})\s*\2\s*(20\d{2}|\d{2})' + NA, _p_numeric),
    ('numeric', NB + r'(\d{1,2})\s+(\d{1,2})\s+(20\d{2}|\d{2})' + NA, _p_numeric_spaces),
    ('compact8', NB + r'(\d{2})(\d{2})(20\d{2})' + NA, _p_compact8),
    ('month_year', NB + r'(0?[1-9]|1[0-2])' + SEP + r'(20\d{2}|\d{2})' + NA, _p_month_year),
    ('compact6', NB + r'(\d{2})(\d{2})(\d{2})' + NA, _p_compact6),
    ('julian', NB + r'(2\d)(\d{3})' + NA, _p_julian),
]
PATTERNS = [(name, re.compile(rx), fn) for name, rx, fn in PATTERNS]


def _label_for(text: str, start: int, prev_end: int) -> str | None:
    """The keyword printed just before a date: 'EXPIRY', 'MFG' or None."""
    window = text[max(prev_end, start - KEYWORD_WINDOW):start]
    best = None
    for kind, rx in (('EXPIRY', EXPIRY_RE), ('MFG', MFG_RE)):
        for hit in rx.finditer(window):
            if best is None or hit.start() > best[0]:
                best = (hit.start(), kind)
    return best[1] if best else None


# ------------------------------------------------------------- public API


def find_all_dates(text: str, today: date | None = None) -> list[DateMatch]:
    """Every plausible date in the text, in reading order, with its label."""
    today = today or date.today()
    t = _prepare(text or '')
    taken = [False] * len(t)
    found = []
    for name, rx, fn in PATTERNS:
        for m in rx.finditer(t):
            if any(taken[m.start():m.end()]):
                continue
            d, amb = fn(m, today)
            if not _plausible(d, today, LABELED_YEARS_BACK):
                continue
            for i in range(m.start(), m.end()):
                taken[i] = True
            found.append((m.start(), m.end(), m.group(0).strip(), d, name, amb))

    found.sort()
    results, prev_end = [], 0
    for start, end, raw, d, name, amb in found:
        kind = _label_for(t, start, prev_end)
        prev_end = end
        if kind != 'EXPIRY' and not _plausible(d, today):
            continue   # old and unlabeled: more likely a misread than a date
        results.append(DateMatch(d.isoformat(), raw, kind, name, amb))
    return results


def find_expiration(text: str, today: date | None = None) -> DateMatch | None:
    """The expiration date on a label, or None when there isn't one.

    Preference: a date labeled EXP/BEST BY/...; otherwise an unlabeled date
    (the latest one, since expiry comes after manufacture). Manufacture
    dates are never returned. Julian codes are a last resort.
    """
    dates = [d for d in find_all_dates(text, today) if d.kind != 'MFG']
    if not dates:
        return None
    non_julian = [d for d in dates if d.fmt != 'julian']
    pool = non_julian or dates
    return max(pool, key=lambda d: (d.kind == 'EXPIRY', FORMAT_RANK[d.fmt], d.iso))


def only_manufacture_date(text: str, today: date | None = None) -> bool:
    """True when the label shows a MFG date but no expiration date."""
    dates = find_all_dates(text, today)
    return bool(dates) and all(d.kind == 'MFG' for d in dates)


# ----------------------------------------- drop-in replacements for app.py


def extract_date(text: str) -> str | None:
    """Raw expiration text found in OCR output (what app.py stores as 'date')."""
    m = find_expiration(text)
    return m.raw if m else None


def normalize_date(date_str: str | None) -> str | None:
    """Convert a raw date string to YYYY-MM-DD, or None."""
    if not date_str:
        return None
    m = find_expiration(date_str)
    return m.iso if m else None


def detect_label(text: str) -> str | None:
    """'EXPIRY' when an expiration keyword is printed on the label."""
    return 'EXPIRY' if EXPIRY_RE.search(_prepare(text or '')) else None
