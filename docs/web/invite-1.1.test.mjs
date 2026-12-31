// Checks docs/web/invite-1.1.html: what each link shows, what goes with them into Lore, and the code to scan.
// Run from the repo root:  node --test docs/web/invite-1.1.test.mjs
// Nothing to install, and no network: the page's own script runs on a stand-in page.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import vm from "node:vm";

const PAGE = readFileSync(new URL("./invite-1.1.html", import.meta.url), "utf8");
const SCRIPT = PAGE.match(/<script>(.*?)<\/script>/s)[1];
const TOKEN = "0123456789abcdef0123456789abcdef", SHARE = "f".repeat(32);
const NIGHT = "0de00000-0000-4000-8000-000000000001";
const HOME = "https://loreapplication.github.io/Lore/invite.html";
const IPHONE = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)";
const PERSONAL = `?code=ab12cd&t=${TOKEN}`;
const FULL = "#from=Sam&title=WV%20Holiday%20Bar%20Crawl&when=2026-12-19&stop=Dante&stop=Bar%20Pisellino";

class Element {
  constructor(tag) { Object.assign(this, { tag, children: [], attributes: {}, textContent: "", hidden: false, href: "#", on: {} }); }
  setAttribute(k, v) { this.attributes[k] = v; }
  appendChild(c) { this.children.push(c); return c; }
  addEventListener(k, f) { this.on[k] = f; }
  focus() { this.focused = true; }
  set innerHTML(_) { throw new Error("innerHTML used"); }
}

function open(search, hash = "", agent = IPHONE) {
  const ids = {}, copied = [], history = [];
  for (const [, tag, id, rest] of PAGE.matchAll(/<(\w+)[^>]*? id="([\w-]+)"([^>]*)>/g)) {
    ids[id] = new Element(tag);
    ids[id].hidden = /\bhidden\b/.test(rest);
    ids[id].textContent = PAGE.match(new RegExp(` id="${id}"[^>]*>([^<]*)`))[1];
  }
  const window = { location: { search, hash, href: "" }, history: { replaceState: (_, __, url) => history.push(url) } };
  const document = { title: "", getElementById: (id) => ids[id], createElement: (t) => new Element(t), createElementNS: (_, t) => new Element(t) };
  vm.runInNewContext(SCRIPT, { document, window, URLSearchParams, unescape, setTimeout: (f) => f(),
    navigator: { userAgent: agent, clipboard: { writeText: async (t) => { copied.push(t); } } } });
  const shown = () => Object.fromEntries(Object.entries(ids).filter(([k, e]) => !e.hidden && k !== "code").map(([k, e]) => [k, e.textContent]));
  const tap = () => { let stopped = false; ids.main.on.click({ preventDefault() { stopped = true; } }); return stopped; };
  return { ids, copied, history, window, document, shown, tap, stops: ids.stops.children.map((c) => c.textContent),
           everything: () => JSON.stringify([shown(), ids.stops.children.map((c) => c.textContent), document.title]) };
}

test("their own link is the night and one button", () => {
  const page = open(PERSONAL, FULL);
  assert.deepEqual(page.shown(), { when: "Sat, Dec 19", title: "WV Holiday Bar Crawl", lead: "Sam added you to this night.", stops: "",
    main: "I was there", fine: "Gets Lore, then opens this night. Tap Allow Paste if your iPhone asks.", open: "Have Lore already? Open this night" });
  assert.deepEqual(page.stops, ["Dante", "Bar Pisellino"]);
  assert.equal(page.window.location.href, "", "never opens the app by itself");
  assert.match(PAGE, /id="main" href="https:\/\/apps\.apple\.com\/app\/id6844849858"/);
});

test("I was there comes along, and is never said twice", () => {
  const page = open(PERSONAL, FULL);
  assert.equal(page.ids.open.href, `lore://invite/AB12CD?t=${TOKEN}`, "not said yet");
  assert.equal(page.tap(), false, "the App Store opens");
  assert.deepEqual(page.copied, [`${HOME}?code=AB12CD&t=${TOKEN}&was=1`]);
  assert.equal(page.ids.open.href, `lore://invite/AB12CD?t=${TOKEN}&was=1`);
  assert.equal(page.history[0], `?code=AB12CD&t=${TOKEN}&was=1${FULL}`);
  const back = open(`${PERSONAL}&was=1`, FULL);
  assert.equal(back.shown().main, "Get Lore");
});

test("Only me shows the sender's name and nothing else", () => {
  const page = open(PERSONAL, "#from=Sam");
  assert.equal(page.shown().title, "Sam added you to a night");
  for (const id of ["when", "lead", "stops", "more"]) assert.ok(page.ids[id].hidden, id);
  assert.doesNotMatch(page.everything(), /opens this night|Open this night/, "Lore can't open it");
  assert.equal(open(PERSONAL).shown().title, "A friend added you to a night");
});

test("a night Lore named is called by its day", () => {
  assert.equal(open(PERSONAL, "#from=Sam&when=2026-12-19&stop=Dante").shown().title, "Saturday night");
});

test("a shared night has no I was there, and names nobody, no times and no spots", () => {
  const page = open(`?night=${NIGHT}&code=ab12cd&s=${SHARE}`,
    "#title=WV%20Holiday%20Bar%20Crawl&when=2026-12-19&with=Ava&with=Jo&others=1&stop=Dante~21:30~40.7288,-74.0003&stop=Smalls~01:20");
  assert.equal(page.shown().main, "Get Lore");
  assert.deepEqual(page.stops, ["Dante", "Smalls"]);
  assert.doesNotMatch(page.everything(), /Ava|Jo\b|9:30|21:30|40\.7|I was there/);
  page.tap();
  assert.deepEqual(page.copied, [`${HOME}?night=${NIGHT}&code=AB12CD&s=${SHARE}`]);
  assert.equal(page.ids.open.href, `lore://night/${NIGHT}?code=AB12CD&s=${SHARE}`);
});

test("was=1 means nothing without a spot", () => {
  assert.doesNotMatch(open(`?night=${NIGHT}&code=ab12cd&t=${TOKEN}&was=1`).ids.open.href, /was/);
  assert.doesNotMatch(open("?code=ab12cd&was=1").ids.open.href, /was/);
});

test("a plain invite tries the app on an iPhone only", () => {
  assert.equal(open("?code=ab12cd").window.location.href, "lore://invite/AB12CD");
  assert.equal(open("?code=ab12cd", "", "Mac").window.location.href, "");
  assert.equal(open("?code=%3Cb%3E").window.location.href, "");
});

test("whatever a link says stays text", () => {
  const nasty = encodeURIComponent('<img src=x onerror="alert(1)">');
  const page = open(PERSONAL, `#from=sam_k&title=${nasty}&when=2026-02-30&stop=${nasty}&stop=%E0%A4%A&stop=%20`);
  assert.equal(page.shown().title, '<img src=x onerror="alert(1)">');
  assert.equal(page.shown().lead, "A friend added you to this night.");
  assert.equal(page.stops.length, 1);
  assert.ok(page.ids.when.hidden);
  assert.equal(open(PERSONAL, "#" + "stop=Bar&".repeat(15)).shown().more, "+3 more");
});

test("on a computer the button shows a code, with I was there in it", () => {
  const page = open(PERSONAL, FULL, "Mozilla/5.0 (Macintosh)");
  assert.equal(page.shown().main, "I was there");
  assert.ok(!("open" in page.shown()));
  assert.equal(page.tap(), true, "the App Store doesn't open");
  assert.ok(page.ids.main.hidden && !page.ids.scan.hidden && page.ids.scan.focused);
  assert.deepEqual(page.copied, []);
  const d = page.ids.code.children[0].attributes.d, side = +page.ids.code.attributes.viewBox.split(" ")[2];
  assert.ok(d.length > 1000 && (side - 8 - 17) % 4 === 0);
  // The three corner squares.
  for (const [x, y] of [[4, 4], [side - 11, 4], [4, side - 11]]) assert.ok(d.includes(`M${x} ${y}h`) && d.includes(`M${x + 6} ${y + 6}h`));
});

test("the longest link still makes a code", () => {
  const long = "#from=Sam&title=" + "%C3%A9".repeat(60) + "&when=2026-12-19" + ("&stop=" + "%C3%A9".repeat(60)).repeat(6);
  assert.equal(open(PERSONAL, long, "Mac").tap(), true);
});

test("nothing is loaded from anywhere", () => {
  assert.doesNotMatch(PAGE, /<script[^>]+src|<link[^>]+stylesheet|@import|url\(|fetch\(|XMLHttpRequest/);
});
