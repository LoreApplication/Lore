# Lore — Terms of Service

**Effective date:** December 8, 2026
**Provider:** Noah Butler, New York, NY, USA. Contact: nbutler070@gmail.com

> **Draft for review (Dec 9 consultant audit).** Accurate points from the Consultant draft were folded in: the rankings-and-places section, sharing, and a few more acceptable-use rules. Everything else is the existing text. Every legal question the Consultant draft raised is listed under [Open items for legal review](#open-items-for-legal-review-not-part-of-the-terms) at the end; none of them is answered here. That section is not part of the Terms: leave it out when publishing to `terms.html`. The effective date is unchanged; set a new one when this version is published.

## 1. Acceptance
By creating an account or using Lore, you agree to these Terms and to the Privacy Policy. If you don't agree, don't use the app.

## 2. Eligibility & accounts
- You must be at least 13 to use Lore.
- Signup is invite-only; don't share or misuse invite codes.
- Give accurate account information. You're responsible for activity on your account and for keeping your login secure.

## 3. Your content
- You keep ownership of the nights, photos, and text you create.
- You grant Lore a limited license to store, display, and share your content **as needed to operate the features you use** (e.g. showing a night to your followers, generating a share card).
- Only post content you have the right to post. Don't post others' private information, and only tag or photograph people in line with the law and their consent.

## 4. Acceptable use
Don't: break the law; harass, threaten, or abuse others; post illegal, hateful, or sexually exploitative content; exploit or endanger minors; spam; impersonate anyone; share someone's private information without permission; get around privacy settings, blocks or other access controls; scrape, reverse-engineer, or disrupt the service; or upload malware.

## 5. Community safety
Lore includes tools to **report and block** users and content. We may remove content or suspend accounts that violate these Terms. There is no tolerance for objectionable content or abusive users. Blocking someone hides their nights, photos, tags, likes and comments from you right away. We review every report within 24 hours, and remove content and suspend accounts that break these Terms.

## 6. Rankings and places
Rankings, scores and notes on Lore are people's own opinions of their own nights. They aren't reviews or guarantees of a place's quality, safety or availability. Lore isn't responsible for third-party venues or what happens there. Use your own judgment when you make plans.

## 7. Sharing
A share card is an image. Once you send it outside Lore, it can be forwarded beyond the people you sent it to, and we can't recall it. Respect the privacy of anyone shown, named or tagged in what you share.

## 8. Third-party services
Lore relies on providers including Supabase and Apple (push notifications and Apple Maps place search). Your use may also be subject to their terms. Maps links open third-party map apps/sites.

## 9. Termination
You can delete your account anytime in the app (Profile → Settings → Delete account). We may suspend or terminate accounts that violate these Terms or to protect the service or its users.

## 10. Disclaimers & liability
The service is provided "as is," without warranties. Features may change, and the service may sometimes be unavailable. To the maximum extent permitted by law, Noah Butler is not liable for indirect, incidental or consequential damages, and total liability for any claim is limited to the amount you paid for Lore in the 12 months before it (Lore is free, so that is $0). Some places don't allow these limits, so they may not apply to you.

## 11. Changes
We may update these Terms; we'll revise the effective date and surface material changes in-app or by notice. Continued use means acceptance.

## 12. Governing law
These Terms are governed by the laws of the State of New York, USA, excluding conflict-of-laws rules. Disputes go to the state or federal courts in New York County, New York.

## 13. Contact
Questions: nbutler070@gmail.com.

---

## Open items for legal review (not part of the Terms)

From the Consultant draft's `[LAWYER]` notes and the audit. They are questions, not answers. Facts are what the repo on `main` shows (Dec 9).

| # | Question | What the repo shows |
|---|---|---|
| T1 | Acceptance flow: is it enforceable? | The signup screen says "By signing up, you agree to the Terms and Privacy Policy. Lore has no tolerance for objectionable content or abusive users.", with both linked (`LoginView.swift`). There's no checkbox. |
| T2 | Eligibility: minimum age, territory, account rules. | 13+, no age check in the app. The app works in any city; nothing limits it to New York or the US. |
| T3 | Content license: scope, duration, deletion, sublicensing. | Unchanged from the existing text. |
| T4 | Moderation: process, response commitment, appeals, objectionable-content rules, copyright (DMCA) notice procedure. | Reports go to `public.reports`, read by hand in the Supabase dashboard (`docs/report-block.md`). "Within 24 hours" is a promise someone has to keep (see the review checklist in `docs/app-store.md`). There are no appeals and no DMCA agent. Comments and profile pages can't be reported in the app today. |
| T5 | Sharing: link access controls and consent for people shown or tagged. | Nights can't be shared as web links; only the share card image. The app only offers people you follow for tagging, but the server checks blocks only, not follows (`night_tags` insert policy and `night_tags_block_guard`). The tagged person can remove their own tags with "Leave this night" once `20261214130000_leave_delete_night.sql` is applied; until then they can't. After that the owner can't tag them on that night again unless they rejoin it themselves. Their likes and comments stay, and the owner's typed "with" text can still name them. |
| T6 | Termination: notice, appeals, retention, which terms survive. | Not covered beyond the existing sentence. |
| T7 | Warranties, liability limits, consumer-rights carve-outs, indemnity. | The existing section 10 text plus one Consultant sentence on availability. No indemnity clause. |
| T8 | Disputes: governing law, venue, arbitration, mandatory consumer protections. | New York law and New York County courts (existing text). No arbitration clause. |
| T9 | Apple: required end-user license terms, third-party beneficiary language, support obligations. Use Apple's standard EULA, or add the minimum terms here? | Nothing about Apple's EULA in the repo. |
| T10 | Changes and contact: notice process, acceptance of changes, a support or legal address separate from Noah's personal email? | One email for everything. |
