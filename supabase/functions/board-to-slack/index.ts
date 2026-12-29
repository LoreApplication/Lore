// The Lore Releases board (GitHub Projects) to #tasklist. GitHub calls this for every change on the
// board; it checks GitHub's signature, looks up the card's title and posts one line to Slack.
// Setup and secrets: docs/board-to-slack.md. Deploy with --no-verify-jwt: GitHub has no Supabase
// session, so the signature is the check. It reads and writes nothing in Lore's database.
import { boardLine, type Card, isFromGitHub } from "./lib.ts";

const LIMIT = 1_000_000;

async function lookUp(id: string | undefined, token: string | undefined): Promise<Card | null> {
  if (!id || !token) return null;
  const query = `query($id: ID!) { node(id: $id) {
    ... on Issue { title url number } ... on PullRequest { title url number } ... on DraftIssue { title } } }`;
  try {
    const res = await fetch("https://api.github.com/graphql", {
      method: "POST",
      headers: { authorization: `Bearer ${token}`, "content-type": "application/json", "user-agent": "lore-board-to-slack" },
      body: JSON.stringify({ query, variables: { id } }),
      signal: AbortSignal.timeout(4000),
    });
    const node = (await res.json())?.data?.node;
    return node?.title ? node : null;
  } catch {
    return null; // The line still goes out, without the title.
  }
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("Not found", { status: 404 });
  const secret = Deno.env.get("BOARD_WEBHOOK_SECRET") ?? "";
  const slack = Deno.env.get("BOARD_SLACK_WEBHOOK") ?? "";
  if (Number(req.headers.get("content-length") ?? 0) > LIMIT) return new Response("Too large", { status: 413 });
  const body = await req.text();
  if (body.length > LIMIT) return new Response("Too large", { status: 413 });
  if (!(await isFromGitHub(secret, body, req.headers.get("x-hub-signature-256")))) {
    return new Response("Not allowed", { status: 401 });
  }
  const event = req.headers.get("x-github-event") ?? "";
  if (event === "ping") return new Response("ok");
  if (!slack.startsWith("https://hooks.slack.com/")) return new Response("Slack isn't set up", { status: 503 });

  let payload;
  try {
    payload = JSON.parse(body);
  } catch {
    return new Response("Not JSON", { status: 400 });
  }
  // Nothing to say about it: don't look anything up either.
  if (!boardLine(event, payload, null)) return new Response("nothing to post");
  const card = await lookUp(payload.projects_v2_item?.content_node_id, Deno.env.get("BOARD_GITHUB_TOKEN"));
  const sent = await fetch(slack, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ text: boardLine(event, payload, card), unfurl_links: false, unfurl_media: false }),
    signal: AbortSignal.timeout(5000),
  }).catch(() => null);
  // GitHub shows a failed delivery, with a Redeliver button. Never the webhook's address.
  return sent?.ok ? new Response("posted") : new Response("Slack didn't take it", { status: 502 });
});
