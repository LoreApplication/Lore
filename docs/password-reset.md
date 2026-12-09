# Password reset

Login → **Forgot password?** emails a one-time code. The person types the code and a new password, and the app signs them in.

App side (`SupabaseAPI`):
1. `POST /auth/v1/recover {email}` sends the email. Supabase answers the same way whether or not the address has an account.
2. `POST /auth/v1/verify {type: "recovery", email, token}` swaps the code for a session.
3. `PUT /auth/v1/user {password}` sets the new password with that session.

## Required Supabase setting

The default "Reset Password" email only has a link. The app needs the **code**, so the template must include `{{ .Token }}`.

Supabase dashboard → Authentication → Emails → Templates → **Reset Password**. Use this:

Subject: `Your Lore password reset code`

```html
<h2>Reset your Lore password</h2>
<p>Enter this code in the app:</p>
<p style="font-size:28px;font-weight:bold;letter-spacing:4px">{{ .Token }}</p>
<p>It expires in an hour. If you didn't ask to reset your password, you can ignore this email.</p>
```

## Limits to know

- Supabase's built-in email sender is rate-limited (a few emails per hour per project) and meant for testing. Before launch, set up custom SMTP (Authentication → Emails → SMTP settings), for example Resend or Postmark, or resets and signup emails will stall under real use.
- Codes expire after the OTP expiry set in Authentication → Providers → Email (default 1 hour).
