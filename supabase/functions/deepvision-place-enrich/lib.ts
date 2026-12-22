// deepvision-place-enrich: everything but the wiring. No Deno APIs, no network,
// no database here: index.ts hands in the pieces that touch them (`Deps`), so
// lib_test.ts can run all of it offline.
//
//   deno test supabase/functions/deepvision-place-enrich/

// --- The numbers ---

/** Who is asked. Also the cache's `provider` column. */
export const PROVIDER = "google";
/** One stop's top places: never more in one request. */
export const MAX_CANDIDATES = 3;
/** Google gives 1,000 Text Search Enterprise calls a month free. 900 leaves room. */
export const MAX_MONTHLY = 900;
/** Google calls one account may cause in a day. Cache hits don't count. */
export const MAX_USER_DAILY = 10;
/** The field mask below asks for opening hours: Text Search Enterprise. */
export const TIER = "enterprise";
/**
 * The most a cached answer may ever be kept, fetched to deleted. Google Maps
 * Platform's terms let a place ID be stored for good, and anything else Google
 * lists only be cached for a short while to make things faster. A day is the
 * line drawn here, and the database refuses a row that asks for more
 * (public.deepvision_place_cache's check).
 */
export const MAX_CACHE_HOURS = 24;
/**
 * How long an answer is served from the cache: 23 hours. An hour short of the
 * line, because expired rows are swept hourly (and on every request), so the
 * last of a row is gone within 24 hours of when it was fetched.
 */
export const CACHE_HOURS = 23;
export const SEARCH_URL = "https://places.googleapis.com/v1/places:searchText";
/**
 * Only what's used, and nothing that is only kept: the place's ID, its name
 * (to check Google answered about the place asked for; never stored, never
 * sent on) and its opening hours. No rating, no type, no address, no pin.
 * Each field asked for can also raise the price tier.
 */
export const FIELD_MASK = "places.id,places.displayName,places.regularOpeningHours";
/** How far around the candidate's pin Google is told to prefer. */
export const BIAS_RADIUS_METERS = 150;
export const MAX_NAME_LENGTH = 120;

const HOUR_MS = 60 * 60 * 1000;

// --- Shapes ---

/** A place a stop could be, as the app sends it. */
export type Candidate = { name: string; lat: number; lng: number };

/**
 * One stretch of being open, as the app's `PlaceHours.Span` has it: `weekday` 1
 * (Sunday) to 7, or null for every day; minutes since that day's midnight;
 * `closes` over 1440 means after midnight (1 AM is 1500).
 */
export type Span = { weekday: number | null; opens: number; closes: number };
export type OpenHours = { spans: Span[] };

/**
 * A row of public.deepvision_place_cache, all of it. `place_id` null: asked,
 * and nothing was there. `cache_key` is Lore's own (the name and pin the app
 * sent). From Google there is only the place's ID and `open_hours`, the hour
 * windows worked out from its listing; never its name, type, rating, address
 * or pin. Gone within `MAX_CACHE_HOURS` of `fetched_at`.
 */
export type CacheRow = {
  provider: string;
  cache_key: string;
  place_id: string | null;
  open_hours: OpenHours | null;
  fetched_at: string;
  expires_at: string;
};

/** What is known about one candidate. `index` is its place in the request. */
export type Result = {
  index: number;
  name: string;
  lat: number;
  lng: number;
  /** From the cache: no Google call was made for it. */
  cached: boolean;
  /** Google lists a place by this name here. False: it doesn't, and the rest is null. */
  found: boolean;
  place_id: string | null;
  open_hours: OpenHours | null;
};

/**
 * The answer, always HTTP 200 once the request itself is fine.
 * - `results`: what is known, cached or just fetched. A candidate nothing is
 *   known about is left out.
 * - `capped`: a budget is spent (the month's, or this account's day). The app
 *   stops asking for the rest of its session.
 * - `fallback`: at least one candidate could not be looked up, so the app goes
 *   on with what it works out on the phone for it.
 * - `reason`: why, when either is true: 'missing_key', 'monthly_cap_reached',
 *   'user_daily_cap_reached', 'quota_unavailable' or 'provider_error'.
 */
export type Reply = {
  results: Result[];
  capped: boolean;
  fallback: boolean;
  reason: string | null;
};

/** What public.deepvision_consume_api_quota answers. */
export type Quota = {
  allowed: boolean;
  monthly_used?: number;
  user_daily_used?: number;
  reason?: string | null;
};

export type SearchRequest = { url: string; headers: Record<string, string>; body: string };
export type SearchResponse = { status: number; body: unknown };

export type Deps = {
  /** The signed-in account's id from the request's JWT, checked with Supabase Auth. Null: nobody. */
  userId: (req: Request) => Promise<string | null>;
  /** GOOGLE_PLACES_API_KEY. Never logged, never sent back. */
  apiKey: () => string | undefined;
  now: () => number;
  /** The cache's rows for these keys that haven't expired at `nowIso`. */
  readCache: (keys: string[], nowIso: string) => Promise<CacheRow[]>;
  writeCache: (rows: CacheRow[]) => Promise<void>;
  /** Deletes every cached row past its time (public.deepvision_purge_place_cache). */
  purgeCache: () => Promise<void>;
  /** Takes one Google call out of the month's budget and the account's day, or says no. */
  consumeQuota: (userId: string) => Promise<Quota>;
  /** The one call to Google. */
  search: (request: SearchRequest) => Promise<SearchResponse>;
  /** Counts only: no key, no account, no place. */
  log?: (line: string) => void;
};

// --- Reading the request ---

export type Parsed =
  | { ok: true; candidates: Candidate[] }
  | { ok: false; reason: string };

/** `{ "candidates": [{ "name": text, "lat": number, "lng": number }] }`, one to three of them. */
export function parseCandidates(body: unknown): Parsed {
  if (typeof body !== "object" || body === null || Array.isArray(body)) {
    return { ok: false, reason: "Expected a JSON object with candidates" };
  }
  const list = (body as Record<string, unknown>).candidates;
  if (!Array.isArray(list)) return { ok: false, reason: "candidates must be an array" };
  if (list.length === 0) return { ok: false, reason: "candidates is empty" };
  if (list.length > MAX_CANDIDATES) {
    return { ok: false, reason: `At most ${MAX_CANDIDATES} candidates` };
  }
  const candidates: Candidate[] = [];
  for (const item of list) {
    if (typeof item !== "object" || item === null || Array.isArray(item)) {
      return { ok: false, reason: "Each candidate must be an object" };
    }
    const { name, lat, lng } = item as Record<string, unknown>;
    if (typeof name !== "string" || normalizeName(name) === "") {
      return { ok: false, reason: "Each candidate needs a name" };
    }
    if (Array.from(name.trim()).length > MAX_NAME_LENGTH) {
      return { ok: false, reason: "A candidate's name is too long" };
    }
    if (
      typeof lat !== "number" || typeof lng !== "number" ||
      !Number.isFinite(lat) || !Number.isFinite(lng) ||
      Math.abs(lat) > 90 || Math.abs(lng) > 180
    ) {
      return { ok: false, reason: "Each candidate needs lat and lng on the map" };
    }
    candidates.push({ name: name.trim(), lat, lng });
  }
  return { ok: true, candidates };
}

/** The most a request body may be. The app's is a few hundred bytes. */
export const MAX_BODY_BYTES = 16384;

/** The body as JSON, or undefined when it isn't JSON or is over `max` bytes. Stops reading there,
 *  whatever content-length says. */
export async function readJson(req: Request, max = MAX_BODY_BYTES): Promise<unknown> {
  if (!req.body) return undefined;
  const reader = req.body.getReader();
  const decoder = new TextDecoder();
  let size = 0;
  let text = "";
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.byteLength;
      if (size > max) {
        await reader.cancel().catch(() => undefined);
        return undefined;
      }
      text += decoder.decode(value, { stream: true });
    }
    return JSON.parse(text + decoder.decode());
  } catch {
    return undefined;
  }
}

// --- The cache key ---

/** Lowercased, trimmed, one space between words. */
export function normalizeName(name: string): string {
  return name.normalize("NFKC").toLowerCase().replace(/\s+/g, " ").trim();
}

/** To 3 decimals: a grid of about 100 m. */
export function gridded(degrees: number): number {
  const rounded = Math.round(degrees * 1000) / 1000;
  return rounded === 0 ? 0 : rounded;
}

/** The same place asked about twice gets the same key: its name and its square on the grid. */
export function cacheKey(candidate: Candidate): string {
  return `${normalizeName(candidate.name)}|${gridded(candidate.lat).toFixed(3)}|${
    gridded(candidate.lng).toFixed(3)
  }`;
}

// --- Asking Google ---

/**
 * Places API (New), Text Search: the candidate's name, around its pin, one
 * result. The key goes in a header, never in the URL, so it can't end up in an
 * error message or a log line.
 */
export function buildSearchRequest(candidate: Candidate, apiKey: string): SearchRequest {
  return {
    url: SEARCH_URL,
    headers: {
      "content-type": "application/json",
      "x-goog-api-key": apiKey,
      "x-goog-fieldmask": FIELD_MASK,
    },
    body: JSON.stringify({
      textQuery: candidate.name,
      maxResultCount: 1,
      locationBias: {
        circle: {
          center: { latitude: candidate.lat, longitude: candidate.lng },
          radius: BIAS_RADIUS_METERS,
        },
      },
    }),
  };
}

/** `name` is only ever compared with the name asked about (`namesAgree`): it is never stored. */
export type GooglePlace = {
  id: string;
  name: string;
  hours: OpenHours | null;
};

/** The first place in Google's answer, or null when there isn't one. */
export function readPlace(body: unknown): GooglePlace | null {
  if (typeof body !== "object" || body === null) return null;
  const places = (body as Record<string, unknown>).places;
  if (!Array.isArray(places) || places.length === 0) return null;
  const place = places[0];
  if (typeof place !== "object" || place === null) return null;
  const p = place as Record<string, unknown>;
  const displayName = p.displayName as Record<string, unknown> | undefined;
  const name = typeof displayName?.text === "string" ? displayName.text.trim() : "";
  if (typeof p.id !== "string" || p.id === "" || name === "") return null;
  const hours = p.regularOpeningHours as Record<string, unknown> | undefined;
  const spans = spansFromPeriods(hours?.periods);
  // Whatever else Google sent is dropped here: nothing below ever sees it.
  return { id: p.id, name, hours: spans.length > 0 ? { spans } : null };
}

type Point = { day: number; minute: number };

function readPoint(value: unknown): Point | null {
  if (typeof value !== "object" || value === null) return null;
  const { day, hour, minute } = value as Record<string, unknown>;
  const h = hour ?? 0;
  const m = minute ?? 0;
  if (
    typeof day !== "number" || typeof h !== "number" || typeof m !== "number" ||
    !Number.isInteger(day) || !Number.isInteger(h) || !Number.isInteger(m) ||
    day < 0 || day > 6 || h < 0 || h > 23 || m < 0 || m > 59
  ) {
    return null;
  }
  return { day, minute: h * 60 + m };
}

/**
 * Google's `regularOpeningHours.periods` as the app's spans. Google counts days
 * from Sunday as 0; the app from Sunday as 1. A period with no close is a place
 * that never closes. A period that runs past the next day's end is cut at each
 * midnight, so a place open for days on end is open on each of them.
 */
export function spansFromPeriods(periods: unknown): Span[] {
  if (!Array.isArray(periods)) return [];
  const spans: Span[] = [];
  for (const period of periods.slice(0, 28)) {
    if (typeof period !== "object" || period === null) continue;
    const { open, close } = period as Record<string, unknown>;
    const opens = readPoint(open);
    if (!opens) continue;
    if (close === undefined || close === null) {
      return [{ weekday: null, opens: 0, closes: 1440 }];
    }
    const closes = readPoint(close);
    if (!closes) continue;
    let left = ((closes.day - opens.day + 7) % 7) * 1440 + closes.minute - opens.minute;
    if (left <= 0) left += 7 * 1440;
    let day = opens.day;
    let start = opens.minute;
    while (left > 0) {
      if (start + left <= 2880) {
        spans.push({ weekday: day + 1, opens: start, closes: start + left });
        break;
      }
      spans.push({ weekday: day + 1, opens: start, closes: 1440 });
      left -= 1440 - start;
      start = 0;
      day = (day + 1) % 7;
    }
  }
  return spans;
}

/** Letters and digits only, accents off, "the" and "&" aside: what two spellings of a name share. */
function nameWords(name: string): string[] {
  return name.normalize("NFKD").replace(/[\u0300-\u036f]/g, "").toLowerCase()
    .replace(/&/g, " and ").replace(/['’`]/g, "")
    .split(/[^\p{L}\p{N}]+/u)
    .filter((word) => word !== "" && word !== "the" && word !== "and");
}

/**
 * Google's place is the one asked about: one name's words are all in the other
 * ("Corner Bar" and "The Corner Bar & Grill"). Text Search always answers with
 * its best match, which can be a different place down the street; its hours
 * would be worse than none.
 */
export function namesAgree(asked: string, listed: string): boolean {
  const a = nameWords(asked);
  const b = nameWords(listed);
  if (a.length === 0 || b.length === 0) return false;
  const [few, many] = a.length <= b.length ? [a, b] : [b, a];
  return few.every((word) => many.includes(word));
}

// --- Rows and results ---

/**
 * What is kept about one answer, for `CACHE_HOURS`: the key the app's own name
 * and pin make, Google's place ID, and the hour windows worked out from its
 * listing. "Nothing by that name there" is kept the same short while.
 */
export function cacheRow(candidate: Candidate, place: GooglePlace | null, now: number): CacheRow {
  return {
    provider: PROVIDER,
    cache_key: cacheKey(candidate),
    place_id: place?.id ?? null,
    open_hours: place?.hours ?? null,
    fetched_at: new Date(now).toISOString(),
    expires_at: new Date(now + CACHE_HOURS * HOUR_MS).toISOString(),
  };
}

/**
 * A cached row may still be served at `now`: it hasn't expired, and it was
 * fetched less than `MAX_CACHE_HOURS` ago whatever its expiry says (a row
 * with dates that make no sense is never served).
 */
export function isFresh(row: CacheRow, now: number): boolean {
  const fetched = Date.parse(row.fetched_at);
  const expires = Date.parse(row.expires_at);
  return Number.isFinite(fetched) && Number.isFinite(expires) && expires > now &&
    now - fetched < MAX_CACHE_HOURS * HOUR_MS;
}

function readHours(value: unknown): OpenHours | null {
  if (typeof value !== "object" || value === null) return null;
  const spans = (value as Record<string, unknown>).spans;
  if (!Array.isArray(spans)) return null;
  const good = spans.filter((s): s is Span =>
    typeof s === "object" && s !== null &&
    (s.weekday === null || (Number.isInteger(s.weekday) && s.weekday >= 1 && s.weekday <= 7)) &&
    Number.isInteger(s.opens) && Number.isInteger(s.closes) &&
    s.opens >= 0 && s.opens < 1440 && s.closes > s.opens && s.closes <= 2880
  ).map((s) => ({ weekday: s.weekday, opens: s.opens, closes: s.closes }));
  return good.length > 0 ? { spans: good } : null;
}

function result(index: number, candidate: Candidate, row: CacheRow, cached: boolean): Result {
  const found = typeof row.place_id === "string" && row.place_id !== "";
  return {
    index,
    name: candidate.name,
    lat: candidate.lat,
    lng: candidate.lng,
    cached,
    found,
    place_id: found ? row.place_id : null,
    open_hours: found ? readHours(row.open_hours) : null,
  };
}

const CAP_REASONS = ["monthly_cap_reached", "user_daily_cap_reached"];

// --- The request ---

function json(body: unknown, status = 200, headers: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", ...headers },
  });
}

/**
 * The whole request. In order, and each step only if the one before passed:
 * signed in (401), well formed (400), the cache (free), the key, the budget,
 * then Google, once for each place still unknown. Whatever goes wrong after
 * the request is read is a 200 with `fallback`, never an error: the app's
 * guess goes on without the answer.
 */
export async function handleRequest(req: Request, deps: Deps): Promise<Response> {
  if (req.method !== "POST") {
    return json({ error: "POST only" }, 405, { allow: "POST" });
  }
  const userId = await deps.userId(req).catch(() => null);
  if (!userId) return json({ error: "Unauthorized" }, 401);

  const parsed = parseCandidates(await readJson(req));
  if (!parsed.ok) return json({ error: parsed.reason }, 400);
  const candidates = parsed.candidates;
  const keys = candidates.map(cacheKey);
  const now = deps.now();

  // 0. The sweep: every cached row past its time is deleted, on every request,
  // so nothing Google listed outlives its day (a schedule in the database does
  // the same hourly when nobody asks). It runs alongside the read below; if it
  // fails, the read still never serves an old row.
  const swept = Promise.resolve().then(() => deps.purgeCache()).catch(() => undefined);

  // 1. The cache. A hit costs nothing and counts against nobody.
  const known = new Map<string, { row: CacheRow; cached: boolean }>();
  try {
    for (const row of await deps.readCache([...new Set(keys)], new Date(now).toISOString())) {
      if (row.provider === PROVIDER && keys.includes(row.cache_key) && isFresh(row, now)) {
        known.set(row.cache_key, { row, cached: true });
      }
    }
  } catch {
    // Unreadable is the same as empty: the budget below still holds.
  }
  await swept;
  const hits = known.size;

  // The places still unknown, each key once.
  const misses: Candidate[] = [];
  const seen = new Set<string>();
  candidates.forEach((candidate, i) => {
    if (!known.has(keys[i]) && !seen.has(keys[i])) {
      seen.add(keys[i]);
      misses.push(candidate);
    }
  });

  let capped = false;
  let fallback = false;
  let reason: string | null = null;
  let called = 0;

  if (misses.length > 0) {
    const apiKey = (deps.apiKey() ?? "").trim();
    if (apiKey === "") {
      // 2. No key: Google isn't asked, and no budget is touched.
      fallback = true;
      reason = "missing_key";
    } else {
      // 3. The budget, one call at a time, before the call it pays for.
      const paidFor: Candidate[] = [];
      for (const miss of misses) {
        let quota: Quota | null = null;
        try {
          quota = await deps.consumeQuota(userId);
        } catch {
          quota = null;
        }
        if (quota?.allowed !== true) {
          // Anything but a clear yes is a no: Google is not called.
          fallback = true;
          reason = typeof quota?.reason === "string" && quota.reason !== ""
            ? quota.reason
            : "quota_unavailable";
          capped = CAP_REASONS.includes(reason);
          break;
        }
        paidFor.push(miss);
      }

      // 4. Google, once for each place paid for.
      called = paidFor.length;
      const rows: CacheRow[] = [];
      await Promise.all(paidFor.map(async (candidate) => {
        try {
          const answer = await deps.search(buildSearchRequest(candidate, apiKey));
          if (answer.status !== 200) throw new Error("provider");
          const place = readPlace(answer.body);
          const row = cacheRow(
            candidate,
            place && namesAgree(candidate.name, place.name) ? place : null,
            now,
          );
          rows.push(row);
          known.set(row.cache_key, { row, cached: false });
        } catch {
          fallback = true;
          reason = reason ?? "provider_error";
        }
      }));
      if (rows.length > 0) {
        // Not stored is asked again next time: the budget still holds.
        await deps.writeCache(rows).catch(() => undefined);
      }
    }
  }

  const results: Result[] = [];
  candidates.forEach((candidate, i) => {
    const entry = known.get(keys[i]);
    if (entry) results.push(result(i, candidate, entry.row, entry.cached));
  });

  deps.log?.(JSON.stringify({
    candidates: candidates.length,
    hits,
    misses: misses.length,
    called,
    capped,
    fallback,
    reason,
  }));
  const reply: Reply = { results, capped, fallback, reason };
  return json(reply);
}
