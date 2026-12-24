"""Checks privacy.html says what the app does with the calendar, Explore location, your lists and plans,
Google Places, Motion & Fitness, contacts and stored photos.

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

    def test_the_location_button_makes_it_a_coarse_location(self):
        item = location_item()
        self.assertIn("If you tap the location button", item)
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


def item(label):
    m = re.search(r"<li><strong>" + re.escape(label) + r":</strong>(.*?)</li>", PAGE, re.S)
    assert m, "privacy.html has no " + label + " item"
    return m.group(1)


class PrivacyGooglePlacesTests(unittest.TestCase):
    # supabase/functions/deepvision-place-enrich: a place's name and pin, from our servers.
    def test_says_what_google_gets_and_from_where(self):
        text = item("Opening hours from Google Places")
        self.assertIn("our servers ask Google Places", text)
        self.assertIn("Google gets the place's name and map spot, and nothing about you", text)

    def test_says_how_long_the_answer_is_kept(self):
        self.assertIn("for a day at most", item("Opening hours from Google Places"))

    def test_google_places_is_a_named_service_provider(self):
        self.assertIn("Google Places (opening hours", item("Service providers"))


class PrivacyMotionTests(unittest.TestCase):
    # MotionActivityReader (LoreApp/DeepvisionDevice.swift): read on the phone, never sent.
    def test_motion_stays_on_the_phone(self):
        text = item("Motion &amp; Fitness")
        self.assertIn("This happens on your phone", text)
        self.assertIn("never sent to Lore's servers", text)

    def test_motion_can_be_revoked(self):
        self.assertRegex(PAGE, r"Revoke [^<]*Motion &amp; Fitness[^<]* in iOS Settings")


class PrivacyContactsTests(unittest.TestCase):
    # First run sends hashes (match_contact_hashes); every later check sends numbers (match_contacts).
    def test_does_not_claim_only_hashes_are_ever_sent(self):
        self.assertIn("After that, the numbers themselves are sent", item("Contacts"))

    def test_says_what_is_kept_for_a_contact_added_to_a_night(self):
        self.assertIn("a hashed code of their number with that night", item("Contacts"))


class PrivacyPhotoStorageTests(unittest.TestCase):
    # night-photos is still a public bucket; night-cards is private.
    # Change this with 20261217220000_night_photos_bucket_private.sql, once it's applied.
    def test_night_photo_links_are_still_public(self):
        self.assertIn("Photos on nights are stored the same way for now", item("Links to photos"))

    def test_saved_cards_are_private(self):
        self.assertIn("Share cards you save to a night are stored privately", item("Links to photos"))


if __name__ == "__main__":
    unittest.main()
