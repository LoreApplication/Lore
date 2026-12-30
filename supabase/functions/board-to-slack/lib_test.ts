import assert from "node:assert/strict";
import { boardLine, isFromGitHub, plain } from "./lib.ts";

const card = { title: "Follower and tag notifications", url: "https://github.com/LoreApplication/Lore/pull/431", number: 431 };
const link = "<https://github.com/LoreApplication/Lore/pull/431|#431: Follower and tag notifications>";
const edited = (field_name: string, from: unknown, to: unknown) => ({
  action: "edited", sender: { login: "iburntokens" }, changes: { field_value: { field_name, from, to } },
});

Deno.test("GitHub's own signature example, and nothing else", async () => {
  const secret = "It's a Secret to Everybody", body = "Hello, World!";
  const good = "sha256=757107ea0eb2509fc211221cce984b8a37570b6d7586c22c46f4379c8b043e17";
  assert(await isFromGitHub(secret, body, good));
  assert(!(await isFromGitHub(secret, body + " ", good)));
  assert(!await isFromGitHub("", body, good));
  for (const bad of [null, "", "sha256=", good.slice(0, -1), good.replace("sha256", "sha1")]) {
    assert(!await isFromGitHub(secret, body, bad));
  }
});

Deno.test("phases, other fields and cards", () => {
  const say = (p: unknown, c: typeof card | null = card) => boardLine("projects_v2_item", p, c);
  assert.deepEqual(say(edited("Status", { name: "Building" }, { name: "Testing" })), `${link} moved from Building to *Testing* (iburntokens)`);
  assert.deepEqual(say(edited("Status", null, { name: "Planned" })), `${link} moved to *Planned* (iburntokens)`);
  assert.deepEqual(say(edited("Version", { name: "1.1" }, { name: "1.2" })), `${link}: Version changed from 1.1 to *1.2* (iburntokens)`);
  assert.deepEqual(say(edited("Version", { name: "1.1" }, null)), `${link}: Version cleared, it was 1.1 (iburntokens)`);
  assert.deepEqual(say({ action: "created" }), `${link} was added to the board`);
  assert.deepEqual(say({ action: "deleted" }, null), "A card was removed from the board");
  // Dragging a card within its column, a value set to itself, and a draft's text say nothing.
  assert.deepEqual(say({ action: "reordered" }), null);
  assert.deepEqual(say(edited("Status", { name: "Testing" }, { name: "Testing" })), null);
  assert.deepEqual(say({ action: "edited", changes: { body: { from: "a", to: "b" } } }), null);
  assert.deepEqual(boardLine("push", { action: "created" }, card), null);
});

Deno.test("board status updates", () => {
  const p = { action: "created", projects_v2_status_update: { status: "ON_TRACK", body: "1.1 goes in\nSunday", target_date: "2027-01-06" } };
  assert.deepEqual(boardLine("projects_v2_status_update", p, null), "Board status: *on track* · 1.1 goes in Sunday · Target: 2027-01-06");
  assert.deepEqual(boardLine("projects_v2_status_update", { ...p, action: "deleted" }, null), null);
});

Deno.test("a title can't ping anyone or fake a link", () => {
  assert.deepEqual(plain("<!channel> & <https://x.y|hi>"), "&lt;!channel&gt; &amp; &lt;https://x.y|hi&gt;");
  const line = boardLine("projects_v2_item", { action: "created" }, { title: "<!here> a|b", url: "https://evil.example/x" })!;
  assert.deepEqual(line, "*&lt;!here&gt; a/b* was added to the board");
  assert(plain("x".repeat(900)).length <= 300);
});
