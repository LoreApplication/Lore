// clip-night's logic, kept apart from the server so it can be tested offline (lib_test.ts).

export const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const TOKEN = /^[0-9a-f]{32}$/;
export const BUCKET = "night-photos";
/** How long the cover's signed link lasts: long enough to draw the clip, short enough to be useless later. */
export const COVER_SECONDS = 600;

export type ClipRequest = { night: string | null; share: string | null; claim: string | null };

/** The night id and tokens from the clip's JSON body: `{"night": "<uuid>", "s": "<32 hex>", "t": "<32 hex>"}`.
 *  Anything malformed is dropped. Null when there's no token at all: nothing can open. */
export function parseRequest(body: unknown): ClipRequest | null {
  if (typeof body !== "object" || body === null) return null;
  const b = body as Record<string, unknown>;
  const str = (v: unknown) => (typeof v === "string" ? v.trim().toLowerCase() : "");
  const night = UUID.test(str(b.night)) ? str(b.night) : null;
  const share = TOKEN.test(str(b.s)) ? str(b.s) : null;
  const claim = TOKEN.test(str(b.t)) ? str(b.t) : null;
  if (!share && !claim) return null;
  if (share && !claim && !night) return null;
  return { night, share, claim };
}

/** The storage path inside night-photos for what night_photos.url holds: a bare path
 *  ("<owner>/<night>/<file>") or this project's public or signed link to it. Null for anything else. */
export function coverPath(stored: unknown, projectUrl: string): string | null {
  if (typeof stored !== "string" || stored.trim() === "") return null;
  let path = stored.trim();
  if (path.includes("://")) {
    let url: URL;
    try {
      url = new URL(path);
    } catch {
      return null;
    }
    const project = new URL(projectUrl);
    if (url.host !== project.host) return null;
    const m = url.pathname.match(/^\/storage\/v1\/object\/(?:public|sign|authenticated)\/night-photos\/(.+)$/);
    if (!m) return null;
    try {
      path = decodeURIComponent(m[1]);
    } catch {
      return null; // a stray "%"
    }
  }
  path = path.replace(/^\/+/, "");
  if (path.startsWith(BUCKET + "/")) path = path.slice(BUCKET.length + 1);
  if (path === "" || path.split("/").some((p) => p === "" || p === "." || p === "..")) return null;
  return path;
}

/** The answer the clip reads (`ClipNight.decodeAnswer`): the night with `cover_url` in place of
 *  `cover_path`, or `{"night": null}`. */
export function answer(night: Record<string, unknown> | null, coverUrl: string | null): { night: Record<string, unknown> | null } {
  if (!night) return { night: null };
  const { cover_path: _drop, ...rest } = night;
  return { night: { ...rest, cover_url: coverUrl } };
}

/** Whether a cover path ("<owner>/<night>/<file>") is one of this night's own files. The caller signs
 *  with the service role, which skips every Storage rule, so a row that names another night's file
 *  (one written before the database checked) must not be signed. */
export function isNightsFile(path: string, nightId: unknown): boolean {
  const parts = path.split("/");
  return typeof nightId === "string" && nightId !== "" && parts.length >= 3 &&
    parts[1].toLowerCase() === nightId.toLowerCase();
}

/** The most a request body may be. The app's is a few hundred bytes. */
export const MAX_BODY_BYTES = 4096;

/** The body as JSON, or undefined when it isn't JSON or is over `max` bytes. Stops reading there,
 *  whatever content-length says. */
export async function readJson(req: Request, max = MAX_BODY_BYTES): Promise<unknown> {
  if (!req.body) return undefined;
  const reader = req.body.getReader();
  const decoder = new TextDecoder();
  let size = 0;
  let text = "";
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.byteLength;
      if (size > max) {
        await reader.cancel().catch(() => undefined);
        return undefined;
      }
      text += decoder.decode(value, { stream: true });
    }
    return JSON.parse(text + decoder.decode());
  } catch {
    return undefined;
  }
}

// --- One caller at a time ---

/** Requests one address may make a minute. Opening a link is one; a bar's wifi is one address. */
export const MAX_PER_MINUTE = 60;
const WINDOW_MS = 60_000;
/** Addresses remembered at once, so a flood of made-up ones can't fill the memory. */
export const MAX_CALLERS = 10_000;

/** Whose request this is, or null when nothing says. Cloudflare, in front of Supabase, writes
 *  cf-connecting-ip itself; x-forwarded-for can be sent by the caller, so it is the last resort.
 *  An IPv6 caller is its /64, the block one connection is given. */
export function clientKey(headers: Headers): string | null {
  const ip = (headers.get("cf-connecting-ip") ?? headers.get("x-real-ip") ??
    headers.get("x-forwarded-for")?.split(",")[0] ?? "").trim().toLowerCase();
  if (ip === "" || ip.length > 45) return null;
  if (!ip.includes(":")) return ip;
  const v4 = ip.match(/^::ffff:([0-9.]+)$/);
  if (v4) return v4[1];
  const [head, tail] = ip.split("::");
  const parts = head === "" ? [] : head.split(":");
  if (tail !== undefined) {
    const end = tail === "" ? 0 : tail.split(":").length;
    while (parts.length < 8 - end) parts.push("0");
  }
  return parts.slice(0, 4).map((p) => p.replace(/^0+(?=.)/, "")).join(":") + "::/64";
}

/**
 * At most `max` requests a minute per caller. Counted in this copy of the function's memory: no
 * address is stored or logged. Supabase may run several copies, each with its own count, so this
 * slows a script down rather than being an exact limit.
 */
export class RateLimiter {
  #callers = new Map<string, { start: number; count: number }>();
  constructor(private max = MAX_PER_MINUTE, private maxCallers = MAX_CALLERS) {}

  /** 0 to go ahead, else how many seconds to wait. A caller nobody can name isn't limited: one
   *  shared count would let a single script lock everyone out. */
  take(key: string | null, now: number): number {
    if (key === null) return 0;
    const seen = this.#callers.get(key);
    if (seen && now - seen.start < WINDOW_MS) {
      seen.count += 1;
      return seen.count <= this.max ? 0 : Math.max(1, Math.ceil((seen.start + WINDOW_MS - now) / 1000));
    }
    // Put back at the end, so the map stays in order of start and the oldest go first.
    this.#callers.delete(key);
    for (const [k, v] of this.#callers) {
      if (now - v.start < WINDOW_MS && this.#callers.size < this.maxCallers) break;
      this.#callers.delete(k);
    }
    this.#callers.set(key, { start: now, count: 1 });
    return 0;
  }

  get size(): number {
    return this.#callers.size;
  }
}
