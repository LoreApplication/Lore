# Password reset

Login → **Forgot password?** → enter email → **Send reset link**. Supabase emails its default "Reset Password" link. Tapping it **on the same phone** opens Lore on **Choose a new password**. Saving signs the person in.

How it works (`SupabaseAPI` / `AuthModel` / LoreCore's `PasswordResetPKCE.swift`):
1. The app makes a random verifier and keeps it in the Keychain (one at a time, used once, forgotten after 65 minutes). `POST /auth/v1/recover?redirect_to=https://loreapplication.github.io/Lore/reset-password.html` sends the email and only the verifier's SHA-256 hash (`code_challenge`, `code_challenge_method: s256`). Supabase answers the same way whether or not the address has an account.
2. The link goes through Supabase, which redirects to `…/reset-password.html?code=…`. That address is a Universal Link, so iOS opens Lore (`LoreApp.onOpenURL` → `AuthModel.handlePasswordResetLink`).
3. `POST /auth/v1/token?grant_type=pkce {auth_code, code_verifier}` swaps the code for a short-lived session, held in memory only. Someone already signed in stays signed in, and Cancel leaves everything as it was. If there is no answer (offline, server trouble), the sheet offers **Try again** with the same code: the email's link only works for one tap.
4. `PUT /auth/v1/user {password}` sets the new password. Only then does the session count as signed in.

If iOS doesn't open the app (an email app's built-in browser, or the site file isn't set up), the web page shows an **Open Lore** button, `lore://reset-password?code=…`. Another app could catch that link, but the code is worth nothing without the verifier.

Links with `access_token` / `refresh_token` in them are always refused, and error text in a link is never shown.

## Required setup

Do all of these **before** a build with this change goes out. Without step 1 and 2, reset links don't work in it. Without step 3, they open the web page with the **Open Lore** button instead of the app.

1. **Supabase** → Authentication → URL Configuration → **Redirect URLs**: add `https://loreapplication.github.io/Lore/reset-password.html`. Without it Supabase ignores `redirect_to` and uses the Site URL. Keep `lore://reset-password` until nobody uses an older build, then remove it: older builds still send people there with tokens in the link.
2. **Web page:** copy `docs/password-reset-site/reset-password.html` to the top level of the `gh-pages` branch, next to `invite.html`.
3. **Site file:** `docs/password-reset-site/apple-app-site-association` must be served, with no redirect, at `https://loreapplication.github.io/.well-known/apple-app-site-association`. That is the root of the domain, not `/Lore/`, so it can't come from this repo's `gh-pages` branch. Create a repository named `loreapplication.github.io` in the LoreApplication organization, turn on Pages, and add:
   - `.well-known/apple-app-site-association` (that file, no extension)
   - `.nojekyll` (empty; without it Pages skips folders that start with a dot)
4. **Apple Developer** → Identifiers → `com.noahbutler.LoreApp`: turn on **Associated Domains**, then refresh the provisioning profile (Xcode → Signing & Capabilities does this). The entitlement, `applinks:loreapplication.github.io`, is already in `LoreApp.entitlements`, so signing fails until this is on. On the same page, check the App ID prefix is `84B3JYWRP9`; if not, change it in the site file.

## Testing on a phone

Universal Links can't be tested in an unsigned simulator build. Apple fetches the site file through its own cache, so reinstall the app after changing it. To check just the link, paste the address into Notes and long-press it: "Open in Lore" should be there. Typing it in Safari never opens the app.

Then do the whole flow. **Also open a link about 30 minutes after asking for it.** Supabase limits how long a PKCE request stays valid on its side, separately from the email link's own lifetime. If late links fail with "expired or was already used", that limit is why.

## Before launch

- Supabase's built-in email sender is rate-limited (a few emails per hour per project) and meant for testing. Set up custom SMTP (Authentication → Emails → SMTP settings), for example Resend or Postmark, or password resets and signup emails will stall under real use. Custom SMTP also unlocks editing the email templates (branding, wording).
- The email is the default Supabase one, so it doesn't say "open this on the phone you asked from". With custom SMTP, update the template to say so.
