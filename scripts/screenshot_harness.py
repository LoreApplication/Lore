#!/usr/bin/env python3
"""Zero-AI screenshot diff, contact-sheet, and HTML gallery harness.

Compares a PR's simulator screenshots against a main baseline, masks iOS
status-bar and home-indicator chrome so clock/signal noise never false-positives,
runs cheap quality checks, and writes a compact report any teammate or agent
can read without downloading full-resolution PNGs.

Dependencies: Python 3 + Pillow.

Usage:
  python3 scripts/screenshot_harness.py --pr-dir shots --baseline-dir baseline --out report
  python3 scripts/screenshot_harness.py --pr-dir shots --out report   # missing baseline: all new
"""

from __future__ import annotations

import argparse
import base64
import html
import json
import re
import sys
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Iterable

from PIL import Image, ImageChops, ImageDraw, ImageFont, ImageStat

IMAGE_SUFFIXES = {".png", ".jpg", ".jpeg", ".webp"}
NUMBER_PREFIX = re.compile(r"^\d+-")
# Fractions of image height. 7% covers the Dynamic Island / status bar on
# current iPhones; 4.5% covers the home-indicator strip.
STATUS_BAR_FRAC = 0.07
HOME_INDICATOR_FRAC = 0.045
PIXEL_THRESHOLD = 12
CHANGED_RATIO = 0.0015  # 0.15% of unmasked pixels
BLANK_VARIANCE = 8.0
# A blank frame has at least this share of pixels within 6 grey levels of its main colour.
BLANK_UNIFORM_FRACTION = 0.995
SHEET_PHONE_HEIGHT = 420
SHEET_GAP = 12
SHEET_HEADER = 44
SHEET_LABEL = 22
COMMENT_MARKER = "<!-- lore-screenshot-diff-report -->"
MAX_COMMENT_ROWS = 40
MAX_CONTACT_SHEETS = 40
# A baseline with fewer than half the PR's screens is treated as stale/partial
# (for example an old workflow_dispatch on main with a shorter screen list).
MIN_BASELINE_COVERAGE = 0.5


@dataclass
class ScreenResult:
    key: str
    status: str  # unchanged | changed | new | missing | flagged
    percent_changed: float = 0.0
    flags: list[str] = field(default_factory=list)
    baseline_path: str | None = None
    pr_path: str | None = None
    contact_sheet: str | None = None
    width: int | None = None
    height: int | None = None


def screen_key(path: Path, root: Path) -> str:
    """Stable id: '<size-folder>/<screen-name>' with the NN- prefix stripped."""
    rel = path.relative_to(root)
    stem = NUMBER_PREFIX.sub("", path.stem)
    parent = rel.parent.as_posix()
    if parent in (".", ""):
        return stem
    return f"{parent}/{stem}"


def iter_images(root: Path) -> Iterable[Path]:
    if not root.is_dir():
        return []
    files = [
        p
        for p in root.rglob("*")
        if p.is_file() and p.suffix.lower() in IMAGE_SUFFIXES
    ]
    return sorted(files)


def index_screens(root: Path | None) -> dict[str, Path]:
    if root is None or not root.is_dir():
        return {}
    indexed: dict[str, Path] = {}
    for path in iter_images(root):
        key = screen_key(path, root)
        # First file wins; numbered duplicates of the same screen are ignored.
        indexed.setdefault(key, path)
    return indexed


def load_image(path: Path) -> Image.Image | None:
    try:
        with Image.open(path) as im:
            im.load()
            return im.convert("RGB")
    except Exception:
        return None


def mask_chrome(image: Image.Image) -> Image.Image:
    """Paint status bar and home indicator with a constant so they never diff."""
    masked = image.copy()
    draw = ImageDraw.Draw(masked)
    w, h = masked.size
    top = max(1, int(round(h * STATUS_BAR_FRAC)))
    bottom = max(1, int(round(h * HOME_INDICATOR_FRAC)))
    draw.rectangle((0, 0, w, top), fill=(0, 0, 0))
    draw.rectangle((0, h - bottom, w, h), fill=(0, 0, 0))
    return masked


def chrome_box(size: tuple[int, int]) -> tuple[int, int]:
    w, h = size
    top = max(1, int(round(h * STATUS_BAR_FRAC)))
    bottom = max(1, int(round(h * HOME_INDICATOR_FRAC)))
    return top, bottom


def is_blank(image: Image.Image) -> bool:
    # Judge only the app area: the status bar (clock, Dynamic Island, icons) and the
    # home indicator put detail on an otherwise empty white or black frame, which used
    # to hide blank captures (e.g. #370 large/log-discard-reopen).
    w, h = image.size
    top, bottom = chrome_box(image.size)
    if h - top - bottom > 0:
        image = image.crop((0, top, w, h - bottom))
    # Faint but real screens (e.g. motion-strings, variance about 7) have low variance
    # yet clearly visible content, so low variance alone is not enough: nearly every
    # pixel must also match the frame's main colour.
    histogram = image.convert("L").histogram()
    total = sum(histogram) or 1
    modal = max(range(256), key=lambda v: histogram[v])
    near = sum(histogram[max(0, modal - 6): modal + 7])
    if near / total < BLANK_UNIFORM_FRACTION:
        return False
    stat = ImageStat.Stat(image)
    variance = sum(stat.var) / max(1, len(stat.var))
    if variance < BLANK_VARIANCE:
        return True
    # Near-solid frames: very few distinct colours after a coarse quantize.
    sample = image.resize((64, 64))
    colors = sample.getcolors(64 * 64) or []
    return len(colors) <= 2


def aspect_ratio(image: Image.Image) -> float:
    w, h = image.size
    return w / h if h else 0.0


def diff_images(
    baseline: Image.Image, pr: Image.Image
) -> tuple[float, Image.Image]:
    """Return (percent changed of unmasked pixels, highlight image)."""
    a = mask_chrome(baseline)
    b = mask_chrome(pr)
    delta = ImageChops.difference(a, b)
    # A pixel counts as changed if any channel exceeds the threshold.
    bands = delta.split()
    mask = bands[0].point(lambda p: 255 if p > PIXEL_THRESHOLD else 0)
    for band in bands[1:]:
        mask = ImageChops.lighter(
            mask, band.point(lambda p: 255 if p > PIXEL_THRESHOLD else 0)
        )
    w, h = a.size
    top, bottom = chrome_box(a.size)
    unmasked = w * max(0, h - top - bottom)
    changed = 0
    if unmasked:
        crop = mask.crop((0, top, w, h - bottom))
        changed = crop.histogram()[255]
    percent = (100.0 * changed / unmasked) if unmasked else 0.0

    highlight = pr.copy()
    red = Image.new("RGB", pr.size, (220, 32, 32))
    overlay = Image.composite(red, highlight, mask)
    highlight = Image.blend(highlight, overlay, 0.55)
    # Keep chrome visible but dimmed so the sheet still looks like a phone.
    return percent, highlight


def quality_flags(path: Path, image: Image.Image | None) -> list[str]:
    flags: list[str] = []
    if image is None:
        flags.append("corrupt")
        return flags
    if is_blank(image):
        flags.append("blank")
    return flags


def _font(size: int = 14) -> ImageFont.ImageFont:
    try:
        return ImageFont.load_default(size=size)
    except TypeError:
        return ImageFont.load_default()


def _fit(image: Image.Image, height: int) -> Image.Image:
    w, h = image.size
    if h <= 0:
        return image
    scale = height / h
    new_size = (max(1, int(round(w * scale))), height)
    return image.resize(new_size, Image.Resampling.LANCZOS)


def _placeholder(size: tuple[int, int], label: str) -> Image.Image:
    im = Image.new("RGB", size, (40, 40, 44))
    draw = ImageDraw.Draw(im)
    draw.text((12, size[1] // 2 - 8), label, fill=(220, 220, 220), font=_font(16))
    return im


def badge_for(result: ScreenResult) -> str:
    if result.flags:
        return ",".join(result.flags)
    return result.status


def make_contact_sheet(
    result: ScreenResult,
    baseline: Image.Image | None,
    pr: Image.Image | None,
    highlight: Image.Image | None,
) -> Image.Image:
    phone_h = SHEET_PHONE_HEIGHT
    panels: list[tuple[str, Image.Image]] = []
    ref = pr or baseline
    if ref is None:
        ref = Image.new("RGB", (200, phone_h), (30, 30, 30))
    fitted_ref = _fit(ref, phone_h)
    pw, ph = fitted_ref.size

    def panel(img: Image.Image | None, missing: str) -> Image.Image:
        if img is None:
            return _placeholder((pw, ph), missing)
        return _fit(img, phone_h)

    panels.append(("Baseline", panel(baseline, "no baseline")))
    panels.append(("PR", panel(pr, "missing")))
    panels.append(("Diff", panel(highlight if highlight is not None else pr, "n/a")))

    width = SHEET_GAP + sum(p.size[0] + SHEET_GAP for _, p in panels)
    height = SHEET_HEADER + SHEET_LABEL + phone_h + SHEET_GAP
    sheet = Image.new("RGB", (width, height), (18, 18, 20))
    draw = ImageDraw.Draw(sheet)
    title = (
        f"{result.key}   {result.percent_changed:.2f}% changed   [{badge_for(result)}]"
    )
    draw.text((SHEET_GAP, 12), title, fill=(240, 240, 240), font=_font(16))
    x = SHEET_GAP
    y = SHEET_HEADER
    for label, img in panels:
        draw.text((x, y), label, fill=(180, 180, 186), font=_font(13))
        sheet.paste(img, (x, y + SHEET_LABEL))
        x += img.size[0] + SHEET_GAP
    return sheet


def compare_dirs(pr_dir: Path, baseline_dir: Path | None) -> list[ScreenResult]:
    """Compare every screen. Images are loaded one pair at a time and dropped again:
    keeping every decoded screenshot (and its diff highlight) for the contact sheets
    used ~20 GB on #370's sim-full set, which killed the 16 GB Ubuntu diff runner."""
    pr_index = index_screens(pr_dir)
    baseline_missing = baseline_dir is None or not baseline_dir.is_dir() or not index_screens(baseline_dir)
    base_index = {} if baseline_missing else index_screens(baseline_dir)

    keys = sorted(set(pr_index) | set(base_index))
    results: list[ScreenResult] = []

    for key in keys:
        base_path = base_index.get(key)
        pr_path = pr_index.get(key)
        result = ScreenResult(
            key=key,
            status="unchanged",
            baseline_path=str(base_path) if base_path else None,
            pr_path=str(pr_path) if pr_path else None,
        )

        base_im = load_image(base_path) if base_path else None
        pr_im = load_image(pr_path) if pr_path else None

        if pr_path:
            result.flags.extend(quality_flags(pr_path, pr_im))
            if pr_im is not None:
                result.width, result.height = pr_im.size
        elif base_path:
            # Missing from the PR: still inspect the baseline for corrupt files.
            if base_im is None:
                result.flags.append("corrupt")

        if baseline_missing:
            if pr_path is None:
                continue
            result.status = "new"
            result.flags.append("new")
            if "corrupt" in result.flags or "blank" in result.flags:
                result.status = "flagged"
            results.append(result)
            continue

        if pr_path is None:
            result.status = "missing"
            result.flags.append("missing")
            results.append(result)
            continue

        if base_path is None:
            result.status = "new"
            result.flags.append("new")
            if "corrupt" in result.flags or "blank" in result.flags:
                result.status = "flagged"
            results.append(result)
            continue

        if pr_im is None or base_im is None:
            result.status = "flagged"
            if pr_im is None and "corrupt" not in result.flags:
                result.flags.append("corrupt")
            results.append(result)
            continue

        if pr_im.size != base_im.size:
            result.flags.append("resolution")
            if abs(aspect_ratio(pr_im) - aspect_ratio(base_im)) > 0.01:
                result.flags.append("aspect-ratio")
            result.status = "flagged"
            results.append(result)
            continue

        percent, _highlight = diff_images(base_im, pr_im)
        result.percent_changed = round(percent, 4)
        if percent / 100.0 > CHANGED_RATIO:
            result.status = "changed"
        if result.flags:
            result.status = "flagged"
        results.append(result)

    return results


def counts(results: list[ScreenResult]) -> dict[str, int]:
    changed = sum(1 for r in results if r.status == "changed")
    unchanged = sum(1 for r in results if r.status == "unchanged")
    flagged = sum(1 for r in results if r.status == "flagged")
    new = sum(1 for r in results if r.status == "new" or "new" in r.flags)
    missing = sum(1 for r in results if r.status == "missing" or "missing" in r.flags)
    return {
        "changed": changed,
        "unchanged": unchanged,
        "flagged": flagged,
        "new": new,
        "missing": missing,
        "total": len(results),
    }


def needs_sheet(result: ScreenResult) -> bool:
    return result.status != "unchanged" or bool(result.flags)


def sheet_priority(result: ScreenResult) -> tuple[int, str]:
    order = {"flagged": 0, "changed": 1, "missing": 2, "new": 3}
    return (order.get(result.status, 4), result.key)


def baseline_coverage_ok(pr_dir: Path, baseline_dir: Path | None) -> bool:
    if baseline_dir is None or not baseline_dir.is_dir():
        return False
    pr_n = len(index_screens(pr_dir))
    base_n = len(index_screens(baseline_dir))
    if base_n == 0:
        return False
    if pr_n >= 10 and base_n < pr_n * MIN_BASELINE_COVERAGE:
        return False
    return True


def write_summary_md(path: Path, summary: dict) -> None:
    c = summary["counts"]
    lines = [
        COMMENT_MARKER,
        "## Screenshot diff",
        "",
        f"**{c['changed']} changed**, **{c['unchanged']} unchanged**, "
        f"**{c['flagged']} flagged**"
        f" ({c['new']} new, {c['missing']} missing, {c['total']} screens).",
        "",
    ]
    if summary.get("baseline_missing"):
        reason = summary.get("baseline_note") or (
            "No `main` baseline was available, so every PR screen is marked new."
        )
        lines.append(reason)
        lines.append("")
    notable = [s for s in summary["screens"] if s["status"] != "unchanged" or s["flags"]]
    if notable:
        lines.append("| Screen | Status | % changed | Flags |")
        lines.append("| --- | --- | ---: | --- |")
        shown = notable[:MAX_COMMENT_ROWS]
        for s in shown:
            flags = ", ".join(s["flags"]) if s["flags"] else "—"
            lines.append(
                f"| `{s['key']}` | {s['status']} | {s['percent_changed']:.2f} | {flags} |"
            )
        extra = len(notable) - len(shown)
        if extra:
            lines.append(f"| … | {extra} more |  | see `summary.json` |")
        lines.append("")
    else:
        lines.append("Every compared screen matches the baseline after chrome masking.")
        lines.append("")
    lines.append(
        "Download the lightweight report (contact sheets + this summary, no full-res PNGs):"
    )
    lines.append("")
    lines.append("```sh")
    lines.append("scripts/fetch-pr-screenshots.sh <pr-number>")
    lines.append("```")
    lines.append("")
    path.write_text("\n".join(lines), encoding="utf-8")


def write_html(path: Path, summary: dict, sheets: dict[str, Path], out_dir: Path) -> None:
    c = summary["counts"]
    cards = []
    for s in summary["screens"]:
        if s["status"] == "unchanged" and not s["flags"]:
            continue
        sheet_name = s.get("contact_sheet")
        img_tag = ""
        if sheet_name:
            sheet_path = out_dir / sheet_name
            if sheet_path.is_file():
                b64 = base64.b64encode(sheet_path.read_bytes()).decode("ascii")
                img_tag = (
                    f'<img alt="{html.escape(s["key"])}" '
                    f'src="data:image/png;base64,{b64}" />'
                )
        flags = ", ".join(s["flags"]) if s["flags"] else "—"
        cards.append(
            "<article class='card'>"
            f"<h2>{html.escape(s['key'])}</h2>"
            f"<p class='meta'>{html.escape(s['status'])} · "
            f"{s['percent_changed']:.2f}% · {html.escape(flags)}</p>"
            f"{img_tag}"
            "</article>"
        )
    body = "\n".join(cards) or "<p>No changed, new, missing, or flagged screens.</p>"
    baseline_note = (
        f"<p class='note'>{html.escape(summary.get('baseline_note') or 'No main baseline was available; every PR screen is marked new.')}</p>"
        if summary.get("baseline_missing")
        else ""
    )
    doc = f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>Screenshot diff report</title>
  <style>
    :root {{ color-scheme: dark; }}
    body {{ margin: 0; font: 15px/1.45 -apple-system, BlinkMacSystemFont, sans-serif;
           background: #111; color: #eee; }}
    header {{ padding: 20px 16px 8px; }}
    h1 {{ font-size: 20px; margin: 0 0 8px; }}
    .counts {{ color: #ccc; }}
    .note {{ color: #f0c36d; }}
    main {{ padding: 8px 16px 32px; display: grid; gap: 16px; }}
    .card {{ background: #1b1b1e; border-radius: 12px; padding: 12px; }}
    .card h2 {{ font-size: 15px; margin: 0 0 4px; word-break: break-all; }}
    .meta {{ margin: 0 0 8px; color: #aaa; font-size: 13px; }}
    img {{ width: 100%; height: auto; border-radius: 8px; background: #000; }}
  </style>
</head>
<body>
  <header>
    <h1>Screenshot diff report</h1>
    <p class="counts">{c['changed']} changed · {c['unchanged']} unchanged · {c['flagged']} flagged
      · {c['new']} new · {c['missing']} missing · {c['total']} screens</p>
    {baseline_note}
  </header>
  <main>
    {body}
  </main>
</body>
</html>
"""
    path.write_text(doc, encoding="utf-8")


def run(pr_dir: Path, baseline_dir: Path | None, out_dir: Path) -> dict:
    out_dir.mkdir(parents=True, exist_ok=True)
    sheets_dir = out_dir / "contact-sheets"
    sheets_dir.mkdir(parents=True, exist_ok=True)

    baseline_missing = not baseline_coverage_ok(pr_dir, baseline_dir)
    baseline_note = None
    if baseline_dir is None or not baseline_dir.is_dir() or not any(iter_images(baseline_dir)):
        baseline_note = "No `main` baseline was available, so every PR screen is marked new."
    elif baseline_missing:
        pr_n = len(index_screens(pr_dir))
        base_n = len(index_screens(baseline_dir))
        baseline_note = (
            f"The `main` baseline looks incomplete ({base_n} screens vs {pr_n} on this PR), "
            "so every PR screen is marked new."
        )
    base_dir = None if baseline_missing else baseline_dir
    results = compare_dirs(pr_dir, base_dir)

    sheet_paths: dict[str, Path] = {}
    sheet_candidates = sorted((r for r in results if needs_sheet(r)), key=sheet_priority)
    for result in sheet_candidates[:MAX_CONTACT_SHEETS]:
        # Reload only the (at most MAX_CONTACT_SHEETS) screens that get a sheet.
        base_im = (
            load_image(Path(result.baseline_path))
            if base_dir is not None and result.baseline_path
            else None
        )
        pr_im = load_image(Path(result.pr_path)) if result.pr_path else None
        highlight = pr_im
        if (
            base_im is not None
            and pr_im is not None
            and base_im.size == pr_im.size
        ):
            _percent, highlight = diff_images(base_im, pr_im)
        sheet = make_contact_sheet(result, base_im, pr_im, highlight)
        safe = result.key.replace("/", "__")
        dest = sheets_dir / f"{safe}.png"
        sheet.save(dest, format="PNG", optimize=True)
        result.contact_sheet = f"contact-sheets/{safe}.png"
        sheet_paths[result.key] = dest

    summary = {
        "baseline_missing": baseline_missing,
        "baseline_note": baseline_note,
        "counts": counts(results),
        "screens": [asdict(r) for r in results],
        "contact_sheets_written": len(sheet_paths),
        "contact_sheets_capped": max(0, len(sheet_candidates) - len(sheet_paths)),
    }
    (out_dir / "summary.json").write_text(
        json.dumps(summary, indent=2) + "\n", encoding="utf-8"
    )
    write_summary_md(out_dir / "summary.md", summary)
    write_html(out_dir / "report.html", summary, sheet_paths, out_dir)
    return summary


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pr-dir", required=True, type=Path, help="PR screenshots directory")
    parser.add_argument(
        "--baseline-dir",
        type=Path,
        default=None,
        help="main baseline screenshots (optional; missing means every screen is new)",
    )
    parser.add_argument("--out", required=True, type=Path, help="output report directory")
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    if not args.pr_dir.is_dir():
        print(f"PR directory not found: {args.pr_dir}", file=sys.stderr)
        return 2
    summary = run(args.pr_dir, args.baseline_dir, args.out)
    c = summary["counts"]
    print(
        f"{c['changed']} changed, {c['unchanged']} unchanged, {c['flagged']} flagged "
        f"({c['new']} new, {c['missing']} missing, {c['total']} screens)"
    )
    print(f"Wrote {args.out / 'report.html'}, summary.json, summary.md")
    return 0


if __name__ == "__main__":
    sys.exit(main())
