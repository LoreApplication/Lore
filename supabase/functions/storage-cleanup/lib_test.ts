// Offline tests for storage-cleanup's logic. No network, no database, no secrets.
//
//   deno test supabase/functions/storage-cleanup/

import { strict as assert } from "node:assert";
import { BATCH, cleanUp, type CleanupDeps, handleRequest, MAX_BATCHES, type QueuedFile } from "./lib.ts";

const SECRET = "a-made-up-secret-for-tests";

function fake(queue: QueuedFile[], over: Partial<CleanupDeps> = {}) {
  const f = { removed: [] as string[], finished: [] as number[], errors: [] as string[], takes: 0 };
  const deps: CleanupDeps = {
    take: (n) => (f.takes++, Promise.resolve(queue.splice(0, n))),
    remove: (bucket, names) => (f.removed.push(...names.map((n) => `${bucket}/${n}`)), Promise.resolve()),
    finish: (ids) => (f.finished.push(...ids), Promise.resolve(ids.length)),
    logError: (e) => f.errors.push((e as Error).message),
    ...over,
  };
  return { f, deps };
}
const files = (n: number, bucket_id = "night-photos"): QueuedFile[] =>
  Array.from({ length: n }, (_, i) => ({ id: i + 1, bucket_id, name: `u/n/${i}.jpg` }));

Deno.test("cleanUp: deletes each bucket's files, then crosses them off", async () => {
  const { f, deps } = fake([...files(2), { id: 9, bucket_id: "night-cards", name: "u/n/c.jpg" }]);
  assert.deepEqual(await cleanUp(deps), { taken: 3, removed: 3 });
  assert.deepEqual(f.removed, ["night-photos/u/n/0.jpg", "night-photos/u/n/1.jpg", "night-cards/u/n/c.jpg"]);
  assert.deepEqual(f.finished, [1, 2, 9]);
});

Deno.test("cleanUp: an empty queue asks once and touches nothing", async () => {
  const { f, deps } = fake([]);
  assert.deepEqual(await cleanUp(deps), { taken: 0, removed: 0 });
  assert.equal(f.takes, 1);
  assert.deepEqual(f.removed, []);
});

Deno.test("cleanUp: works in batches, and stops at the limit for one run", async () => {
  const some = fake(files(BATCH + 5));
  assert.deepEqual(await cleanUp(some.deps), { taken: BATCH + 5, removed: BATCH + 5 });
  assert.equal(some.f.takes, 2);
  const many = fake(files(BATCH * (MAX_BATCHES + 3)));
  assert.equal((await cleanUp(many.deps)).taken, BATCH * MAX_BATCHES);
});

Deno.test("cleanUp: files Storage refuses stay queued, and the other bucket still goes", async () => {
  const { f, deps } = fake([...files(1), { id: 9, bucket_id: "night-cards", name: "u/n/c.jpg" }], {
    remove: (bucket) => bucket === "night-photos" ? Promise.reject(new Error("503")) : Promise.resolve(),
  });
  assert.deepEqual(await cleanUp(deps), { taken: 2, removed: 1 });
  assert.deepEqual(f.finished, [9]);
  assert.deepEqual(f.errors, ["503"]);
});

Deno.test("cleanUp: never touches another bucket", async () => {
  const { f, deps } = fake(files(1, "avatars"));
  assert.deepEqual(await cleanUp(deps), { taken: 1, removed: 0 });
  assert.deepEqual(f.removed, []);
  assert.deepEqual(f.finished, []);
});

Deno.test("handleRequest: only POST, only with the secret, and never with none set", async () => {
  const { f, deps } = fake(files(1));
  const call = (init: RequestInit, secret: string | undefined = SECRET) =>
    handleRequest(new Request("https://x.test", init), { ...deps, secret: () => secret, background: () => {}, log: () => {} });
  assert.equal((await call({ method: "GET" })).status, 405);
  assert.equal((await call({ method: "POST" })).status, 401);
  assert.equal((await call({ method: "POST", headers: { "x-push-secret": "wrong" } })).status, 401);
  assert.equal((await handleRequest(new Request("https://x.test", { method: "POST", headers: { "x-push-secret": "" } }),
    { ...deps, secret: () => undefined, background: () => {} })).status, 401);
  assert.equal(f.takes, 0);
});

Deno.test("handleRequest: answers 202 and works in the background", async () => {
  const { f, deps } = fake(files(2));
  const work: Promise<unknown>[] = [];
  const lines: string[] = [];
  const res = await handleRequest(new Request("https://x.test", { method: "POST", headers: { "x-push-secret": SECRET } }),
    { ...deps, secret: () => SECRET, background: (w) => work.push(w), log: (l) => lines.push(l) });
  assert.equal(res.status, 202);
  await Promise.all(work);
  assert.equal(f.finished.length, 2);
  assert.deepEqual(lines, ['{"storage_cleanup":{"taken":2,"removed":2}}'], "counts, no file names");
});
