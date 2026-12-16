"""Checks privacy.html says what the app does with the calendar.

Run from the repo root:  python3 tests/test_privacy_page.py   (no installs needed)
"""
import pathlib
import re
import unittest

PAGE = (pathlib.Path(__file__).resolve().parent.parent / "privacy.html").read_text(encoding="utf-8")


def calendar_item():
    m = re.search(r"<li><strong>Calendar:</strong>(.*?)</li>", PAGE, re.S)
    assert m, "privacy.html has no Calendar item"
    return m.group(1)


class PrivacyCalendarTests(unittest.TestCase):
    def test_last_nights_draft_reads_the_calendar(self):
        # "Log last night" (#288) reads last night's plans once access is allowed.
        self.assertIn("drafts last night", calendar_item())

    def test_it_never_asks_for_access_there(self):
        self.assertIn("never asks for calendar access there", calendar_item())

    def test_only_the_map_spot_goes_to_apple(self):
        item = calendar_item()
        self.assertIn("Apple's map service", item)
        self.assertIn("not the event's name or time", item)

    def test_calendar_still_stays_off_lores_servers(self):
        self.assertIn("isn't sent to Lore's servers", calendar_item())


if __name__ == "__main__":
    unittest.main()
