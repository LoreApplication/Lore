"""Checks plan.html: reading a plan link, and what a good and a bad link show.

Run on a Mac, from the repo root:  python3 tests/test_plan_page.py

There is nothing to install. Like test_invite_page.py, whose stand-in page this uses, it runs the
page's own script in macOS's JavaScriptCore, so this checks logic, not layout or a real browser.
"""
import json
import pathlib
import re
import unittest
from urllib.parse import quote

import test_invite_page as harness

ROOT = pathlib.Path(__file__).resolve().parent.parent
PAGE = (ROOT / "plan.html").read_text(encoding="utf-8")
SCRIPT = re.search(r"<script>(.*?)</script>", PAGE, re.S).group(1)
TOKEN = "0123456789abcdef0123456789abcdef"
APP_STORE = "https://apps.apple.com/app/id6844849858"

# On top of the invite page's stand-in: buttons that can be tapped, a clipboard, and timers that wait.
EXTRAS = r"""
var copied = [], timers = [];
FakeElement.prototype.addEventListener = function (name, run) { this["on" + name] = run; };
setTimeout = function (run) { timers.push(run); };
if (CLIPBOARD !== "missing") navigator.clipboard = { writeText: function (text) {
  return { then: function (done, failed) {
    if (CLIPBOARD === "refused") failed(); else { copied.push(text); done(); }
  } };
} };
"""

RESULT = r"""
var tapped = null, later = null;
if (elements["copy"].onclick) {
  elements["copy"].onclick();
  tapped = elements["copy"].textContent;
  timers.forEach(function (run) { run(); });
  later = elements["copy"].textContent;
}
JSON.stringify({
  shown: Object.keys(elements).filter(function (id) { return !elements[id].hidden; }),
  text: Object.keys(elements).map(function (id) { return elements[id].textContent; }),
  open: elements["open-app"].href, title: document.title, sentTo: window.location.href,
  copied: copied, tapped: tapped, later: later
})
"""


def open_page(search="", fragment="", agent="Mac", clipboard="works"):
    start = harness.StartState()
    start.feed(PAGE)
    inputs = "var START = %s, SEARCH = %s, HASH = %s, AGENT = %s, CLIPBOARD = %s;" % tuple(
        json.dumps(v) for v in (start.hidden, search, fragment, agent, clipboard))
    return json.loads(harness.run_js("\n".join([inputs, harness.STAND_IN, EXTRAS, SCRIPT, RESULT])))


class GoodLinks(unittest.TestCase):
    def test_shows_the_invite_and_opens_the_app(self):
        page = open_page("?t=" + TOKEN)
        self.assertEqual(page["open"], "lore://plan?t=" + TOKEN)
        for id in ("plan", "open-app", "copy", "get-lore", "app-store"):
            self.assertIn(id, page["shown"])
        self.assertNotIn("invalid", page["shown"])
        self.assertEqual(page["title"], "")  # left alone

    def test_an_uppercase_token_is_lowercased(self):
        page = open_page("?t=" + TOKEN.upper())
        self.assertEqual(page["open"], "lore://plan?t=" + TOKEN)
        self.assertEqual(page["copied"], ["https://loreapplication.github.io/Lore/plan.html?t=" + TOKEN])

    def test_never_opens_the_app_by_itself(self):
        # Without Lore installed, Safari would show an error over the page.
        self.assertEqual(open_page("?t=" + TOKEN, agent=harness.IPHONE)["sentTo"], "")

    def test_nothing_else_in_the_link_is_used(self):
        nasty = quote("<img src=x onerror=alert(1)>", safe="")
        page = open_page("?t=" + TOKEN + "&title=" + nasty + "&next=javascript:alert(1)", "#title=" + nasty)
        self.assertEqual(page, open_page("?t=" + TOKEN))


class CopyButton(unittest.TestCase):
    def test_copies_the_plan_link(self):
        page = open_page("?t=" + TOKEN)
        self.assertEqual(page["copied"], ["https://loreapplication.github.io/Lore/plan.html?t=" + TOKEN])
        self.assertEqual((page["tapped"], page["later"]), ("Copied", "Copy plan link"))

    def test_says_so_when_it_cannot_copy(self):
        for clipboard in ("missing", "refused"):
            page = open_page("?t=" + TOKEN, clipboard=clipboard)
            self.assertEqual(page["copied"], [], clipboard)
            self.assertEqual((page["tapped"], page["later"]), ("Couldn't copy", "Copy plan link"), clipboard)


class BadLinks(unittest.TestCase):
    def assert_invalid(self, search):
        page = open_page(search, agent=harness.IPHONE)
        for id in ("invalid", "invalid-app-store", "home"):
            self.assertIn(id, page["shown"], search)
        for id in ("plan", "get-lore", "open-app", "copy"):
            self.assertNotIn(id, page["shown"], search)
        self.assertEqual(page["open"], "#", search)
        self.assertEqual(page["sentTo"], "", search)
        self.assertEqual(page["title"], "Plan link not valid · Lore", search)
        self.assertEqual(set(page["text"]), {""}, search)  # the script wrote nothing into the page

    def test_missing_token(self):
        for search in ("", "?", "?t", "?t=", "?T=" + TOKEN, "?code=" + TOKEN):
            self.assert_invalid(search)

    def test_malformed_token(self):
        for bad in ("abc", TOKEN[:-1], TOKEN + "0", TOKEN[:-1] + "g", TOKEN + "%0A", "%20" + TOKEN,
                    TOKEN[:-1] + "%EF%BC%91", "0de00000-0000-4000-8000-000000000001", "%E0%A4%A"):
            self.assert_invalid("?t=" + bad)

    def test_html_and_links_are_never_shown_or_followed(self):
        for bad in ("<script>alert(1)</script>", '"><img src=x onerror=alert(1)>', "javascript:alert(1)",
                    TOKEN + '"onclick="alert(1)', "../invite/ABC", TOKEN + "&code=ABC"):
            self.assert_invalid("?t=" + quote(bad, safe=""))


class StaticPage(unittest.TestCase):
    def test_words(self):
        for words in ("You're invited to a night out", "Open in Lore to see the stops and join the plan.",
                      "Only friends the plan's owner follows can join.", "Plan links expire after 3 days.",
                      "This plan link isn't valid or has expired"):
            self.assertIn(words, PAGE)

    def test_app_store_and_home_links(self):
        for id, href in (("app-store", APP_STORE), ("invalid-app-store", APP_STORE), ("home", "./")):
            self.assertEqual(re.findall(r'<a[^>]*id="%s"[^>]*href="([^"]*)"' % id, PAGE), [href])

    def test_wordmark_and_icons_match_the_invite_page(self):
        for pattern in (r'<path id="lore-wordmark"[^>]*>', r'<link rel="icon"[^>]*>',
                        r'<link rel="apple-touch-icon"[^>]*>', r'<meta name="robots"[^>]*>'):
            found = re.findall(pattern, PAGE)
            self.assertEqual(len(found), 1, pattern)
            self.assertEqual(found, re.findall(pattern, harness.PAGE))

    def test_preview_tags_match_and_have_no_canonical_url(self):
        def content(name):
            return re.search(r'<meta (?:name|property)="%s" content="([^"]*)"' % re.escape(name), PAGE).group(1)
        self.assertEqual(content("og:title"), "You're invited to a night out")
        for tag in ("title", "description", "image"):
            self.assertEqual(content("og:" + tag), content("twitter:" + tag))
        # og:url without the link's own token would send shared previews to a bare page.
        self.assertNotIn("og:url", PAGE)

    def test_nothing_loaded_from_elsewhere_and_no_html_writing(self):
        self.assertEqual(re.findall(r"<script[^>]+>", PAGE), [])
        self.assertIsNone(re.search(r"<(iframe|img|link)[^>]+(src|href)=\"(https?:)?//", PAGE))
        for word in ("fetch(", "XMLHttpRequest", "sendBeacon", "innerHTML", "outerHTML", "@import", "url(",
                     "new Image", "insertAdjacentHTML", "document.write", "eval("):
            self.assertNotIn(word, PAGE)

    def test_no_banned_names(self):
        # Put together here so the names themselves aren't written in this file either.
        for name in ("pri" + "ya", "tacos and a " + "long walk"):
            self.assertNotIn(name, PAGE.lower())


if __name__ == "__main__":
    unittest.main()
