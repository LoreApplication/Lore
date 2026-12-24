// apple-revoke's logic, kept free of I/O so lib_test.ts can run it offline.
// index.ts wires it to Deno.serve, Supabase Auth and Apple.
//
// Nothing here reads the environment or the network: the caller, the secrets, the clock and the
// calls to Apple are passed in. The code, Apple's tokens and the key are never logged or returned.

import { base64url, pemToDer } from "../push-notify/lib.ts";

/**
 * The client Apple made the code for. A code belongs to the bundle that showed Apple's sheet, and
 * only the full app can delete an account, so it is always the app's id, also for an account made in
 * the App Clip (com.noahbutler.LoreApp.Clip). Never taken from the request.
 */
export const CLIENT_ID = "com.noahbutler.LoreApp";

export const APPLE = "https://appleid.apple.com";
/** The client secret is used at once, for two calls. */
export const SECRET_SECONDS = 300;
const MAX_CODE_LENGTH = 2_000;

export type Caller = {
  /** Apple's id for the person, from the account's Apple identity. Null: they don't sign in with Apple. */
  appleId: string | null;
};
export type Keys = { keyId?: string; teamId?: string; pem?: string };
export type AppleReply = { status: number; body: Record<string, unknown> };
export type Deps = {
  /** The signed-in account, or null when the JWT isn't good. */
  caller: (req: Request) => Promise<Caller | null>;
  keys: () => Keys;
  /** POSTs a form to Apple. */
  post: (url: string, form: URLSearchParams) => Promise<AppleReply>;
  now: () => number;
  log: (message: string) => void;
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store" },
  });

export function parseCode(body: unknown): string | null {
  const code = (body as { code?: unknown } | null)?.code;
  if (typeof code !== "string") return null;
  const trimmed = code.trim();
  return trimmed !== "" && trimmed.length <= MAX_CODE_LENGTH ? trimmed : null;
}

/** The ES256 JWT Apple calls the client secret. */
export async function clientSecret(keyId: string, teamId: string, pem: string, nowSeconds: number): Promise<string> {
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToDer(pem),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const claims = { iss: teamId, iat: nowSeconds, exp: nowSeconds + SECRET_SECONDS, aud: APPLE, sub: CLIENT_ID };
  const unsigned = `${base64url(JSON.stringify({ alg: "ES256", kid: keyId }))}.${base64url(JSON.stringify(claims))}`;
  const signature = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    new TextEncoder().encode(unsigned),
  );
  return `${unsigned}.${base64url(new Uint8Array(signature))}`;
}

/** Whose identity token this is. Not verified: it comes straight from Apple, over TLS. */
export function subject(idToken: unknown): string | null {
  if (typeof idToken !== "string") return null;
  try {
    const part = idToken.split(".")[1].replace(/-/g, "+").replace(/_/g, "/");
    const sub = JSON.parse(atob(part)).sub;
    return typeof sub === "string" && sub !== "" ? sub : null;
  } catch {
    return null;
  }
}

/** Apple's error word ("invalid_grant") and the status. Never the rest of the reply. */
const reason = (r: AppleReply) =>
  `${r.status} ${typeof r.body.error === "string" ? r.body.error.slice(0, 40) : "no reason"}`;

/**
 * 200 {"revoked": true}, or an error the app reads as "not revoked". The app deletes the account
 * either way, once the person says so: a failure here never keeps anyone from deleting.
 */
export async function handleRequest(req: Request, deps: Deps): Promise<Response> {
  if (req.method !== "POST") return json({ error: "POST only" }, 405);
  const caller = await deps.caller(req);
  if (!caller) return json({ error: "Not signed in" }, 401);
  if (!caller.appleId) return json({ error: "Not an Apple account" }, 409);
  const code = parseCode(await req.json().catch(() => null));
  if (!code) return json({ error: "No code" }, 400);

  const { keyId, teamId, pem } = deps.keys();
  if (!keyId || !teamId || !pem) {
    deps.log("apple-revoke: a secret is missing");
    return json({ error: "Not set up" }, 503);
  }

  try {
    const secret = await clientSecret(keyId, teamId, pem, Math.floor(deps.now() / 1000));
    const client = { client_id: CLIENT_ID, client_secret: secret };
    const tokens = await deps.post(
      `${APPLE}/auth/token`,
      new URLSearchParams({ ...client, code, grant_type: "authorization_code" }),
    );
    if (tokens.status !== 200) {
      deps.log(`apple-revoke: token ${reason(tokens)}`);
      return json({ error: "Apple refused the code" }, 502);
    }
    // The phone can be on another Apple Account than the one Lore knows. Not theirs to revoke here.
    if (subject(tokens.body.id_token) !== caller.appleId) return json({ error: "Another Apple Account" }, 409);

    const refresh = tokens.body.refresh_token;
    const token = refresh ?? tokens.body.access_token;
    if (typeof token !== "string") {
      deps.log("apple-revoke: Apple sent no token");
      return json({ error: "Apple sent no token" }, 502);
    }
    const revoked = await deps.post(
      `${APPLE}/auth/revoke`,
      new URLSearchParams({ ...client, token, token_type_hint: refresh ? "refresh_token" : "access_token" }),
    );
    if (revoked.status !== 200) {
      deps.log(`apple-revoke: revoke ${reason(revoked)}`);
      return json({ error: "Apple refused" }, 502);
    }
    return json({ revoked: true });
  } catch (e) {
    // A key that can't be read, or no answer from Apple. The name only: a message could carry more.
    deps.log(`apple-revoke: ${e instanceof Error ? e.name : "failed"}`);
    return json({ error: "Unavailable" }, 502);
  }
}
