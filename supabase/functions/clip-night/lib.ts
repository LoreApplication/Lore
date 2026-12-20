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
    path = decodeURIComponent(m[1]);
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
