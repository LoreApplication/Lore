// Offline tests for clip-night's logic. No network, no database, no secrets.
//
//   deno test supabase/functions/clip-night/

import { strict as assert } from "node:assert";
import {
  answer,
  clientKey,
  coverPath,
  isNightsFile,
  MAX_BODY_BYTES,
  MAX_PER_MINUTE,
  parseRequest,
  RateLimiter,
  readJson,
} from "./lib.ts";

const NIGHT = "0de00000-0000-4000-8000-000000000001";
const T = "0123456789abcdef0123456789abcdef";
const S = "fedcba9876543210fedcba9876543210";
const PROJECT = "https://uuvmkntzriiwnrqbjdtg.supabase.co";

Deno.test("a personal link needs only its token", () => {
  assert.deepEqual(parseRequest({ t: T.toUpperCase() + " " }), { night: null, share: null, claim: T });
});

Deno.test("a share needs its night", () => {
  assert.deepEqual(parseRequest({ night: NIGHT, s: S }), { night: NIGHT, share: S, claim: null });
  assert.equal(parseRequest({ s: S }), null);
});

Deno.test("no token, or junk, opens nothing", () => {
  assert.equal(parseRequest({ night: NIGHT }), null);
  assert.equal(parseRequest({ night: NIGHT, s: "nothex", t: 12 }), null);
  assert.equal(parseRequest(null), null);
  assert.equal(parseRequest("t=" + T), null);
  assert.deepEqual(parseRequest({ night: "1 or 1", t: T }), { night: null, share: null, claim: T });
});

Deno.test("cover paths: bare, public and signed links on this project only", () => {
  assert.equal(coverPath("u/n/a.jpg", PROJECT), "u/n/a.jpg");
  assert.equal(coverPath("night-photos/u/n/a.jpg", PROJECT), "u/n/a.jpg");
  assert.equal(coverPath(`${PROJECT}/storage/v1/object/public/night-photos/u/n/a%20b.jpg`, PROJECT), "u/n/a b.jpg");
  assert.equal(coverPath(`${PROJECT}/storage/v1/object/sign/night-photos/u/n/a.jpg?token=x`, PROJECT), "u/n/a.jpg");
  assert.equal(coverPath("https://evil.example/storage/v1/object/public/night-photos/u/n/a.jpg", PROJECT), null);
  assert.equal(coverPath(`${PROJECT}/storage/v1/object/public/avatars/u.jpg`, PROJECT), null);
  assert.equal(coverPath("u/../../secret", PROJECT), null);
  assert.equal(coverPath("", PROJECT), null);
  assert.equal(coverPath(null, PROJECT), null);
});

Deno.test("the answer swaps the path for a link", () => {
  assert.deepEqual(answer({ id: NIGHT, cover_path: "u/n/a.jpg" }, "https://x/signed"), {
    night: { id: NIGHT, cover_url: "https://x/signed" },
  });
  assert.deepEqual(answer(null, null), { night: null });
});

Deno.test("a link with a stray % has no cover, and doesn't throw", () => {
  assert.equal(coverPath(`${PROJECT}/storage/v1/object/public/night-photos/u/n/a%zz.jpg`, PROJECT), null);
});

Deno.test("only the night's own files are signed", () => {
  assert.equal(isNightsFile(`u/${NIGHT}/a.jpg`, NIGHT), true);
  assert.equal(isNightsFile(`U/${NIGHT.toUpperCase()}/stop/a.jpg`, NIGHT), true);
  assert.equal(isNightsFile("u/0de00000-0000-4000-8000-000000000002/a.jpg", NIGHT), false);
  assert.equal(isNightsFile(`${NIGHT}/a.jpg`, NIGHT), false);
  assert.equal(isNightsFile(`u/${NIGHT}/a.jpg`, undefined), false);
});

Deno.test("a body that isn't JSON, or is too big, reads as nothing", async () => {
  const post = (body?: string) => new Request("https://x.test", { method: "POST", body });
  assert.deepEqual(await readJson(post(`{"t":"${T}"}`)), { t: T });
  assert.equal(await readJson(post("{")), undefined);
  assert.equal(await readJson(post()), undefined);
  assert.equal(await readJson(post(JSON.stringify("x".repeat(MAX_BODY_BYTES)))), undefined);
  assert.equal(parseRequest(undefined), null);
});

Deno.test("clientKey: Cloudflare's header wins over one the caller can send", () => {
  const key = (h: Record<string, string>) => clientKey(new Headers(h));
  assert.equal(key({ "cf-connecting-ip": "203.0.113.7", "x-forwarded-for": "1.2.3.4" }), "203.0.113.7");
  assert.equal(key({ "x-forwarded-for": "203.0.113.8, 10.0.0.1" }), "203.0.113.8");
  assert.equal(key({}), null);
  assert.equal(key({ "x-forwarded-for": "9".repeat(500) }), null);
});

Deno.test("clientKey: an IPv6 caller is its /64, however it is written", () => {
  const key = (ip: string) => clientKey(new Headers({ "cf-connecting-ip": ip }));
  assert.equal(key("2001:db8:1:2:aaaa:bbbb:cccc:dddd"), "2001:db8:1:2::/64");
  assert.equal(key("2001:0DB8:0001:0002::1"), "2001:db8:1:2::/64");
  assert.equal(key("2001:db8::1"), "2001:db8:0:0::/64");
  assert.equal(key("::1"), "0:0:0:0::/64");
  assert.notEqual(key("2001:db8:1:3::1"), key("2001:db8:1:2::1"));
  assert.equal(key("::ffff:203.0.113.7"), "203.0.113.7");
});

Deno.test("RateLimiter: up to the limit, then a wait, then open again", () => {
  const r = new RateLimiter();
  for (let i = 0; i < MAX_PER_MINUTE; i++) assert.equal(r.take("a", 1000), 0);
  assert.equal(r.take("a", 1000), 60);
  assert.equal(r.take("a", 60_500), 1, "waiting doesn't start the minute over");
  assert.equal(r.take("b", 1000), 0, "someone else isn't held up");
  assert.equal(r.take("a", 61_000), 0);
});

Deno.test("RateLimiter: a caller with no address isn't limited", () => {
  const r = new RateLimiter(1);
  for (let i = 0; i < 5; i++) assert.equal(r.take(null, 0), 0);
});

Deno.test("RateLimiter: old callers are forgotten, and a flood can't grow it without end", () => {
  const r = new RateLimiter(1, 100);
  for (let i = 0; i < 1000; i++) r.take(`ip-${i}`, 0);
  assert.equal(r.size, 100);
  assert.ok(r.take("ip-999", 1) > 0, "the newest are still remembered");
  r.take("later", 60_000);
  assert.equal(r.size, 1);
});
