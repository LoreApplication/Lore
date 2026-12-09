// push-notify: turns a new night or a new friend tag into push notifications.
//
// DEPLOYED to uuvmkntzriiwnrqbjdtg on 2026-12-08 (version 1, JWT verification off).
// It refuses every call until PUSH_WEBHOOK_SECRET is set. Secrets, webhooks and
// redeploying: docs/push-notifications.md.
//
// Two database triggers call it through pg_net, on INSERT into public.nights and
// public.night_tags (supabase/migrations/20261209060000_push_webhooks.sql). They send
// the Database-Webhook payload shape with only the row id, and the x-push-secret
// header read from Vault. It takes only the new row's id from the call. Who to
// notify, the username and the night's title all come from the database, via
// push_targets_for_night / push_targets_for_tag
// (supabase/migrations/20261208070100_device_tokens.sql), which is also where
// the rules live. A forged call can't invent a notification: the row has to exist.
//
// Secrets it reads (Edge Functions → Secrets):
//   PUSH_WEBHOOK_SECRET  long random string; the webhooks send it as x-push-secret
//   APNS_KEY_ID          the APNs key's 10-character Key ID
//   APNS_TEAM_ID         the Apple Developer Team ID
//   APNS_PRIVATE_KEY     the whole contents of the AuthKey_XXXXXXXXXX.p8 file
//   APNS_BUNDLE_ID       optional; defaults to com.noahbutler.LoreApp
// SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided by Supabase.
//
// Deploy with JWT verification off. The webhook secret is the gate.

import { createClient } from "npm:@supabase/supabase-js@2";

declare const EdgeRuntime: { waitUntil(promise: Promise<unknown>): void } | undefined;

const BUNDLE_ID = Deno.env.get("APNS_BUNDLE_ID") ?? "com.noahbutler.LoreApp";

// The app inserts a night first and its tags a moment later. Waiting before
// the fan-out lets push_targets_for_night see those tags and leave tagged
// people to the tag notification, so nobody gets two for one night.
const TAG_GRACE_MS = 8000;

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const HEX_TOKEN = /^[0-9a-f]{32,512}$/;

type Kind = "friend_night" | "night_tag" | "test";
type Alert = { title: string; body?: string };

/** One device to notify, as the push_targets functions return it. */
type Target = {
  user_id: string;
  token: string;
  environment: string; // "sandbox" | "production"
  actor: string; // username of whoever logged the night or did the tagging
  night_id: string;
  night_title: string;
};

type Summary = {
  devices: number;
  sent: number;
  /** "<status> <Apple's reason>" → how many devices got it. */
  failed: Record<string, number>;
  /** Tokens Apple said are dead, deleted from device_tokens. */
  removed: number;
};

const supabase = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  { auth: { persistSession: false, autoRefreshToken: false } },
);

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "POST only" }, 405);

  // Fails closed: with no secret set, nobody gets in.
  const expected = Deno.env.get("PUSH_WEBHOOK_SECRET") ?? "";
  const given = req.headers.get("x-push-secret") ?? "";
  if (expected.length < 16 || !sameString(expected, given)) {
    return json({ error: "Unauthorized" }, 401);
  }

  try {
    const payload = await req.json().catch(() => null);

    // Setup check: {"type":"TEST","user_id":"<uuid>"} sends one notification
    // to that person's devices and answers with what Apple said.
    if (payload?.type === "TEST") return json(await sendTest(payload.user_id));

    if (payload?.type !== "INSERT" || payload?.schema !== "public") {
      return json({ ignored: "not an insert into public" });
    }
    const id = payload.record?.id;
    if (typeof id !== "string" || !UUID.test(id)) return json({ ignored: "no row id" });

    let work: Promise<Summary>;
    if (payload.table === "nights") work = notifyNight(id);
    else if (payload.table === "night_tags") work = notifyTag(id);
    else return json({ ignored: `table ${payload.table}` });

    // Answer the webhook now and finish in the background: the webhook stops
    // waiting after a few seconds, and a night waits TAG_GRACE_MS on purpose.
    // The outcome goes to the function's logs.
    inBackground(
      work.then((summary) =>
        console.log(JSON.stringify({ table: payload.table, id, ...summary }))
      ),
    );
    return json({ accepted: true }, 202);
  } catch (e) {
    console.error("push-notify failed", e);
    return json({ error: String(e) }, 500);
  }
});

// --- The two notifications ---

async function notifyNight(nightId: string): Promise<Summary> {
  await new Promise((resolve) => setTimeout(resolve, TAG_GRACE_MS));
  const targets = await targetsFrom("push_targets_for_night", { p_night_id: nightId });
  return deliver(targets, "friend_night", (t) => ({
    title: `${t.actor} logged a night`,
    body: clip(t.night_title),
  }));
}

async function notifyTag(tagId: string): Promise<Summary> {
  const targets = await targetsFrom("push_targets_for_tag", { p_tag_id: tagId });
  return deliver(targets, "night_tag", (t) => ({
    title: `${t.actor} tagged you in a night`,
    body: clip(t.night_title),
  }));
}

async function sendTest(userId: unknown): Promise<Summary | { error: string }> {
  if (typeof userId !== "string" || !UUID.test(userId)) {
    return { error: "user_id must be a user's uuid" };
  }
  const { data, error } = await supabase
    .from("device_tokens")
    .select("user_id, token, environment")
    .eq("user_id", userId);
  if (error) return { error: error.message };
  const targets = (data ?? []).map((d) => ({ ...d, actor: "", night_id: "", night_title: "" }));
  return deliver(targets, "test", () => ({ title: "Lore", body: "Notifications are working." }));
}

async function targetsFrom(fn: string, args: Record<string, string>): Promise<Target[]> {
  const { data, error } = await supabase.rpc(fn, args);
  if (error) throw new Error(`${fn}: ${error.message}`);
  return (data ?? []) as Target[];
}

// --- Sending ---

async function deliver(
  targets: Target[],
  kind: Kind,
  copy: (t: Target) => Alert,
): Promise<Summary> {
  const summary: Summary = { devices: targets.length, sent: 0, failed: {}, removed: 0 };
  if (targets.length === 0) return summary;

  const jwt = await providerToken();
  for (let i = 0; i < targets.length; i += 20) {
    const batch = targets.slice(i, i + 20);
    const results = await Promise.all(batch.map((t) => send(t, kind, copy(t), jwt)));
    for (const [n, r] of results.entries()) {
      if (r.ok) {
        summary.sent += 1;
        continue;
      }
      const key = `${r.status} ${r.reason}`;
      summary.failed[key] = (summary.failed[key] ?? 0) + 1;
      // 410: Apple says this token is no longer in use (app deleted, or the
      // person logged out). Nothing else is safe to treat as dead; a
      // BadDeviceToken can just mean the wrong environment.
      if (r.status === 410) {
        let dead = supabase
          .from("device_tokens")
          .delete({ count: "exact" })
          .eq("token", batch[n].token);
        // Apple says when the token stopped working. A row stored after that
        // is the same phone registering again, so it stays.
        if (r.diedAt) dead = dead.lt("updated_at", new Date(r.diedAt).toISOString());
        const { count } = await dead;
        summary.removed += count ?? 0;
      }
    }
  }
  return summary;
}

async function send(
  t: Target,
  kind: Kind,
  alert: Alert,
  jwt: string,
): Promise<{ ok: boolean; status: number; reason: string; diedAt?: number }> {
  if (!HEX_TOKEN.test(t.token)) return { ok: false, status: 0, reason: "NotAToken" };
  const host = t.environment === "production"
    ? "api.push.apple.com"
    : "api.sandbox.push.apple.com";

  const headers: Record<string, string> = {
    authorization: `bearer ${jwt}`,
    "apns-topic": BUNDLE_ID,
    "apns-push-type": "alert",
    "apns-priority": "10",
    // Day-old news about a night out isn't worth waking a phone for.
    "apns-expiration": String(Math.floor(Date.now() / 1000) + 24 * 60 * 60),
    "content-type": "application/json",
  };
  const body: Record<string, unknown> = { aps: { alert, sound: "default" }, type: kind };
  if (t.night_id) {
    // One visible notification per night: if two ever do arrive for the same
    // night, the later replaces the earlier.
    headers["apns-collapse-id"] = `night-${t.night_id}`;
    body.night_id = t.night_id;
  }

  try {
    const res = await fetch(`https://${host}/3/device/${t.token}`, {
      method: "POST",
      headers,
      body: JSON.stringify(body),
      // One stuck connection shouldn't hold up everyone after it.
      signal: AbortSignal.timeout(10_000),
    });
    if (res.ok) {
      await res.body?.cancel();
      return { ok: true, status: res.status, reason: "" };
    }
    // Apple's error body: {"reason": "...", "timestamp": <ms>}; the timestamp
    // only comes with a 410.
    const info = await res.json().catch(() => null);
    return {
      ok: false,
      status: res.status,
      reason: String(info?.reason ?? ""),
      diedAt: typeof info?.timestamp === "number" ? info.timestamp : undefined,
    };
  } catch (e) {
    return { ok: false, status: 0, reason: String(e) };
  }
}

// --- Apple's provider token ---

// Apple wants the same token reused for a while (it rejects ones older than an
// hour, and objects to a new one more than every 20 minutes), so keep it for
// as long as this instance lives, up to 40 minutes.
let cachedToken: { value: string; issuedAt: number } | null = null;

async function providerToken(): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  if (cachedToken && now - cachedToken.issuedAt < 40 * 60) return cachedToken.value;

  const keyId = Deno.env.get("APNS_KEY_ID");
  const teamId = Deno.env.get("APNS_TEAM_ID");
  const pem = Deno.env.get("APNS_PRIVATE_KEY");
  if (!keyId || !teamId || !pem) {
    throw new Error("APNS_KEY_ID, APNS_TEAM_ID and APNS_PRIVATE_KEY must all be set");
  }

  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToDer(pem),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const unsigned = `${base64url(JSON.stringify({ alg: "ES256", kid: keyId }))}.${
    base64url(JSON.stringify({ iss: teamId, iat: now }))
  }`;
  // WebCrypto returns the raw r||s signature, which is the form a JWT wants.
  const signature = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    new TextEncoder().encode(unsigned),
  );
  const value = `${unsigned}.${base64url(new Uint8Array(signature))}`;
  cachedToken = { value, issuedAt: now };
  return value;
}

/** The .p8 file's text, however its line breaks survived being pasted. */
function pemToDer(pem: string) {
  const base64 = pem
    .replace(/-----[^-]+-----/g, "")
    .replace(/\\n/g, "")
    .replace(/\s+/g, "");
  const binary = atob(base64);
  const out = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) out[i] = binary.charCodeAt(i);
  return out;
}

function base64url(input: string | Uint8Array): string {
  const bytes = typeof input === "string" ? new TextEncoder().encode(input) : input;
  let binary = "";
  for (const b of bytes) binary += String.fromCharCode(b);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

// --- Small things ---

/** Keeps the payload well under Apple's 4 KB limit whatever the title is. */
function clip(text: string | null, max = 140): string | undefined {
  const s = (text ?? "").trim();
  if (!s) return undefined;
  const chars = Array.from(s);
  return chars.length > max ? chars.slice(0, max - 1).join("") + "…" : s;
}

/** Compares without stopping at the first difference. */
function sameString(a: string, b: string): boolean {
  const x = new TextEncoder().encode(a);
  const y = new TextEncoder().encode(b);
  if (x.length !== y.length) return false;
  let diff = 0;
  for (let i = 0; i < x.length; i++) diff |= x[i] ^ y[i];
  return diff === 0;
}

function inBackground(work: Promise<unknown>): void {
  const safe = work.catch((e) => console.error("push-notify failed", e));
  if (typeof EdgeRuntime !== "undefined") EdgeRuntime.waitUntil(safe);
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });
}
