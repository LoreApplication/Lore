// Offline tests for the shared fetch time limit. No network, no secrets.
//
//   deno test --allow-read supabase/functions/_shared/

import { strict as assert } from "node:assert";
import { SUPABASE_TIMEOUT_MS, timeoutFetch } from "./timeout.ts";

/** A fetch that never answers, and ends only when its signal does. */
const stuck: typeof fetch = (_input, init) =>
  new Promise((_, reject) => {
    const signal = init!.signal!;
    if (signal.aborted) return reject(signal.reason);
    signal.addEventListener("abort", () => reject(signal.reason));
  });

const outOfTime = (e: unknown) =>
  (e as Error).name === "AbortError" && (e as Error).message === "No answer in 10 ms";
const named = (name: string) => (e: unknown) => (e as Error).name === name;
// AbortSignal.timeout's timer doesn't keep the test alive on its own; this does.
async function alive<T>(work: () => Promise<T>): Promise<T> {
  const timer = setInterval(() => {}, 1000);
  try {
    return await work();
  } finally {
    clearInterval(timer);
  }
}

Deno.test("timeoutFetch: a call that never answers ends, with the error supabase-js doesn't retry", () =>
  alive(() => assert.rejects(timeoutFetch(10, stuck)("https://db.test/"), outOfTime)));

Deno.test("timeoutFetch: the caller's own signal still ends the call", async () => {
  const mine = new AbortController();
  const call = timeoutFetch(60_000, stuck)("https://db.test/", { signal: mine.signal });
  mine.abort();
  await assert.rejects(call, named("AbortError"));
  const inRequest = new Request("https://db.test/", { signal: AbortSignal.abort() });
  await assert.rejects(timeoutFetch(60_000, stuck)(inRequest), named("AbortError"));
});

Deno.test("timeoutFetch: the time limit holds when the caller has a signal too", () =>
  alive(() =>
    assert.rejects(
      timeoutFetch(10, stuck)("https://db.test/", { signal: new AbortController().signal }),
      outOfTime,
    )
  ));

Deno.test("timeoutFetch: a normal call goes through unchanged", async () => {
  let seen: RequestInit | undefined;
  const base: typeof fetch = (_input, init) => {
    seen = init;
    return Promise.resolve(new Response("ok"));
  };
  const res = await timeoutFetch(60_000, base)("https://db.test/", { method: "POST", body: "{}", headers: { a: "b" } });
  assert.equal(await res.text(), "ok");
  assert.equal(seen?.method, "POST");
  assert.equal(seen?.body, "{}");
  assert.deepEqual(seen?.headers, { a: "b" });
});

Deno.test("every function's Supabase client uses it, and every other fetch has its own limit", async () => {
  for (const fn of ["push-notify", "clip-night", "deepvision-place-enrich", "apple-revoke"]) {
    const src = await Deno.readTextFile(new URL(`../${fn}/index.ts`, import.meta.url));
    assert.match(src, /global: \{ fetch: timeoutFetch\(\) \}/, fn);
    const fetches = src.match(/\bawait fetch\(/g)?.length ?? 0;
    assert.equal(src.match(/signal: AbortSignal\.timeout\(/g)?.length ?? 0, fetches, `${fn}: a fetch without a limit`);
  }
  assert.ok(SUPABASE_TIMEOUT_MS >= 5_000 && SUPABASE_TIMEOUT_MS <= 30_000);
});
