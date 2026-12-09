# Password reset

Login → **Forgot password?** → enter email → **Send reset link**. Supabase emails its default "Reset Password" link. When the person taps it on their phone, the app opens at `lore://reset-password` and shows **Choose a new password**. Saving signs them in.

How it works (`SupabaseAPI` / `AuthModel`):
1. `POST /auth/v1/recover?redirect_to=lore://reset-password {email}` sends the email. Supabase answers the same way whether or not the address has an account.
2. The link goes through Supabase and redirects to `lore://reset-password#access_token=…&refresh_token=…&type=recovery`. `LoreApp.onOpenURL` → `AuthModel.handlePasswordResetLink` stores that short-lived session.
3. `PUT /auth/v1/user {password}` sets the new password, then the usual username lookup finishes signing in.

The app registers the `lore` URL scheme in `Info.plist` (`CFBundleURLTypes`). This also makes `lore://invite/CODE` links open the app.

## Required Supabase setting (done Dec 8)

Authentication → URL Configuration → **Redirect URLs** must include `lore://reset-password`. Otherwise Supabase ignores `redirect_to` and sends people to the Site URL instead.

## Before launch

- Supabase's built-in email sender is rate-limited (a few emails per hour per project) and meant for testing. Set up custom SMTP (Authentication → Emails → SMTP settings), for example Resend or Postmark, or password resets and signup emails will stall under real use. Custom SMTP also unlocks editing the email templates (branding, wording).
- If the link is opened on a computer instead of the phone, `lore://` won't open anything. The email is the default Supabase one, so it doesn't say "open on your phone". With custom SMTP, update the template to say so.
