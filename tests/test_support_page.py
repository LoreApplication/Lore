"""Checks the support page and the privacy page give the real Delete account path.

In the app it's Profile -> the gear in the header (Settings) -> Delete account, the last row
(LoreApp/RootView.swift header gear, LoreApp/Views/SettingsView.swift deleteSection).
It is not under a Log out menu.

Run from the repo root:  python3 tests/test_support_page.py   (no installs needed)
"""
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
SUPPORT = (ROOT / "index.html").read_text(encoding="utf-8")
PRIVACY = (ROOT / "privacy.html").read_text(encoding="utf-8")
TERMS = (ROOT / "terms.html").read_text(encoding="utf-8")


def section(page, heading):
    m = re.search(r"<h2>" + re.escape(heading) + r"</h2>(.*?)(?=<h2>|</main>)", page, re.S)
    assert m, "no section " + heading
    return m.group(1)


class SupportDeleteAccountTests(unittest.TestCase):
    def test_path_goes_through_the_gear(self):
        text = section(SUPPORT, "Delete your account")
        self.assertIn("Profile", text)
        self.assertIn("gear", text)
        self.assertIn("Settings", text)
        self.assertIn("<strong>Delete account</strong>", text)

    def test_not_under_log_out(self):
        self.assertNotIn("under Log out", section(SUPPORT, "Delete your account"))


class SupportJoiningTests(unittest.TestCase):
    # Open sign-up (#361): anyone can join; an invite code only credits the friend.
    def test_anyone_can_join(self):
        text = section(SUPPORT, "Joining Lore")
        self.assertIn("Anyone can join", text)
        self.assertNotIn("invite-only", text)
        self.assertNotIn("invite code", text)


class PrivacyInviteTests(unittest.TestCase):
    # Open sign-up (#361): the privacy page no longer says Lore is invite-only.
    def test_invite_item_says_anyone_can_join(self):
        m = re.search(r"<li>Invite:(.*?)</li>", PRIVACY, re.S)
        self.assertTrue(m, "privacy.html has no Invite item")
        self.assertIn("Anyone can join", m.group(1))
        self.assertNotIn("invite-only", m.group(1))


class TermsOpenSignupTests(unittest.TestCase):
    # Open sign-up (#361): the Terms no longer say sign-up is invite-only, and keep the rule
    # against misusing invite codes.
    def test_terms_say_anyone_can_join_and_keep_the_misuse_rule(self):
        self.assertIn("Anyone can join.", TERMS)
        self.assertIn("misuse invite codes", TERMS)

    def test_no_invite_only_or_waitlist_on_support_privacy_or_terms(self):
        # invite.html is left to Ben's #320, which edits the same lines.
        for name, page in (("index.html", SUPPORT), ("privacy.html", PRIVACY), ("terms.html", TERMS)):
            low = page.lower()
            for phrase in ("invite-only", "invite only", "waitlist", "wait list"):
                self.assertNotIn(phrase, low, name + " still says " + phrase)


class PrivacyDeleteAccountTests(unittest.TestCase):
    def test_path_goes_through_the_gear(self):
        text = section(PRIVACY, "Deleting your account")
        self.assertIn("gear (Settings)", text)
        self.assertNotIn("under Log out", text)


if __name__ == "__main__":
    unittest.main()
