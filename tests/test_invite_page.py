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
function FakeElement(hidden, href) { this.hidden = hidden; this.textContent = ""; this.href = href || "#"; this.children = []; this.attributes = {}; this.listeners = {}; }
FakeElement.prototype.appendChild = function (child) { this.children.push(child); };
FakeElement.prototype.addEventListener = function (type, run) { this.listeners[type] = run; };
FakeElement.prototype.setAttribute = function (name, value) { this.attributes[name] = String(value); };
["innerHTML", "outerHTML"].forEach(function (name) {
  Object.defineProperty(FakeElement.prototype, name, { set: function () { throw new Error(name + " used"); } });
});
var elements = {};
Object.keys(START).forEach(function (id) { elements[id] = new FakeElement(START[id], HREFS[id]); });
var document = {
  title: "",
  getElementById: function (id) { return elements[id] || null; },
  createElement: function (tag) { var e = new FakeElement(false); e.tag = tag; return e; },
  createElementNS: function (space, tag) {
    if (space !== "http://www.w3.org/2000/svg") throw new Error("not SVG: " + space);
    return document.createElement(tag);
  }
};
var window = { location: { search: SEARCH, hash: HASH, href: "" } };
// The clipboard answers at once, as if the copy worked. Each copy is kept in `copied`.
var copied = [];
var navigator = { userAgent: AGENT };
if (CLIPBOARD) navigator.clipboard = { writeText: function (text) {
  copied.push(text);
  return { then: function (done) { done(); } };
} };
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

# Taps the element CLICK (if any) after the page's script has run.
TAP = r"""
var prevented = false;
if (CLICK) elements[CLICK].listeners.click({ preventDefault: function () { prevented = true; } });
"""

RESULT = r"""
JSON.stringify({
  copied: copied, prevented: prevented, storeText: elements["app-store"].textContent,
  shown: Object.keys(elements).filter(function (id) { return !elements[id].hidden; }),
  text: Object.keys(elements).reduce(function (all, id) { all[id] = elements[id].textContent; return all; }, {}),
  stops: elements["night-stops"].children.map(function (e) { return e.textContent; }),
  tags: elements["night-stops"].children.map(function (e) { return e.tag; }),
  times: elements["night-stops"].children.map(function (e) {
    return e.children.map(function (c) { return c.textContent; }).join();
  }),
  sketch: elements["night-sketch"].children.map(function (e) {
    return { tag: e.tag, text: e.textContent, attributes: e.attributes };
  }),
  mapLink: elements["night-maps-link"].href,
  open: elements["open-app"].href, title: document.title, sentTo: window.location.href
})
"""


class StartState(HTMLParser):
    """Each element's id, whether the page starts with it hidden, and its link."""

    def __init__(self):
        super().__init__()
        self.hidden = {}
        self.href = {}

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if "id" in attrs:
            self.hidden[attrs["id"]] = "hidden" in attrs
            if "href" in attrs:
                self.href[attrs["id"]] = attrs["href"]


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


def open_page(search="", fragment="", agent="Mac", click="", clipboard=True):
    start = StartState()
    start.feed(PAGE)
    inputs = "var START = %s, HREFS = %s, SEARCH = %s, HASH = %s, AGENT = %s, CLICK = %s, CLIPBOARD = %s;" % tuple(
        json.dumps(v) for v in (start.hidden, start.href, search, fragment, agent, click, clipboard))
    return json.loads(run_js("\n".join([inputs, STAND_IN, SCRIPT, TAP, RESULT])))


def route(title, *stops):
    return "#" + "&".join(["title=" + quote(title, safe="")] + ["stop=" + quote(s, safe="") for s in stops])


def stop(name, time="", place=""):
    """One stop in the shared format: each piece encoded on its own, joined by ~."""
    return "~".join(quote(piece, safe="").replace("~", "%7E") for piece in (name, time, place))


def open_night(*pairs, search="?night=" + NIGHT):
    """Opens a night link whose values are already encoded, e.g. ("with", "Maya")."""
    return open_page(search, "#" + "&".join(key + "=" + value for key, value in pairs))


def pins(page):
    return [s["text"] for s in page["sketch"] if s["tag"] == "text"]


def line(page):
    shapes = [s["attributes"]["points"] for s in page["sketch"] if s["tag"] == "polyline"]
    return [tuple(map(int, p.split(","))) for p in shapes[0].split()] if shapes else []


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
            self.assertIn("join-without-code", page["shown"], search)
            # There is no code to enter, and no Open in Lore button to tap.
            self.assertNotIn("join-with-code", page["shown"], search)
            self.assertNotIn("open-with-code", page["shown"], search)
            self.assertNotIn("code-box", page["shown"], search)
            self.assertNotIn("open-app", page["shown"], search)
            self.assertNotIn("night", page["shown"], search)
            self.assertEqual(page["sentTo"], "", search)

    def test_a_route_without_a_night_is_ignored(self):
        page = open_page("?code=ABC", route("Dumplings, then dancing", "Dumpling House"))
        self.assertNotIn("night", page["shown"])
        self.assertEqual(page["stops"], [])


class AppStoreButton(unittest.TestCase):
    def test_points_at_lores_app_store_page(self):
        hrefs = re.findall(r'<a[^>]*id="app-store"[^>]*href="([^"]*)"', PAGE)
        self.assertEqual(hrefs, ["https://apps.apple.com/app/id6844849858"])


TOKEN = "0123456789abcdef0123456789abcdef"
STORE = "https://apps.apple.com/app/id6844849858"
INVITE_PAGE = "https://loreapplication.github.io/Lore/invite.html"


class ClaimToken(unittest.TestCase):
    """The claim token `t` goes on to the app (lore://invite/CODE?t=TOKEN), as the app expects."""

    def test_token_goes_on_to_the_app(self):
        page = open_page("?code=abc&t=" + TOKEN.upper())
        self.assertEqual(page["open"], "lore://invite/ABC?t=" + TOKEN)
        self.assertEqual(open_page("?code=abc&t=" + TOKEN, agent=IPHONE)["sentTo"], "lore://invite/ABC?t=" + TOKEN)

    def test_bad_tokens_are_dropped(self):
        for bad in ("abc", TOKEN + "0", TOKEN[:-1] + "g", "%3Cb%3E", ""):
            page = open_page("?code=abc&t=" + bad)
            self.assertEqual(page["open"], "lore://invite/ABC", bad)
            self.assertEqual(open_page("?code=abc&t=" + bad, click="app-store")["copied"],
                             [INVITE_PAGE + "?code=ABC"], bad)

    def test_a_night_link_keeps_its_own_app_link(self):
        page = open_page("?night=" + NIGHT + "&code=abc&t=" + TOKEN)
        self.assertEqual(page["open"], "lore://night/" + NIGHT + "?code=ABC")


class CopyInviteAndGetLore(unittest.TestCase):
    """The invite survives the App Store install: the button copies it, then goes to the store."""

    def test_with_a_code_the_button_copies_the_invite_first(self):
        page = open_page("?code=ab12&t=" + TOKEN)
        self.assertEqual(page["storeText"], "Copy invite and get Lore")
        self.assertIn("paste-hint", page["shown"])
        self.assertIn("app-store", page["shown"])
        tapped = open_page("?code=ab12&t=" + TOKEN, click="app-store")
        self.assertEqual(tapped["copied"], [INVITE_PAGE + "?code=AB12&t=" + TOKEN])
        self.assertTrue(tapped["prevented"])
        self.assertEqual(tapped["sentTo"], STORE)

    def test_a_code_without_a_token(self):
        tapped = open_page("?code=ab12", click="app-store")
        self.assertEqual(tapped["copied"], [INVITE_PAGE + "?code=AB12"])
        self.assertEqual(tapped["sentTo"], STORE)

    def test_never_copies_the_nights_details(self):
        tapped = open_page("?night=" + NIGHT + "&code=ab12", route("Dumplings", "Corner Bar"), click="app-store")
        self.assertEqual(tapped["copied"], [INVITE_PAGE + "?code=AB12"])

    def test_without_a_clipboard_the_link_just_goes_to_the_store(self):
        tapped = open_page("?code=ab12", click="app-store", clipboard=False)
        self.assertEqual(tapped["copied"], [])
        self.assertFalse(tapped["prevented"])
        self.assertEqual(tapped["sentTo"], "")  # the browser follows the link itself

    def test_without_a_code_it_is_the_plain_app_store_link(self):
        for search in ("", "?code=", "?night=" + NIGHT, "?t=" + TOKEN, "?code=A%20B"):
            page = open_page(search)
            self.assertEqual(page["storeText"], "", search)  # left as the page has it
            self.assertNotIn("paste-hint", page["shown"], search)
            self.assertEqual(page["copied"], [], search)

    def test_the_copied_invite_is_a_link_the_app_reads(self):
        # The app's InviteLink.parse(pasted:) wants exactly this page, https, with ?code=.
        self.assertIn('var INVITE_PAGE = "' + INVITE_PAGE + '";', PAGE)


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
                         route("  Late\n\tslice \u202E", "Drinks + dancing", "  ", "\u200B", "Café 👩‍🍳", "é" * 61))
        self.assertEqual(page["text"]["night-title"], "Late slice")
        self.assertEqual(page["stops"], ["Drinks + dancing", "Café 👩‍🍳", "é" * 59 + "…"])

    def test_long_routes_are_cut(self):
        page = open_page("?night=" + NIGHT, route("Crawl", *["Stop %d" % i for i in range(1, 16)]))
        self.assertEqual(len(page["stops"]), 12)
        self.assertEqual(page["text"]["night-more"], "+3 more")
        self.assertIn("night-more", page["shown"])

    def test_old_links_show_no_names_times_or_map(self):
        page = open_page("?night=" + NIGHT, route("Dumplings", "Corner Bar", "Bar ~ Grill"))
        self.assertEqual(page["stops"], ["Corner Bar", "Bar ~ Grill"])
        self.assertEqual(page["times"], ["", ""])
        self.assertEqual(page["sketch"], [])
        for id in ("night-when", "night-who", "night-map"):
            self.assertNotIn(id, page["shown"])


class NightDetails(unittest.TestCase):
    """Names, date, times and the map: the part of the link format shared with the app."""

    def test_a_full_link(self):
        page = open_night(
            ("title", "Dumplings%2C%20then%20dancing"), ("when", "2026-11-21"),
            ("with", "Maya"), ("with", "Theo"), ("with", "Sam"),
            ("stop", "Dumpling%20House~19%3A00~40.7150%2C-73.9970"),
            ("stop", "Corner%20Bar~21%3A30~40.7205%2C-73.9890"),
            ("stop", "Disco%20Basement~00%3A15~40.7270%2C-73.9850"))
        self.assertEqual(page["text"]["night-title"], "Dumplings, then dancing")
        self.assertEqual(page["text"]["night-when"], "Saturday, November 21, 2026")
        self.assertEqual(page["text"]["night-who"], "With Maya, Theo and Sam")
        self.assertEqual(page["stops"], ["Dumpling House", "Corner Bar", "Disco Basement"])
        self.assertEqual(page["times"], ["7 PM", "9:30 PM", "12:15 AM"])
        self.assertEqual(pins(page), ["1", "2", "3"])
        self.assertEqual(page["mapLink"], "https://maps.apple.com/?ll=40.715,-73.997&q=Dumpling%20House")
        self.assertEqual(page["text"]["night-maps-link"], "Open the first stop in Apple Maps")
        for id in ("night-when", "night-who", "night-map", "night-stops"):
            self.assertIn(id, page["shown"])

    def who(self, *names):
        return open_night(*[("with", quote(n, safe="")) for n in names])["text"]["night-who"]

    def test_names_read_as_a_sentence(self):
        self.assertEqual(self.who("Maya"), "With Maya")
        self.assertEqual(self.who("Maya", "Theo"), "With Maya and Theo")
        self.assertEqual(self.who("Anne-Marie", "D'Arcy", "José", "T.J.", "美咲"),
                         "With Anne-Marie, D'Arcy, José, T.J. and 美咲")

    def test_only_the_first_word_of_a_name(self):
        self.assertEqual(self.who("Maya Example", " Theo  van Example"), "With Maya and Theo")
        for gap in ("%C2%A0", "%E2%80%8B", "%09", "%0A", "+", "%E2%80%AE"):
            page = open_night(("with", "Maya" + gap + "Example"))
            self.assertEqual(page["text"]["night-who"], "With Maya", gap)

    def test_handles_and_contact_details_are_left_out(self):
        for bad in ("maya99", "maya_out", "@maya", "maya@example.com", "+1 555 0100", "maya.example",
                    "https://example.com", "＠maya", "maya９", "maya_out Example", "", " ", "...", "🎉"):
            self.assertEqual(self.who(bad), "", bad)
            self.assertEqual(self.who(bad, "Theo"), "With Theo", bad)

    def test_at_most_eight_names(self):
        names = ["Ana", "Bea", "Cal", "Dee", "Eli", "Fay", "Gus", "Hal", "Ivy"]
        self.assertEqual(self.who("maya99", *names), "With Ana, Bea, Cal, Dee, Eli, Fay, Gus and Hal")
        self.assertEqual(self.who("M" * 61), "With " + "M" * 59 + "…")

    def test_bad_dates_are_dropped(self):
        for bad in ("", "2026-02-30", "2026-13-01", "2026-00-10", "2026-1-2", "21-11-2026", "1026-01-01",
                    "2026-11-21T10:00", "%3Cb%3E", "%E0%A4%A"):
            page = open_night(("when", bad))
            self.assertEqual(page["text"]["night-when"], "", bad)
            self.assertNotIn("night-when", page["shown"], bad)
        self.assertEqual(open_night(("when", "2028-02-29"))["text"]["night-when"], "Tuesday, February 29, 2028")

    def test_time_and_place_are_optional_and_checked(self):
        for value, time, mapped in [
            (stop("Bar", "00:00"), "12 AM", False),
            (stop("Bar", "12:05"), "12:05 PM", False),
            (stop("Bar", "", "40.7,-74"), "", True),
            ("Bar~21%3A30", "9:30 PM", False),
            ("Bar~40.7%2C-74", "", True),
            ("Bar~", "", False),
            ("Bar~~", "", False),
            (stop("Bar", "24:00", "40.7,-74"), "", True),
            (stop("Bar", "9:30", "91,0"), "", False),
            (stop("Bar", "21:30", "40.7,-181"), "9:30 PM", False),
            (stop("Bar", "21:30", "40.7"), "9:30 PM", False),
            (stop("Bar", "21:30", "1e1,2"), "9:30 PM", False),
            (stop("Bar", "21:30", "NaN,Infinity"), "9:30 PM", False),
            (stop("Bar", "<b>21:30</b>", "0x1,\"><script>"), "", False),
            ("Bar~99%3A99", "", False),
        ]:
            page = open_night(("stop", value))
            self.assertEqual(page["stops"], ["Bar"], value)
            self.assertEqual(page["times"], [time], value)
            self.assertEqual("night-map" in page["shown"], mapped, value)
            self.assertEqual(bool(page["sketch"]), mapped, value)

    def test_a_tilde_in_a_name_is_kept(self):
        page = open_night(("stop", stop("Bar ~ Grill", "21:30", "40.7,-74")))
        self.assertEqual((page["stops"], page["times"]), (["Bar ~ Grill"], ["9:30 PM"]))

    def test_a_stop_needs_a_name(self):
        page = open_night(("stop", "~21%3A30~40.7%2C-74"), ("stop", "%E0%A4%A~21%3A30~40.7%2C-74"))
        self.assertEqual(page["stops"], [])
        self.assertNotIn("night-map", page["shown"])
        self.assertIn("night-no-route", page["shown"])


class RouteSketch(unittest.TestCase):
    def sketch(self, *places):
        return open_night(*[("stop", stop("Stop %d" % (i + 1), "", p)) for i, p in enumerate(places)])

    def test_north_is_up_and_east_is_right(self):
        (x1, y1), (x2, y2) = line(self.sketch("40.71,-74.00", "40.73,-73.98"))
        self.assertLess(x1, x2)
        self.assertGreater(y1, y2)  # SVG counts down from the top

    def test_everything_fits_the_box(self):
        width, height = map(int, re.search(r'id="night-sketch" viewBox="0 0 (\d+) (\d+)"', PAGE).groups())
        for places in (["40.71,-74.00", "40.7101,-73.80"], ["40.5,-74", "40.9,-74"], ["90,0", "-90,180"],
                       ["40.71,-74.00"] * 11 + ["40.80,-73.90"], ["0,0"],
                       ["40.71,-74.00", "40.71,-73.90"] * 6):
            page = self.sketch(*places)
            for shape in page["sketch"]:
                a = shape["attributes"]
                if shape["tag"] == "rect":
                    self.assertGreaterEqual(float(a["x"]), 0, places)
                    self.assertGreaterEqual(float(a["y"]), 0, places)
                    self.assertLessEqual(float(a["x"]) + float(a["width"]), width, places)
                    self.assertLessEqual(float(a["y"]) + float(a["height"]), height, places)
            for x, y in line(page):
                self.assertTrue(0 <= x <= width and 0 <= y <= height, places)

    def test_one_place_is_a_pin_without_a_line(self):
        page = self.sketch("40.71,-74.00")
        self.assertEqual([s["tag"] for s in page["sketch"]], ["rect", "text"])
        self.assertEqual(page["sketch"][1]["attributes"]["x"], "160")

    def test_stops_on_top_of_each_other_share_a_pin(self):
        here, there = "40.71,-74.00", "40.73,-73.98"
        self.assertEqual(pins(self.sketch(here, here, here, there, here)), ["1–3, 5", "4"])
        self.assertEqual(pins(self.sketch(here, here, there)), ["1, 2", "3"])

    def test_numbers_match_the_list_when_a_stop_has_no_place(self):
        page = self.sketch("", "40.71,-74.00", "", "40.73,-73.98")
        self.assertEqual(pins(page), ["2", "4"])
        self.assertEqual(page["text"]["night-maps-link"], "Open stop 2 in Apple Maps")

    def test_stops_past_the_limit_are_not_drawn(self):
        page = self.sketch(*["40.%d,-74.00" % (10 + i) for i in range(13)])
        self.assertNotIn("13", ", ".join(pins(page)))
        self.assertEqual(len(line(page)), 12)

    def test_places_are_rounded(self):
        self.assertIn("?ll=40.7123,-74.0099&", self.sketch("40.71234567,-74.00987654")["mapLink"])

    def test_the_map_link_cannot_be_redirected(self):
        page = open_night(("stop", stop("x&ll=1,1#\"><script>javascript:alert(1)", "", "40.7,-74")))
        self.assertEqual(page["mapLink"], "https://maps.apple.com/?ll=40.7,-74&q="
                         "x%26ll%3D1%2C1%23%22%3E%3Cscript%3Ejavascript%3Aalert(1)")
        shapes = {s["tag"] for s in page["sketch"]}
        self.assertEqual(shapes, {"rect", "text"})

    def test_html_in_every_value_stays_text(self):
        nasty = quote("<img src=x onerror=alert(1)>", safe="")
        page = open_night(("title", nasty), ("when", nasty), ("with", nasty),
                          ("stop", "~".join([nasty, nasty, nasty])))
        self.assertEqual(page["text"]["night-title"], "<img src=x onerror=alert(1)>")
        self.assertEqual(page["stops"], ["<img src=x onerror=alert(1)>"])
        self.assertEqual(page["times"], [""])
        self.assertNotIn("night-when", page["shown"])
        self.assertNotIn("night-map", page["shown"])
        self.assertNotIn("night-who", page["shown"])

    def test_bad_night_id_shows_none_of_it(self):
        page = open_night(("when", "2026-11-21"), ("with", "Maya"), ("stop", stop("Bar", "21:30", "40.7,-74")),
                          search="?night=n1")
        for id in ("night-when", "night-who", "night-map", "night-stops"):
            self.assertNotIn(id, page["shown"])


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
        for word in ("fetch(", "XMLHttpRequest", "sendBeacon", "innerHTML", "@import", "url(", "new Image",
                     "insertAdjacentHTML", "document.write", "eval("):
            self.assertNotIn(word, PAGE)


if __name__ == "__main__":
    unittest.main()
