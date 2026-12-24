// Offline tests for apple-revoke's logic. No network, no secrets: the key is made on the spot.
//
//   deno test supabase/functions/apple-revoke/

import { strict as assert } from "node:assert";
import { base64url } from "../push-notify/lib.ts";
import { APPLE, type AppleReply, CLIENT_ID, clientSecret, type Deps, handleRequest, parseCode, subject } from "./lib.ts";

const ME = "001234.abcdef.5678";
const NOW = 1_700_000_000_000;
const idToken = (sub: string) => `${base64url("{}")}.${base64url(JSON.stringify({ sub }))}.sig`;

const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
const der = new Uint8Array(await crypto.subtle.exportKey("pkcs8", pair.privateKey));
const pem = `-----BEGIN PRIVATE KEY-----\n${btoa(String.fromCharCode(...der))}\n-----END PRIVATE KEY-----\n`;

const claims = (jwt: string, part: number) =>
  JSON.parse(atob(jwt.split(".")[part].replace(/-/g, "+").replace(/_/g, "/")));

/** Runs one request against a made-up Apple, and keeps what was sent and logged. */
async function run(over: Partial<Deps> = {}, replies: AppleReply[] = [
  { status: 200, body: { refresh_token: "r-token", access_token: "a-token", id_token: idToken(ME) } },
  { status: 200, body: {} },
], body: unknown = { code: "c0de" }) {
  const sent: { url: string; form: URLSearchParams }[] = [];
  const logs: string[] = [];
  const res = await handleRequest(
    new Request("https://f.test/apple-revoke", { method: "POST", body: JSON.stringify(body) }),
    {
      caller: () => Promise.resolve({ appleId: ME }),
      keys: () => ({ keyId: "KEYID12345", teamId: "TEAMID1234", pem }),
      post: (url, form) => {
        sent.push({ url, form });
        return Promise.resolve(replies[sent.length - 1]);
      },
      now: () => NOW,
      log: (m) => logs.push(m),
      ...over,
    },
  );
  return { status: res.status, body: await res.json(), sent, logs };
}

Deno.test("the code is swapped for a token, and the refresh token is revoked", async () => {
  const r = await run();
  assert.equal(r.status, 200);
  assert.deepEqual(r.body, { revoked: true });
  assert.deepEqual(r.sent.map((s) => s.url), [`${APPLE}/auth/token`, `${APPLE}/auth/revoke`]);
  const [swap, revoke] = r.sent.map((s) => s.form);
  assert.equal(swap.get("grant_type"), "authorization_code");
  assert.equal(swap.get("code"), "c0de");
  assert.equal(swap.get("redirect_uri"), null);
  assert.equal(revoke.get("token"), "r-token");
  assert.equal(revoke.get("token_type_hint"), "refresh_token");
  for (const f of [swap, revoke]) assert.equal(f.get("client_id"), "com.noahbutler.LoreApp");
});

Deno.test("the client is the app's, whatever the request says", async () => {
  const r = await run({}, undefined, { code: "c0de", client_id: "com.noahbutler.LoreApp.Clip" });
  assert.equal(r.sent[0].form.get("client_id"), CLIENT_ID);
});

Deno.test("with no refresh token, the access token is revoked", async () => {
  const r = await run({}, [
    { status: 200, body: { access_token: "a-token", id_token: idToken(ME) } },
    { status: 200, body: {} },
  ]);
  assert.equal(r.status, 200);
  assert.equal(r.sent[1].form.get("token"), "a-token");
  assert.equal(r.sent[1].form.get("token_type_hint"), "access_token");
});

Deno.test("client secret: ES256, the claims Apple asks for, and it verifies", async () => {
  const jwt = await clientSecret("KEYID12345", "TEAMID1234", pem, NOW / 1000);
  assert.deepEqual(claims(jwt, 0), { alg: "ES256", kid: "KEYID12345" });
  assert.deepEqual(claims(jwt, 1), {
    iss: "TEAMID1234",
    iat: NOW / 1000,
    exp: NOW / 1000 + 300,
    aud: "https://appleid.apple.com",
    sub: "com.noahbutler.LoreApp",
  });
  const [h, p, s] = jwt.split(".");
  const sig = Uint8Array.from(atob(s.replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0));
  assert.equal(
    await crypto.subtle.verify(
      { name: "ECDSA", hash: "SHA-256" },
      pair.publicKey,
      sig,
      new TextEncoder().encode(`${h}.${p}`),
    ),
    true,
  );
});

Deno.test("nobody signed in, or an account without Apple: Apple isn't called", async () => {
  const out = await run({ caller: () => Promise.resolve(null) });
  assert.deepEqual([out.status, out.sent.length], [401, 0]);
  const email = await run({ caller: () => Promise.resolve({ appleId: null }) });
  assert.deepEqual([email.status, email.sent.length], [409, 0]);
});

Deno.test("another person's Apple Account is never revoked", async () => {
  for (const id_token of [idToken("someone.else"), undefined, "junk"]) {
    const r = await run({}, [{ status: 200, body: { refresh_token: "r-token", id_token } }]);
    assert.deepEqual([r.status, r.sent.length], [409, 1]);
  }
});

Deno.test("a missing secret says so without calling Apple", async () => {
  for (const missing of ["keyId", "teamId", "pem"]) {
    const keys = { keyId: "KEYID12345", teamId: "TEAMID1234", pem, [missing]: undefined };
    const r = await run({ keys: () => keys });
    assert.deepEqual([r.status, r.sent.length], [503, 0], missing);
  }
});

Deno.test("Apple saying no, not answering, or a bad key is never a success", async () => {
  const ok = { status: 200, body: { refresh_token: "r-token", id_token: idToken(ME) } };
  assert.equal((await run({}, [{ status: 400, body: { error: "invalid_grant" } }])).status, 502);
  assert.equal((await run({}, [ok, { status: 400, body: { error: "invalid_client" } }])).status, 502);
  assert.equal((await run({}, [{ status: 200, body: { id_token: idToken(ME) } }])).status, 502);
  assert.equal((await run({ post: () => Promise.reject(new DOMException("late", "TimeoutError")) })).status, 502);
  assert.equal((await run({ keys: () => ({ keyId: "K", teamId: "T", pem: "not a key" }) })).status, 502);
});

Deno.test("the code, the tokens and the key never reach the logs or the answer", async () => {
  const ok = { status: 200, body: { refresh_token: "r-token", id_token: idToken(ME) } };
  const runs = [
    await run(),
    await run({}, [{ status: 400, body: { error: "invalid_grant", error_description: "c0de was used" } }]),
    await run({}, [ok, { status: 400, body: { error: "invalid_client", token: "r-token" } }]),
    await run({ post: () => Promise.reject(new Error("c0de r-token")) }),
  ];
  for (const r of runs) {
    const said = JSON.stringify([r.body, r.logs]);
    for (const secret of ["c0de", "r-token", "PRIVATE KEY", ME]) assert.ok(!said.includes(secret), said);
  }
});

Deno.test("codes: text only, trimmed, not endless", () => {
  assert.equal(parseCode({ code: " c.0.x " }), "c.0.x");
  for (const bad of [null, "c", {}, { code: "" }, { code: " " }, { code: 3 }, { code: "x".repeat(2_001) }]) {
    assert.equal(parseCode(bad), null);
  }
});

Deno.test("subject reads base64url, and junk is nobody", () => {
  assert.equal(subject(idToken(ME)), ME);
  for (const bad of [null, "", "a.b.c", idToken("")]) assert.equal(subject(bad), null);
});

Deno.test("only POST", async () => {
  const res = await handleRequest(new Request("https://f.test/"), {} as Deps);
  assert.equal(res.status, 405);
});
