# Friday, December 25: submit Lore 1.0

Do the steps in order. Don't start one until "Ready when" is true for the one before. Text, answers and screenshots are in [app-store.md](app-store.md). First-time Xcode setup is in [release-checklist.md](release-checklist.md).

## Before Friday (by the evening of December 24)

| # | Step | Who | Ready when |
|---|---|---|---|
| 1 | Decide: leave the App Clip out of 1.0 (recommended), the listing changes against Ben's version, and the two "all" buttons | Noah and Ben | Both said yes in Slack |
| 2 | #399 merged, with the App Clip change and Only me if it's in. If Only me isn't in, take its sentence out of the description | Claude, after both OKs | Main is green in CI |
| 3 | Apply, in order: `20261223140000_ask_on_friends_night`, `20261224100000_night_takes`, `20261224120000_sweep_dec24`. **Not** `20261217220000_night_photos_bucket_private`: that waits until everyone has the new build | Ben | Each says Success, and a take works on a phone |
| 4 | Publish the support page fix (`claude/pages-launch`) and the two privacy page changes listed under "Flags" in app-store.md | Claude, after Noah's OK | The live support page says anyone can join and shows Settings → Delete account |
| 5 | Take the seven screenshots (GitHub → Actions → Screenshots, device `iPhone 17 Pro Max`) and look at each one | Claude, Noah looks | Seven pictures, 1320 x 2868, nothing cut off |

## Friday

| # | Step | Who | Ready when |
|---|---|---|---|
| 6 | Version **1.0**. Build: one higher than the last upload in App Store Connect → TestFlight (the project says 1). Same version and build on every target: `agvtool next-version -all`, then commit | Claude | App and extensions show the same numbers |
| 7 | Install that build on a phone that has never had Lore, and on an iPad. Sign in as the reviewer and follow the review notes word for word, once allowing everything and once refusing everything | Noah | Every step works. The reviewer account has a few nights and follows people who have nights |
| 8 | On a throwaway account: report a night, block someone, delete the account | Noah | The report is in `public.reports`, and the deleted login no longer works |
| 9 | Xcode: destination **Any iOS Device**, Product → Archive, then Distribute App → App Store Connect. Automatic signing. Export compliance isn't asked (`ITSAppUsesNonExemptEncryption` is NO: standard HTTPS only) | Noah, on his Mac | The build shows in TestFlight as ready, usually within 30 minutes |
| 10 | Install the TestFlight build and get one push notification | Noah | It arrives |
| 11 | App Store Connect, version page: name, subtitle, promotional text, description, keywords, support and privacy links, copyright, screenshots, the build | Claude types, Noah checks | Matches app-store.md |
| 12 | App Privacy: the table in app-store.md. New since last time: Product Interaction, and Product Personalization on Other User Content. Then Publish | Claude types, Noah publishes | The preview matches the table |
| 13 | Age rating: the answers in app-store.md, then choose **18+** | Noah | It says 18+ |
| 14 | Content rights: **Yes**, it shows third-party content and has the rights (places from Apple Maps, opening hours from Google, what people post under the Terms) | Noah | Saved |
| 15 | Price: free. Availability: **United States only**. Any waiting agreement accepted | Noah | No warnings on the Business page |
| 16 | App Review: the reviewer login, a phone number someone will answer, and the review notes | Noah types the login himself | Sign-in works from a signed-out phone |
| 17 | Release: **Manually release this version** | Noah | Selected |
| 18 | TestFlight → External Testing: a group, the same build, the review notes, Submit for Beta Review. This is the backup for New Year's | Claude prepares, Noah submits | Waiting for Review |
| 19 | **Add for Review → Submit** | Noah | Waiting for Review |

## After submitting

- **Every morning and evening:** check App Store Connect and the reports table. Ben and Noah split the days. Answer Apple the same day.
- **If it's rejected:** the likely reasons and the smallest fix for each are under "Review risks" in app-store.md. Fix, raise the build number, submit again.
- **If it isn't approved by December 30:** ask Apple for an expedited review, and send the TestFlight link to the first 20 people.
- **When it's approved:** it says Pending Developer Release. Noah presses Release. Allow up to a day for it to show in search, so release on December 30, not the 31st.
- Holiday reviews can be slow. Apple said so for December 20 to 26 in 2024; no notice for this year was found.
