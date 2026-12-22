"""Checks privacy.html says what the app does with the calendar, Explore location, your lists and plans.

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


def location_item():
    m = re.search(r"<li><strong>Location:</strong>(.*?)</li>", PAGE, re.S)
    assert m, "privacy.html has no Location item"
    return m.group(1)


class PrivacyExploreLocationTests(unittest.TestCase):
    def test_explore_sends_a_rounded_map_center(self):
        self.assertIn("rounded to about 1 km", location_item())

    def test_near_me_makes_it_a_coarse_location(self):
        item = location_item()
        self.assertIn("Near me", item)
        self.assertIn("coarse location", item)

    def test_exact_position_stays_on_the_phone(self):
        self.assertIn("exact position never leaves your phone for Explore", location_item())


def lists_item():
    m = re.search(r"<li>Lists you make:(.*?)</li>", PAGE, re.S)
    assert m, "privacy.html has no 'Lists you make' item"
    return m.group(1)


def given_directly_section():
    m = re.search(r"<strong>You give us directly</strong></p>\s*<ul>(.*?)</ul>", PAGE, re.S)
    assert m, "privacy.html has no 'You give us directly' list"
    return m.group(1)


class PrivacyListsTests(unittest.TestCase):
    # Lists v2 (#314): tables lists and list_items, owner-only RLS, cascade on account delete.
    def test_lists_are_in_what_you_give_us_directly(self):
        self.assertIn("<li>Lists you make:", given_directly_section())

    def test_says_what_a_list_holds(self):
        item = lists_item()
        self.assertIn("each list's name", item)
        self.assertIn("places and nights you save to it", item)
        self.assertIn("with the place's location", item)

    def test_lists_are_private_to_the_owner(self):
        self.assertIn("only you can see them", lists_item())

    def test_lists_are_kept_with_the_account_and_deleted_with_it(self):
        item = lists_item()
        self.assertIn("kept with your account", item)
        self.assertIn("deleted when you delete them or your account", item)


def plans_item():
    m = re.search(r"<li>Plans and plan joins:(.*?)</li>", PAGE, re.S)
    assert m, "privacy.html has no 'Plans and plan joins' item"
    return m.group(1)


class PrivacyPlansTests(unittest.TestCase):
    # Plan joins: tables night_plans and plan_joins, 3-day links, joiners the owner follows.
    def test_plans_are_in_what_you_give_us_directly(self):
        self.assertIn("<li>Plans and plan joins:", given_directly_section())

    def test_says_what_a_plan_holds_and_for_how_long(self):
        self.assertIn("we keep its title, its start time, the names of its places and a link code, for 3 days",
                      plans_item())

    def test_says_who_can_join_and_who_sees_it(self):
        item = plans_item()
        self.assertIn("we keep that they joined", item)
        self.assertIn("Only you and the friend who joined can see a join", item)
        self.assertIn("only people you follow can join", item)

    def test_a_join_never_adds_anyone_to_a_night(self):
        item = plans_item()
        self.assertIn("never adds anyone to your night", item)
        self.assertIn('Lore suggests who joined on "Who was there?" and you choose', item)

    def test_a_join_can_be_undone_by_either_side(self):
        self.assertIn("You can take anyone off a plan, and a friend can leave it, at any time", plans_item())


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
