// What the Lore Releases board (GitHub Projects) says in #tasklist. Pure: index.ts does the network.
// No AI and nothing stored. Setup: docs/board-to-slack.md.

// deno-lint-ignore no-explicit-any
type Json = any;

export interface Card {
  title: string;
  url?: string;
  number?: number;
}

/** True when GitHub signed this body with our secret (X-Hub-Signature-256). */
export async function isFromGitHub(secret: string, body: string, header: string | null): Promise<boolean> {
  const match = /^sha256=([0-9a-f]{64})$/i.exec(header ?? "");
  if (!secret || !match) return false;
  const text = new TextEncoder();
  const key = await crypto.subtle.importKey("raw", text.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["verify"]);
  const given = Uint8Array.from(match[1].match(/../g)!.map((h) => parseInt(h, 16)));
  // `verify` compares in constant time.
  return await crypto.subtle.verify("HMAC", key, given, text.encode(body));
}

/** Slack reads these three as markup: without this a card's title could mention the whole channel. */
export function plain(text: unknown, max = 300): string {
  const line = String(text ?? "").replace(/\s+/g, " ").trim();
  const cut = line.length > max ? line.slice(0, max - 1).trimEnd() + "…" : line;
  return cut.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;");
}

function named(card: Card | null): string {
  if (!card?.title) return "A card";
  const label = plain((card.number ? `#${card.number}: ` : "") + card.title, 160).replaceAll("|", "/");
  return card.url?.startsWith("https://github.com/") ? `<${encodeURI(card.url)}|${label}>` : `*${label}*`;
}

/** A field's value as the board shows it: an option's or iteration's name, a date, text or a number. */
function shown(value: Json): string {
  if (value === null || value === undefined || value === "") return "";
  if (typeof value === "object") return plain(value.name ?? value.title ?? "");
  return plain(value).replace(/^(\d{4}-\d\d-\d\d)T.*/, "$1");
}

/** The line to post, or null for what isn't a change worth one (a card dragged up or down its column). */
export function boardLine(event: string, payload: Json, card: Card | null): string | null {
  const who = plain(payload?.sender?.login);
  const by = who ? ` (${who})` : "";
  if (event === "projects_v2_status_update") {
    if (payload.action === "deleted") return null;
    const update = payload.projects_v2_status_update ?? {};
    const status = plain(String(update.status ?? "").toLowerCase().replaceAll("_", " "));
    const parts = [status && `*${status}*`, plain(update.body, 600), update.target_date && `Target: ${plain(update.target_date)}`];
    const text = parts.filter(Boolean).join(" · ");
    return text ? `Board status${payload.action === "edited" ? " changed" : ""}: ${text}${by}` : null;
  }
  if (event !== "projects_v2_item") return null;
  switch (payload?.action) {
    case "created": return `${named(card)} was added to the board${by}`;
    case "deleted": return `${named(card)} was removed from the board${by}`;
    case "archived": return `${named(card)} was archived${by}`;
    case "restored": return `${named(card)} is back on the board${by}`;
    case "converted": return `${named(card)} became an issue${by}`;
    case "edited": break;
    default: return null;
  }
  const change = payload.changes?.field_value;
  if (!change) return null;
  const field = plain(change.field_name || "A field");
  const from = shown(change.from), to = shown(change.to);
  if (from === to) return null;
  // Phases are the board's Status field.
  const isPhase = ["status", "phase"].includes(field.toLowerCase());
  if (isPhase) {
    return to ? `${named(card)} moved ${from ? `from ${from} ` : ""}to *${to}*${by}` : `${named(card)} has no phase now, it was in ${from}${by}`;
  }
  return to ? `${named(card)}: ${field} ${from ? `changed from ${from} to` : "set to"} *${to}*${by}` : `${named(card)}: ${field} cleared, it was ${from}${by}`;
}
