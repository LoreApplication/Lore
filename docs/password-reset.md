# Password reset

Login → **Forgot password?** → enter email → **Send reset link**. Supabase emails its default "Reset Password" link. Tapping it **on the same phone** opens Lore on **Choose a new password**. Saving signs the person in.

How it works (`SupabaseAPI` / `AuthModel` / LoreCore's `PasswordResetPKCE.swift`):
1. The app makes a random verifier and keeps it in the Keychain (one at a time, used once, forgotten after 65 minutes). `POST /auth/v1/recover?redirect_to=https://loreapplication.github.io/Lore/reset-password.html` sends the email and only the verifier's SHA-256 hash (`code_challenge`, `code_challenge_method: s256`). Supabase answers the same way whether or not the address has an account.
2. The link goes through Supabase, which redirects to `…/reset-password.html?code=…`. That address is a Universal Link, so iOS opens Lore (`LoreApp.onOpenURL` → `AuthModel.handlePasswordResetLink`).
3. `POST /auth/v1/token?grant_type=pkce {auth_code, code_verifier}` swaps the code for a short-lived session, held in memory only. Someone already signed in stays signed in, and Cancel leaves everything as it was. If there is no answer (offline, server trouble), the sheet offers **Try again** with the same code: the email's link only works for one tap.
4. `PUT /auth/v1/user {password}` sets the new password. Only then does the session count as signed in.

If iOS doesn't open the app (an email app's built-in browser, or the site file isn't set up), the web page shows an **Open Lore** button, `lore://reset-password?code=…`. Another app could catch that link, but can't use the code of a reset Lore asked for without Lore's verifier.

Links with `access_token` / `refresh_token` in them are always refused, and error text in a link is never shown.

### What's still possible

Anyone who knows an email address can ask Supabase for a reset, with their own verifier. To get into the account they also need a hostile app on the person's phone that claims `lore://`, and the person has to open the email. That email looks the same as a real one, so it is easy to open if it comes around the time of a reset they did ask for.

- **While Supabase can still redirect to a `lore://` address** (in Redirect URLs, or as the Site URL): the hostile side can ask for the old kind of link, with tokens in it. People on older builds are exposed even on resets they ask for themselves. Step 1's removal ends this, so finding M3 (another app can steal a reset link) isn't fully closed until then.
- **After that:** the link opens Lore, which refuses it. But if it opens the web page instead and the person taps **Open Lore**, the hostile app could get a code that matches its own verifier. Removing the button would end this, but then resets fail whenever iOS doesn't open the app itself.
- **Not checked:** Supabase may tie a code to the account's latest request, not to the email it came in, and may count a request it refused for coming too soon. If so, tapping **Send again** too soon breaks the first email's link, and the case above could happen with an email Lore did ask for. "Testing on a phone" has a check for this.

## Required setup

Do all of these **before** a build with this change goes out. Without step 1 and 2, reset links don't work in it. Without step 3, they open the web page with the **Open Lore** button instead of the app.

1. **Supabase** → Authentication → URL Configuration → **Redirect URLs**: add `https://loreapplication.github.io/Lore/reset-password.html`. Without it Supabase ignores `redirect_to` and uses the Site URL. Keep `lore://reset-password` until nobody uses an older build, then remove it: older builds still send people there with tokens in the link. Remove any other entry that allows `lore://` too (a wildcard, say), and make sure the **Site URL** isn't a `lore://` address: Supabase falls back to it. Don't forget the removal, it is part of the fix (see "What's still possible").
2. **Web page:** copy `docs/password-reset-site/reset-password.html` to the top level of the `gh-pages` branch, next to `invite.html`.
3. **Site file:** `docs/password-reset-site/apple-app-site-association` must be served, with no redirect, at `https://loreapplication.github.io/.well-known/apple-app-site-association`. That is the root of the domain, not `/Lore/`, so it can't come from this repo's `gh-pages` branch. Create a repository named `loreapplication.github.io` in the LoreApplication organization, turn on Pages, and add:
   - `.well-known/apple-app-site-association` (that file, no extension)
   - `.nojekyll` (empty; without it Pages skips folders that start with a dot)
4. **Apple Developer** → Identifiers → `com.noahbutler.LoreApp`: turn on **Associated Domains**, then refresh the provisioning profile (Xcode → Signing & Capabilities does this). The entitlement, `applinks:loreapplication.github.io`, is already in `LoreApp.entitlements`, so signing fails until this is on. On the same page, check the App ID prefix is `84B3JYWRP9`; if not, change it in the site file.

## Testing on a phone

Universal Links can't be tested in an unsigned simulator build. Apple fetches the site file through its own cache, so reinstall the app after changing it. To check just the link, paste the address into Notes and long-press it: "Open in Lore" should be there. Typing it in Safari never opens the app.

Then do the whole flow. **Also open one link about 10 minutes after asking for it, and another after about 30.** Do these one after the other, not at the same time: Lore only keeps the verifier of the last request, so asking again makes the earlier link fail whatever its age. Supabase limits how long a PKCE request stays valid on its side, separately from the email link's own lifetime. That limit may be as short as 5 minutes from asking (from memory, not checked). If late links fail with "expired or was already used", that limit is why, and people will need to be told to open the email right away.

**Then check "Send again".** Ask for a link, tap **Send again** right away (it should be refused for coming too soon), and open the email within a minute or two. It has to work. If it says "expired or was already used", Supabase counted the refused request (see "What's still possible"), and the app has to send the same verifier's hash again while a request is waiting.

Try it from Gmail as well as Mail. The email's link reaches our page through a redirect from Supabase, and iOS doesn't always open the app after a redirect; the **Open Lore** button covers that.

## Changing your email or password (Settings → Account)

Both ask for the current password first. The app checks it by signing in with it (`SupabaseAPI.signInAgain`) and goes on with that fresh session, so neither of Supabase's password switches below has to be on or off.

- **Email:** `PUT /auth/v1/user {email}`. Supabase emails a link to the new address. Until it's opened the account keeps its old email, and Settings says the new one isn't confirmed yet. The link comes back to this same page as `…/reset-password.html?for=email&code=…`. Lore opens and says which email the account has now. It never uses the code, and nobody else can: its verifier is thrown away when the change is asked for. Opened in a browser or on a computer, the change still counts.
- **Password:** `PUT /auth/v1/user {password, current_password}`. Supabase ends the account's other sessions; this phone stays logged in. A reset link asked for earlier stops working.
- **Continue with Apple only:** there's no Lore password and the email is Apple's, so Settings says that and offers neither.

### Supabase settings to check before this ships

Read from Supabase Auth's source on Dec 28, 2026; the dashboard itself was not opened, so names and places may differ a little.

| Where | Setting | What it must be | Why |
|---|---|---|---|
| Authentication → URL Configuration → Redirect URLs | A new entry: `https://loreapplication.github.io/Lore/reset-password.html?for=email` | Added, next to the one without `?for=email` | Without it the email still changes, but the link lands on the Site URL instead of in Lore |
| Authentication → Sign In / Providers → Email | **Secure email change** | **Off**, for as long as **Confirm email** is off | With this on, a link also goes to the old address. While Confirm email is off, opening *either* one finishes the change, so a mistyped address could be confirmed from the old inbox. Off, only the new address gets a link |
| The same page | **Confirm email** | Leave it as it is | Turning it on breaks sign-up in every version of Lore: the app expects to be logged in straight away |
| Authentication → Emails → "Change email address" template | The link | `{{ .ConfirmationURL }}` (the default) | The app relies on Supabase's own link |
| Authentication → Emails → Security notifications | **Email address changed** and **Password changed** | On, if your plan shows them | They tell the old address, which is what Secure email change was for |
| Authentication → Emails → SMTP settings | Custom SMTP | On (see "Before launch") | The built-in sender allows only a few emails an hour, and may only send to your own team |

Also copy the new `docs/password-reset-site/reset-password.html` to `gh-pages`: the one there now would tell someone who confirmed an email to choose a new password.

**Try it on a phone:** change to an address you can read, check Settings still shows the old one, check that only the new address got an email, open the link, and log out and in with the new one. Then change it back.

## Before launch

- Supabase's built-in email sender is rate-limited (a few emails per hour per project) and meant for testing. Set up custom SMTP (Authentication → Emails → SMTP settings), for example Resend or Postmark, or password resets and signup emails will stall under real use. Custom SMTP also unlocks editing the email templates (branding, wording).
- The email is the default Supabase one, so it doesn't say "open this on the phone you asked from". With custom SMTP, update the template to say so.
