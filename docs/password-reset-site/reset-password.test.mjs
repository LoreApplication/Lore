// Checks reset-password.html: what each link shows. Run from the repo root, nothing to install, no network:
//   node --test docs/password-reset-site/reset-password.test.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import vm from "node:vm";

const PAGE = readFileSync(new URL("./reset-password.html", import.meta.url), "utf8");
const SCRIPT = PAGE.match(/<script>(.*?)<\/script>/s)[1];
const PARTS = ["ready", "bad", "email", "email-half", "email-bad"];

/** The one part of the page a link shows, and the Open Lore address for a reset. */
function open(search, hash = "") {
  const els = Object.fromEntries([...PARTS, "title", "open-app"].map((id) => [id, { hidden: true, textContent: "", href: "#" }]));
  vm.runInNewContext(SCRIPT, {
    window: { location: { search, hash } }, document: { getElementById: (id) => els[id], title: "" },
    URLSearchParams, encodeURIComponent,
  });
  return { shown: PARTS.filter((id) => !els[id].hidden), href: els["open-app"].href, title: els.title.textContent };
}

test("a password reset is as it was", () => {
  assert.deepEqual(open("?code=abc-1"), { shown: ["ready"], href: "lore://reset-password?code=abc-1", title: "" });
  assert.deepEqual(open("").shown, ["bad"]);
  assert.deepEqual(open("?code=%3Cscript%3E").shown, ["bad"]);
});

test("a new email's link never talks about passwords", () => {
  assert.deepEqual(open("?for=email&code=abc"), { shown: ["email"], href: "#", title: "Your Lore email" });
  assert.deepEqual(open("?for=email&error=access_denied&error_code=otp_expired").shown, ["email-bad"]);
  assert.deepEqual(open("?for=email", "#error_code=otp_expired").shown, ["email-bad"]);
  assert.deepEqual(open("?for=email&message=Confirmation+link+accepted").shown, ["email-half"]);
  assert.deepEqual(open("?for=email").shown, ["email-bad"]);
});

test("its buttons carry nothing but what the link was for", () => {
  assert.ok(PAGE.includes('href="lore://reset-password?for=email"'));
  assert.ok(PAGE.includes('href="lore://reset-password?for=email&amp;error=expired"'));
});
