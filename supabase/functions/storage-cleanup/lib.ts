// storage-cleanup's logic, kept apart from the server so it can be tested offline (lib_test.ts).

import { secretMatches } from "../_shared/secret.ts";

/** One row of public.take_storage_cleanup. */
export type QueuedFile = { id: number; bucket_id: string; name: string };

export type CleanupDeps = {
  /** The next files to delete. Taking one puts its next try an hour or more away. */
  take: (limit: number) => Promise<QueuedFile[]>;
  /** Deletes through the Storage API. Throws when Storage refuses. */
  remove: (bucket: string, names: string[]) => Promise<void>;
  /** Crosses off the ones that are really gone; returns how many. */
  finish: (ids: number[]) => Promise<number>;
  logError?: (e: unknown) => void;
};

export const BATCH = 100;
/** Per run. The rest waits for the next hour. */
export const MAX_BATCHES = 10;
/** The only buckets it will touch, whatever the queue says. */
export const BUCKETS = ["night-photos", "night-cards"];

/** Works through the queue. A bucket Storage refuses is left queued, for a later run. */
export async function cleanUp(deps: CleanupDeps): Promise<{ taken: number; removed: number }> {
  const out = { taken: 0, removed: 0 };
  for (let i = 0; i < MAX_BATCHES; i++) {
    const files = await deps.take(BATCH);
    out.taken += files.length;
    for (const bucket of BUCKETS) {
      const mine = files.filter((f) => f.bucket_id === bucket);
      if (mine.length === 0) continue;
      try {
        await deps.remove(bucket, mine.map((f) => f.name));
        out.removed += await deps.finish(mine.map((f) => f.id));
      } catch (e) {
        (deps.logError ?? ((e) => console.error("storage-cleanup", e instanceof Error ? e.message : String(e))))(e);
      }
    }
    if (files.length < BATCH) break;
  }
  return out;
}

export type Handlers = CleanupDeps & {
  /** PUSH_WEBHOOK_SECRET, read per call so a newly set secret takes effect. */
  secret: () => string | undefined;
  /** Keeps work alive after the response (EdgeRuntime.waitUntil). */
  background: (work: Promise<unknown>) => void;
  log?: (line: string) => void;
};

export async function handleRequest(req: Request, h: Handlers): Promise<Response> {
  const json = (body: unknown, status: number) =>
    new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
  if (req.method !== "POST") return json({ error: "POST only" }, 405);
  // Fails closed: with no secret set, nobody gets in.
  if (!(await secretMatches(h.secret(), req.headers.get("x-push-secret")))) return json({ error: "Unauthorized" }, 401);
  // The database stops waiting after a few seconds, so answer now. Counts only in the log.
  h.background(
    cleanUp(h)
      .then((s) => (h.log ?? console.log)(JSON.stringify({ storage_cleanup: s })))
      .catch((e) => (h.logError ?? ((e) => console.error("storage-cleanup", e instanceof Error ? e.message : String(e))))(e)),
  );
  return json({ accepted: true }, 202);
}
