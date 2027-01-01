// push-notify: turns a tag, a follow, a rank ask, or a verdict nudge into push notifications,
// and tells the accounts that look after reports that one is waiting
// (docs/report-block.md, "Get told when a report arrives"). A logged night and the
// nightly digest stay in the app: those two calls answer and send nothing.
//
// DEPLOYED to uuvmkntzriiwnrqbjdtg on 2026-12-08 (version 1, JWT verification off).
// This copy is AHEAD of version 1 (the logic moved to lib.ts, with tests in
// lib_test.ts; the changes are listed in the PR that made the split). It has to
// be redeployed to take effect. It refuses every call until PUSH_WEBHOOK_SECRET
// is set. Secrets, webhooks and redeploying: docs/push-notifications.md.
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
//
// Tests (offline, no secrets): deno test supabase/functions/push-notify/

import { createClient } from "npm:@supabase/supabase-js@2";
import { timeoutFetch } from "../_shared/timeout.ts";
import {
  type Alert,
  allPages,
  DEFAULT_BUNDLE_ID,
  deliver,
  type DeliverDeps,
  digestAlert,
  followAlert,
  followRequestAlert,
  handleRequest,
  type Kind,
  mintProviderToken,
  nightAlert,
  nudgeAlert,
  pushKindIsQuiet,
  quietPushSummary,
  ProviderTokenCache,
  rankTakeAlert,
  rankTakeTargets,
  readApnsError,
  reportAlert,
  sendReportAlert,
  type SendResult,
  type Summary,
  tagAlert,
  type Target,
  testAlert,
} from "./lib.ts";

declare const EdgeRuntime: { waitUntil(promise: Promise<unknown>): void } | undefined;

const BUNDLE_ID = Deno.env.get("APNS_BUNDLE_ID") ?? DEFAULT_BUNDLE_ID;

// The app inserts a night first and its tags a moment later. Waiting before
// the fan-out lets push_targets_for_night see those tags and leave tagged
// people to the tag notification, so nobody gets two for one night.
const TAG_GRACE_MS = 8000;

const supabase = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  { auth: { persistSession: false, autoRefreshToken: false }, global: { fetch: timeoutFetch() } },
);

const providerTokens = new ProviderTokenCache();

Deno.serve((req) =>
  handleRequest(req, {
    secret: () => Deno.env.get("PUSH_WEBHOOK_SECRET"),
    sendTest,
    notifyNight,
    notifyTag,
    notifyFollow,
    notifyFollowRequest,
    notifyNudge,
    notifyRankTake,
    notifyDigest,
    notifyReport,
    background: (work) => {
      if (typeof EdgeRuntime !== "undefined") EdgeRuntime.waitUntil(work);
    },
  })
);

// --- The two notifications ---

// Friend-night pushes are off: a logged night shows in the feed. The webhook
// still answers, so 1.0 and the nights trigger keep working. Undo by sending
// again (and restoring push_targets_for_night).
async function notifyNight(nightId: string): Promise<Summary> {
  if (pushKindIsQuiet("friend_night")) return quietPushSummary();
  await new Promise((resolve) => setTimeout(resolve, TAG_GRACE_MS));
  const targets = await targetsFrom("push_targets_for_night", { p_night_id: nightId });
  return send(targets, "friend_night", nightAlert);
}

async function notifyTag(tagId: string): Promise<Summary> {
  const targets = await targetsFrom("push_targets_for_tag", { p_tag_id: tagId });
  return send(targets, "night_tag", tagAlert);
}

// Joining from an invite follows people before the new account has its profile, and until then
// there's no name to send. Both follow pushes wait for it.
const profileGrace = () => new Promise((resolve) => setTimeout(resolve, TAG_GRACE_MS));

async function notifyFollow(followerId: string, followingId: string): Promise<Summary> {
  await profileGrace();
  const targets = await targetsFrom("push_targets_for_follow", {
    p_follower_id: followerId,
    p_following_id: followingId,
  });
  return send(targets, "follow", followAlert);
}

async function notifyFollowRequest(requesterId: string, targetId: string): Promise<Summary> {
  await profileGrace();
  const targets = await targetsFrom("push_targets_for_follow_request", {
    p_requester_id: requesterId,
    p_target_id: targetId,
  });
  return send(targets, "follow_request", followRequestAlert);
}

async function notifyNudge(nudgeId: string): Promise<Summary> {
  const targets = await targetsFrom("push_targets_for_verdict_nudge", { p_nudge_id: nudgeId });
  return send(targets, "verdict_nudge", nudgeAlert);
}

async function notifyRankTake(takeId: string): Promise<Summary> {
  const targets = await targetsFrom("push_targets_for_rank_take", { p_take_id: takeId });
  return send(rankTakeTargets(targets), "rank_take", rankTakeAlert);
}

// The nightly "added to" digest is off: contributions show in Activity.
// DIGEST calls still answer, so a leftover cron job stays harmless.
async function notifyDigest(since: string, until: string): Promise<Summary> {
  if (pushKindIsQuiet("night_digest")) return quietPushSummary();
  const targets = await targetsFrom("push_targets_for_shared_night_digest", {
    p_since: since,
    p_until: until,
  });
  return send(targets, "night_digest", digestAlert);
}

// Whether anything is due, and which phones, is the database's to say
// (supabase/migrations/20261229111000_report_alerts.sql).
async function notifyReport(): Promise<Summary> {
  return sendReportAlert(
    await targetsFrom("push_targets_for_report_alert", {}),
    (targets) => send(targets, "report_alert", reportAlert),
    async (alert, readAt) => {
      const { error } = await supabase.rpc("report_alert_sent", { p_alert: alert, p_read_at: readAt });
      if (error) throw new Error(`report_alert_sent: ${error.message}`);
    },
  );
}

async function sendTest(userId: string): Promise<Summary> {
  const { data, error } = await supabase
    .from("device_tokens")
    .select("user_id, token, environment")
    .eq("user_id", userId);
  if (error) throw new Error(`device_tokens: ${error.message}`);
  const targets = (data ?? []).map((d) => ({ ...d, actor: "", night_id: "", night_title: "" }));
  return send(targets, "test", testAlert);
}

async function targetsFrom(fn: string, args: Record<string, string>): Promise<Target[]> {
  // Ordered by token (one row each), so the pages don't overlap or skip.
  return await allPages<Target>(async (from, to) => {
    const { data, error } = await supabase.rpc(fn, args).order("token").range(from, to);
    if (error) throw new Error(`${fn}: ${error.message}`);
    return (data ?? []) as Target[];
  }, (t) => t.token);
}

// --- Sending ---

const deps: DeliverDeps = {
  bundleId: BUNDLE_ID,
  now: () => Date.now(),
  jwt: () => providerTokens.get(Math.floor(Date.now() / 1000), mint),
  dropJwt: () => providerTokens.invalidate(),
  send: async ({ url, headers, body }): Promise<SendResult> => {
    const res = await fetch(url, {
      method: "POST",
      headers,
      body,
      // One stuck connection shouldn't hold up everyone after it.
      signal: AbortSignal.timeout(10_000),
    });
    if (res.ok) {
      await res.body?.cancel();
      return { ok: true, status: res.status, reason: "" };
    }
    return readApnsError(res.status, await res.json().catch(() => null));
  },
  removeDead: async (token, diedAt) => {
    let dead = supabase
      .from("device_tokens")
      .delete({ count: "exact" })
      .eq("token", token);
    // Apple says when the token stopped working. A row stored after that
    // is the same phone registering again, so it stays.
    if (diedAt) dead = dead.lt("updated_at", new Date(diedAt).toISOString());
    const { count } = await dead;
    return count ?? 0;
  },
};

function send(targets: Target[], kind: Kind, copy: (t: Target) => Alert): Promise<Summary> {
  return deliver(targets, kind, copy, deps);
}

function mint(nowSeconds: number): Promise<string> {
  const keyId = Deno.env.get("APNS_KEY_ID");
  const teamId = Deno.env.get("APNS_TEAM_ID");
  const pem = Deno.env.get("APNS_PRIVATE_KEY");
  if (!keyId || !teamId || !pem) {
    return Promise.reject(
      new Error("APNS_KEY_ID, APNS_TEAM_ID and APNS_PRIVATE_KEY must all be set"),
    );
  }
  return mintProviderToken(keyId, teamId, pem, nowSeconds);
}
