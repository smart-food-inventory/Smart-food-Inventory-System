"""Tests for date_parser: one case per label format we expect to see."""
from datetime import date

import pytest

from date_parser import (detect_label, extract_date, find_all_dates,
                         find_expiration, normalize_date,
                         only_manufacture_date)

TODAY = date(2026, 10, 15)


def iso(text):
    m = find_expiration(text, today=TODAY)
    return m.iso if m else None


@pytest.mark.parametrize('text, expected', [
    # numeric, US month-first
    ('EXP 10/20/2026', '2026-10-20'),
    ('EXP 10/20/26', '2026-10-20'),
    ('USE BY 10-20-26', '2026-10-20'),
    ('BEST BY 10.20.26', '2026-10-20'),
    ('SELL BY 1/5/27', '2027-01-05'),
    ('EXP: 10 20 26', '2026-10-20'),
    ('EXP10/20/26', '2026-10-20'),
    # day-first when the first number cannot be a month
    ('BEST BEFORE 20/10/2026', '2026-10-20'),
    ('31.12.26', '2026-12-31'),
    # ISO and compact
    ('EXP 2026-10-20', '2026-10-20'),
    ('2026/10/20', '2026-10-20'),
    ('BB 20261020', '2026-10-20'),
    ('EXP 102026', '2026-10-20'),
    ('EXP 10202026', '2026-10-20'),
    # month names
    ('BEST BY OCT 20 2026', '2026-10-20'),
    ('BEST BY OCT 20, 2026', '2026-10-20'),
    ('USE BY 20 OCT 2026', '2026-10-20'),
    ('BB 20OCT26', '2026-10-20'),
    ('EXP OCT2026', '2026-10-31'),
    ('BEST IF USED BY OCTOBER 20TH 2026', '2026-10-20'),
    ('EXP 2026 OCT 20', '2026-10-20'),
    ('SEPT 3 2027', '2027-09-03'),
    ('ENJOY BY NOV 05', '2026-11-05'),
    # month + year only -> last day of the month
    ('EXP OCT 26', '2026-10-31'),
    ('EXP 11/2027', '2027-11-30'),
    ('BB 02/28', '2028-02-29'),
    ('EXP 03/27', '2027-03-31'),
    # Spanish month names and keywords
    ('CAD 15 ENE 2027', '2027-01-15'),
    ('CONSUMIR ANTES 05 DIC 26', '2026-12-05'),
    ('VENCE AGO 2027', '2027-08-31'),
    # OCR mix-ups inside numbers
    ('EXP 1O/2O/26', '2026-10-20'),
    ('EXP I0/20/2S', '2025-10-20'),
    ('BEST BY 0CT 20 2026', '2026-10-20'),  # zero read instead of O
    ('BB N0V 05 2026', '2026-11-05'),
    # Julian code, only when nothing else is printed
    ('26293', '2026-10-20'),
    # newlines and unicode dashes from OCR
    ('BEST\nBY\n10–20–26', '2026-10-20'),
])
def test_formats(text, expected):
    assert iso(text) == expected


def test_lowercase_and_extra_words():
    assert iso('best by: oct 20 2026  L2931 08:42') == '2026-10-20'


def test_expiry_wins_over_manufacture_date():
    text = 'MFG 01/10/26 EXP 10/20/26'
    assert iso(text) == '2026-10-20'
    text = 'EXP 10/20/26 PACKED ON 01/10/26'
    assert iso(text) == '2026-10-20'


def test_manufacture_date_alone_is_not_an_expiry():
    text = 'MFG 08/01/2026'
    assert iso(text) is None
    assert only_manufacture_date(text, today=TODAY)
    assert not only_manufacture_date('EXP 10/20/26', today=TODAY)


def test_unlabeled_dates_pick_the_later_one():
    assert iso('01/10/26 10/20/26') == '2026-10-20'


def test_labeled_date_wins_over_later_unlabeled_one():
    assert iso('BB 10/20/26 LOT 12/31/27') == '2026-10-20'


def test_julian_ignored_when_real_date_present():
    assert iso('26001 EXP 10/20/26') == '2026-10-20'


@pytest.mark.parametrize('text', [
    '', 'NET WT 16 OZ (454g)', 'LOT 123456', '13/45/26', 'EXP 99/99/99',
    'CALL 1-800-555-0199',
])
def test_no_date(text):
    assert iso(text) is None


def test_far_past_or_future_dates_are_rejected():
    assert iso('10/20/1999') is None          # unlabeled and old: a misread
    assert iso('EXP 10/20/2099') is None      # too far ahead


def test_old_labeled_expiry_is_kept():
    # A real old box: "EXP: 112002" is Nov 20, 2002 and should read as expired.
    assert iso('EXP: 112002') == '2002-11-20'
    assert iso('| EXP. 112002') == '2002-11-20'
    assert iso('BEST BY 03/15/24') == '2024-03-15'
    assert iso('112002') is None              # same digits, no label: ignored


def test_ambiguous_flag():
    m = find_expiration('EXP 05/06/26', today=TODAY)
    assert m.iso == '2026-05-06' and m.ambiguous
    assert not find_expiration('EXP 10/20/26', today=TODAY).ambiguous


def test_find_all_dates_reports_labels():
    dates = find_all_dates('MFG 01/10/26 EXP 10/20/26', today=TODAY)
    assert [(d.kind, d.iso) for d in dates] == [
        ('MFG', '2026-01-10'), ('EXPIRY', '2026-10-20')]


def test_app_drop_in_functions():
    raw = extract_date('BEST BY OCT 20 2026')
    assert raw == 'OCT 20 2026'
    assert normalize_date('2026-10-20') == '2026-10-20'
    assert normalize_date(None) is None
    assert detect_label('best by oct 20') == 'EXPIRY'
    assert detect_label('NET WT 16 OZ') is None
