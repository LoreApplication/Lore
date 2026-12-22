// The gate on the functions only the database calls (push-notify, storage-cleanup): the
// x-push-secret header against PUSH_WEBHOOK_SECRET.
//
// Tests (offline): deno test supabase/functions/

/** The shortest PUSH_WEBHOOK_SECRET accepted. Shorter (or unset) refuses every call. */
export const MIN_SECRET_LENGTH = 16;

/**
 * True when `given` is the webhook secret. Fails closed when the secret is
 * unset or too short. Both sides are hashed first, so the comparison takes
 * the same time whatever their lengths and wherever they first differ.
 */
export async function secretMatches(
  expected: string | undefined | null,
  given: string | undefined | null,
): Promise<boolean> {
  if (!expected || expected.length < MIN_SECRET_LENGTH) return false;
  const enc = new TextEncoder();
  const [x, y] = await Promise.all([
    crypto.subtle.digest("SHA-256", enc.encode(expected)),
    crypto.subtle.digest("SHA-256", enc.encode(given ?? "")),
  ]);
  const a = new Uint8Array(x);
  const b = new Uint8Array(y);
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a[i] ^ b[i];
  return diff === 0;
}
