// deepvision-place-enrich: the listed opening hours of the places a stop could
// be, for Deepvision (the place guess behind Add past nights and the morning
// draft), from Google Places API (New).
//
// NOT DEPLOYED. Ben deploys functions by hand. Before it can answer with
// anything but "fallback":
//   1. apply supabase/migrations/20261220150000_deepvision_place_cache.sql
//   2. set the GOOGLE_PLACES_API_KEY secret (Edge Functions → Secrets): a
//      Google Maps Platform key restricted to "Places API (New)"
//   3. deploy it, with JWT verification ON (the default):
//        supabase functions deploy deepvision-place-enrich --project-ref uuvmkntzriiwnrqbjdtg
// Until then the app's call fails or is told "fallback", and the guess goes on
// with the hours a kind of place usually keeps, worked out on the phone.
//
// The app calls it only for a stop Deepvision is unsure of, once per stop, with
// that stop's top three places at most (LoreCore's SupabasePlaceEnrichmentProvider,
// through SupabaseAPI.fetchPlaceEnrichment):
//
//   POST { "candidates": [{ "name": text, "lat": number, "lng": number }] }   1 to 3
//   200  { "results": [{ "index", "name", "lat", "lng", "cached", "found",
//                        "place_id", "open_hours": { "spans":
//                        [{ "weekday": 1..7 or null, "opens", "closes" }] } or null }],
//          "capped": boolean, "fallback": boolean, "reason": text or null }
//        ("name", "lat" and "lng" are the app's own, sent back as they came.)
//   401  not signed in        400  no candidates, more than 3, or malformed
//
// Three things keep it from being spammed, and from ever costing money:
//   1. Signed-in accounts only. The JWT is checked with Supabase Auth here, so
//      the anon key alone gets a 401.
//   2. The cache (public.deepvision_place_cache). A place already asked about
//      in the last 23 hours is answered from it: no Google call, no budget.
//   3. The budget (public.deepvision_consume_api_quota), taken BEFORE each
//      Google call, atomically: 900 calls a month for everyone together (Google
//      gives 1,000 Text Search Enterprise calls a month free) and 10 a day for
//      one account. Over either, Google is not called and the answer says
//      "capped". If the budget can't be read at all, Google is not called.
// With no key set, Google is not called either ("missing_key").
//
// Google Maps Platform's terms: a place ID may be stored for good; anything
// else Google lists may only be cached for a short while, to make things
// faster. So:
//   - Google is asked for three fields only: the place's ID, its name and its
//     opening hours. No rating, no type, no address, no pin.
//   - The name is only compared with the name asked about, in memory. It is
//     never stored, logged or sent to the app.
//   - The cache keeps the place ID and the hour windows worked out from the
//     listing (which days, from when to when), under Lore's own key (the name
//     and pin the app sent). Nothing else of Google's.
//   - A row is served for 23 hours and deleted within 24 of when it was
//     fetched: every request sweeps the expired ones
//     (public.deepvision_purge_place_cache), a database schedule does the same
//     hourly, and the table itself refuses a row that asks for more than 24
//     hours. The app keeps an answer in memory for its session, never on disk.
//
// What leaves Lore: for a place not in the cache, Google gets its name and its
// pin (both from Apple Maps or Lore's own data, not from the phone's location)
// and nothing about who asked: no account, no IP address, no time. The cache
// keeps no account either. Only the per-account daily count does (an id, a day,
// a number).
//
// Secrets it reads (Edge Functions → Secrets):
//   GOOGLE_PLACES_API_KEY  never logged, never sent back, only ever in a
//                          request header to places.googleapis.com
// SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided by Supabase.
//
// Tests (offline, no secrets): deno test supabase/functions/deepvision-place-enrich/

import { createClient } from "npm:@supabase/supabase-js@2";
import { timeoutFetch } from "../_shared/timeout.ts";
import {
  type CacheRow,
  handleRequest,
  MAX_MONTHLY,
  MAX_USER_DAILY,
  PROVIDER,
  type Quota,
  TIER,
} from "./lib.ts";

const supabase = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  { auth: { persistSession: false, autoRefreshToken: false }, global: { fetch: timeoutFetch() } },
);

Deno.serve((req) =>
  handleRequest(req, {
    userId: async (request) => {
      const header = request.headers.get("authorization") ?? "";
      const token = header.replace(/^Bearer\s+/i, "").trim();
      if (token === "" || token === header.trim()) return null;
      // Supabase Auth checks the signature and that the session is still good.
      const { data, error } = await supabase.auth.getUser(token);
      return error ? null : data.user?.id ?? null;
    },
    apiKey: () => Deno.env.get("GOOGLE_PLACES_API_KEY"),
    now: () => Date.now(),
    readCache: async (keys, nowIso) => {
      const { data, error } = await supabase
        .from("deepvision_place_cache")
        .select("provider, cache_key, place_id, open_hours, fetched_at, expires_at")
        .eq("provider", PROVIDER)
        .in("cache_key", keys)
        .gt("expires_at", nowIso);
      if (error) throw new Error(`deepvision_place_cache: ${error.message}`);
      return (data ?? []) as CacheRow[];
    },
    writeCache: async (rows) => {
      const { error } = await supabase
        .from("deepvision_place_cache")
        .upsert(rows, { onConflict: "provider,cache_key" });
      if (error) throw new Error(`deepvision_place_cache: ${error.message}`);
    },
    purgeCache: async () => {
      const { error } = await supabase.rpc("deepvision_purge_place_cache");
      if (error) throw new Error(`deepvision_purge_place_cache: ${error.message}`);
    },
    consumeQuota: async (userId) => {
      const { data, error } = await supabase.rpc("deepvision_consume_api_quota", {
        p_user_id: userId,
        p_tier: TIER,
        p_max_monthly: MAX_MONTHLY,
        p_max_user_daily: MAX_USER_DAILY,
      });
      if (error) throw new Error(`deepvision_consume_api_quota: ${error.message}`);
      return data as Quota;
    },
    search: async ({ url, headers, body }) => {
      const res = await fetch(url, {
        method: "POST",
        headers,
        body,
        // The app waits about 2.5 s. A slow answer is still worth caching.
        signal: AbortSignal.timeout(4000),
      });
      if (!res.ok) {
        await res.body?.cancel();
        return { status: res.status, body: null };
      }
      return { status: res.status, body: await res.json().catch(() => null) };
    },
    log: (line) => console.log(line),
  })
);
