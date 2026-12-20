// Offline tests for deepvision-place-enrich's logic. No network, no database,
// no real secrets: the "API key" here is made up, Google and the cache are
// fakes, and every place is invented.
//
//   deno test supabase/functions/deepvision-place-enrich/

import { strict as assert } from "node:assert";
import {
  BIAS_RADIUS_METERS,
  buildSearchRequest,
  cacheKey,
  type CacheRow,
  type Candidate,
  type Deps,
  FIELD_MASK,
  gridded,
  handleRequest,
  namesAgree,
  normalizeName,
  parseCandidates,
  type Quota,
  readPlace,
  type Reply,
  SEARCH_URL,
  type SearchRequest,
  type SearchResponse,
  spansFromPeriods,
} from "./lib.ts";

const FAKE_KEY = "test-places-key-0123456789"; // fake, test-only
const USER_ID = "bbbbbbbb-cccc-4ddd-8eee-ffffffffffff";
const NOW = Date.parse("2026-12-20T15:00:00Z");
const DAY_MS = 24 * 60 * 60 * 1000;

const cornerBar: Candidate = { name: "Corner Bar", lat: 40.73328, lng: -74.0037 };
const sideBar: Candidate = { name: "Side Street Bar", lat: 40.7328, lng: -74.0037 };
const lateRoom: Candidate = { name: "Late Room", lat: 40.74668, lng: -73.988 };

/** Friday 5 PM to 2 AM, as Google lists it (Sunday is day 0). */
const fridayNight = { open: { day: 5, hour: 17, minute: 0 }, close: { day: 6, hour: 2, minute: 0 } };

function googlePlace(name: string, extra: Record<string, unknown> = {}): unknown {
  return {
    places: [{
      id: `place-${name.toLowerCase().replace(/\s+/g, "-")}`,
      displayName: { text: name, languageCode: "en" },
      primaryType: "bar",
      regularOpeningHours: { periods: [fridayNight] },
      rating: 4.4,
      userRatingCount: 312,
      ...extra,
    }],
  };
}

function cached(candidate: Candidate, extra: Partial<CacheRow> = {}): CacheRow {
  return {
    provider: "google",
    cache_key: cacheKey(candidate),
    place_id: "place-cached",
    name: candidate.name,
    lat: gridded(candidate.lat),
    lng: gridded(candidate.lng),
    primary_type: "bar",
    types: null,
    open_hours: { spans: [{ weekday: 6, opens: 1020, closes: 1560 }] },
    rating: 4.1,
    user_rating_count: 87,
    fetched_at: new Date(NOW - DAY_MS).toISOString(),
    expires_at: new Date(NOW + 29 * DAY_MS).toISOString(),
    ...extra,
  };
}

/** Everything the function touches, faked, with a record of what it did. */
type World = {
  deps: Deps;
  rows: CacheRow[];
  cacheReads: string[][];
  written: CacheRow[];
  quotaAsks: string[];
  searches: SearchRequest[];
  logs: string[];
};

function world(options: {
  user?: string | null;
  key?: string | undefined;
  rows?: CacheRow[];
  quota?: (call: number) => Quota | Promise<Quota>;
  google?: (request: SearchRequest) => SearchResponse | Promise<SearchResponse>;
  readFails?: boolean;
  writeFails?: boolean;
} = {}): World {
  const w: World = {
    rows: options.rows ?? [],
    cacheReads: [],
    written: [],
    quotaAsks: [],
    searches: [],
    logs: [],
    deps: undefined as unknown as Deps,
  };
  w.deps = {
    userId: () => Promise.resolve(options.user === undefined ? USER_ID : options.user),
    apiKey: () => ("key" in options ? options.key : FAKE_KEY),
    now: () => NOW,
    readCache: (keys, nowIso) => {
      w.cacheReads.push(keys);
      if (options.readFails) return Promise.reject(new Error("relation does not exist"));
      return Promise.resolve(
        w.rows.filter((r) => keys.includes(r.cache_key) && r.expires_at > nowIso),
      );
    },
    writeCache: (rows) => {
      if (options.writeFails) return Promise.reject(new Error("write failed"));
      w.written.push(...rows);
      return Promise.resolve();
    },
    consumeQuota: (userId) => {
      w.quotaAsks.push(userId);
      const n = w.quotaAsks.length;
      return Promise.resolve(
        options.quota ? options.quota(n) : { allowed: true, monthly_used: n, user_daily_used: n },
      );
    },
    search: (request) => {
      w.searches.push(request);
      const name = JSON.parse(request.body).textQuery as string;
      return Promise.resolve(
        options.google ? options.google(request) : { status: 200, body: googlePlace(name) },
      );
    },
    log: (line) => w.logs.push(line),
  };
  return w;
}

function post(body: unknown, method = "POST"): Request {
  return new Request("https://example.test/functions/v1/deepvision-place-enrich", {
    method,
    headers: { "content-type": "application/json", authorization: "Bearer made-up-token" },
    body: method === "POST" ? (typeof body === "string" ? body : JSON.stringify(body)) : undefined,
  });
}

async function ask(w: World, candidates: unknown): Promise<{ status: number; reply: Reply; text: string }> {
  const res = await handleRequest(post({ candidates }), w.deps);
  const text = await res.text();
  return { status: res.status, reply: JSON.parse(text) as Reply, text };
}

// --- Who gets in, and with what ---

Deno.test("only POST", async () => {
  const w = world();
  const res = await handleRequest(post(null, "GET"), w.deps);
  assert.equal(res.status, 405);
  assert.equal(res.headers.get("allow"), "POST");
  assert.equal(w.cacheReads.length + w.quotaAsks.length + w.searches.length, 0);
});

Deno.test("nobody signed in: 401, and nothing is read, counted or asked", async () => {
  const w = world({ user: null });
  const res = await handleRequest(post({ candidates: [cornerBar] }), w.deps);
  assert.equal(res.status, 401);
  assert.equal(w.cacheReads.length, 0);
  assert.equal(w.quotaAsks.length, 0);
  assert.equal(w.searches.length, 0);
});

Deno.test("a JWT check that throws is a 401, not a 500", async () => {
  const w = world();
  w.deps.userId = () => Promise.reject(new Error("auth is down"));
  const res = await handleRequest(post({ candidates: [cornerBar] }), w.deps);
  assert.equal(res.status, 401);
  assert.equal(w.searches.length, 0);
});

Deno.test("no candidates, more than three, or malformed: 400, and nothing is asked", async () => {
  const bad: unknown[] = [
    { candidates: [] },
    { candidates: [cornerBar, sideBar, lateRoom, { name: "Fourth Place", lat: 40.7, lng: -74 }] },
    { candidates: "Corner Bar" },
    {},
    [cornerBar],
    null,
    "not json at all {",
    { candidates: [{ name: "Corner Bar" }] },
    { candidates: [{ name: "   ", lat: 40.7, lng: -74 }] },
    { candidates: [{ name: 7, lat: 40.7, lng: -74 }] },
    { candidates: [{ name: "Corner Bar", lat: "40.7", lng: -74 }] },
    { candidates: [{ name: "Corner Bar", lat: 91, lng: -74 }] },
    { candidates: [{ name: "Corner Bar", lat: 40.7, lng: 181 }] },
    { candidates: [{ name: "x".repeat(121), lat: 40.7, lng: -74 }] },
    { candidates: [null] },
  ];
  for (const body of bad) {
    const w = world();
    const res = await handleRequest(post(body), w.deps);
    assert.equal(res.status, 400, JSON.stringify(body));
    assert.equal(w.cacheReads.length + w.quotaAsks.length + w.searches.length, 0);
  }
});

Deno.test("parseCandidates keeps up to three, trimmed", () => {
  const parsed = parseCandidates({ candidates: [{ name: "  Corner Bar ", lat: 40.7, lng: -74 }, sideBar, lateRoom] });
  assert.equal(parsed.ok, true);
  if (parsed.ok) {
    assert.equal(parsed.candidates.length, 3);
    assert.equal(parsed.candidates[0].name, "Corner Bar");
  }
});

// --- The cache key ---

Deno.test("the cache key is the name, lowercased and trimmed, on a 3-decimal grid", () => {
  assert.equal(cacheKey(cornerBar), "corner bar|40.733|-74.004");
  assert.equal(cacheKey({ name: "  CORNER   Bar\n", lat: 40.7334, lng: -74.0041 }), "corner bar|40.733|-74.004");
  assert.notEqual(cacheKey(cornerBar), cacheKey({ ...cornerBar, lat: 40.7346 }), "the next square is another key");
  assert.notEqual(cacheKey(cornerBar), cacheKey(sideBar));
  assert.equal(cacheKey({ name: "Zero Bar", lat: -0.0001, lng: 0.0002 }), "zero bar|0.000|0.000", "never -0.000");
  assert.equal(normalizeName("  The   Velvet\tFox "), "the velvet fox");
});

// --- Cache hits ---

Deno.test("everything cached: no budget is touched and Google is not called", async () => {
  const w = world({ rows: [cached(cornerBar), cached(sideBar)] });
  const { status, reply } = await ask(w, [cornerBar, sideBar]);
  assert.equal(status, 200);
  assert.equal(w.quotaAsks.length, 0, "a cache hit costs nothing");
  assert.equal(w.searches.length, 0);
  assert.equal(w.written.length, 0);
  assert.deepEqual(reply.results.map((r) => [r.index, r.name, r.cached, r.found]), [
    [0, "Corner Bar", true, true],
    [1, "Side Street Bar", true, true],
  ]);
  assert.deepEqual(reply.results[0].open_hours, { spans: [{ weekday: 6, opens: 1020, closes: 1560 }] });
  assert.equal(reply.results[0].rating, 4.1);
  assert.equal(reply.results[0].user_rating_count, 87);
  assert.deepEqual([reply.capped, reply.fallback, reply.reason], [false, false, null]);
});

Deno.test("a cached 'nothing there' is a hit too, and says so", async () => {
  const w = world({ rows: [cached(cornerBar, { place_id: null, name: null, open_hours: null, rating: null })] });
  const { reply } = await ask(w, [cornerBar]);
  assert.equal(w.quotaAsks.length + w.searches.length, 0);
  assert.equal(reply.results[0].found, false);
  assert.equal(reply.results[0].open_hours, null);
  assert.equal(reply.results[0].place_id, null);
});

Deno.test("an expired row is a miss", async () => {
  const w = world({ rows: [cached(cornerBar, { expires_at: new Date(NOW - 1000).toISOString() })] });
  const { reply } = await ask(w, [cornerBar]);
  assert.equal(w.quotaAsks.length, 1);
  assert.equal(w.searches.length, 1);
  assert.equal(reply.results[0].cached, false);
});

// --- No key ---

for (const key of [undefined, "", "   "]) {
  Deno.test(`no key (${JSON.stringify(key)}): Google is not called, the budget is untouched, cached results still come back`, async () => {
    const w = world({ key, rows: [cached(cornerBar)] });
    const { status, reply } = await ask(w, [cornerBar, sideBar]);
    assert.equal(status, 200);
    assert.equal(w.searches.length, 0);
    assert.equal(w.quotaAsks.length, 0);
    assert.deepEqual(reply.results.map((r) => r.name), ["Corner Bar"]);
    assert.deepEqual([reply.capped, reply.fallback, reply.reason], [false, true, "missing_key"]);
  });
}

// --- The budget ---

for (const reason of ["monthly_cap_reached", "user_daily_cap_reached"]) {
  Deno.test(`budget spent (${reason}): Google is not called, cached results still come back`, async () => {
    const w = world({
      rows: [cached(cornerBar)],
      quota: () => ({ allowed: false, monthly_used: 900, user_daily_used: 10, reason }),
    });
    const { status, reply } = await ask(w, [cornerBar, sideBar, lateRoom]);
    assert.equal(status, 200);
    assert.equal(w.quotaAsks.length, 1, "asked once, then it stops");
    assert.deepEqual(w.quotaAsks, [USER_ID], "for the signed-in account");
    assert.equal(w.searches.length, 0);
    assert.equal(w.written.length, 0);
    assert.deepEqual(reply.results.map((r) => r.name), ["Corner Bar"]);
    assert.deepEqual([reply.capped, reply.fallback, reply.reason], [true, true, reason]);
  });
}

Deno.test("the budget runs out part way: only the calls paid for are made", async () => {
  const w = world({
    quota: (n) =>
      n === 1
        ? { allowed: true, monthly_used: 900, user_daily_used: 3 }
        : { allowed: false, monthly_used: 900, user_daily_used: 3, reason: "monthly_cap_reached" },
  });
  const { reply } = await ask(w, [cornerBar, sideBar, lateRoom]);
  assert.equal(w.quotaAsks.length, 2);
  assert.equal(w.searches.length, 1, "one call was paid for");
  assert.equal(JSON.parse(w.searches[0].body).textQuery, "Corner Bar");
  assert.deepEqual(reply.results.map((r) => r.name), ["Corner Bar"]);
  assert.deepEqual([reply.capped, reply.reason], [true, "monthly_cap_reached"]);
});

Deno.test("a budget that can't be read is a no: Google is not called", async () => {
  const w = world();
  w.deps.consumeQuota = () => Promise.reject(new Error("function does not exist"));
  const { status, reply } = await ask(w, [cornerBar]);
  assert.equal(status, 200);
  assert.equal(w.searches.length, 0);
  assert.deepEqual([reply.capped, reply.fallback, reply.reason], [false, true, "quota_unavailable"]);
});

Deno.test("anything but a clear yes from the budget is a no", async () => {
  for (const answer of [null, {}, { allowed: "true" }, { allowed: 1 }]) {
    const w = world({ quota: () => answer as unknown as Quota });
    const { reply } = await ask(w, [cornerBar]);
    assert.equal(w.searches.length, 0, JSON.stringify(answer));
    assert.equal(reply.fallback, true);
    assert.equal(reply.reason, "quota_unavailable");
  }
});

Deno.test("one unit of budget per Google call, taken before it", async () => {
  const order: string[] = [];
  const w = world({ rows: [cached(cornerBar)] });
  const quota = w.deps.consumeQuota;
  const search = w.deps.search;
  w.deps.consumeQuota = (id) => {
    order.push("quota");
    return quota(id);
  };
  w.deps.search = (request) => {
    order.push("google");
    return search(request);
  };
  await ask(w, [cornerBar, sideBar, lateRoom]);
  assert.deepEqual(order, ["quota", "quota", "google", "google"], "two misses: two units, then two calls");
});

Deno.test("the same place twice in one request is asked about once", async () => {
  const w = world();
  const { reply } = await ask(w, [cornerBar, { ...cornerBar, name: " corner  BAR " }]);
  assert.equal(w.quotaAsks.length, 1);
  assert.equal(w.searches.length, 1);
  assert.equal(reply.results.length, 2);
});

// --- Asking Google ---

Deno.test("a miss asks Google's Text Search for one result near the pin, with the minimal field mask", async () => {
  const w = world();
  const { status, reply } = await ask(w, [cornerBar]);
  assert.equal(status, 200);
  assert.equal(w.searches.length, 1);
  const request = w.searches[0];
  assert.equal(request.url, "https://places.googleapis.com/v1/places:searchText");
  assert.equal(request.url, SEARCH_URL);
  assert.equal(
    request.headers["x-goog-fieldmask"],
    "places.id,places.displayName,places.primaryType,places.regularOpeningHours,places.rating,places.userRatingCount",
  );
  assert.equal(request.headers["x-goog-fieldmask"], FIELD_MASK);
  assert.equal(request.headers["x-goog-api-key"], FAKE_KEY);
  assert.ok(!request.url.includes(FAKE_KEY), "the key is never in the URL");
  assert.deepEqual(JSON.parse(request.body), {
    textQuery: "Corner Bar",
    maxResultCount: 1,
    locationBias: { circle: { center: { latitude: 40.73328, longitude: -74.0037 }, radius: 150 } },
  });
  assert.equal(BIAS_RADIUS_METERS, 150);

  // What comes back, in the app's own shape.
  assert.deepEqual(reply, {
    results: [{
      index: 0,
      name: "Corner Bar",
      lat: 40.73328,
      lng: -74.0037,
      cached: false,
      found: true,
      place_id: "place-corner-bar",
      primary_type: "bar",
      open_hours: { spans: [{ weekday: 6, opens: 1020, closes: 1560 }] },
      rating: 4.4,
      user_rating_count: 312,
    }],
    capped: false,
    fallback: false,
    reason: null,
  });
});

Deno.test("what Google said is cached for 30 days, by place and not by person", async () => {
  const w = world();
  await ask(w, [cornerBar]);
  assert.equal(w.written.length, 1);
  const row = w.written[0];
  assert.equal(row.provider, "google");
  assert.equal(row.cache_key, "corner bar|40.733|-74.004");
  assert.equal(row.place_id, "place-corner-bar");
  assert.equal(row.name, "Corner Bar");
  assert.deepEqual([row.lat, row.lng], [40.733, -74.004], "the grid square, not a finer pin");
  assert.equal(row.fetched_at, new Date(NOW).toISOString());
  assert.equal(row.expires_at, new Date(NOW + 30 * DAY_MS).toISOString());
  assert.ok(!JSON.stringify(row).includes(USER_ID), "no account in the cache");

  // The next request for it is a hit.
  w.rows.push(...w.written);
  const again = await ask(w, [cornerBar]);
  assert.equal(w.searches.length, 1, "not asked again");
  assert.equal(w.quotaAsks.length, 1);
  assert.equal(again.reply.results[0].cached, true);
});

Deno.test("the key is never echoed or logged", async () => {
  for (
    const w of [
      world(),
      world({ google: () => ({ status: 403, body: null }) }),
      world({ quota: () => ({ allowed: false, reason: "monthly_cap_reached" }) }),
    ]
  ) {
    const { text } = await ask(w, [cornerBar, sideBar]);
    assert.ok(!text.includes(FAKE_KEY));
    assert.ok(w.logs.length > 0);
    for (const line of w.logs) {
      assert.ok(!line.includes(FAKE_KEY));
      assert.ok(!line.includes(USER_ID), "nor who asked");
      assert.ok(!line.toLowerCase().includes("corner"), "nor what about");
    }
    assert.ok(!JSON.stringify(w.written).includes(FAKE_KEY));
  }
});

Deno.test("Google has nothing by that name: remembered for a week, so it isn't asked every night", async () => {
  const w = world({ google: () => ({ status: 200, body: {} }) });
  const { reply } = await ask(w, [cornerBar]);
  assert.equal(reply.results[0].found, false);
  assert.equal(reply.results[0].open_hours, null);
  assert.deepEqual([reply.capped, reply.fallback], [false, false]);
  assert.equal(w.written[0].place_id, null);
  assert.equal(w.written[0].expires_at, new Date(NOW + 7 * DAY_MS).toISOString());
});

Deno.test("Google's best match is some other place: its hours are not used", async () => {
  const w = world({ google: () => ({ status: 200, body: googlePlace("Harbor Pizza") }) });
  const { reply } = await ask(w, [cornerBar]);
  assert.equal(reply.results[0].found, false);
  assert.equal(reply.results[0].open_hours, null);
  assert.equal(w.written[0].place_id, null);
});

Deno.test("Google fails for one place: the others still come back, and nothing wrong is cached", async () => {
  const w = world({
    google: (request) =>
      JSON.parse(request.body).textQuery === "Side Street Bar"
        ? { status: 500, body: null }
        : { status: 200, body: googlePlace(JSON.parse(request.body).textQuery) },
  });
  const { status, reply } = await ask(w, [cornerBar, sideBar]);
  assert.equal(status, 200);
  assert.deepEqual(reply.results.map((r) => r.name), ["Corner Bar"]);
  assert.deepEqual([reply.capped, reply.fallback, reply.reason], [false, true, "provider_error"]);
  assert.deepEqual(w.written.map((r) => r.cache_key), [cacheKey(cornerBar)]);
});

Deno.test("Google can't be reached: a 200 with fallback, not an error", async () => {
  const w = world({ google: () => Promise.reject(new Error("timed out")) });
  const { status, reply } = await ask(w, [cornerBar]);
  assert.equal(status, 200);
  assert.deepEqual(reply.results, []);
  assert.deepEqual([reply.capped, reply.fallback, reply.reason], [false, true, "provider_error"]);
  assert.equal(w.written.length, 0);
});

Deno.test("a cache that can't be read or written doesn't fail the request, and the budget still applies", async () => {
  const w = world({ readFails: true, writeFails: true });
  const { status, reply } = await ask(w, [cornerBar]);
  assert.equal(status, 200);
  assert.equal(w.quotaAsks.length, 1);
  assert.equal(reply.results[0].found, true);
});

// --- Reading Google's answer ---

Deno.test("opening hours become the app's spans: Sunday is 1, and past midnight runs over 1440", () => {
  assert.deepEqual(spansFromPeriods([fridayNight]), [{ weekday: 6, opens: 1020, closes: 1560 }]);
  assert.deepEqual(
    spansFromPeriods([{ open: { day: 0, hour: 11, minute: 30 }, close: { day: 0, hour: 22, minute: 0 } }]),
    [{ weekday: 1, opens: 690, closes: 1320 }],
  );
  // Saturday night into Sunday morning wraps the week.
  assert.deepEqual(
    spansFromPeriods([{ open: { day: 6, hour: 20, minute: 0 }, close: { day: 0, hour: 4, minute: 0 } }]),
    [{ weekday: 7, opens: 1200, closes: 1680 }],
  );
});

Deno.test("a place that never closes is open every day", () => {
  assert.deepEqual(spansFromPeriods([{ open: { day: 0, hour: 0, minute: 0 } }]), [
    { weekday: null, opens: 0, closes: 1440 },
  ]);
});

Deno.test("a period that runs for days is open on each of them", () => {
  // Friday 6 PM to Monday 2 AM.
  const spans = spansFromPeriods([{ open: { day: 5, hour: 18, minute: 0 }, close: { day: 1, hour: 2, minute: 0 } }]);
  assert.deepEqual(spans, [
    { weekday: 6, opens: 1080, closes: 1440 },
    { weekday: 7, opens: 0, closes: 1440 },
    { weekday: 1, opens: 0, closes: 1560 },
  ]);
});

Deno.test("hours that make no sense are left out", () => {
  assert.deepEqual(spansFromPeriods(undefined), []);
  assert.deepEqual(spansFromPeriods("always"), []);
  assert.deepEqual(spansFromPeriods([null, {}, { open: { day: 9, hour: 1 } }, { open: { day: 1, hour: 30 }, close: { day: 1, hour: 2 } }]), []);
});

Deno.test("readPlace takes the first place, and only what's used", () => {
  const place = readPlace(googlePlace("Corner Bar"));
  assert.deepEqual(place, {
    id: "place-corner-bar",
    name: "Corner Bar",
    primaryType: "bar",
    hours: { spans: [{ weekday: 6, opens: 1020, closes: 1560 }] },
    rating: 4.4,
    userRatingCount: 312,
  });
  assert.equal(readPlace({}), null);
  assert.equal(readPlace({ places: [] }), null);
  assert.equal(readPlace({ places: [{ displayName: { text: "No Id" } }] }), null);
  assert.equal(readPlace(null), null);
  const bare = readPlace({ places: [{ id: "p1", displayName: { text: "Bare Place" }, rating: 11, userRatingCount: -3 }] });
  assert.deepEqual(bare, { id: "p1", name: "Bare Place", primaryType: null, hours: null, rating: null, userRatingCount: null });
});

Deno.test("names agree when one's words are all in the other", () => {
  assert.ok(namesAgree("Corner Bar", "Corner Bar"));
  assert.ok(namesAgree("Corner Bar", "The Corner Bar & Grill"));
  assert.ok(namesAgree("Café Lumière", "Cafe Lumiere"));
  assert.ok(namesAgree("Joe's Pizza", "Joes Pizza"));
  assert.ok(!namesAgree("Corner Bar", "Harbor Pizza"));
  assert.ok(!namesAgree("Corner Bar", "Corner Bistro"));
  assert.ok(!namesAgree("", "Corner Bar"));
});

Deno.test("buildSearchRequest puts the key in a header only", () => {
  const request = buildSearchRequest(lateRoom, FAKE_KEY);
  assert.ok(!request.url.includes(FAKE_KEY));
  assert.ok(!request.body.includes(FAKE_KEY));
  assert.equal(request.headers["x-goog-api-key"], FAKE_KEY);
});
