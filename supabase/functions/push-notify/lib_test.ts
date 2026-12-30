// Offline tests for push-notify's logic. No network, no database, no real
// secrets: every secret and token here is made up, and the APNs key is
// generated fresh for each run.
//
//   deno test supabase/functions/push-notify/

import { strict as assert } from "node:assert";
import {
  allPages,
  type ApnsRequest,
  base64url,
  buildApnsRequest,
  clip,
  deliver,
  type DeliverDeps,
  digestAlert,
  followAlert,
  followRequestAlert,
  handleRequest,
  type Handlers,
  mintProviderToken,
  networkFailure,
  joinNames,
  nightAlert,
  nudgeAlert,
  parsePayload,
  pushKindIsQuiet,
  quietPushSummary,
  rankTakeAlert,
  rankTakeTargets,
  pemToDer,
  ProviderTokenCache,
  readApnsError,
  reportAlert,
  sendReportAlert,
  type SendResult,
  type Summary,
  tagAlert,
  type Target,
  RETRY_DELAY_MS,
} from "./lib.ts";
import { secretMatches } from "../_shared/secret.ts";

const SECRET = "test-secret-0123456789abcdef"; // fake, test-only
const NIGHT_ID = "11111111-2222-4333-8444-555555555555";
const TAG_ID = "66666666-7777-4888-9999-aaaaaaaaaaaa";
const USER_ID = "bbbbbbbb-cccc-4ddd-8eee-ffffffffffff";
const TOKEN_A = "a".repeat(64); // fake device tokens
const TOKEN_B = "b".repeat(64);

function target(over: Partial<Target> = {}): Target {
  return {
    user_id: USER_ID,
    token: TOKEN_A,
    environment: "sandbox",
    actor: "maya",
    night_id: NIGHT_ID,
    night_title: "Rooftop then karaoke",
    ...over,
  };
}

const EMPTY: Summary = { devices: 0, sent: 0, failed: {}, removed: 0 };

// --- secretMatches ---

Deno.test("secretMatches: exact secret passes", async () => {
  assert.equal(await secretMatches(SECRET, SECRET), true);
});

Deno.test("secretMatches: wrong, longer, shorter or missing secret fails", async () => {
  assert.equal(await secretMatches(SECRET, SECRET.slice(0, -1) + "X"), false);
  assert.equal(await secretMatches(SECRET, SECRET + "x"), false);
  assert.equal(await secretMatches(SECRET, SECRET.slice(1)), false);
  assert.equal(await secretMatches(SECRET, ""), false);
  assert.equal(await secretMatches(SECRET, null), false);
});

Deno.test("secretMatches: fails closed when the secret is unset or too short", async () => {
  assert.equal(await secretMatches(undefined, ""), false);
  assert.equal(await secretMatches("", ""), false);
  assert.equal(await secretMatches("short", "short"), false);
  assert.equal(await secretMatches("x".repeat(15), "x".repeat(15)), false);
  assert.equal(await secretMatches("x".repeat(16), "x".repeat(16)), true);
});

// --- parsePayload ---

Deno.test("parsePayload: night and tag inserts", () => {
  assert.deepEqual(
    parsePayload({ type: "INSERT", schema: "public", table: "nights", record: { id: NIGHT_ID } }),
    { kind: "night", id: NIGHT_ID },
  );
  assert.deepEqual(
    parsePayload({ type: "INSERT", schema: "public", table: "night_tags", record: { id: TAG_ID } }),
    { kind: "tag", id: TAG_ID },
  );
});

Deno.test("parsePayload: follow and follow request inserts", () => {
  assert.deepEqual(
    parsePayload({
      type: "INSERT",
      schema: "public",
      table: "follows",
      record: { follower_id: USER_ID, following_id: NIGHT_ID },
    }),
    { kind: "follow", followerId: USER_ID, followingId: NIGHT_ID },
  );
  assert.deepEqual(
    parsePayload({
      type: "INSERT",
      schema: "public",
      table: "follow_requests",
      record: { requester_id: USER_ID, target_id: TAG_ID },
    }),
    { kind: "follow_request", requesterId: USER_ID, targetId: TAG_ID },
  );
  assert.equal(
    parsePayload({ type: "INSERT", schema: "public", table: "follows", record: { follower_id: USER_ID } }).kind,
    "invalid",
  );
});

Deno.test("parsePayload: TEST needs a uuid", () => {
  assert.deepEqual(parsePayload({ type: "TEST", user_id: USER_ID }), {
    kind: "test",
    userId: USER_ID,
  });
  assert.equal(parsePayload({ type: "TEST" }).kind, "invalid");
  assert.equal(parsePayload({ type: "TEST", user_id: "nope" }).kind, "invalid");
  assert.equal(parsePayload({ type: "TEST", user_id: 42 }).kind, "invalid");
});

Deno.test("parsePayload: malformed bodies are invalid", () => {
  for (const body of [undefined, null, "INSERT", 7, [], [{ type: "INSERT" }]]) {
    assert.equal(parsePayload(body).kind, "invalid", JSON.stringify(body));
  }
  for (
    const record of [undefined, null, {}, { id: 5 }, { id: "not-a-uuid" }, { id: `${NIGHT_ID}/x` }]
  ) {
    assert.equal(
      parsePayload({ type: "INSERT", schema: "public", table: "nights", record }).kind,
      "invalid",
      JSON.stringify(record),
    );
  }
});

Deno.test("parsePayload: other events, schemas and tables are ignored", () => {
  const base = { type: "INSERT", schema: "public", table: "nights", record: { id: NIGHT_ID } };
  assert.equal(parsePayload({ ...base, type: "UPDATE" }).kind, "ignore");
  assert.equal(parsePayload({ ...base, type: "DELETE" }).kind, "ignore");
  assert.equal(parsePayload({ ...base, schema: "auth" }).kind, "ignore");
  assert.equal(parsePayload({ ...base, table: "users" }).kind, "ignore");
  // The table name isn't echoed back.
  assert.deepEqual(parsePayload({ ...base, table: "<script>" }), {
    kind: "ignore",
    reason: "table not handled",
  });
});

// --- handleRequest ---

type Calls = {
  test: string[];
  night: string[];
  tag: string[];
  follow: string[];
  followRequest: string[];
  nudge: string[];
  rankTake: string[];
  digest: string[];
  report: number;
  background: Promise<unknown>[];
  logs: string[];
  errors: string[];
};

function handlers(over: Partial<Handlers> = {}): { h: Handlers; calls: Calls } {
  const calls: Calls = {
    test: [], night: [], tag: [], follow: [], followRequest: [], nudge: [], rankTake: [], digest: [], report: 0, background: [], logs: [], errors: [],
  };
  const h: Handlers = {
    secret: () => SECRET,
    sendTest: (id) => {
      calls.test.push(id);
      return Promise.resolve({ ...EMPTY, devices: 1, sent: 1 });
    },
    notifyNight: (id) => {
      calls.night.push(id);
      return Promise.resolve({ ...EMPTY, devices: 2, sent: 2 });
    },
    notifyTag: (id) => {
      calls.tag.push(id);
      return Promise.resolve({ ...EMPTY, devices: 1, sent: 1 });
    },
    notifyFollow: (followerId, followingId) => {
      calls.follow.push(`${followerId}->${followingId}`);
      return Promise.resolve({ ...EMPTY, devices: 1, sent: 1 });
    },
    notifyFollowRequest: (requesterId, targetId) => {
      calls.followRequest.push(`${requesterId}->${targetId}`);
      return Promise.resolve({ ...EMPTY, devices: 1, sent: 1 });
    },
    notifyNudge: (id) => {
      calls.nudge.push(id);
      return Promise.resolve({ ...EMPTY, devices: 1, sent: 1 });
    },
    notifyRankTake: (id) => {
      calls.rankTake.push(id);
      return Promise.resolve({ ...EMPTY, devices: 1, sent: 1 });
    },
    notifyDigest: (since, until) => {
      calls.digest.push(`${since}..${until}`);
      return Promise.resolve({ ...EMPTY, devices: 3, sent: 3 });
    },
    notifyReport: () => {
      calls.report += 1;
      return Promise.resolve({ ...EMPTY, devices: 2, sent: 2 });
    },
    background: (w) => calls.background.push(w),
    log: (l) => calls.logs.push(l),
    logError: (m, e) => calls.errors.push(`${m}: ${e instanceof Error ? e.message : e}`),
    ...over,
  };
  return { h, calls };
}

function post(body: unknown, secret: string | null = SECRET, method = "POST"): Request {
  const headers: Record<string, string> = { "content-type": "application/json" };
  if (secret !== null) headers["x-push-secret"] = secret;
  return new Request("http://localhost/push-notify", {
    method,
    headers,
    body: method === "GET" ? undefined : typeof body === "string" ? body : JSON.stringify(body),
  });
}

const nightInsert = { type: "INSERT", schema: "public", table: "nights", record: { id: NIGHT_ID } };

Deno.test("handleRequest: non-POST is 405 with Allow", async () => {
  const { h, calls } = handlers();
  const res = await handleRequest(post(null, SECRET, "GET"), h);
  assert.equal(res.status, 405);
  assert.equal(res.headers.get("allow"), "POST");
  assert.equal(calls.night.length, 0);
});

Deno.test("handleRequest: missing or wrong secret is 401 and does nothing", async () => {
  for (const secret of [null, "", "wrong-secret-0123456789", SECRET + "x", SECRET.toUpperCase()]) {
    const { h, calls } = handlers();
    const res = await handleRequest(post(nightInsert, secret), h);
    assert.equal(res.status, 401);
    assert.deepEqual(await res.json(), { error: "Unauthorized" });
    assert.equal(calls.night.length + calls.tag.length + calls.test.length, 0);
  }
});

Deno.test("handleRequest: unset server secret refuses even an empty header", async () => {
  const { h, calls } = handlers({ secret: () => undefined });
  const res = await handleRequest(post(nightInsert, ""), h);
  assert.equal(res.status, 401);
  assert.equal(calls.night.length, 0);
});

Deno.test("handleRequest: the auth check runs before the body is read", async () => {
  const { h } = handlers();
  const res = await handleRequest(post("{not json", "wrong"), h);
  assert.equal(res.status, 401);
});

Deno.test("handleRequest: malformed JSON or payload is 400", async () => {
  const { h, calls } = handlers();
  assert.equal((await handleRequest(post("{not json"), h)).status, 400);
  assert.equal((await handleRequest(post({ ...nightInsert, record: { id: "x" } }), h)).status, 400);
  assert.equal((await handleRequest(post({ type: "TEST", user_id: "x" }), h)).status, 400);
  assert.equal(calls.night.length + calls.test.length, 0);
});

Deno.test("handleRequest: other tables or events are 200 ignored", async () => {
  const { h, calls } = handlers();
  const res = await handleRequest(post({ ...nightInsert, type: "UPDATE" }), h);
  assert.equal(res.status, 200);
  assert.ok("ignored" in (await res.json()));
  assert.equal(calls.night.length, 0);
});

Deno.test("handleRequest: a night insert is 202 and runs in the background", async () => {
  const { h, calls } = handlers();
  const res = await handleRequest(post(nightInsert), h);
  assert.equal(res.status, 202);
  assert.deepEqual(await res.json(), { accepted: true });
  assert.deepEqual(calls.night, [NIGHT_ID]);
  assert.equal(calls.background.length, 1);
  await Promise.all(calls.background);
  assert.deepEqual(JSON.parse(calls.logs[0]), {
    table: "nights",
    id: NIGHT_ID,
    ...EMPTY,
    devices: 2,
    sent: 2,
  });
});

Deno.test("handleRequest: a follow insert goes to notifyFollow", async () => {
  const { h, calls } = handlers();
  const res = await handleRequest(
    post({
      type: "INSERT",
      schema: "public",
      table: "follows",
      record: { follower_id: USER_ID, following_id: NIGHT_ID },
    }),
    h,
  );
  assert.equal(res.status, 202);
  assert.deepEqual(calls.follow, [`${USER_ID}->${NIGHT_ID}`]);
  assert.equal(calls.night.length, 0);
});

Deno.test("follow alerts name the person and a tap can open them", () => {
  const t = target({ actor: "maya", actor_id: USER_ID, night_id: "", night_title: "" });
  assert.deepEqual(followAlert(t), { title: "maya followed you" });
  assert.deepEqual(followRequestAlert(t), { title: "maya asked to follow you" });
  const req = buildApnsRequest(t, "follow", followAlert(t), "jwt", { bundleId: "b", nowSeconds: 0 })!;
  assert.equal(req.headers["apns-collapse-id"], `follow-${USER_ID}`);
  assert.deepEqual(JSON.parse(req.body), {
    aps: { alert: { title: "maya followed you" }, sound: "default" },
    type: "follow",
    actor_id: USER_ID,
  });
});

Deno.test("handleRequest: a tag insert goes to notifyTag", async () => {
  const { h, calls } = handlers();
  const res = await handleRequest(
    post({ type: "INSERT", schema: "public", table: "night_tags", record: { id: TAG_ID } }),
    h,
  );
  assert.equal(res.status, 202);
  assert.deepEqual(calls.tag, [TAG_ID]);
  assert.equal(calls.night.length, 0);
});

Deno.test("handleRequest: a background failure is logged, not thrown", async () => {
  const { h, calls } = handlers({
    notifyNight: () => Promise.reject(new Error("push_targets_for_night: boom")),
  });
  const res = await handleRequest(post(nightInsert), h);
  assert.equal(res.status, 202);
  await Promise.all(calls.background); // must not reject
  assert.equal(calls.errors.length, 1);
  assert.match(calls.errors[0], /boom/);
});

Deno.test("handleRequest: TEST answers with the summary", async () => {
  const { h, calls } = handlers();
  const res = await handleRequest(post({ type: "TEST", user_id: USER_ID }), h);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { ...EMPTY, devices: 1, sent: 1 });
  assert.deepEqual(calls.test, [USER_ID]);
});

Deno.test("handleRequest: TEST failure (e.g. APNs secrets unset) is 500 with the reason", async () => {
  const { h } = handlers({
    sendTest: () =>
      Promise.reject(new Error("APNS_KEY_ID, APNS_TEAM_ID and APNS_PRIVATE_KEY must all be set")),
  });
  const res = await handleRequest(post({ type: "TEST", user_id: USER_ID }), h);
  assert.equal(res.status, 500);
  assert.match((await res.json()).error, /APNS_KEY_ID/);
});

// --- Wording ---

Deno.test("clip: trims, drops empty, and cuts long text by characters", () => {
  assert.equal(clip(null), undefined);
  assert.equal(clip("   "), undefined);
  assert.equal(clip("  hi  "), "hi");
  const long = "🍸".repeat(200);
  const out = clip(long)!;
  assert.equal(Array.from(out).length, 140);
  assert.ok(out.endsWith("…"));
  assert.equal(clip("x".repeat(140)), "x".repeat(140));
});

Deno.test("nightAlert and tagAlert wording", () => {
  assert.deepEqual(nightAlert(target()), {
    title: "maya logged a night",
    body: "Rooftop then karaoke",
  });
  assert.deepEqual(tagAlert(target()), {
    title: "maya tagged you in a night",
    body: "Rooftop then karaoke",
  });
  assert.deepEqual(rankTakeAlert(target()), {
    title: "maya gave their take, what's yours?",
    body: "Rooftop then karaoke",
  });
  assert.equal(nightAlert(target({ night_title: "" })).body, undefined);
  assert.equal(tagAlert(target({ night_title: "" })).body, undefined);
  assert.equal(rankTakeAlert(target({ night_title: "" })).body, undefined);
  assert.deepEqual(
    rankTakeTargets([target(), target({ has_ranked: true })]).map((t) => t.has_ranked === true),
    [false],
  );
});

Deno.test("alerts clip a huge username so the payload stays under 4 KB", async () => {
  const t = target({ actor: "u".repeat(5000), night_title: "n".repeat(5000) });
  const req = buildApnsRequest(t, "friend_night", nightAlert(t), "jwt", {
    bundleId: "b",
    nowSeconds: 0,
  })!;
  assert.ok(new TextEncoder().encode(req.body).length < 4096);
  assert.ok(Array.from(nightAlert(t).title).length < 60);
  // and an empty username still reads well
  assert.equal(nightAlert(target({ actor: "" })).title, "Someone logged a night");
  await Promise.resolve();
});

// --- buildApnsRequest ---

Deno.test("buildApnsRequest: sandbox vs production host, headers and body", () => {
  const t = target();
  const sandbox = buildApnsRequest(t, "friend_night", nightAlert(t), "JWT", {
    bundleId: "com.example",
    nowSeconds: 1000,
  })!;
  assert.equal(sandbox.url, `https://api.sandbox.push.apple.com/3/device/${TOKEN_A}`);
  assert.equal(sandbox.headers.authorization, "bearer JWT");
  assert.equal(sandbox.headers["apns-topic"], "com.example");
  assert.equal(sandbox.headers["apns-push-type"], "alert");
  assert.equal(sandbox.headers["apns-expiration"], String(1000 + 86400));
  assert.equal(sandbox.headers["apns-collapse-id"], `night-${NIGHT_ID}`);
  assert.ok(new TextEncoder().encode(sandbox.headers["apns-collapse-id"]).length <= 64);
  assert.deepEqual(JSON.parse(sandbox.body), {
    aps: {
      alert: { title: "maya logged a night", body: "Rooftop then karaoke" },
      sound: "default",
    },
    type: "friend_night",
    night_id: NIGHT_ID,
  });

  const prod = buildApnsRequest(
    target({ environment: "production" }),
    "night_tag",
    { title: "x" },
    "J",
    {
      bundleId: "b",
      nowSeconds: 0,
    },
  )!;
  assert.equal(prod.url, `https://api.push.apple.com/3/device/${TOKEN_A}`);
});

Deno.test("buildApnsRequest: a rank take opens the night on 1.0.1 too, and keeps its own collapse id", () => {
  const req = buildApnsRequest(target(), "rank_take", { title: "t" }, "J", { bundleId: "b", nowSeconds: 0 })!;
  assert.equal(req.headers["apns-collapse-id"], `take-${NIGHT_ID}`);
  // 1.0.1 opens nothing for a type it doesn't know.
  assert.equal(JSON.parse(req.body).type, "friend_night");
  assert.equal(JSON.parse(req.body).night_id, NIGHT_ID);
});

Deno.test("a follow waits for the new account's profile before asking who to tell", async () => {
  const src = await Deno.readTextFile(new URL("./index.ts", import.meta.url));
  for (const [fn, rpc] of [["notifyFollow", "push_targets_for_follow"], ["notifyFollowRequest", "push_targets_for_follow_request"]]) {
    const body = src.split(`async function ${fn}(`)[1].split("\n}")[0];
    const wait = body.indexOf("await profileGrace()");
    assert.ok(wait >= 0 && wait < body.indexOf(`"${rpc}"`), fn);
  }
  assert.match(src, /const profileGrace = .*setTimeout\(resolve, TAG_GRACE_MS\)/);
});

Deno.test("buildApnsRequest: test push has no night and no collapse id", () => {
  const t = target({ night_id: "", actor: "", night_title: "" });
  const req = buildApnsRequest(t, "test", { title: "Lore" }, "J", {
    bundleId: "b",
    nowSeconds: 0,
  })!;
  assert.equal(req.headers["apns-collapse-id"], undefined);
  assert.equal(JSON.parse(req.body).night_id, undefined);
});

Deno.test("buildApnsRequest: refuses anything but a hex token (no path injection)", () => {
  for (
    const token of [
      "",
      "ABCDEF".repeat(8),
      "a".repeat(31),
      "a".repeat(513),
      "../../x" + "a".repeat(40),
      "a".repeat(40) + "?x=1",
    ]
  ) {
    assert.equal(
      buildApnsRequest(target({ token }), "test", { title: "x" }, "J", {
        bundleId: "b",
        nowSeconds: 0,
      }),
      null,
      token,
    );
  }
});

// --- Apple's answers ---

Deno.test("readApnsError: reason, and the timestamp only for 410", () => {
  assert.deepEqual(readApnsError(410, { reason: "Unregistered", timestamp: 1700000000000 }), {
    ok: false,
    status: 410,
    reason: "Unregistered",
    diedAt: 1700000000000,
  });
  assert.equal(readApnsError(400, { reason: "BadDeviceToken", timestamp: 5 }).diedAt, undefined);
  assert.deepEqual(readApnsError(500, null), {
    ok: false,
    status: 500,
    reason: "",
    diedAt: undefined,
  });
  assert.equal(readApnsError(400, { reason: { nested: true } }).reason, "");
});

Deno.test("networkFailure: never carries the error message (it holds the URL and token)", () => {
  const leaky = new TypeError(
    `error sending request for url (https://api.push.apple.com/3/device/${TOKEN_A})`,
  );
  const r = networkFailure(leaky);
  assert.deepEqual(r, { ok: false, status: 0, reason: "NetworkError" });
  assert.ok(!JSON.stringify(r).includes(TOKEN_A));
  assert.equal(networkFailure(new DOMException("t", "TimeoutError")).reason, "Timeout");
  assert.equal(networkFailure(new DOMException("a", "AbortError")).reason, "Aborted");
  assert.equal(networkFailure("weird").reason, "NetworkError");
});

// --- deliver ---

type Fake = {
  deps: DeliverDeps;
  sent: ApnsRequest[];
  removed: Array<[string, number | undefined]>;
  dropped: number;
  jwtCalls: number;
};

function fakeDeps(
  answer: (req: ApnsRequest) => SendResult | Promise<SendResult>,
  over: Partial<DeliverDeps> = {},
): Fake {
  const f: Fake = {
    sent: [],
    removed: [],
    dropped: 0,
    jwtCalls: 0,
    deps: undefined as unknown as DeliverDeps,
  };
  f.deps = {
    bundleId: "com.example",
    now: () => 1_000_000,
    jwt: () => {
      f.jwtCalls += 1;
      return Promise.resolve("JWT");
    },
    dropJwt: () => {
      f.dropped += 1;
    },
    send: async (req) => {
      f.sent.push(req);
      return await answer(req);
    },
    removeDead: (token, diedAt) => {
      f.removed.push([token, diedAt]);
      return Promise.resolve(1);
    },
    ...over,
  };
  return f;
}

const OK: SendResult = { ok: true, status: 200, reason: "" };

Deno.test("deliver: no targets sends nothing and mints no JWT", async () => {
  const f = fakeDeps(() => OK);
  assert.deepEqual(await deliver([], "friend_night", nightAlert, f.deps), EMPTY);
  assert.equal(f.jwtCalls, 0);
  assert.equal(f.sent.length, 0);
});

Deno.test("deliver: counts sends and batches", async () => {
  const targets = Array.from(
    { length: 45 },
    (_, i) => target({ token: i.toString(16).padStart(64, "0") }),
  );
  const f = fakeDeps(() => OK, { batchSize: 20 });
  const s = await deliver(targets, "friend_night", nightAlert, f.deps);
  assert.deepEqual(s, { devices: 45, sent: 45, failed: {}, removed: 0 });
  assert.equal(f.sent.length, 45);
  assert.equal(f.jwtCalls, 1);
});

Deno.test("deliver: 410 Unregistered removes the token, with Apple's timestamp", async () => {
  const f = fakeDeps((req) =>
    req.url.endsWith(TOKEN_B) ? readApnsError(410, { reason: "Unregistered", timestamp: 1234 }) : OK
  );
  const s = await deliver([target(), target({ token: TOKEN_B })], "night_tag", tagAlert, f.deps);
  assert.deepEqual(s, { devices: 2, sent: 1, failed: { "410 Unregistered": 1 }, removed: 1 });
  assert.deepEqual(f.removed, [[TOKEN_B, 1234]]);
});

Deno.test("deliver: 400 BadDeviceToken is counted but the token is kept", async () => {
  const f = fakeDeps(() => readApnsError(400, { reason: "BadDeviceToken" }));
  const s = await deliver([target()], "friend_night", nightAlert, f.deps);
  assert.deepEqual(s.failed, { "400 BadDeviceToken": 1 });
  assert.equal(s.removed, 0);
  assert.equal(f.removed.length, 0);
});

Deno.test("deliver: a failed delete doesn't stop the rest", async () => {
  const f = fakeDeps(() => readApnsError(410, { reason: "Unregistered" }), {
    removeDead: () => Promise.reject(new Error("db down")),
  });
  const s = await deliver(
    [target(), target({ token: TOKEN_B })],
    "friend_night",
    nightAlert,
    f.deps,
  );
  assert.deepEqual(s, { devices: 2, sent: 0, failed: { "410 Unregistered": 2 }, removed: 0 });
});

Deno.test("deliver: a bad token is never sent", async () => {
  const f = fakeDeps(() => OK);
  const s = await deliver(
    [target({ token: "../oops" }), target()],
    "friend_night",
    nightAlert,
    f.deps,
  );
  assert.deepEqual(s, { devices: 2, sent: 1, failed: { "0 NotAToken": 1 }, removed: 0 });
  assert.equal(f.sent.length, 1);
});

Deno.test("deliver: a thrown network error is summarised without the token", async () => {
  const f = fakeDeps((req) => {
    throw new TypeError(`error sending request for url (${req.url})`);
  });
  const s = await deliver([target()], "friend_night", nightAlert, f.deps);
  assert.deepEqual(s.failed, { "0 NetworkError": 1 });
  assert.ok(!JSON.stringify(s).includes(TOKEN_A));
});

Deno.test("deliver: a rejected provider token is dropped once", async () => {
  const f = fakeDeps(() => readApnsError(403, { reason: "ExpiredProviderToken" }));
  const s = await deliver(
    [target(), target({ token: TOKEN_B })],
    "friend_night",
    nightAlert,
    f.deps,
  );
  assert.deepEqual(s.failed, { "403 ExpiredProviderToken": 2 });
  assert.equal(f.dropped, 1);
});

Deno.test("deliver: other 403s keep the provider token", async () => {
  const f = fakeDeps(() => readApnsError(403, { reason: "BadCertificateEnvironment" }));
  await deliver([target()], "friend_night", nightAlert, f.deps);
  assert.equal(f.dropped, 0);
});

Deno.test("deliver: a missing APNs key fails the whole delivery", async () => {
  const f = fakeDeps(() => OK, {
    jwt: () => Promise.reject(new Error("APNS_KEY_ID ... must all be set")),
  });
  await assert.rejects(deliver([target()], "friend_night", nightAlert, f.deps), /APNS_KEY_ID/);
  assert.equal(f.sent.length, 0);
});

// --- Provider token ---

async function throwawayPem(): Promise<{ pem: string; publicKey: CryptoKey }> {
  const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, [
    "sign",
    "verify",
  ]);
  const der = new Uint8Array(await crypto.subtle.exportKey("pkcs8", pair.privateKey));
  let bin = "";
  for (const b of der) bin += String.fromCharCode(b);
  const b64 = btoa(bin).match(/.{1,64}/g)!.join("\n");
  return {
    pem: `-----BEGIN PRIVATE KEY-----\n${b64}\n-----END PRIVATE KEY-----\n`,
    publicKey: pair.publicKey,
  };
}

function fromBase64url(s: string): Uint8Array<ArrayBuffer> {
  const b64 = s.replace(/-/g, "+").replace(/_/g, "/") + "=".repeat((4 - (s.length % 4)) % 4);
  return Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
}

Deno.test("mintProviderToken: ES256 JWT with kid/iss/iat that verifies", async () => {
  const { pem, publicKey } = await throwawayPem();
  const jwt = await mintProviderToken("KEYID12345", "TEAMID1234", pem, 1_700_000_000);
  const [h, p, sig] = jwt.split(".");
  assert.deepEqual(JSON.parse(new TextDecoder().decode(fromBase64url(h))), {
    alg: "ES256",
    kid: "KEYID12345",
  });
  assert.deepEqual(JSON.parse(new TextDecoder().decode(fromBase64url(p))), {
    iss: "TEAMID1234",
    iat: 1_700_000_000,
  });
  assert.equal(fromBase64url(sig).length, 64); // raw r||s
  const ok = await crypto.subtle.verify(
    { name: "ECDSA", hash: "SHA-256" },
    publicKey,
    fromBase64url(sig),
    new TextEncoder().encode(`${h}.${p}`),
  );
  assert.equal(ok, true);
});

Deno.test("pemToDer: survives literal \\n and squashed line breaks", async () => {
  const { pem } = await throwawayPem();
  const expected = pemToDer(pem);
  assert.deepEqual(pemToDer(pem.replace(/\n/g, "\\n")), expected);
  assert.deepEqual(pemToDer(pem.replace(/\n/g, " ")), expected);
  assert.deepEqual(pemToDer(pem.replace(/\n/g, "\r\n")), expected);
});

Deno.test("base64url: no padding or url-unsafe characters", () => {
  assert.equal(base64url(new Uint8Array([0xfb, 0xff, 0xfe])), "-__-");
  assert.equal(base64url("a"), "YQ");
});

Deno.test("ProviderTokenCache: reuses for 40 minutes, then re-mints", async () => {
  const cache = new ProviderTokenCache();
  let mints = 0;
  const mint = (now: number) => {
    mints += 1;
    return Promise.resolve(`jwt-${now}`);
  };
  assert.equal(await cache.get(0, mint), "jwt-0");
  assert.equal(await cache.get(39 * 60, mint), "jwt-0");
  assert.equal(await cache.get(40 * 60, mint), `jwt-${40 * 60}`);
  assert.equal(mints, 2);
});

Deno.test("ProviderTokenCache: concurrent callers share one mint", async () => {
  const cache = new ProviderTokenCache();
  let mints = 0;
  const mint = async (now: number) => {
    mints += 1;
    await new Promise((r) => setTimeout(r, 5));
    return `jwt-${now}`;
  };
  const all = await Promise.all([cache.get(0, mint), cache.get(0, mint), cache.get(1, mint)]);
  assert.deepEqual(all, ["jwt-0", "jwt-0", "jwt-0"]);
  assert.equal(mints, 1);
});

Deno.test("ProviderTokenCache: invalidate and failed mints aren't kept", async () => {
  const cache = new ProviderTokenCache();
  let n = 0;
  const mint = () => Promise.resolve(`jwt-${++n}`);
  assert.equal(await cache.get(0, mint), "jwt-1");
  cache.invalidate();
  assert.equal(await cache.get(1, mint), "jwt-2");

  const failing = new ProviderTokenCache();
  await assert.rejects(failing.get(0, () => Promise.reject(new Error("unset"))), /unset/);
  assert.equal(await failing.get(1, () => Promise.resolve("ok")), "ok");
});

// --- Shared night: verdict nudge and daily digest ---

const NUDGE_ID = "12121212-3434-4565-8787-909090909090";

Deno.test("parsePayload: a rank_takes insert is a rank take", () => {
  assert.deepEqual(
    parsePayload({ type: "INSERT", schema: "public", table: "rank_takes", record: { id: NIGHT_ID } }),
    { kind: "rank_take", id: NIGHT_ID },
  );
});

Deno.test("parsePayload: a verdict_nudges insert is a nudge", () => {
  assert.deepEqual(
    parsePayload({ type: "INSERT", schema: "public", table: "verdict_nudges", record: { id: NUDGE_ID } }),
    { kind: "nudge", id: NUDGE_ID },
  );
  assert.equal(
    parsePayload({ type: "INSERT", schema: "public", table: "verdict_nudges", record: { id: "x" } }).kind,
    "invalid",
  );
});

Deno.test("parsePayload: DIGEST needs a window of at most 48 hours", () => {
  assert.deepEqual(
    parsePayload({ type: "DIGEST", since: "2027-01-01T23:00:00Z", until: "2027-01-02T23:00:00Z" }),
    { kind: "digest", since: "2027-01-01T23:00:00.000Z", until: "2027-01-02T23:00:00.000Z" },
  );
  for (
    const body of [
      { type: "DIGEST" },
      { type: "DIGEST", since: "yesterday", until: "today" },
      { type: "DIGEST", since: "2027-01-02T23:00:00Z", until: "2027-01-01T23:00:00Z" },
      { type: "DIGEST", since: "2026-12-29T23:00:00Z", until: "2027-01-02T23:00:00Z" },
    ]
  ) {
    assert.equal(parsePayload(body).kind, "invalid", JSON.stringify(body));
  }
});

Deno.test("handleRequest: a rank take goes to notifyRankTake in the background", async () => {
  const { h, calls } = handlers();
  const res = await handleRequest(
    post({ type: "INSERT", schema: "public", table: "rank_takes", record: { id: NIGHT_ID } }),
    h,
  );
  assert.equal(res.status, 202);
  assert.deepEqual(calls.rankTake, [NIGHT_ID]);
  await Promise.all(calls.background);
  assert.equal(JSON.parse(calls.logs[0]).table, "rank_takes");
});

Deno.test("handleRequest: a nudge goes to notifyNudge in the background", async () => {
  const { h, calls } = handlers();
  const res = await handleRequest(
    post({ type: "INSERT", schema: "public", table: "verdict_nudges", record: { id: NUDGE_ID } }),
    h,
  );
  assert.equal(res.status, 202);
  assert.deepEqual(calls.nudge, [NUDGE_ID]);
  await Promise.all(calls.background);
  assert.equal(JSON.parse(calls.logs[0]).table, "verdict_nudges");
});

Deno.test("handleRequest: DIGEST goes to notifyDigest; without the secret nothing runs", async () => {
  const body = { type: "DIGEST", since: "2027-01-01T23:00:00Z", until: "2027-01-02T23:00:00Z" };
  const { h, calls } = handlers();
  assert.equal((await handleRequest(post(body), h)).status, 202);
  assert.deepEqual(calls.digest, ["2027-01-01T23:00:00.000Z..2027-01-02T23:00:00.000Z"]);
  const locked = handlers();
  assert.equal((await handleRequest(post(body, "wrong-secret-0123456789"), locked.h)).status, 401);
  assert.equal(locked.calls.digest.length, 0);
});

Deno.test("joinNames: one, two, three", () => {
  assert.equal(joinNames([]), "");
  assert.equal(joinNames(["Sam"]), "Sam");
  assert.equal(joinNames(["Sam", "Ben"]), "Sam and Ben");
  assert.equal(joinNames(["Sam", "Ben", "", "Maya"]), "Sam, Ben and Maya");
});

Deno.test("nudgeAlert wording: dry, no names of who wasn't asked", () => {
  assert.deepEqual(nudgeAlert(target({ night_title: "Halloween", ranked_by: ["Riley", "Ben"] })), {
    title: "Halloween's verdict is waiting on you",
    body: "Riley and Ben ranked it. Where does it land for you?",
  });
  assert.equal(nudgeAlert(target({ ranked_by: null })).body, "Where does it land for you?");
});

Deno.test("quiet pushes: friend-night and the digest send nothing; kept kinds still go", () => {
  assert.equal(pushKindIsQuiet("friend_night"), true);
  assert.equal(pushKindIsQuiet("night_digest"), true);
  for (const kind of ["night_tag", "follow", "follow_request", "rank_take", "verdict_nudge", "report_alert", "test"] as const) {
    assert.equal(pushKindIsQuiet(kind), false, kind);
  }
  assert.deepEqual(quietPushSummary(), EMPTY);
});

Deno.test("handleRequest: a quiet night insert still answers 202", async () => {
  const { h, calls } = handlers({
    notifyNight: () => Promise.resolve(quietPushSummary()),
  });
  const res = await handleRequest(post(nightInsert), h);
  assert.equal(res.status, 202);
  await Promise.all(calls.background);
  assert.deepEqual(JSON.parse(calls.logs[0]), {
    table: "nights",
    id: NIGHT_ID,
    ...EMPTY,
  });
});

Deno.test("handleRequest: a quiet DIGEST still answers 202 and sends nothing", async () => {
  const body = { type: "DIGEST", since: "2027-01-01T23:00:00Z", until: "2027-01-02T23:00:00Z" };
  const { h, calls } = handlers({
    notifyDigest: () => Promise.resolve(quietPushSummary()),
  });
  assert.equal((await handleRequest(post(body), h)).status, 202);
  await Promise.all(calls.background);
  assert.deepEqual(JSON.parse(calls.logs[0]), {
    digest: { since: "2027-01-01T23:00:00.000Z", until: "2027-01-02T23:00:00.000Z" },
    ...EMPTY,
  });
});

Deno.test("digestAlert wording", () => {
  assert.deepEqual(
    digestAlert(target({ actor: "Sam", night_title: "Halloween", photos: 4, lines: 1, stops: 0, others: 1 })),
    { title: "Sam and 1 other added to Halloween", body: "4 photos and a line" },
  );
  assert.deepEqual(
    digestAlert(target({ actor: "Ben", night_title: "NYE", photos: 1, lines: 2, stops: 1, others: 0, more_nights: 2 })),
    { title: "Ben added to NYE", body: "A photo, 2 lines and a stop · 2 more nights" },
  );
  assert.equal(digestAlert(target({ actor: "", lines: 1 })).title, "Someone added to Rooftop then karaoke");
});

Deno.test("buildApnsRequest: a nudge carries the mute category; others don't", () => {
  const nudge = buildApnsRequest(target(), "verdict_nudge", { title: "t" }, "jwt", {
    bundleId: "com.example",
    nowSeconds: 0,
  })!;
  assert.equal(JSON.parse(nudge.body).aps.category, "VERDICT_NUDGE");
  const night = buildApnsRequest(target(), "friend_night", { title: "t" }, "jwt", {
    bundleId: "com.example",
    nowSeconds: 0,
  })!;
  assert.equal(JSON.parse(night.body).aps.category, undefined);
});

Deno.test("allPages: reads past the 1,000 rows one answer holds", async () => {
  const all = Array.from({ length: 2300 }, (_, i) => `t${i}`);
  const asked: number[] = [];
  const page = (from: number, to: number) => {
    asked.push(from);
    return Promise.resolve(all.slice(from, to + 1));
  };
  assert.deepEqual(await allPages(page, (t) => t), all);
  assert.deepEqual(asked, [0, 1000, 2000]);
});

Deno.test("allPages: one short page is one call, and none is none", async () => {
  let calls = 0;
  const page = (rows: string[]) => () => {
    calls += 1;
    return Promise.resolve(rows);
  };
  assert.deepEqual(await allPages(page(["a", "b", "a"]), (t) => t), ["a", "b"]);
  assert.deepEqual(await allPages(page([]), (t) => t), []);
  assert.equal(calls, 2);
});

Deno.test("allPages: a server that ignores the range doesn't loop", async () => {
  assert.deepEqual(await allPages(() => Promise.resolve(["a", "b"]), (t) => t, 2), ["a", "b"]);
});

Deno.test("allPages: a first page that fails throws; a later one keeps what was read", async () => {
  await assert.rejects(allPages(() => Promise.reject(new Error("down")), (t: string) => t), /down/);
  const errors: unknown[] = [];
  const page = (from: number) =>
    from === 0 ? Promise.resolve(["a", "b"]) : Promise.reject(new Error("down"));
  assert.deepEqual(await allPages(page, (t) => t, 2, (e) => errors.push(e)), ["a", "b"]);
  assert.equal(errors.length, 1);
});

Deno.test("a night over its author's push cap: one read, nothing sent, no JWT minted", async () => {
  // push_targets_for_night answers with no rows (20261222140000_rate_limits_and_scaling.sql).
  let reads = 0;
  const targets = await allPages<Target>(() => {
    reads += 1;
    return Promise.resolve([]);
  }, (t) => t.token);
  const never = () => Promise.reject(new Error("should not be called"));
  const summary = await deliver(targets, "friend_night", nightAlert, {
    jwt: never,
    send: never,
    removeDead: never,
    dropJwt: () => {},
    bundleId: "com.example",
    now: () => 0,
  });
  assert.equal(reads, 1);
  assert.deepEqual(summary, { devices: 0, sent: 0, failed: {}, removed: 0 });
});

// --- The one retry ---

const status = (s: number, reason = ""): SendResult => ({ ok: false, status: s, reason });

for (const s of [429, 500, 503]) {
  Deno.test(`deliver: a ${s} is tried once more, after a wait`, async () => {
    const waits: number[] = [];
    let n = 0;
    const f = fakeDeps(() => (n++ === 0 ? status(s, "Later") : OK), {
      sleep: (ms) => (waits.push(ms), Promise.resolve()),
    });
    assert.deepEqual(await deliver([target()], "friend_night", nightAlert, f.deps), { ...EMPTY, devices: 1, sent: 1 });
    assert.equal(f.sent.length, 2);
    assert.deepEqual(f.sent[0], f.sent[1], "the same notification, with the same collapse id");
    assert.deepEqual(waits, [RETRY_DELAY_MS]);
  });
}

Deno.test("deliver: a second 503 is the end of it, and is counted once", async () => {
  const f = fakeDeps(() => status(503, "Shutdown"), { sleep: () => Promise.resolve() });
  assert.deepEqual(await deliver([target()], "friend_night", nightAlert, f.deps),
    { ...EMPTY, devices: 1, failed: { "503 Shutdown": 1 } });
  assert.equal(f.sent.length, 2);
});

Deno.test("deliver: only the devices turned away are tried again, in one round", async () => {
  const waits: number[] = [];
  const tries = new Map<string, number>();
  const tokens = Array.from({ length: 50 }, (_, i) => i.toString(16).padStart(64, "0"));
  const f = fakeDeps((req) => {
    const token = req.url.split("/").pop()!;
    tries.set(token, (tries.get(token) ?? 0) + 1);
    return parseInt(token, 16) % 10 === 0 && tries.get(token) === 1 ? status(429, "TooManyRequests") : OK;
  }, { sleep: (ms) => (waits.push(ms), Promise.resolve()) });
  const s = await deliver(tokens.map((token) => target({ token })), "friend_night", nightAlert, f.deps);
  assert.deepEqual(s, { ...EMPTY, devices: 50, sent: 50 });
  assert.equal(f.sent.length, 55, "45 got it the first time and hear nothing more");
  assert.equal(waits.length, 1, "one wait, not one per batch");
});

Deno.test("deliver: a sent push, a 4xx or a lost connection is never sent again", async () => {
  for (const r of [OK, status(400, "BadDeviceToken"), status(403, "Forbidden"), status(410, "Unregistered"), status(413)]) {
    const f = fakeDeps(() => r, { sleep: () => Promise.reject(new Error("waited")) });
    await deliver([target()], "friend_night", nightAlert, f.deps);
    assert.equal(f.sent.length, 1, `${r.status}`);
  }
  // It may have arrived.
  const f = fakeDeps(() => Promise.reject(new DOMException("t", "TimeoutError")), { sleep: () => Promise.reject(new Error("waited")) });
  await deliver([target()], "friend_night", nightAlert, f.deps);
  assert.equal(f.sent.length, 1);
});

Deno.test("deliver: a token that turns out dead on the retry is removed", async () => {
  let n = 0;
  const f = fakeDeps(() => (n++ === 0 ? status(500) : { ok: false, status: 410, reason: "Unregistered", diedAt: 7 }),
    { sleep: () => Promise.resolve() });
  const s = await deliver([target()], "friend_night", nightAlert, f.deps);
  assert.equal(s.removed, 1);
  assert.equal(f.removed.length, 1);
});

// --- Report alerts ---

const REPORT_ID = "77777777-8888-4999-8aaa-bbbbbbbbbbbb";
const reportInsert = { type: "INSERT", schema: "public", table: "reports", record: { id: REPORT_ID } };

Deno.test("parsePayload: a new report and the half-hourly look are the same question", () => {
  assert.deepEqual(parsePayload(reportInsert), { kind: "report" });
  assert.deepEqual(parsePayload({ type: "REPORTS" }), { kind: "report" });
});

Deno.test("handleRequest: a report goes to notifyReport, and its id isn't logged", async () => {
  const { h, calls } = handlers();
  assert.equal((await handleRequest(post(reportInsert), h)).status, 202);
  assert.equal((await handleRequest(post({ type: "REPORTS" }), h)).status, 202);
  await Promise.all(calls.background);
  assert.equal(calls.report, 2);
  assert.equal(calls.logs.length, 2);
  assert.ok(!calls.logs.join().includes(REPORT_ID));
  const locked = handlers();
  assert.equal((await handleRequest(post(reportInsert, "wrong"), locked.h)).status, 401);
  assert.equal(locked.calls.report, 0);
});

Deno.test("reportAlert: that one is waiting, and nothing about it", () => {
  // Even if the database ever sent more than it does.
  const t = target({ alert: "new" });
  assert.deepEqual(reportAlert(t), { title: "Lore", body: "A report is waiting." });
  assert.deepEqual(reportAlert({ ...t, alert: "reminder" }),
    { title: "Lore", body: "A report has been waiting for more than 20 hours." });
});

Deno.test("buildApnsRequest: a report alert carries no night, no person and replaces the last one", () => {
  const t = target({ actor: "", night_id: "", night_title: "", alert: "new", read_at: "2027-01-01T00:00:00Z" });
  const req = buildApnsRequest(t, "report_alert", reportAlert(t), "JWT", { bundleId: "com.example", nowSeconds: 1000 });
  assert.equal(req?.headers["apns-collapse-id"], "report-alert");
  assert.deepEqual(JSON.parse(req!.body),
    { aps: { alert: { title: "Lore", body: "A report is waiting." }, sound: "default" }, type: "report_alert" });
});

Deno.test("sendReportAlert: written down only once Apple took it for a phone", async () => {
  const marked: string[][] = [];
  const mark = (a: string, at: string) => {
    marked.push([a, at]);
    return Promise.resolve();
  };
  const at = "2027-01-01T00:00:00Z";
  const due = [target({ alert: "new", read_at: at }), target({ token: TOKEN_B, alert: "new", read_at: at })];
  await sendReportAlert([], () => Promise.resolve(EMPTY), mark);
  await sendReportAlert(due, () => Promise.resolve({ ...EMPTY, devices: 2, failed: { "503 ": 2 } }), mark);
  assert.deepEqual(marked, [], "nothing due, or nothing sent: the next look tries again");
  await sendReportAlert(due, () => Promise.resolve({ ...EMPTY, devices: 2, sent: 1, failed: { "410 ": 1 } }), mark);
  assert.deepEqual(marked, [["new", at]]);
});
