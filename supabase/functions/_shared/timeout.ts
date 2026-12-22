// A fetch that gives up. supabase-js has no time limit of its own, so a slow database or Auth
// used to hold a function open until the platform stopped it.
//
// Used by every function's createClient ({ global: { fetch: timeoutFetch() } }). The Supabase CLI
// bundles this file with each function on `supabase functions deploy`.
//
// Tests (offline): deno test supabase/functions/_shared/

/** Far above a normal call. The app and the webhooks have stopped waiting long before. */
export const SUPABASE_TIMEOUT_MS = 10_000;

/**
 * `fetch` with a time limit on the whole exchange, reading the body included. A caller's own
 * signal still works; whichever comes first ends the call.
 *
 * Out of time, it rejects with an "AbortError", not fetch's own "TimeoutError": supabase-js tries
 * a read that timed out three more times, which would make the limit 47 seconds, and hands an
 * aborted one back at once as an ordinary `error`.
 */
export function timeoutFetch(ms = SUPABASE_TIMEOUT_MS, base: typeof fetch = fetch): typeof fetch {
  return async (input, init) => {
    const limit = AbortSignal.timeout(ms);
    const own = init?.signal ?? (input instanceof Request ? input.signal : null);
    try {
      return await base(input, { ...init, signal: own ? AbortSignal.any([own, limit]) : limit });
    } catch (e) {
      if (limit.aborted && e === limit.reason) throw new DOMException(`No answer in ${ms} ms`, "AbortError");
      throw e;
    }
  };
}
