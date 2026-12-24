// apple-revoke: takes Lore off someone's Apple Account just before they delete their Lore account
// (App Review guideline 5.1.1(v); docs/delete-account.md, "Accounts that use Sign in with Apple").
//
// NOT DEPLOYED. Before the first build with Sign in with Apple goes to review:
//   1. set the three secrets below (Edge Functions → Secrets)
//   2. deploy it, with JWT verification on (the default): supabase functions deploy apple-revoke
// Until then every call fails, and the app says how to take Lore off by hand and still deletes.
//
// POST {"code": "<authorization code>"}, as the signed-in person
//   200 {"revoked": true}
//   400 no code   401 not signed in   409 not an Apple account, or another one
//   502 Apple said no or didn't answer   503 a secret is missing
//
// The code comes from Apple's sheet, shown at that moment. It works once, for five minutes. It is
// swapped for a token here, the token is revoked, and nothing is stored.
//
// Secrets it reads (never logged, never sent back):
//   APPLE_SIGNIN_KEY_ID       the Sign in with Apple key's ID
//   APPLE_SIGNIN_TEAM_ID      the team's ID
//   APPLE_SIGNIN_PRIVATE_KEY  the .p8 file's text
// SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided by Supabase.
//
// Tests (offline, no secrets): deno test supabase/functions/apple-revoke/

import { createClient } from "npm:@supabase/supabase-js@2";
import { timeoutFetch } from "../_shared/timeout.ts";
import { handleRequest } from "./lib.ts";

/** Two calls to Apple have to fit in the 25 seconds the app waits. */
const APPLE_TIMEOUT_MS = 8_000;

const supabase = createClient(
  Deno.env.get("SUPABASE_URL") ?? "",
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
  { auth: { persistSession: false, autoRefreshToken: false }, global: { fetch: timeoutFetch() } },
);

Deno.serve((req) =>
  handleRequest(req, {
    caller: async (request) => {
      const token = /^Bearer\s+(.+)$/i.exec(request.headers.get("authorization") ?? "")?.[1]?.trim();
      if (!token) return null;
      // Supabase Auth checks the signature and that the session is still good.
      const { data, error } = await supabase.auth.getUser(token);
      if (error || !data.user) return null;
      const apple = data.user.identities?.find((i) => i.provider === "apple");
      const sub = apple?.identity_data?.sub;
      return { appleId: typeof sub === "string" ? sub : null };
    },
    keys: () => ({
      keyId: Deno.env.get("APPLE_SIGNIN_KEY_ID"),
      teamId: Deno.env.get("APPLE_SIGNIN_TEAM_ID"),
      pem: Deno.env.get("APPLE_SIGNIN_PRIVATE_KEY"),
    }),
    post: async (url, form) => {
      const res = await fetch(url, { method: "POST", body: form, signal: AbortSignal.timeout(APPLE_TIMEOUT_MS) });
      // Revoke answers 200 with no body.
      return { status: res.status, body: await res.json().catch(() => ({})) };
    },
    now: () => Date.now(),
    log: (message) => console.error(message),
  })
);
