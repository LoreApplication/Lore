// clip-night: the night an App Clip link opens (docs/app-clip.md).
//
// NOT DEPLOYED. Ben deploys it after applying supabase/migrations/20261220150001_app_clip.sql:
//   supabase functions deploy clip-night
// Keep JWT verification on (the default): the clip sends the project's anon key, like every
// signed-out call the app makes. It needs no secrets of its own; SUPABASE_URL and
// SUPABASE_SERVICE_ROLE_KEY are provided by Supabase.
//
// POST {"night": "<uuid>", "s": "<share token>", "t": "<claim token>"} → {"night": {...} | null}
//
// All the rules are in public.clip_night (service_role only): it answers null unless the link holds
// a live token for a public night. This function only adds a 10-minute signed link to the cover
// photo, so the photo bucket stays private and nobody signed out reads night_photos.
//
// Tests (offline, no secrets): deno test supabase/functions/clip-night/

import { createClient } from "npm:@supabase/supabase-js@2";
import { timeoutFetch } from "../_shared/timeout.ts";
import { answer, BUCKET, COVER_SECONDS, coverPath, isNightsFile, parseRequest, readJson } from "./lib.ts";

const url = Deno.env.get("SUPABASE_URL") ?? "";
const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const db = createClient(url, key, { auth: { persistSession: false }, global: { fetch: timeoutFetch() } });

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", "cache-control": "no-store" } });

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "POST only" }, 405);
  const ask = parseRequest(await readJson(req));
  if (!ask) return json({ night: null });

  const { data, error } = await db.rpc("clip_night", { p_night: ask.night, p_share: ask.share, p_claim: ask.claim });
  if (error) {
    console.error("clip_night failed", error.code, error.message);
    return json({ error: "unavailable" }, 503);
  }
  const night = (data ?? null) as Record<string, unknown> | null;
  if (!night) return json({ night: null });

  let cover: string | null = null;
  const path = coverPath(night.cover_path, url);
  if (path && isNightsFile(path, night.id)) {
    const signed = await db.storage.from(BUCKET).createSignedUrl(path, COVER_SECONDS);
    cover = signed.data?.signedUrl ?? null;
  }
  return json(answer(night, cover));
});
