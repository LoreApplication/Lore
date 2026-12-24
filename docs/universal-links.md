# Universal Links and deferred invite links

## What opens the app

The site file `https://loreapplication.github.io/.well-known/apple-app-site-association` (a copy is in `docs/password-reset-site/apple-app-site-association`) sends two kinds of address to Lore, once the app has the entitlement `applinks:loreapplication.github.io` (already in `LoreApp/LoreApp.entitlements`, from #173):

| Address | What the app does |
| --- | --- |
| `/Lore/reset-password.html?code=…` | Password reset (`PasswordResetLink`, docs/password-reset.md) |
| `/Lore/invite.html?code=CODE&t=TOKEN` | Keeps the friend's optional invite code (to credit and follow them at sign-up) and the claim token for the night they were added to (`PendingClaimStore`) |
| `/Lore/invite.html?night=ID` (with or without `code`) | Opens the night (`NightLink`) |
| `/Lore/plan.html?t=TOKEN` (also `lore://plan?t=TOKEN`) | Joins the plan a friend sent (`PlanLink`), once signed in. **Not live yet:** the site file (docs/password-reset-site, which has the `/Lore/plan*` component) and the page have to be published |

The component `/Lore/invite*` also covers `/Lore/invite` and `/Lore/invite/`, which Pages serves as the same page.

`LoreApp` sends both `onContinueUserActivity(NSUserActivityTypeBrowsingWeb)` and `onOpenURL` to `openIncoming` (`IncomingLinks`), which drops the same link arriving twice (a reset code works once) and ignores web addresses that aren't the reset page, a plan link (`PlanLink.parse`, LoreCore), a Maps place or the invite page (`InviteLink.parse`, LoreCore). Everything after that is the invite flow that `lore://invite/CODE?t=TOKEN` already used.

## When they don't have Lore yet (deferred invite)

A Universal Link opens the web page when Lore isn't installed. The invite page's **Copy invite and get Lore** button (gh-pages, `invite.html`) copies the invite address (`…/invite.html?code=CODE&t=TOKEN`, no night details) and opens the App Store.

On the first launch after installing, signed out, Lore checks the pasteboard once (`IncomingLinks.deferredInvite`, `DeferredInvite` in LoreCore):

1. `UIPasteboard.detectPatterns(.probableWebURL)` first. That shows no paste prompt. Nothing that isn't a web address is ever read.
2. Only then is the text read (iOS asks "Allow Paste"), and only Lore's own invite page with a code counts (`InviteLink.parse(pasted:)`).
3. The invite is kept for a week (so closing Lore before signing up doesn't lose it) and cleared at sign-up or log-in. The check never runs again on that install, and never for someone already signed in (an update).

Simulator tests, UI tests and screenshot runs never look at the pasteboard.

Sign-up is open and has no manual **Invite code** box; opening the invite link or using the deferred pasteboard flow is how a friend's invite code and claim token are carried into sign-up.

## Not done: a server-side claim

A short-lived server record (for example, keyed by a one-time nonce the page makes) would avoid the paste prompt, but needs a new table or function, so a live database migration. Left as a follow-up.

## Testing on a phone

See "Testing on a phone" in docs/password-reset.md: Universal Links need a signed build on a device, and Apple caches the site file. For the deferred invite: delete Lore, open an invite link in Safari, tap **Copy invite and get Lore**, install the build, open it: the paste prompt shows once and sign-up carries the friend's invite code automatically.
