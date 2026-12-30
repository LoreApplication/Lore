// Checks docs/web/plan.html: what a link shows, and that nothing in an answer can do more than be read.
// Run from the repo root:  node --test docs/web/plan.test.mjs
// Nothing to install, and no network: the page's own script runs on a stand-in page with a stand-in fetch.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import vm from "node:vm";

const PAGE = readFileSync(new URL("./plan.html", import.meta.url), "utf8");
const APP = readFileSync(new URL("../../LoreApp/SupabaseProject.swift", import.meta.url), "utf8");
const CORE = readFileSync(new URL("../../Packages/LoreCore/Sources/LoreCore/PlanInvite.swift", import.meta.url), "utf8");
const SCRIPT = PAGE.match(/<script>(.*?)<\/script>/s)[1];
const TOKEN = "0123456789abcdef0123456789abcdef";
process.env.TZ = "America/New_York";

const PLAN = {
  title: "One before New Year's", starts_at: "2026-12-31T01:00:00+00:00", look: "dusk", host: null, owner: "Noah", open: true, stars: 4,
  stops: [{ name: "Bar Pisellino", at: "2026-12-31T01:00:00Z" }, { name: "Dante", at: "2026-12-31T02:30:00Z" },
          { name: "Smalls", at: "2026-12-31T04:00:00Z" }],
};

class Element {
  constructor(tag) { this.tag = tag; this.children = []; this.attributes = {}; this.textContent = ""; this.hidden = false; this.href = "#"; }
  setAttribute(k, v) { this.attributes[k] = v; }
  appendChild(c) { this.children.push(c); return c; }
  removeChild(c) { this.children = this.children.filter((x) => x !== c); }
  get firstChild() { return this.children[0] ?? null; }
  all() { return [this, ...this.children.flatMap((c) => c.all())]; }
}

async function open(search, answer, { status = 200, now = "2026-12-29T17:00:00Z" } = {}) {
  const ids = {}, asked = [];
  for (const [, tag, id, rest] of PAGE.matchAll(/<(\w+)[^>]*? id="([\w-]+)"([^>]*)>/g)) {
    ids[id] = new Element(tag);
    ids[id].hidden = /\bhidden\b/.test(rest);
  }
  const context = {
    document: { title: "", getElementById: (id) => ids[id], createElementNS: (_, tag) => new Element(tag) },
    window: { location: { search } }, URLSearchParams, setInterval() {},
    Date: class extends Date { constructor(...a) { super(...(a.length ? a : [now])); } },
    fetch: async (url, options) => {
      asked.push({ url, options });
      if (answer instanceof Error) throw answer;
      return { ok: status === 200, json: async () => answer };
    },
  };
  vm.runInNewContext(SCRIPT, context);
  await new Promise((done) => setImmediate(done));
  const drawn = ids.sky.all();
  const text = (id) => (ids[id].hidden ? null : ids[id].textContent);
  return { ids, asked, text, title: context.document.title, drawn,
           names: drawn.filter((e) => e.tag === "text").map((e) => e.textContent),
           lit: drawn.filter((e) => e.attributes.class === "lit").length };
}

test("a plan shows without the app", async () => {
  const p = await open("?t=" + TOKEN, PLAN);
  assert.equal(p.text("kicker"), "noah's planning a night");
  assert.equal(p.text("title"), "One before New Year's");
  assert.equal(p.text("when"), "wed, dec 30 · 8 pm");
  assert.equal(p.text("line"), "Say you're in on Lore.");
  assert.equal(p.text("moment"), null);
  assert.deepEqual(p.names, ["Bar Pisellino", "8:00", "Dante", "9:30", "Smalls", "11:00"]);
  assert.equal(p.lit, 4);
  assert.equal(p.ids["open-app"].href, "lore://plan?t=" + TOKEN);
  assert.equal(p.ids["open-app"].hidden, false);
  assert.equal(p.title, "One before New Year's · Lore");
});

test("it asks only about this link, once, with the app's public key", async () => {
  const p = await open("?t=" + TOKEN.toUpperCase() + "&title=x", PLAN);
  assert.equal(p.asked.length, 1);
  assert.deepEqual(JSON.parse(p.asked[0].options.body), { p_token: TOKEN });
  assert.equal(p.asked[0].options.credentials, "omit");
  assert.ok(APP.includes('"' + p.asked[0].options.headers.apikey + '"'));
  assert.ok(APP.includes(new URL(p.asked[0].url).origin));
});

test("a hosted night always says who hosts it", async () => {
  const p = await open("?t=" + TOKEN, { ...PLAN, host: "Juniper Room" });
  assert.equal(p.text("host"), "Hosted by Juniper Room");
  assert.equal(p.text("kicker"), null);
});

test("on the night it says now and next", async () => {
  const p = await open("?t=" + TOKEN, PLAN, { now: "2026-12-31T03:00:00Z" });
  assert.equal(p.text("moment"), "now Dante · next Smalls, 11 PM");
  assert.ok(p.names.includes("now"));
});

test("a night that has been can't be joined", async () => {
  const p = await open("?t=" + TOKEN, { ...PLAN, open: false }, { now: "2026-12-31T17:00:00Z" });
  assert.equal(p.text("line"), "This night has been.");
  assert.equal(p.ids.answer.hidden, true);
  assert.equal(p.text("moment"), null);
});

test("plans from 1.0 and 1.0.1, and anything unreadable, still open in Lore", async () => {
  for (const [answer, options] of [[null], [{}], [{ title: 7 }], ["x"], [{ code: "PGRST202" }, { status: 404 }], [new Error("offline")]]) {
    const p = await open("?t=" + TOKEN, answer, options);
    assert.equal(p.ids["open-app"].href, "lore://plan?t=" + TOKEN);
    assert.equal(p.ids["open-app"].hidden, false);
    assert.equal(p.ids.answer.hidden, false);
    assert.equal(p.ids.title.textContent, "", "the page's own words are left alone");
  }
});

test("a bad link asks the server nothing", async () => {
  for (const bad of ["", "?t=", "?t=abc", "?t=" + TOKEN + "0", "?t=" + TOKEN.slice(0, 31) + "g", "?code=" + TOKEN, "?t=<script>"]) {
    const p = await open(bad, PLAN);
    assert.equal(p.asked.length, 0, bad);
    assert.equal(p.text("title"), "This link isn't a plan");
    assert.equal(p.ids.answer.hidden, true);
    assert.equal(p.ids["open-app"].href, "#");
  }
});

test("odd answers are cut down to size", async () => {
  const nasty = "<img src=x onerror=alert(1)>";
  const p = await open("?t=" + TOKEN, {
    title: nasty + "x".repeat(200), look: "constructor", stars: 9999, open: "yes", owner: 5, host: {}, starts_at: "soon",
    stops: [null, {}, { name: nasty, at: "nope" }, ...Array(40).fill({ name: "Dante" })],
  });
  assert.equal(p.text("title").length, 80);
  assert.ok(p.lit <= 12);
  assert.equal(p.names.filter((n) => n === "Dante").length, 11);
  assert.equal(p.text("when"), null);
  assert.equal(p.ids.answer.hidden, true);
  assert.deepEqual([...new Set(p.drawn.map((e) => e.tag))].filter((t) => ["img", "script", "a"].includes(t)), []);
});

test("the sky is the app's sky", () => {
  const hex = [...CORE.matchAll(/0x([0-9A-F]{6})/g)].map((m) => "#" + m[1]);
  assert.equal(hex.length, 18);
  for (const h of hex) assert.ok(SCRIPT.includes(h), h);
  const spots = [...CORE.matchAll(/Point\((0\.\d+), (0\.\d+)\)/g)].map((m) => [Number(m[1]), Number(m[2])]);
  const page = JSON.parse(SCRIPT.match(/var PLACES = (\[.*?\]);/s)[1].replace(/([[, ])\./g, "$10."));
  assert.deepEqual(page, spots);
});

test("nothing is written as HTML, and nothing loads from elsewhere", () => {
  for (const word of ["innerHTML", "outerHTML", "insertAdjacentHTML", "document.write", "eval(", "sendBeacon", "localStorage", "@import", "service_role"]) {
    assert.ok(!PAGE.includes(word), word);
  }
  assert.equal([...PAGE.matchAll(/<script[^>]+>/g)].length, 0);
  assert.ok(!/<(iframe|img|link)[^>]+(src|href)="(https?:)?\/\//.test(PAGE));
  assert.equal([...SCRIPT.matchAll(/fetch\(/g)].length, 1);
  assert.match(PAGE, /name="robots" content="noindex"/);
  assert.match(PAGE, /name="referrer" content="no-referrer"/, "the link's code isn't handed to the App Store");
});
