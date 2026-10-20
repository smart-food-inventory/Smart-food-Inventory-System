"""Read the expiration date from a phone photo of a food label.

Phone photos are not like the ESP32 crop: the date is usually small, can be
anywhere in the picture, and is often printed sideways. Tesseract reads none
of that well when given the whole photo. So this module:

  1. finds the patches of the photo that look like printed text,
  2. crops each one and enlarges it so letters are ~40 px tall,
  3. tries it upright, rotated left and rotated right,
  4. returns the first EXP/BEST BY date it finds (else any date found).

Every Tesseract call has a time limit, so one photo can never hang the server.
"""
from __future__ import annotations

import time

import cv2
import numpy as np
import pytesseract

import date_parser

MAX_REGIONS = 5          # text patches tried per photo
CALL_TIMEOUT = 8         # seconds per Tesseract call
TOTAL_BUDGET = 45        # seconds for the whole photo
ROTATIONS = [None, cv2.ROTATE_90_CLOCKWISE, cv2.ROTATE_90_COUNTERCLOCKWISE]


def text_regions(gray: np.ndarray, max_regions: int = MAX_REGIONS):
    """Boxes (x, y, w, h) around the densest clusters of text-like edges.

    Edges from print are dense and fine; edges from boxes, shadows and
    backgrounds are sparse. A morphological gradient finds all edges, a
    square closing joins characters into blocks (square, because the text
    may run in either direction), and blocks are ranked by edge density.
    """
    h, w = gray.shape
    grad = cv2.morphologyEx(gray, cv2.MORPH_GRADIENT, np.ones((3, 3), np.uint8))
    _, edges = cv2.threshold(grad, 0, 255, cv2.THRESH_BINARY + cv2.THRESH_OTSU)
    k = max(7, min(w, h) // 50)
    blocks = cv2.morphologyEx(edges, cv2.MORPH_CLOSE, np.ones((k, k), np.uint8))
    contours, _ = cv2.findContours(blocks, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)

    scored = []
    for c in contours:
        x, y, bw, bh = cv2.boundingRect(c)
        area = bw * bh
        if area < 0.001 * w * h or area > 0.6 * w * h or min(bw, bh) < 10:
            continue
        density = cv2.countNonZero(edges[y:y + bh, x:x + bw]) / area
        if density < 0.08:
            continue
        scored.append((density * np.sqrt(area), x, y, bw, bh))
    scored.sort(reverse=True)

    boxes = []
    for _, x, y, bw, bh in scored[:max_regions]:
        pad = int(0.15 * max(bw, bh))
        x0, y0 = max(0, x - pad), max(0, y - pad)
        x1, y1 = min(w, x + bw + pad), min(h, y + bh + pad)
        boxes.append((x0, y0, x1 - x0, y1 - y0))
    return boxes


def _prepare_crop(gray: np.ndarray, box) -> np.ndarray:
    """Crop, then enlarge so the short side is ~200 px (letters ~40 px)."""
    x, y, bw, bh = box
    crop = gray[y:y + bh, x:x + bw]
    scale = min(4.0, max(1.0, 200.0 / min(bw, bh)))
    if scale > 1:
        crop = cv2.resize(crop, None, fx=scale, fy=scale, interpolation=cv2.INTER_CUBIC)
    return cv2.createCLAHE(clipLimit=2.0, tileGridSize=(8, 8)).apply(crop)


def _ocr(img: np.ndarray, psm: int) -> str:
    try:
        return pytesseract.image_to_string(img, config=f'--psm {psm} --oem 3',
                                           timeout=CALL_TIMEOUT)
    except RuntimeError:   # timed out
        return ''


def read_photo(img: np.ndarray, log=print):
    """Return (DateMatch or None, list of texts seen) for a BGR photo."""
    start = time.time()
    gray = cv2.cvtColor(img, cv2.COLOR_BGR2GRAY)
    gray = cv2.medianBlur(gray, 3)
    texts, best = [], None

    def consider(text, where):
        nonlocal best
        if not text.strip():
            return False
        texts.append(text.strip())
        found = date_parser.find_expiration(text)
        log(f'  [PHOTO] {where}: {text.strip()[:60]!r} -> {found.iso if found else None}')
        if found and (best is None or (found.kind == 'EXPIRY' and best.kind != 'EXPIRY')):
            best = found
        return bool(found and found.kind == 'EXPIRY')

    for i, box in enumerate(text_regions(gray)):
        crop = _prepare_crop(gray, box)
        for rot in ROTATIONS:
            if time.time() - start > TOTAL_BUDGET:
                log('  [PHOTO] time budget used up')
                return best, texts
            view = crop if rot is None else cv2.rotate(crop, rot)
            if consider(_ocr(view, 6), f'region {i} rot {rot}'):
                return best, texts

    # Nothing labeled found in the patches: one pass over the whole photo.
    if best is None and time.time() - start < TOTAL_BUDGET:
        whole = cv2.createCLAHE(clipLimit=2.0, tileGridSize=(8, 8)).apply(gray)
        consider(_ocr(whole, 11), 'whole photo')
    return best, texts
