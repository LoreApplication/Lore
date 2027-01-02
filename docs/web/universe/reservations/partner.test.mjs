// Checks docs/web/universe/reservations/partner.html: the partner bar's desk, as a mock.
// Run from the repo root:  node --test docs/web/universe/reservations/partner.test.mjs
// Nothing to install, and no network: the page's own script runs on a stand-in page. The page has no
// way to reach a network at all, and the first test here is that it stays that way.
// (Node isn't on every machine that works on this branch. ReservationPartnerPageTests in LoreCore reads
// the same file and always runs.)
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import vm from "node:vm";

const PAGE = readFileSync(new URL("./partner.html", import.meta.url), "utf8");
const COPY = readFileSync(new URL("../../../../Packages/LoreCore/Sources/LoreCore/ReservationCopy.swift", import.meta.url), "utf8");
const CORE = readFileSync(new URL("../../../../Packages/LoreCore/Sources/LoreCore/ReservationRequest.swift", import.meta.url), "utf8");
const SCRIPT = PAGE.match(/<script>(.*?)<\/script>/s)[1];

class Element {
  constructor(tag) { this.tag = tag; this.children = []; this.attributes = {}; this.textContent = ""; this.hidden = false; this.className = ""; this.onclick = null; }
  setAttribute(k, v) { this.attributes[k] = v; }
  appendChild(c) { this.children.push(c); return c; }
  removeChild(c) { this.children = this.children.filter((x) => x !== c); }
  get firstChild() { return this.children[0] ?? null; }
  all() { return [this, ...this.children.flatMap((c) => c.all())]; }
}

// The page, opened: its script run once on a stand-in document that has the page's own ids.
function open() {
  const ids = {}, made = [];
  for (const [, tag, id, rest] of PAGE.matchAll(/<(\w+)[^>]*? id="([\w-]+)"([^>]*)>/g)) {
    ids[id] = new Element(tag);
    ids[id].hidden = /\bhidden\b/.test(rest);
  }
  const document = {
    getElementById: (id) => ids[id] ?? null,
    createElement: (tag) => { const el = new Element(tag); made.push(el); return el; },
  };
  // Only a document. No window, no fetch, no storage: the script would throw if it reached for one.
  const context = vm.createContext({ document });
  vm.runInContext(SCRIPT, context);
  const desk = context.desk;
  const cards = () => ids.rows.children.map((card) => {
    const all = card.all();
    const text = (cls) => all.find((e) => e.className === cls)?.textContent ?? null;
    return {
      name: all.find((e) => e.tag === "h2").textContent, status: text("status"), table: text("table"), slot: text("slot"), note: text("note"),
      buttons: all.filter((e) => e.tag === "button"),
      press(title) { const b = this.buttons.find((e) => e.textContent === title); assert.ok(b, title); b.onclick(); },
    };
  });
  return { ids, desk, cards, made };
}

// A string constant in ReservationCopy.swift: `public static let name = "..."`.
function copy(name) {
  const m = COPY.match(new RegExp(`static let ${name} = "((?:[^"\\\\]|\\\\.)*)"`));
  assert.ok(m, `ReservationCopy.${name}`);
  return m[1];
}

test("the page can't reach anything", () => {
  for (const word of ["fetch(", "XMLHttpRequest", "supabase", "http://", "https://", "WebSocket", "EventSource", "sendBeacon", "import(",
                      "localStorage", "sessionStorage", "indexedDB", "document.cookie", "innerHTML", "outerHTML", "insertAdjacentHTML",
                      "document.write", "eval(", "@import", "url(", "service_role", "navigator."]) {
    assert.ok(!PAGE.toLowerCase().includes(word.toLowerCase()), word);
  }
  assert.equal([...PAGE.matchAll(/<script[^>]+>/g)].length, 0, "one script, in the page");
  assert.equal([...PAGE.matchAll(/<(iframe|img|link|form|a|video|audio|object|embed)\b/g)].length, 0, "nothing loads and nothing leads anywhere");
  assert.ok(!/\b(src|href|action)=/.test(PAGE));
  assert.match(PAGE, /name="robots" content="noindex"/);
  assert.match(PAGE, /name="referrer" content="no-referrer"/);
});

test("the words are the app's", () => {
  const { desk, ids } = open();
  const W = desk.WORDS;
  assert.equal(W.title, copy("deskTitle"));
  assert.equal(W.sees, copy("deskSees"));
  assert.equal(W.mock, copy("deskMock"));
  assert.equal(W.empty, copy("deskEmpty"));
  assert.equal(W.confirm, copy("deskConfirm"));
  assert.equal(W.offer, copy("deskOffer"));
  assert.equal(W.cantDo, copy("deskCantDo"));
  assert.equal(W.cancel, copy("deskCancel"));
  // Every status, in the bar's words: `case .requested: return "New"` inside deskStatus.
  const statuses = COPY.match(/static func deskStatus\(.*?\n    }\n/s)[0];
  const inApp = Object.fromEntries([...statuses.matchAll(/case \.(\w+): return "([^"]+)"/g)].map((m) => [m[1], m[2]]));
  assert.deepEqual({ ...W.status }, inApp);
  assert.equal(Object.keys(inApp).length, 7);
  // And the seven states are the app's seven.
  const cases = CORE.match(/enum ReservationRequestStatus[^\n]*\n\s*case ([^\n]+)/)[1].split(",").map((s) => s.trim());
  assert.deepEqual(Object.keys(W.status).sort(), cases.sort());
  assert.deepEqual(Object.keys(desk.STEPS).sort(), cases.sort());
  // What the page says before its script runs is the same.
  for (const [id, word] of [["title", W.title], ["sees", W.sees], ["mock", W.mock], ["empty", W.empty]]) {
    assert.ok(PAGE.includes(`id="${id}"`) && PAGE.includes(`>${word}</`), id);
    assert.ok(ids[id]);
  }
});

test("a bar is handed a first name, a size, a time, a note, a label and a status, and nothing else", () => {
  const { desk } = open();
  // The fields are PartnerDeskRow's stored ones.
  const row = CORE.match(/public struct PartnerDeskRow[^{]*\{(.*?)\n\n/s)[1];
  const inApp = [...row.matchAll(/public (?:let|var) (\w+):/g)].map((m) => m[1]);
  assert.deepEqual([...desk.FIELDS], inApp);
  assert.ok(desk.ROWS.length >= 5);
  for (const r of desk.ROWS) {
    assert.deepEqual(Object.keys(r), [...desk.FIELDS], r.id);
    assert.match(r.firstName, /^\p{L}+$/u, "a first name: one word");
    assert.ok(Number.isInteger(r.partySize) && r.partySize >= 1 && r.partySize <= 50);
    assert.ok(desk.when(r.time), r.time);
    assert.ok(r.status in desk.WORDS.status, r.status);
  }
  assert.equal(new Set(desk.ROWS.map((r) => r.id)).size, desk.ROWS.length);
});

test("each request is drawn as its row, with its status in the bar's words", () => {
  const { desk, cards, ids } = open();
  const drawn = cards();
  assert.equal(drawn.length, desk.ROWS.length);
  assert.equal(ids.empty.hidden, true);
  assert.equal(drawn[0].name, "Ben");
  assert.equal(drawn[0].status, "New");
  assert.equal(drawn[0].table, "Table for 6 \u00B7 Thu, Jan 14 \u00B7 10:30 PM");
  assert.equal(drawn[0].note, "A birthday, nothing fancy.");
  assert.equal(drawn[0].slot, null);
  assert.equal(drawn[1].slot, "West Village crawl, stop 2");
  assert.equal(drawn[1].note, null);
  assert.equal(drawn[3].table, "Table for 4 \u00B7 Thu, Jan 14 \u00B7 8 PM", "no :00");
  desk.ROWS.forEach((r, i) => assert.equal(drawn[i].status, desk.WORDS.status[r.status]));
});

test("the buttons are the bar's column of the table", () => {
  const { desk, cards } = open();
  const titles = (card) => card.buttons.map((b) => b.textContent);
  const by = (status) => cards()[desk.ROWS.findIndex((r) => r.status === status)];
  assert.deepEqual(titles(by("requested")), ["Confirm", "Offer another time", "Can't do it"]);
  assert.deepEqual(titles(by("alternateOffered")), ["Offer another time", "Can't do it"]);
  assert.deepEqual(titles(by("confirmed")), ["Cancel the table"]);
  for (const closed of ["cantDo", "withdrawn", "expired"]) assert.deepEqual(titles(by(closed)), [], closed);
  for (const b of cards().flatMap((c) => c.buttons)) assert.equal(b.attributes.type, "button");
});

test("confirm, can't do it and cancel", () => {
  const { desk, cards } = open();
  cards()[0].press("Confirm");
  assert.equal(desk.ROWS[0].status, "confirmed");
  assert.equal(cards()[0].status, "Confirmed");
  assert.deepEqual(cards()[0].buttons.map((b) => b.textContent), ["Cancel the table"]);
  cards()[0].press("Cancel the table");
  assert.equal(cards()[0].status, "Cancelled by you");
  assert.deepEqual(cards()[0].buttons, []);
  cards()[1].press("Can't do it");
  assert.equal(cards()[1].status, "Couldn't do it");
  assert.deepEqual(cards()[1].buttons, []);
  // Nothing else moved.
  assert.deepEqual(Array.from(desk.ROWS, (r) => r.status).slice(2), ["alternateOffered", "confirmed", "cantDo", "withdrawn", "expired"]);
});

test("offering another time", () => {
  const { desk, cards } = open();
  cards()[0].press("Offer another time");
  assert.deepEqual(cards()[0].buttons.map((b) => b.textContent),
                   ["Confirm", "Offer another time", "Can't do it", "10:45 PM", "11 PM", "11:15 PM"]);
  assert.equal(desk.ROWS[0].status, "requested", "nothing is offered until a time is picked");
  cards()[0].press("11 PM");
  assert.equal(desk.ROWS[0].status, "alternateOffered");
  assert.equal(desk.ROWS[0].time, "2027-01-14T23:00");
  assert.equal(cards()[0].status, "Offered another time");
  assert.equal(cards()[0].table, "Table for 6 \u00B7 Thu, Jan 14 \u00B7 11 PM");
  assert.deepEqual(cards()[0].buttons.map((b) => b.textContent), ["Offer another time", "Can't do it"], "the times are put away");
  // Pressing it twice puts the times away again, and a time past midnight is the next day.
  cards()[0].press("Offer another time");
  cards()[0].press("Offer another time");
  assert.equal(cards()[0].buttons.length, 2);
  assert.equal(desk.later("2027-01-14T23:30", 45), "2027-01-15T00:15");
  assert.equal(desk.when("2027-01-15T00:15"), "Fri, Jan 15 \u00B7 12:15 AM");
  assert.equal(desk.when("2027-01-31T12:00"), "Sun, Jan 31 \u00B7 12 PM");
});

test("a step that can't follow is not taken", () => {
  const { desk } = open();
  const rows = JSON.parse(JSON.stringify(desk.ROWS));
  const before = JSON.stringify(rows);
  const id = (status) => rows.find((r) => r.status === status).id;
  for (const [status, step] of [["confirmed", "confirm"], ["confirmed", "offer"], ["confirmed", "cantDo"], ["requested", "cancel"],
                                ["alternateOffered", "confirm"], ["alternateOffered", "cancel"], ["cantDo", "confirm"],
                                ["withdrawn", "confirm"], ["expired", "offer"], ["requested", "withdraw"], ["requested", "acceptOffer"],
                                ["requested", "constructor"], ["requested", "__proto__"]]) {
    assert.equal(desk.answer(rows, id(status), step, "2027-01-20T20:00"), false, `${status} then ${step}`);
  }
  assert.equal(desk.answer(rows, "no-such-request", "confirm"), false);
  assert.equal(desk.answer(rows, id("requested"), "offer"), false, "an offer names a time");
  assert.equal(desk.answer(rows, id("requested"), "offer", "soon"), false);
  assert.equal(desk.answer(rows, id("requested"), "offer", rows.find((r) => r.status === "requested").time), false, "the same time is no other time");
  assert.equal(JSON.stringify(rows), before, "nothing was changed");
});

test("what a guest wrote is shown as text", () => {
  const { desk, cards, made } = open();
  const nasty = "<img src=x onerror=alert(1)>";
  desk.ROWS[0].note = nasty;
  desk.ROWS[0].firstName = nasty;
  desk.draw();
  assert.equal(cards()[0].note, nasty);
  assert.equal(cards()[0].name, nasty);
  assert.deepEqual([...new Set(made.map((e) => e.tag))].sort(), ["button", "div", "h2", "p", "section", "span"]);
});

test("with no requests it says so", () => {
  const { desk, cards, ids } = open();
  desk.ROWS.length = 0;
  desk.draw();
  assert.equal(cards().length, 0);
  assert.equal(ids.empty.hidden, false);
});
