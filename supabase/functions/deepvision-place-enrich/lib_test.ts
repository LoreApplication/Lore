// Offline tests for deepvision-place-enrich's logic. No network, no database,
// no real secrets: the "API key" here is made up, Google and the cache are
// fakes, and every place is invented.
//
//   deno test supabase/functions/deepvision-place-enrich/

import { strict as assert } from "node:assert";
import {
  BIAS_RADIUS_METERS,
  buildSearchRequest,
  CACHE_HOURS,
  cacheKey,
  cacheRow,
  type CacheRow,
  type Candidate,
  type Deps,
  FIELD_MASK,
  handleRequest,
  isFresh,
  MAX_CACHE_HOURS,
  MAX_MONTHLY,
  MAX_USER_DAILY,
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
const HOUR_MS = 60 * 60 * 1000;
const DAY_MS = 24 * HOUR_MS;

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
    open_hours: { spans: [{ weekday: 6, opens: 1020, closes: 1560 }] },
    fetched_at: new Date(NOW - 2 * HOUR_MS).toISOString(),
    expires_at: new Date(NOW + 21 * HOUR_MS).toISOString(),
    ...extra,
  };
}

/** Everything the function touches, faked, with a record of what it did. */
type World = {
  deps: Deps;
  rows: CacheRow[];
  cacheReads: string[][];
  written: CacheRow[];
  /** How many times the expired rows were swept. */
  purges: number;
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
  purgeFails?: boolean;
} = {}): World {
  const w: World = {
    rows: options.rows ?? [],
    cacheReads: [],
    written: [],
    purges: 0,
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
    purgeCache: () => {
      w.purges += 1;
      if (options.purgeFails) return Promise.reject(new Error("function does not exist"));
      // As the database does it: every row past its time goes.
      w.rows = w.rows.filter((r) => Date.parse(r.expires_at) > NOW);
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
  assert.equal(w.cacheReads.length + w.quotaAsks.length + w.searches.length + w.purges, 0);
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
  assert.deepEqual(Object.keys(reply.results[0]).sort(), [
    "cached",
    "found",
    "index",
    "lat",
    "lng",
    "name",
    "open_hours",
    "place_id",
  ], "the app's own name and pin, Google's place ID, and the hour windows: nothing else");
  assert.deepEqual([reply.capped, reply.fallback, reply.reason], [false, false, null]);
});

Deno.test("a cached 'nothing there' is a hit too, and says so", async () => {
  const w = world({ rows: [cached(cornerBar, { place_id: null, open_hours: null })] });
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

// --- Google's terms: a short-lived cache ---

Deno.test("a cached answer is served for 23 hours and can never be kept past 24", () => {
  assert.equal(CACHE_HOURS, 23);
  assert.equal(MAX_CACHE_HOURS, 24);
  assert.ok(CACHE_HOURS < MAX_CACHE_HOURS, "an hour of room for the hourly sweep");
  for (const place of [{ id: "place-corner-bar", name: "Corner Bar", hours: null }, null]) {
    const row = cacheRow(cornerBar, place, NOW);
    const kept = Date.parse(row.expires_at) - Date.parse(row.fetched_at);
    assert.equal(row.fetched_at, new Date(NOW).toISOString());
    assert.equal(kept, 23 * HOUR_MS, "found or not, the same short while");
    assert.ok(kept <= 24 * HOUR_MS);
  }
});

Deno.test("only the place ID and the hour windows are kept: never Google's name, type, rating or pin", async () => {
  const w = world({
    google: () => ({
      status: 200,
      // Even if Google sent more than was asked for.
      body: googlePlace("Corner Bar", {
        primaryType: "bar",
        types: ["bar", "point_of_interest"],
        rating: 4.4,
        userRatingCount: 312,
        formattedAddress: "1 Made Up St, New York",
        location: { latitude: 40.733281, longitude: -74.003702 },
        nationalPhoneNumber: "(212) 555-0100",
        websiteUri: "https://cornerbar.example",
        editorialSummary: { text: "A made-up bar on a made-up corner." },
      }),
    }),
  });
  const { reply, text } = await ask(w, [{ ...cornerBar, name: "corner bar" }]);
  assert.equal(w.written.length, 1);
  const row = w.written[0];
  assert.deepEqual(Object.keys(row).sort(), [
    "cache_key",
    "expires_at",
    "fetched_at",
    "open_hours",
    "place_id",
    "provider",
  ]);
  assert.deepEqual(row, {
    provider: "google",
    cache_key: "corner bar|40.733|-74.004",
    place_id: "place-corner-bar",
    open_hours: { spans: [{ weekday: 6, opens: 1020, closes: 1560 }] },
    fetched_at: new Date(NOW).toISOString(),
    expires_at: new Date(NOW + 23 * HOUR_MS).toISOString(),
  });
  // Google's own spelling of the name ("Corner Bar") is nowhere: the key and the
  // answer carry the app's ("corner bar").
  for (const kept of [JSON.stringify(row), text]) {
    for (const raw of ["Corner Bar", "4.4", "312", "Made Up St", "555-0100", "cornerbar.example", "made-up corner", "point_of_interest", "40.733281"]) {
      assert.ok(!kept.includes(raw), `${raw} was kept`);
    }
  }
  assert.equal(reply.results[0].name, "corner bar");
  assert.deepEqual(reply.results[0].open_hours, { spans: [{ weekday: 6, opens: 1020, closes: 1560 }] });
});

Deno.test("Google is never asked for a rating, a type, an address or a pin", () => {
  const fields = FIELD_MASK.split(",");
  assert.deepEqual(fields, ["places.id", "places.displayName", "places.regularOpeningHours"]);
  for (const field of ["rating", "userRatingCount", "primaryType", "types", "formattedAddress", "location", "photos", "reviews"]) {
    assert.ok(!FIELD_MASK.includes(field), field);
  }
});

Deno.test("a row is never served a day after it was fetched, whatever its expiry says", async () => {
  // Fresh: fetched 22 hours ago, an hour left.
  const fresh = cached(cornerBar, {
    fetched_at: new Date(NOW - 22 * HOUR_MS).toISOString(),
    expires_at: new Date(NOW + HOUR_MS).toISOString(),
  });
  assert.ok(isFresh(fresh, NOW));
  // A row from an older, longer-lived cache: 3 days old, with 27 days "left".
  const stale = cached(cornerBar, {
    fetched_at: new Date(NOW - 3 * DAY_MS).toISOString(),
    expires_at: new Date(NOW + 27 * DAY_MS).toISOString(),
  });
  assert.ok(!isFresh(stale, NOW));
  assert.ok(!isFresh(cached(cornerBar, { fetched_at: new Date(NOW - 24 * HOUR_MS).toISOString() }), NOW), "24 hours on the dot");
  assert.ok(!isFresh(cached(cornerBar, { expires_at: new Date(NOW).toISOString() }), NOW), "expired on the dot");
  assert.ok(!isFresh(cached(cornerBar, { fetched_at: "not a date" }), NOW));
  assert.ok(!isFresh(cached(cornerBar, { expires_at: "" }), NOW));

  const w = world({ rows: [stale] });
  // The database would have swept it; say the sweep failed, and the read handed it over anyway.
  w.deps.purgeCache = () => Promise.reject(new Error("sweep failed"));
  w.deps.readCache = () => Promise.resolve([stale]);
  const { reply } = await ask(w, [cornerBar]);
  assert.equal(w.searches.length, 1, "asked afresh");
  assert.equal(reply.results[0].cached, false);
  assert.equal(w.written[0].expires_at, new Date(NOW + 23 * HOUR_MS).toISOString(), "and the new row is short-lived");
});

Deno.test("every request sweeps the expired rows out of the cache", async () => {
  const old = cached(sideBar, {
    fetched_at: new Date(NOW - 23 * HOUR_MS - 1000).toISOString(),
    expires_at: new Date(NOW - 1000).toISOString(),
  });
  const w = world({ rows: [cached(cornerBar), old] });
  const { reply } = await ask(w, [cornerBar]);
  assert.equal(w.purges, 1, "even when everything asked about is cached");
  assert.deepEqual(w.rows.map((r) => r.cache_key), [cacheKey(cornerBar)], "the expired row is gone, not just ignored");
  assert.equal(reply.results[0].cached, true);
  assert.equal(w.searches.length, 0);
  await ask(w, [lateRoom]);
  assert.equal(w.purges, 2);
});

Deno.test("a sweep that fails doesn't fail the request", async () => {
  const w = world({ purgeFails: true, rows: [cached(cornerBar)] });
  const { status, reply } = await ask(w, [cornerBar, sideBar]);
  assert.equal(status, 200);
  assert.equal(w.purges, 1);
  assert.deepEqual(reply.results.map((r) => [r.name, r.cached]), [["Corner Bar", true], ["Side Street Bar", false]]);
  assert.deepEqual([reply.capped, reply.fallback, reply.reason], [false, false, null]);

  // Nor does one that throws outright.
  const thrown = world();
  thrown.deps.purgeCache = () => {
    throw new Error("not even a promise");
  };
  assert.equal((await ask(thrown, [cornerBar])).status, 200);
});

Deno.test("the caps are what they were: 900 Google calls a month for everyone, 10 a day for one account", () => {
  assert.equal(MAX_MONTHLY, 900);
  assert.equal(MAX_USER_DAILY, 10);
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
    "places.id,places.displayName,places.regularOpeningHours",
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
      open_hours: { spans: [{ weekday: 6, opens: 1020, closes: 1560 }] },
    }],
    capped: false,
    fallback: false,
    reason: null,
  });
});

// Changed on purpose (Google Maps Platform's terms): this said 30 days, and the row
// carried Google's name for the place. A cached answer now lasts 23 hours and holds
// the place ID and the hour windows only.
Deno.test("what Google said is cached for 23 hours, by place and not by person", async () => {
  const w = world();
  await ask(w, [cornerBar]);
  assert.equal(w.written.length, 1);
  const row = w.written[0];
  assert.equal(row.provider, "google");
  assert.equal(row.cache_key, "corner bar|40.733|-74.004");
  assert.equal(row.place_id, "place-corner-bar");
  assert.deepEqual(row.open_hours, { spans: [{ weekday: 6, opens: 1020, closes: 1560 }] });
  assert.equal(row.fetched_at, new Date(NOW).toISOString());
  assert.equal(row.expires_at, new Date(NOW + 23 * HOUR_MS).toISOString());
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

// Changed on purpose (Google Maps Platform's terms): this said a week. Every row in the
// cache now has the same short life, and the table refuses a longer one.
Deno.test("Google has nothing by that name: remembered for 23 hours, so it isn't asked again the same night", async () => {
  const w = world({ google: () => ({ status: 200, body: {} }) });
  const { reply } = await ask(w, [cornerBar]);
  assert.equal(reply.results[0].found, false);
  assert.equal(reply.results[0].open_hours, null);
  assert.deepEqual([reply.capped, reply.fallback], [false, false]);
  assert.equal(w.written[0].place_id, null);
  assert.equal(w.written[0].open_hours, null);
  assert.equal(w.written[0].expires_at, new Date(NOW + 23 * HOUR_MS).toISOString());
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
  // Changed on purpose: the type and the rating used to be read too. They are no
  // longer asked for, and dropped here if Google sends them anyway.
  assert.deepEqual(place, {
    id: "place-corner-bar",
    name: "Corner Bar",
    hours: { spans: [{ weekday: 6, opens: 1020, closes: 1560 }] },
  });
  assert.equal(readPlace({}), null);
  assert.equal(readPlace({ places: [] }), null);
  assert.equal(readPlace({ places: [{ displayName: { text: "No Id" } }] }), null);
  assert.equal(readPlace(null), null);
  const bare = readPlace({ places: [{ id: "p1", displayName: { text: "Bare Place" }, rating: 11, userRatingCount: -3 }] });
  assert.deepEqual(bare, { id: "p1", name: "Bare Place", hours: null });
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

Deno.test("a body over the limit is refused before anything is looked up", async () => {
  const w = world({});
  const res = await handleRequest(post({ candidates: [cornerBar], pad: "x".repeat(20_000) }), w.deps);
  assert.equal(res.status, 400);
  assert.equal(w.searches.length, 0);
});
