"""Checks the script in invite.html: reading the link, and what each view shows.

Run on a Mac, from the repo root:  python3 tests/test_invite_page.py

There is nothing to install. The page's own script runs in macOS's JavaScriptCore against a
small stand-in for the page (below), so this checks logic, not layout or a real browser.
"""
import ctypes
import json
import pathlib
import re
import unittest
from html.parser import HTMLParser
from urllib.parse import quote

PAGE = (pathlib.Path(__file__).resolve().parent.parent / "invite.html").read_text(encoding="utf-8")
SCRIPT = re.search(r"<script>(.*?)</script>", PAGE, re.S).group(1)
NIGHT = "0de00000-0000-4000-8000-000000000001"
IPHONE = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)"

# Only what the script uses. Writing HTML into the page throws, so any use of it fails a test.
STAND_IN = r"""
function FakeElement(hidden) { this.hidden = hidden; this.textContent = ""; this.href = "#"; this.children = []; }
FakeElement.prototype.appendChild = function (child) { this.children.push(child); };
FakeElement.prototype.addEventListener = function () {};
["innerHTML", "outerHTML"].forEach(function (name) {
  Object.defineProperty(FakeElement.prototype, name, { set: function () { throw new Error(name + " used"); } });
});
var elements = {};
Object.keys(START).forEach(function (id) { elements[id] = new FakeElement(START[id]); });
var document = {
  title: "",
  getElementById: function (id) { return elements[id] || null; },
  createElement: function (tag) { var e = new FakeElement(false); e.tag = tag; return e; }
};
var window = { location: { search: SEARCH, hash: HASH, href: "" } };
var navigator = { userAgent: AGENT };
function setTimeout(run) { run(); }
function URLSearchParams(text) {
  function decode(s) { s = s.replace(/\+/g, " "); try { return decodeURIComponent(s); } catch (e) { return s; } }
  this.pairs = text.replace(/^\?/, "").split("&").filter(Boolean).map(function (pair) {
    var i = pair.indexOf("=");
    return i < 0 ? [decode(pair), ""] : [decode(pair.slice(0, i)), decode(pair.slice(i + 1))];
  });
}
URLSearchParams.prototype.getAll = function (k) {
  return this.pairs.filter(function (p) { return p[0] === k; }).map(function (p) { return p[1]; });
};
URLSearchParams.prototype.has = function (k) { return this.getAll(k).length > 0; };
URLSearchParams.prototype.get = function (k) { return this.has(k) ? this.getAll(k)[0] : null; };
"""

RESULT = r"""
JSON.stringify({
  shown: Object.keys(elements).filter(function (id) { return !elements[id].hidden; }),
  text: Object.keys(elements).reduce(function (all, id) { all[id] = elements[id].textContent; return all; }, {}),
  stops: elements["night-stops"].children.map(function (e) { return e.textContent; }),
  tags: elements["night-stops"].children.map(function (e) { return e.tag; }),
  open: elements["open-app"].href, title: document.title, sentTo: window.location.href
})
"""


class StartState(HTMLParser):
    """Each element's id, and whether the page starts with it hidden."""

    def __init__(self):
        super().__init__()
        self.hidden = {}

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if "id" in attrs:
            self.hidden[attrs["id"]] = "hidden" in attrs


def run_js(source):
    js = ctypes.CDLL("/System/Library/Frameworks/JavaScriptCore.framework/JavaScriptCore")
    ptr, size = ctypes.c_void_p, ctypes.c_size_t
    for name, result, args in [
        ("JSGlobalContextCreate", ptr, [ptr]),
        ("JSGlobalContextRelease", None, [ptr]),
        ("JSStringCreateWithUTF8CString", ptr, [ctypes.c_char_p]),
        ("JSStringRelease", None, [ptr]),
        ("JSEvaluateScript", ptr, [ptr, ptr, ptr, ptr, ctypes.c_int, ctypes.POINTER(ptr)]),
        ("JSValueToStringCopy", ptr, [ptr, ptr, ptr]),
        ("JSStringGetMaximumUTF8CStringSize", size, [ptr]),
        ("JSStringGetUTF8CString", size, [ptr, ctypes.c_char_p, size]),
    ]:
        getattr(js, name).restype, getattr(js, name).argtypes = result, args
    context = js.JSGlobalContextCreate(None)
    code = js.JSStringCreateWithUTF8CString(source.encode("utf-8"))
    error = ptr()
    value = js.JSEvaluateScript(context, code, None, None, 1, ctypes.byref(error))
    text = js.JSValueToStringCopy(context, error if error.value else value, None)
    buffer = ctypes.create_string_buffer(js.JSStringGetMaximumUTF8CStringSize(text))
    js.JSStringGetUTF8CString(text, buffer, len(buffer))
    js.JSStringRelease(text)
    js.JSStringRelease(code)
    js.JSGlobalContextRelease(context)
    if error.value:
        raise AssertionError("JavaScript error: " + buffer.value.decode("utf-8"))
    return buffer.value.decode("utf-8")


def open_page(search="", fragment="", agent="Mac"):
    start = StartState()
    start.feed(PAGE)
    inputs = "var START = %s, SEARCH = %s, HASH = %s, AGENT = %s;" % tuple(
        json.dumps(v) for v in (start.hidden, search, fragment, agent))
    return json.loads(run_js("\n".join([inputs, STAND_IN, SCRIPT, RESULT])))


def route(title, *stops):
    return "#" + "&".join(["title=" + quote(title, safe="")] + ["stop=" + quote(s, safe="") for s in stops])


class InviteLinks(unittest.TestCase):
    def test_code_link_is_the_invite_page(self):
        page = open_page("?code=ab12-cd")
        self.assertEqual(page["text"]["code"], "AB12-CD")
        self.assertEqual(page["open"], "lore://invite/AB12-CD")
        for id in ("invite-title", "code-box", "join-with-code", "open-app", "open-with-code"):
            self.assertIn(id, page["shown"])
        for id in ("night", "no-code", "join-without-code"):
            self.assertNotIn(id, page["shown"])
        self.assertEqual(page["title"], "")  # left alone

    def test_code_link_tries_the_app_on_iphone_only(self):
        self.assertEqual(open_page("?code=ABC", agent=IPHONE)["sentTo"], "lore://invite/ABC")
        self.assertEqual(open_page("?code=ABC")["sentTo"], "")

    def test_missing_or_bad_code(self):
        for search in ("", "?code=", "?code=%3Cb%3E", "?code=" + "A" * 41, "?code=A%20B"):
            page = open_page(search, agent=IPHONE)
            self.assertIn("no-code", page["shown"], search)
            self.assertNotIn("code-box", page["shown"], search)
            self.assertNotIn("open-app", page["shown"], search)
            self.assertNotIn("night", page["shown"], search)
            self.assertEqual(page["sentTo"], "", search)

    def test_a_route_without_a_night_is_ignored(self):
        page = open_page("?code=ABC", route("Dumplings, then dancing", "Dumpling House"))
        self.assertNotIn("night", page["shown"])
        self.assertEqual(page["stops"], [])


class NightLinks(unittest.TestCase):
    def test_title_and_stops_in_order(self):
        page = open_page("?night=" + NIGHT,
                         route("Dumplings, then dancing", "Dumpling House", "Corner Bar", "Disco Basement"))
        self.assertEqual(page["text"]["night-title"], "Dumplings, then dancing")
        self.assertEqual(page["title"], "Dumplings, then dancing · Lore")
        self.assertEqual(page["stops"], ["Dumpling House", "Corner Bar", "Disco Basement"])
        self.assertEqual(page["open"], "lore://night/" + NIGHT)
        for id in ("night", "night-stops", "app-store", "open-app", "join-without-code"):
            self.assertIn(id, page["shown"])
        for id in ("invite-title", "night-no-route", "night-more", "code-box", "no-code",
                   "join-with-code", "open-with-code"):
            self.assertNotIn(id, page["shown"])

    def test_never_opens_the_app_by_itself(self):
        for search in ("?night=" + NIGHT, "?night=" + NIGHT + "&code=ABC"):
            self.assertEqual(open_page(search, agent=IPHONE)["sentTo"], "")

    def test_id_only_link_says_the_route_is_missing(self):
        page = open_page("?night=" + NIGHT.upper())
        self.assertEqual(page["text"]["night-title"], "A friend's night out")
        self.assertIn("night-no-route", page["shown"])
        self.assertNotIn("night-stops", page["shown"])
        self.assertEqual(page["open"], "lore://night/" + NIGHT)

    def test_bad_night_id_uses_nothing_from_the_link(self):
        for bad in ("", "n1", "%22%3E%3Cscript%3E", NIGHT + "0", NIGHT + "%0A", "..%2Finvite%2FABC"):
            page = open_page("?night=" + bad, route("Dumplings", "Corner Bar"))
            self.assertEqual(page["text"]["night-title"], "A friend's night out", bad)
            self.assertEqual(page["stops"], [], bad)
            self.assertNotIn("open-app", page["shown"], bad)

    def test_bad_night_id_with_a_code_is_still_an_invite(self):
        page = open_page("?night=n1&code=abc")
        self.assertNotIn("night", page["shown"])
        self.assertEqual(page["open"], "lore://invite/ABC")

    def test_night_with_a_code_shows_both(self):
        page = open_page("?night=" + NIGHT + "&code=abc", route("Dumplings", "Corner Bar"))
        self.assertEqual(page["stops"], ["Corner Bar"])
        self.assertEqual(page["text"]["code"], "ABC")
        self.assertEqual(page["open"], "lore://night/" + NIGHT + "?code=ABC")
        for id in ("night", "code-box", "join-with-code", "open-with-code"):
            self.assertIn(id, page["shown"])
        self.assertNotIn("join-without-code", page["shown"])

    def test_route_in_the_query_is_not_read(self):
        page = open_page("?night=" + NIGHT + "&title=Dumplings&stop=Corner%20Bar")
        self.assertEqual(page["stops"], [])

    def test_html_stays_text(self):
        nasty = '<img src=x onerror="alert(1)">'
        page = open_page("?night=" + NIGHT, route(nasty, "</li><script>alert(1)</script>", "Bar & Grill"))
        self.assertEqual(page["text"]["night-title"], nasty)
        self.assertEqual(page["stops"], ["</li><script>alert(1)</script>", "Bar & Grill"])
        self.assertEqual(page["tags"], ["li", "li"])

    def test_text_is_tidied(self):
        page = open_page("?night=" + NIGHT,
                         route("  Late\n\tslice \u202E", "Drinks + dancing", "  ", "\u200B", "Café 👩‍🍳", "é" * 81))
        self.assertEqual(page["text"]["night-title"], "Late slice")
        self.assertEqual(page["stops"], ["Drinks + dancing", "Café 👩‍🍳", "é" * 79 + "…"])

    def test_long_routes_are_cut(self):
        page = open_page("?night=" + NIGHT, route("Crawl", *["Stop %d" % i for i in range(1, 24)]))
        self.assertEqual(len(page["stops"]), 20)
        self.assertEqual(page["text"]["night-more"], "+3 more")
        self.assertIn("night-more", page["shown"])


class StaticPage(unittest.TestCase):
    def test_preview_tags_match_and_have_no_canonical_url(self):
        def content(name):
            return re.search(r'<meta (?:name|property)="%s" content="([^"]*)"' % re.escape(name), PAGE).group(1)
        self.assertEqual(content("og:title"), content("twitter:title"))
        self.assertEqual(content("og:description"), content("twitter:description"))
        self.assertEqual(content("og:image"), content("twitter:image"))
        # og:url without the link's own parameters would send shared previews to a bare page.
        self.assertNotIn("og:url", PAGE)

    def test_nothing_loaded_from_elsewhere(self):
        self.assertEqual(re.findall(r"<script[^>]+>", PAGE), [])
        self.assertIsNone(re.search(r"<(iframe|img|link)[^>]+(src|href)=\"(https?:)?//", PAGE))
        for word in ("fetch(", "XMLHttpRequest", "sendBeacon", "innerHTML", "@import"):
            self.assertNotIn(word, PAGE)


if __name__ == "__main__":
    unittest.main()
