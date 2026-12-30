# The release board in #tasklist

Every change on the [Lore Releases board](https://github.com/orgs/LoreApplication/projects/1) posts one line in #tasklist: a card added, removed, archived or moved to another phase, a Version or other field changed, and board status updates. Dragging a card up or down its column says nothing.

GitHub calls the Edge Function `supabase/functions/board-to-slack`, which checks GitHub's signature, looks up the card's title and posts to Slack. No AI, nothing stored, and it doesn't touch Lore's database.

> #431: Follower and tag notifications moved from Building to **Testing** (iburntokens)

## Setup, once (Noah: it needs the organization's owner)

Never paste any of these in Slack or GitHub. Keep them in your password manager.

1. **Slack address.** [api.slack.com/apps](https://api.slack.com/apps) > Create New App > From scratch > name it `Lore board`, pick the Lore workspace > Incoming Webhooks > On > Add New Webhook > #tasklist. Copy the address.
2. **GitHub token**, so a line can say which card. [New fine-grained token](https://github.com/settings/personal-access-tokens/new): Resource owner LoreApplication; Repository access: only Lore, with Issues and Pull requests read-only; Organization permissions: Projects read-only. Without it lines say "A card". It expires on the date you pick: make a new one then.
3. **Webhook secret.** A long random password from your password manager.
4. **Supabase** > Edge Functions > Secrets: `BOARD_SLACK_WEBHOOK` (1), `BOARD_GITHUB_TOKEN` (2), `BOARD_WEBHOOK_SECRET` (3).
5. **GitHub** > [the organization's webhooks](https://github.com/organizations/LoreApplication/settings/hooks) > Add webhook. Payload URL `https://uuvmkntzriiwnrqbjdtg.supabase.co/functions/v1/board-to-slack`, content type `application/json`, the secret from 3. "Let me select individual events": turn off Pushes, turn on **Projects v2 items** and **Projects v2 status updates**.

Then move a card and look in #tasklist. If nothing comes, the webhook's Recent Deliveries says why: 401 the secrets don't match, 503 the Slack address is missing, 502 Slack refused it.

## Changing it

The wording is `boardLine` in `lib.ts`. Tests: `deno test supabase/functions/board-to-slack/`. Deploy: `supabase functions deploy board-to-slack --no-verify-jwt --project-ref uuvmkntzriiwnrqbjdtg` (GitHub has no Supabase session: the signature is the check). To stop it, turn the webhook off in GitHub.
