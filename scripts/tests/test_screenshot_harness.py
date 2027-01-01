#!/usr/bin/env python3
"""Offline synthetic-PNG tests for scripts/screenshot_harness.py."""

from __future__ import annotations

import json
import sys
import tempfile
import unittest
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))

import screenshot_harness as harness  # noqa: E402

# Phone-like canvas so chrome masking has real pixels to cover.
W, H = 180, 390


def phone(color=(32, 96, 160), clock=(240, 240, 240), body_mark=None) -> Image.Image:
    im = Image.new("RGB", (W, H), color)
    draw = ImageDraw.Draw(im)
    # Status-bar clock blob (inside the masked top strip).
    draw.rectangle((12, 6, 48, 18), fill=clock)
    # Home indicator blob (inside the masked bottom strip).
    draw.rounded_rectangle((70, H - 12, 110, H - 6), radius=2, fill=(230, 230, 230))
    # Real UI content below the status bar.
    draw.rectangle((20, 80, 160, 200), fill=(250, 250, 250))
    draw.rectangle((20, 220, 160, 260), fill=(20, 20, 20))
    if body_mark:
        draw.rectangle(body_mark, fill=(220, 40, 40))
    return im


def save(im: Image.Image, path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    im.save(path, format="PNG")


class ScreenshotHarnessTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.pr = self.root / "pr"
        self.base = self.root / "baseline"
        self.out = self.root / "out"

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def run_harness(self, baseline: Path | None = None) -> dict:
        return harness.run(self.pr, baseline if baseline is not None else self.base, self.out)

    def screen(self, summary: dict, key: str) -> dict:
        for item in summary["screens"]:
            if item["key"] == key:
                return item
        self.fail(f"missing screen {key} in {summary['screens']}")

    def test_identical_screens_are_unchanged(self) -> None:
        save(phone(), self.base / "large" / "01-who.png")
        save(phone(), self.pr / "large" / "01-who.png")
        summary = self.run_harness()
        self.assertEqual(summary["counts"]["unchanged"], 1)
        self.assertEqual(summary["counts"]["changed"], 0)
        self.assertEqual(self.screen(summary, "large/who")["status"], "unchanged")
        sheets = list((self.out / "contact-sheets").glob("*.png"))
        self.assertEqual(sheets, [])

    def test_status_bar_clock_change_is_unchanged(self) -> None:
        save(phone(clock=(240, 240, 240)), self.base / "large" / "02-feed.png")
        save(phone(clock=(10, 200, 40)), self.pr / "large" / "02-feed.png")
        summary = self.run_harness()
        item = self.screen(summary, "large/feed")
        self.assertEqual(item["status"], "unchanged")
        self.assertEqual(summary["counts"]["changed"], 0)
        self.assertLess(item["percent_changed"], 0.15)

    def test_real_ui_diff_is_changed(self) -> None:
        save(phone(), self.base / "large" / "03-log.png")
        save(phone(body_mark=(30, 100, 90, 150)), self.pr / "large" / "03-log.png")
        summary = self.run_harness()
        item = self.screen(summary, "large/log")
        self.assertEqual(item["status"], "changed")
        self.assertGreater(item["percent_changed"], 0.15)
        self.assertEqual(summary["counts"]["changed"], 1)
        self.assertTrue((self.out / item["contact_sheet"]).is_file())

    def test_blank_frame_is_flagged(self) -> None:
        save(phone(), self.base / "large" / "04-blank.png")
        save(Image.new("RGB", (W, H), (255, 255, 255)), self.pr / "large" / "04-blank.png")
        summary = self.run_harness()
        item = self.screen(summary, "large/blank")
        self.assertEqual(item["status"], "flagged")
        self.assertIn("blank", item["flags"])
        self.assertEqual(summary["counts"]["flagged"], 1)

    def test_blank_frame_with_status_bar_is_flagged(self) -> None:
        # A white capture whose only detail is the status bar and home indicator
        # (like #370 large/log-discard-reopen) must still be flagged blank.
        save(phone(), self.base / "large" / "04-blank.png")
        blank = Image.new("RGB", (W, H), (255, 255, 255))
        draw = ImageDraw.Draw(blank)
        draw.rectangle((12, 6, 48, 18), fill=(0, 0, 0))  # clock
        draw.rounded_rectangle((70, 2, 110, 20), radius=6, fill=(0, 0, 0))  # island
        draw.rectangle((130, 8, 168, 16), fill=(20, 20, 20))  # signal and battery
        draw.rounded_rectangle((70, H - 12, 110, H - 6), radius=2, fill=(0, 0, 0))
        self.assertFalse(harness.is_blank(phone()))
        self.assertTrue(harness.is_blank(blank))
        save(blank, self.pr / "large" / "04-blank.png")
        summary = self.run_harness()
        item = self.screen(summary, "large/blank")
        self.assertEqual(item["status"], "flagged")
        self.assertIn("blank", item["flags"])

    def test_corrupt_image_is_flagged(self) -> None:
        save(phone(), self.base / "large" / "05-bad.png")
        bad = self.pr / "large" / "05-bad.png"
        bad.parent.mkdir(parents=True, exist_ok=True)
        bad.write_bytes(b"this is not a png")
        summary = self.run_harness()
        item = self.screen(summary, "large/bad")
        self.assertEqual(item["status"], "flagged")
        self.assertIn("corrupt", item["flags"])

    def test_new_screen(self) -> None:
        save(phone(), self.base / "large" / "01-who.png")
        save(phone(), self.pr / "large" / "01-who.png")
        save(phone(), self.pr / "large" / "09-fresh.png")
        summary = self.run_harness()
        item = self.screen(summary, "large/fresh")
        self.assertEqual(item["status"], "new")
        self.assertIn("new", item["flags"])
        self.assertEqual(summary["counts"]["new"], 1)

    def test_missing_screen(self) -> None:
        save(phone(), self.base / "large" / "01-who.png")
        save(phone(), self.base / "large" / "02-gone.png")
        save(phone(), self.pr / "large" / "01-who.png")
        summary = self.run_harness()
        item = self.screen(summary, "large/gone")
        self.assertEqual(item["status"], "missing")
        self.assertIn("missing", item["flags"])
        self.assertEqual(summary["counts"]["missing"], 1)

    def test_missing_baseline_marks_all_new(self) -> None:
        save(phone(), self.pr / "large" / "01-who.png")
        save(phone(), self.pr / "large" / "02-feed.png")
        summary = harness.run(self.pr, self.root / "no-such-baseline", self.out)
        self.assertTrue(summary["baseline_missing"])
        self.assertEqual(summary["counts"]["new"], 2)
        self.assertEqual(summary["counts"]["unchanged"], 0)

    def test_numbered_prefix_does_not_break_matching(self) -> None:
        save(phone(), self.base / "large" / "11-who.png")
        save(phone(), self.pr / "large" / "04-who.png")
        summary = self.run_harness()
        self.assertEqual(self.screen(summary, "large/who")["status"], "unchanged")

    def test_resolution_mismatch_is_flagged(self) -> None:
        save(phone(), self.base / "large" / "01-who.png")
        save(phone().resize((W, H + 20)), self.pr / "large" / "01-who.png")
        summary = self.run_harness()
        item = self.screen(summary, "large/who")
        self.assertEqual(item["status"], "flagged")
        self.assertIn("resolution", item["flags"])

    def test_contact_sheet_and_reports(self) -> None:
        save(phone(), self.base / "large" / "01-who.png")
        save(phone(body_mark=(40, 110, 120, 180)), self.pr / "large" / "01-who.png")
        save(phone(), self.base / "accessibility-extra-large" / "01-who.png")
        save(phone(), self.pr / "accessibility-extra-large" / "01-who.png")
        summary = self.run_harness()
        self.assertTrue((self.out / "summary.json").is_file())
        self.assertTrue((self.out / "summary.md").is_file())
        self.assertTrue((self.out / "report.html").is_file())
        loaded = json.loads((self.out / "summary.json").read_text())
        self.assertEqual(loaded["counts"]["changed"], 1)
        self.assertEqual(loaded["counts"]["unchanged"], 1)
        self.assertEqual(loaded["counts"]["new"], 0)
        md = (self.out / "summary.md").read_text()
        self.assertIn("1 changed", md)
        self.assertIn("lore-screenshot-diff-report", md)
        html = (self.out / "report.html").read_text()
        self.assertIn("data:image/png;base64,", html)
        self.assertIn("large/who", html)
        with Image.open(self.out / "contact-sheets" / "large__who.png") as sheet:
            self.assertGreater(sheet.size[0], sheet.size[1] // 2)
        # Unchanged screens stay out of the gallery.
        self.assertNotIn("accessibility-extra-large/who", html)

    def test_incomplete_baseline_marks_all_new(self) -> None:
        save(phone(), self.base / "large" / "01-who.png")
        for i in range(10):
            save(phone(), self.pr / "large" / f"{i:02d}-screen{i}.png")
        summary = self.run_harness()
        self.assertTrue(summary["baseline_missing"])
        self.assertEqual(summary["counts"]["new"], 10)
        self.assertEqual(summary["counts"]["unchanged"], 0)
        self.assertIn("incomplete", summary["baseline_note"])

    def test_summary_md_caps_long_tables(self) -> None:
        for i in range(45):
            save(phone(), self.pr / "large" / f"{i:02d}-screen{i}.png")
        summary = harness.run(self.pr, self.root / "missing", self.out)
        md = (self.out / "summary.md").read_text()
        self.assertEqual(summary["counts"]["new"], 45)
        self.assertIn("more", md)
        self.assertLessEqual(md.count("\n| `"), harness.MAX_COMMENT_ROWS)

    def test_cli_exit_zero(self) -> None:
        save(phone(), self.base / "large" / "01-who.png")
        save(phone(), self.pr / "large" / "01-who.png")
        rc = harness.main(
            ["--pr-dir", str(self.pr), "--baseline-dir", str(self.base), "--out", str(self.out)]
        )
        self.assertEqual(rc, 0)


class ScreenshotCaptureRetryTests(unittest.TestCase):
    """Run the capture function with a simulated simulator; no Xcode needed."""

    def capture(self, states):
        import subprocess
        import os

        script = (ROOT / "scripts/ci-screenshots.sh").read_text()
        start = script.index("shoot() {")
        if "looks_blank() {" in script:
            start = script.index("looks_blank() {")
        end = script.index("# A first launch on a new simulator is slow;")
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            save(Image.new("RGB", (W, H), (20, 19, 18)), root / "blank.png")
            from PIL import PngImagePlugin
            info = PngImagePlugin.PngInfo()
            info.add_text("fixture", "0" * 100000)
            phone().save(root / "good.png", pnginfo=info)
            driver = r"""
set -euo pipefail
UDID=sim
BUNDLE_ID=app
captures=0
wait_for() { echo 8; }
sleep() { echo "sleep $1" >> "$TMP_TEST/calls"; }
stat() { wc -c < "$3" | tr -d ' '; }
xcrun() {
  echo "$*" >> "$TMP_TEST/calls"
  if [[ "$2" == io ]]; then
    local state
    state=$(sed -n "$((captures + 1))p" "$TMP_TEST/states")
    [[ -n "$state" ]] || state=blank
    captures=$((captures + 1))
    cp "$TMP_TEST/$state.png" "$6"
  fi
}
"""
            driver += chr(10) + script[start:end] + chr(10) + 'shoot log-discard "$TMP_TEST/result.png"' + chr(10)
            (root / "states").write_text("\n".join(states) + "\n")
            env = dict(os.environ, TMP_TEST=str(root))
            result = subprocess.run(["bash", "-c", driver], env=env, text=True, capture_output=True)
            self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
            calls = (root / "calls").read_text().splitlines()
            image = harness.load_image(root / "result.png")
            self.assertIsNotNone(image, calls)
            return calls, harness.is_blank(image), result.stdout

    def counts(self, calls):
        return (
            sum(c.startswith("simctl launch ") for c in calls),
            sum(c.startswith("simctl io ") for c in calls),
        )

    def test_capture_success_needs_no_retry(self):
        calls, blank, _ = self.capture(["good"])
        self.assertFalse(blank)
        self.assertEqual(self.counts(calls), (1, 1))

    def test_capture_recovers_after_longer_wait(self):
        calls, blank, _ = self.capture(["blank", "blank", "good"])
        self.assertFalse(blank)
        self.assertEqual(self.counts(calls), (1, 3))

    def test_capture_relaunches_scenario_when_still_blank(self):
        calls, blank, _ = self.capture(["blank", "blank", "blank", "good"])
        self.assertFalse(blank)
        self.assertEqual(self.counts(calls), (2, 4))
        self.assertIn("simctl launch --terminate-running-process sim app -LoreShotScreen log-discard", calls)

    def test_capture_persistent_blank_stops_and_remains_flagged(self):
        calls, blank, _ = self.capture(["blank"])
        self.assertTrue(blank)
        self.assertEqual(self.counts(calls), (2, 5))


if __name__ == "__main__":
    unittest.main()
