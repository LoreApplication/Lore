// push-notify's logic, kept free of I/O so lib_test.ts can run it offline.
// index.ts wires it to Deno.serve, the database and Apple.
//
// Nothing here reads the environment or the network: secrets, the clock,
// sending and deleting are passed in.

import { secretMatches } from "../_shared/secret.ts";

export type Kind =
  | "friend_night"
  | "night_tag"
  | "verdict_nudge"
  | "night_digest"
  | "report_alert"
  | "follow"
  | "follow_request"
  | "rank_take"
  | "test";
export type Alert = { title: string; body?: string };

/** One device to notify, as the push_targets functions return it. */
export type Target = {
  user_id: string;
  token: string;
  environment: string; // "sandbox" | "production"
  actor: string; // username of whoever logged the night, tagged, or followed
  night_id: string;
  night_title: string;
  /** Follow / follow request: the person who followed or asked. */
  actor_id?: string;
  /** Verdict nudge: first names of who ranked the night (push_targets_for_verdict_nudge). */
  ranked_by?: string[] | null;
  /** Rank take: whether this recipient has already ranked the night. */
  has_ranked?: boolean;
  /** Daily digest (push_targets_for_shared_night_digest): what others added to the night. */
  photos?: number;
  lines?: number;
  stops?: number;
  /** How many more people (after `actor`) added something to it. */
  others?: number;
  /** Other nights with something new, not named in this push. */
  more_nights?: number;
  /** Report alert (push_targets_for_report_alert): which of the two it is, and when it was read. */
  alert?: string;
  read_at?: string;
};

export type Summary = {
  devices: number;
  sent: number;
  /** "<status> <Apple's reason>" → how many devices got it. */
  failed: Record<string, number>;
  /** Tokens Apple said are dead, deleted from device_tokens. */
  removed: number;
};

export const EMPTY_SUMMARY: Summary = { devices: 0, sent: 0, failed: {}, removed: 0 };

/**
 * Friend-night and the nightly digest stay in the app. A push goes out only
 * when there's something for the person to do, plus "followed you".
 */
export function pushKindIsQuiet(kind: Kind): boolean {
  return kind === "friend_night" || kind === "night_digest";
}

/** What a quiet kind reports: the webhook still succeeds, and nobody is sent. */
export function quietPushSummary(): Summary {
  return { ...EMPTY_SUMMARY };
}

export type SendResult = { ok: boolean; status: number; reason: string; diedAt?: number };

export const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const HEX_TOKEN = /^[0-9a-f]{32,512}$/;
export const DEFAULT_BUNDLE_ID = "com.noahbutler.LoreApp";
/** The longest digest window accepted (the job sends at most 48 hours; a minute of slack). */
export const MAX_DIGEST_WINDOW_MS = (48 * 60 + 1) * 60 * 1000;

// --- What the call asks for ---

export type Parsed =
  | { kind: "test"; userId: string }
  | { kind: "night"; id: string }
  | { kind: "tag"; id: string }
  | { kind: "follow"; followerId: string; followingId: string }
  | { kind: "follow_request"; requesterId: string; targetId: string }
  | { kind: "nudge"; id: string }
  | { kind: "rank_take"; id: string }
  | { kind: "digest"; since: string; until: string }
  | { kind: "report" }
  | { kind: "ignore"; reason: string }
  | { kind: "invalid"; reason: string };

/**
 * Reads the body of a call. Only the row id is taken from it; everything else
 * comes from the database. `invalid` is a malformed call (answer 400);
 * `ignore` is a well-formed call for something push-notify doesn't handle
 * (answer 200, so a webhook on another table or event doesn't look broken).
 */
export function parsePayload(payload: unknown): Parsed {
  if (typeof payload !== "object" || payload === null || Array.isArray(payload)) {
    return { kind: "invalid", reason: "body must be a JSON object" };
  }
  const p = payload as Record<string, unknown>;

  // Setup check: {"type":"TEST","user_id":"<uuid>"}.
  if (p.type === "TEST") {
    return typeof p.user_id === "string" && UUID.test(p.user_id)
      ? { kind: "test", userId: p.user_id }
      : { kind: "invalid", reason: "user_id must be a user's uuid" };
  }

  // The daily digest (lore_private.send_shared_night_digest, pg_cron):
  // {"type":"DIGEST","since":"<ISO>","until":"<ISO>"}, at most two days apart.
  if (p.type === "DIGEST") {
    const since = typeof p.since === "string" ? Date.parse(p.since) : NaN;
    const until = typeof p.until === "string" ? Date.parse(p.until) : NaN;
    if (!Number.isFinite(since) || !Number.isFinite(until) || until <= since ||
      until - since > MAX_DIGEST_WINDOW_MS) {
      return { kind: "invalid", reason: "since and until must be times at most 48 hours apart" };
    }
    return {
      kind: "digest",
      since: new Date(since).toISOString(),
      until: new Date(until).toISOString(),
    };
  }

  // The half-hourly look at open reports (lore_private.send_report_alerts, pg_cron).
  if (p.type === "REPORTS") return { kind: "report" };

  if (p.type !== "INSERT" || p.schema !== "public") {
    return { kind: "ignore", reason: "not an insert into public" };
  }
  // A new report. Its id isn't read: nothing about it leaves the database.
  if (p.table === "reports") return { kind: "report" };
  if (
    p.table !== "nights" && p.table !== "night_tags" && p.table !== "verdict_nudges" &&
    p.table !== "follows" && p.table !== "follow_requests" && p.table !== "rank_takes"
  ) {
    return { kind: "ignore", reason: "table not handled" };
  }
  const record = p.record as Record<string, unknown> | null | undefined;
  if (p.table === "follows") {
    const followerId = typeof record === "object" && record !== null ? record.follower_id : undefined;
    const followingId = typeof record === "object" && record !== null ? record.following_id : undefined;
    if (typeof followerId !== "string" || !UUID.test(followerId) ||
      typeof followingId !== "string" || !UUID.test(followingId)) {
      return { kind: "invalid", reason: "follower_id and following_id must be uuids" };
    }
    return { kind: "follow", followerId, followingId };
  }
  if (p.table === "follow_requests") {
    const requesterId = typeof record === "object" && record !== null ? record.requester_id : undefined;
    const targetId = typeof record === "object" && record !== null ? record.target_id : undefined;
    if (typeof requesterId !== "string" || !UUID.test(requesterId) ||
      typeof targetId !== "string" || !UUID.test(targetId)) {
      return { kind: "invalid", reason: "requester_id and target_id must be uuids" };
    }
    return { kind: "follow_request", requesterId, targetId };
  }
  const id = typeof record === "object" && record !== null ? record.id : undefined;
  if (typeof id !== "string" || !UUID.test(id)) {
    return { kind: "invalid", reason: "record.id must be a uuid" };
  }
  if (p.table === "verdict_nudges") return { kind: "nudge", id };
  if (p.table === "rank_takes") return { kind: "rank_take", id };
  return p.table === "nights" ? { kind: "night", id } : { kind: "tag", id };
}

// --- The request handler ---

export type Handlers = {
  /** PUSH_WEBHOOK_SECRET, read per call so a newly set secret takes effect. */
  secret: () => string | undefined;
  sendTest: (userId: string) => Promise<Summary>;
  notifyNight: (id: string) => Promise<Summary>;
  notifyTag: (id: string) => Promise<Summary>;
  notifyFollow: (followerId: string, followingId: string) => Promise<Summary>;
  notifyFollowRequest: (requesterId: string, targetId: string) => Promise<Summary>;
  notifyNudge: (id: string) => Promise<Summary>;
  notifyRankTake: (id: string) => Promise<Summary>;
  notifyDigest: (since: string, until: string) => Promise<Summary>;
  notifyReport: () => Promise<Summary>;
  /** Keeps background work alive after the response (EdgeRuntime.waitUntil). */
  background: (work: Promise<unknown>) => void;
  log?: (line: string) => void;
  logError?: (msg: string, e: unknown) => void;
};

export async function handleRequest(req: Request, h: Handlers): Promise<Response> {
  if (req.method !== "POST") {
    return json({ error: "POST only" }, 405, { allow: "POST" });
  }
  // Fails closed: with no secret set, nobody gets in.
  if (!(await secretMatches(h.secret(), req.headers.get("x-push-secret")))) {
    return json({ error: "Unauthorized" }, 401);
  }

  const logError = h.logError ?? ((m, e) => console.error(m, errorText(e)));
  try {
    const parsed = parsePayload(await req.json().catch(() => undefined));
    switch (parsed.kind) {
      case "invalid":
        return json({ error: parsed.reason }, 400);
      case "ignore":
        return json({ ignored: parsed.reason });
      case "test":
        // Answers with what Apple said, so it runs before replying.
        return json(await h.sendTest(parsed.userId));
      case "night":
      case "tag": {
        const table = parsed.kind === "night" ? "nights" : "night_tags";
        const work = parsed.kind === "night" ? h.notifyNight(parsed.id) : h.notifyTag(parsed.id);
        // Answer the webhook now and finish in the background: the webhook
        // stops waiting after a few seconds, and a night waits on purpose.
        // The outcome goes to the function's logs (ids and counts only).
        const log = h.log ?? console.log;
        h.background(
          work
            .then((summary) => log(JSON.stringify({ table, id: parsed.id, ...summary })))
            .catch((e) => logError("push-notify failed", e)),
        );
        return json({ accepted: true }, 202);
      }
      case "follow":
      case "follow_request": {
        const work = parsed.kind === "follow"
          ? h.notifyFollow(parsed.followerId, parsed.followingId)
          : h.notifyFollowRequest(parsed.requesterId, parsed.targetId);
        const what = parsed.kind === "follow"
          ? { table: "follows", follower_id: parsed.followerId, following_id: parsed.followingId }
          : { table: "follow_requests", requester_id: parsed.requesterId, target_id: parsed.targetId };
        const log = h.log ?? console.log;
        h.background(
          work
            .then((summary) => log(JSON.stringify({ ...what, ...summary })))
            .catch((e) => logError("push-notify failed", e)),
        );
        return json({ accepted: true }, 202);
      }
      case "nudge":
      case "rank_take":
      case "digest":
      case "report": {
        const work = parsed.kind === "nudge"
          ? h.notifyNudge(parsed.id)
          : parsed.kind === "rank_take"
          ? h.notifyRankTake(parsed.id)
          : parsed.kind === "digest"
          ? h.notifyDigest(parsed.since, parsed.until)
          : h.notifyReport();
        const what = parsed.kind === "nudge"
          ? { table: "verdict_nudges", id: parsed.id }
          : parsed.kind === "rank_take"
          ? { table: "rank_takes", id: parsed.id }
          : parsed.kind === "digest"
          ? { digest: { since: parsed.since, until: parsed.until } }
          : { table: "reports" };
        const log = h.log ?? console.log;
        h.background(
          work
            .then((summary) => log(JSON.stringify({ ...what, ...summary })))
            .catch((e) => logError("push-notify failed", e)),
        );
        return json({ accepted: true }, 202);
      }
    }
  } catch (e) {
    logError("push-notify failed", e);
    // The caller holds the webhook secret; the text says which setting is
    // missing (docs/push-notifications.md, step 6).
    return json({ error: errorText(e) }, 500);
  }
}

// --- Wording ---

/** Keeps the payload well under Apple's 4 KB limit whatever the text is. */
export function clip(text: string | null | undefined, max = 140): string | undefined {
  const s = (text ?? "").trim();
  if (!s) return undefined;
  const chars = Array.from(s);
  return chars.length > max ? chars.slice(0, max - 1).join("") + "…" : s;
}

/** usernames have no length limit in the schema, so they're clipped too. */
function who(t: Target): string {
  return clip(t.actor, 40) ?? "Someone";
}

export function nightAlert(t: Target): Alert {
  return { title: `${who(t)} logged a night`, body: clip(t.night_title) };
}

export function tagAlert(t: Target): Alert {
  return { title: `${who(t)} tagged you in a night`, body: clip(t.night_title) };
}

/** Someone on a shared night ranked it. Only people who have not ranked it are asked. */
export function rankTakeAlert(t: Target): Alert {
  return { title: `${who(t)} gave their take, what's yours?`, body: clip(t.night_title) };
}

/** Drop a target the database marked as already ranked. SQL already omits them. */
export function rankTakeTargets(targets: Target[]): Target[] {
  return targets.filter((t) => t.has_ranked !== true);
}

export function followAlert(t: Target): Alert {
  return { title: `${who(t)} followed you` };
}

export function followRequestAlert(t: Target): Alert {
  return { title: `${who(t)} asked to follow you` };
}

/** "Sam", "Sam and Ben", "Sam, Ben and Maya". */
export function joinNames(names: string[]): string {
  const n = names.map((x) => clip(x, 30)).filter((x): x is string => !!x);
  if (n.length <= 1) return n[0] ?? "";
  return `${n.slice(0, -1).join(", ")} and ${n[n.length - 1]}`;
}

function countPhrase(n: number | undefined, one: string, many: string): string | undefined {
  if (!n || n <= 0) return undefined;
  return n === 1 ? `a ${one}` : `${n} ${many}`;
}

/** The verdict nudge. Friendly and dry; nobody else learns who was nudged. */
export function nudgeAlert(t: Target): Alert {
  const title = clip(t.night_title, 60) ?? "Your night";
  const names = joinNames(t.ranked_by ?? []);
  return {
    title: `${title}'s verdict is waiting on you`,
    body: names ? `${names} ranked it. Where does it land for you?` : "Where does it land for you?",
  };
}

/** The daily digest of what others added to a night you were on. */
export function digestAlert(t: Target): Alert {
  const who = clip(t.actor, 40) ?? "Someone";
  const others = t.others ?? 0;
  const people = others > 0 ? `${who} and ${others === 1 ? "1 other" : `${others} others`}` : who;
  const title = clip(t.night_title, 60) ?? "your night";
  const parts = [
    countPhrase(t.photos, "photo", "photos"),
    countPhrase(t.lines, "line", "lines"),
    countPhrase(t.stops, "stop", "stops"),
  ].filter((x): x is string => !!x);
  let body = parts.length <= 1 ? (parts[0] ?? "") : `${parts.slice(0, -1).join(", ")} and ${parts[parts.length - 1]}`;
  body = body ? body[0].toUpperCase() + body.slice(1) : "";
  const more = t.more_nights ?? 0;
  if (more > 0) body += `${body ? " · " : ""}${more === 1 ? "1 more night" : `${more} more nights`}`;
  return { title: `${people} added to ${title}`, body: body || undefined };
}

/** To the accounts that look after reports: that one is waiting, never who, what or how many. */
export function reportAlert(t: Target): Alert {
  return {
    title: "Lore",
    body: t.alert === "reminder" ? "A report has been waiting for more than 20 hours." : "A report is waiting.",
  };
}

/**
 * Sends the report alert and, once Apple has taken it for at least one phone, says so. Until then
 * nothing is written down, so the next look tries again.
 */
export async function sendReportAlert(
  targets: Target[],
  send: (targets: Target[]) => Promise<Summary>,
  markSent: (alert: string, readAt: string) => Promise<void>,
): Promise<Summary> {
  const summary = await send(targets);
  const { alert, read_at } = targets[0] ?? {};
  if (summary.sent > 0 && alert && read_at) await markSent(alert, read_at);
  return summary;
}

export function testAlert(): Alert {
  return { title: "Lore", body: "Notifications are working." };
}

// --- One request to Apple ---

export type ApnsRequest = {
  url: string;
  headers: Record<string, string>;
  body: string;
};

/** The request for one device, or null when the token isn't a token. */
export function buildApnsRequest(
  t: Target,
  kind: Kind,
  alert: Alert,
  jwt: string,
  opts: { bundleId: string; nowSeconds: number },
): ApnsRequest | null {
  // The token goes into the URL path, so nothing but hex.
  if (typeof t.token !== "string" || !HEX_TOKEN.test(t.token)) return null;
  const host = t.environment === "production" ? "api.push.apple.com" : "api.sandbox.push.apple.com";

  const headers: Record<string, string> = {
    authorization: `bearer ${jwt}`,
    "apns-topic": opts.bundleId,
    "apns-push-type": "alert",
    "apns-priority": "10",
    // Day-old news about a night out isn't worth waking a phone for.
    "apns-expiration": String(opts.nowSeconds + 24 * 60 * 60),
    "content-type": "application/json",
  };
  const aps: Record<string, unknown> = { alert, sound: "default" };
  // The app registers this category with "Mute nudges for this night" and "Mute all nudges".
  if (kind === "verdict_nudge") aps.category = "VERDICT_NUDGE";
  // 1.0.1 doesn't know "rank_take" and opens nothing for it. "friend_night" opens the night there,
  // and in 1.1 the same page as "rank_take" (PushRoute).
  const body: Record<string, unknown> = { aps, type: kind === "rank_take" ? "friend_night" : kind };
  if (t.night_id) {
    // A rank take stays beside the tag or friend-night push for the same
    // night. A later take for that night replaces the earlier take.
    headers["apns-collapse-id"] = kind === "rank_take"
      ? `take-${t.night_id}`
      : `night-${t.night_id}`;
    body.night_id = t.night_id;
  }
  if ((kind === "follow" || kind === "follow_request") && t.actor_id && UUID.test(t.actor_id)) {
    headers["apns-collapse-id"] = `follow-${t.actor_id}`;
    body.actor_id = t.actor_id;
  }
  // Two reports close together, or the reminder after the first push: one on the phone at a time.
  if (kind === "report_alert") headers["apns-collapse-id"] = "report-alert";
  return { url: `https://${host}/3/device/${t.token}`, headers, body: JSON.stringify(body) };
}

/** Apple's error body: {"reason": "...", "timestamp": <ms>}; the timestamp only comes with a 410. */
export function readApnsError(status: number, info: unknown): SendResult {
  const i = (typeof info === "object" && info !== null ? info : {}) as Record<string, unknown>;
  return {
    ok: false,
    status,
    reason: typeof i.reason === "string" ? i.reason : "",
    diedAt: status === 410 && typeof i.timestamp === "number" ? i.timestamp : undefined,
  };
}

/**
 * A failure that never reached Apple. Only the error's kind is kept: a fetch
 * error's message carries the URL, and the URL carries the device token.
 */
export function networkFailure(e: unknown): SendResult {
  const name = e instanceof Error || e instanceof DOMException ? e.name : "";
  const reason = name === "TimeoutError"
    ? "Timeout"
    : name === "AbortError"
    ? "Aborted"
    : "NetworkError";
  return { ok: false, status: 0, reason };
}

/** Apple refused the provider token itself: mint a new one next time. */
export function providerTokenRejected(r: SendResult): boolean {
  return r.status === 403 &&
    (r.reason === "ExpiredProviderToken" || r.reason === "InvalidProviderToken");
}

// --- Reading the targets ---

/** PostgREST answers at most this many rows at a time (Supabase's default `max_rows`). */
export const PAGE_ROWS = 1000;

/**
 * Every row, however many pages that takes. One read stops at `PAGE_ROWS` without saying so, and
 * everyone after that got no notification. `page(from, to)` reads rows from..to inclusive, in a
 * fixed order. A row that moved between two reads is kept once. If a later page fails, the
 * people already read still get theirs.
 */
export async function allPages<T>(
  page: (from: number, to: number) => Promise<T[]>,
  key: (row: T) => string,
  size = PAGE_ROWS,
  onLaterError: (e: unknown) => void = (e) => console.error("push-notify: a page of targets failed", errorText(e)),
): Promise<T[]> {
  const rows = new Map<string, T>();
  let from = 0;
  while (true) {
    const before = rows.size;
    let got: T[];
    try {
      got = await page(from, from + size - 1);
    } catch (e) {
      if (before === 0) throw e;
      onLaterError(e);
      break;
    }
    for (const row of got) if (!rows.has(key(row))) rows.set(key(row), row);
    // A short page is the last one. Nothing new means the range was ignored: stop, don't spin.
    if (got.length < size || rows.size === before) break;
    from += size;
  }
  return [...rows.values()];
}

// --- Fan-out ---

export type DeliverDeps = {
  jwt: () => Promise<string>;
  send: (req: ApnsRequest) => Promise<SendResult>;
  /** Deletes a token Apple called dead; returns how many rows went. */
  removeDead: (token: string, diedAt?: number) => Promise<number>;
  /** Called when Apple rejects the provider token. */
  dropJwt: () => void;
  bundleId: string;
  now: () => number; // ms
  batchSize?: number;
  /** The wait before the one retry. */
  sleep?: (ms: number) => Promise<void>;
};

/** How long to wait before trying again. The function has the time: it answered the webhook already. */
export const RETRY_DELAY_MS = 2000;

/**
 * Apple said "not now": too many requests, or trouble on its side. It took no notification, so
 * sending again can't show it twice. A timeout or a dropped connection is left alone: that one may
 * have arrived.
 */
export function worthRetrying(r: SendResult): boolean {
  return !r.ok && (r.status === 429 || (r.status >= 500 && r.status <= 599));
}

/**
 * Sends to every device. Those Apple turned away with a 429 or 5xx get one more try, together,
 * after everyone else has had theirs, so an outage adds one wait and not one per batch. The
 * summary counts each device once, by how it ended.
 */
export async function deliver(
  targets: Target[],
  kind: Kind,
  copy: (t: Target) => Alert,
  deps: DeliverDeps,
): Promise<Summary> {
  const summary: Summary = { devices: targets.length, sent: 0, failed: {}, removed: 0 };
  if (targets.length === 0) return summary;

  const again = await deliverOnce(targets, kind, copy, deps, summary, true);
  if (again.length > 0) {
    await (deps.sleep ?? ((ms) => new Promise<void>((done) => setTimeout(done, ms))))(RETRY_DELAY_MS);
    await deliverOnce(again, kind, copy, deps, summary, false);
  }
  return summary;
}

/** One pass. With `mayRetry`, returns the devices to try again instead of counting them. */
async function deliverOnce(
  targets: Target[],
  kind: Kind,
  copy: (t: Target) => Alert,
  deps: DeliverDeps,
  summary: Summary,
  mayRetry: boolean,
): Promise<Target[]> {
  const again: Target[] = [];
  const jwt = await deps.jwt();
  const size = deps.batchSize ?? 20;
  let jwtDropped = false;
  for (let i = 0; i < targets.length; i += size) {
    const batch = targets.slice(i, i + size);
    const results = await Promise.all(batch.map((t) => {
      const req = buildApnsRequest(t, kind, copy(t), jwt, {
        bundleId: deps.bundleId,
        nowSeconds: Math.floor(deps.now() / 1000),
      });
      return req
        ? deps.send(req).catch(networkFailure)
        : Promise.resolve<SendResult>({ ok: false, status: 0, reason: "NotAToken" });
    }));
    for (const [n, r] of results.entries()) {
      if (r.ok) {
        summary.sent += 1;
        continue;
      }
      if (mayRetry && worthRetrying(r)) {
        again.push(batch[n]);
        continue;
      }
      const key = `${r.status} ${r.reason}`;
      summary.failed[key] = (summary.failed[key] ?? 0) + 1;
      if (providerTokenRejected(r) && !jwtDropped) {
        deps.dropJwt();
        jwtDropped = true;
      }
      // 410: Apple says this token is no longer in use (app deleted, or the
      // person logged out). Nothing else is safe to treat as dead; a
      // BadDeviceToken can just mean the wrong environment.
      if (r.status === 410) {
        summary.removed += await deps.removeDead(batch[n].token, r.diedAt).catch(() => 0);
      }
    }
  }
  return again;
}

// --- Apple's provider token ---

/** The .p8 file's text, however its line breaks survived being pasted. */
export function pemToDer(pem: string): Uint8Array<ArrayBuffer> {
  const base64 = pem
    .replace(/-----[^-]+-----/g, "")
    .replace(/\\n/g, "")
    .replace(/\s+/g, "");
  const binary = atob(base64);
  const out = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) out[i] = binary.charCodeAt(i);
  return out;
}

export function base64url(input: string | Uint8Array): string {
  const bytes = typeof input === "string" ? new TextEncoder().encode(input) : input;
  let binary = "";
  for (const b of bytes) binary += String.fromCharCode(b);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

/** An ES256 JWT for APNs, signed with the .p8 key. */
export async function mintProviderToken(
  keyId: string,
  teamId: string,
  pem: string,
  nowSeconds: number,
): Promise<string> {
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToDer(pem),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const unsigned = `${base64url(JSON.stringify({ alg: "ES256", kid: keyId }))}.${
    base64url(JSON.stringify({ iss: teamId, iat: nowSeconds }))
  }`;
  // WebCrypto returns the raw r||s signature, which is the form a JWT wants.
  const signature = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    new TextEncoder().encode(unsigned),
  );
  return `${unsigned}.${base64url(new Uint8Array(signature))}`;
}

/**
 * Apple wants the same token reused for a while (it rejects ones older than an
 * hour, and objects to a new one more than every 20 minutes), so keep it for
 * up to 40 minutes. Concurrent callers share one mint.
 */
export class ProviderTokenCache {
  #entry: { value: Promise<string>; issuedAt: number } | null = null;
  constructor(private maxAgeSeconds = 40 * 60) {}

  get(nowSeconds: number, mint: (nowSeconds: number) => Promise<string>): Promise<string> {
    if (this.#entry && nowSeconds - this.#entry.issuedAt < this.maxAgeSeconds) {
      return this.#entry.value;
    }
    const value = mint(nowSeconds);
    const entry = { value, issuedAt: nowSeconds };
    this.#entry = entry;
    // A failed mint (a secret missing) isn't kept.
    value.catch(() => {
      if (this.#entry === entry) this.#entry = null;
    });
    return value;
  }

  invalidate(): void {
    this.#entry = null;
  }
}

// --- Small things ---

export function errorText(e: unknown): string {
  return e instanceof Error ? e.message : String(e);
}

export function json(body: unknown, status = 200, extra: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", ...extra },
  });
}
