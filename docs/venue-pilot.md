# Venue pages: the form and the steps

A bar or restaurant that signs this gets a better page in Lore, free: its logo, its own photos, its hours and its links. Nobody can add one except Noah. Nothing here is live until `supabase/migrations/20261228121000_venue_pages.sql` is applied and the app version with venue pages is out.

---

## Permission form

**DRAFT. A lawyer should read this before anyone signs it.**

> **Your page on Lore**
>
> Lore is an app where people log their nights out with friends. We'd like to give your place a page. It's free. You don't owe us anything, and there's nothing to buy.
>
> **What you allow.** Lore may show your name, logo, photos, hours and links on your place's page in the Lore app. Nothing else, and nowhere else: we'll ask first before using them in an ad, a post or a website.
>
> **What you promise.** The photos and logo are yours, or you have permission to share them. Anyone who can be recognized in a photo has said it's OK.
>
> **What stays yours.** You keep every right to your name, logo and photos.
>
> **What we show beside them.** Places people often go before or after yours. People using Lore may also see their own and their friends' nights at your place. We don't sell your spot on the page or change it for money.
>
> **What we'll never tell you.** Who logged a night at your place, or who looked at your page. If at least 10 different people log public nights there in a month, we can tell you roughly how many nights, rounded down to the nearest ten.
>
> **Changing or stopping.** Email nbutler070@gmail.com at any time. We'll fix a mistake or take the page down within 3 business days. We may take a page down too.
>
> Place: ______________________  Address: ______________________
>
> Name and role: ______________________  Email: ______________________
>
> I'm allowed to agree to this for the place named above.
>
> Signature: ______________________  Date: ______________

---

## What to ask them for

- The signed form.
- A square logo, PNG or JPEG.
- 5 to 10 photos they own, JPEG, wide or square. No recognizable guests without their OK.
- Hours, as they'd write them, up to 7 lines: "Mon to Thu, 5 PM to 2 AM".
- Links that start with https: website and booking. And their Instagram name.

Each file has to be under 5 MB. Photos about 1600 pixels wide are plenty.

## Adding a venue

In the Supabase dashboard, on the Lore project. Example: the invented Juniper Room.

1. **Save the signed form** somewhere only you and Ben can open. It doesn't go into Supabase.
2. **Find the place in Apple Maps.** Note its name exactly as written there, and its latitude and longitude (on a Mac: Share, then Copy Link; the numbers are in the link). Lore recognizes a place by that name within 150 meters.
3. **Table Editor, `venues`, Insert row.** Fill in `name`, `latitude` and `longitude`. Leave `is_active` off and `apple_place_id` empty. Save, and copy the new row's `id`.
4. **Storage, `venue-media`.** Make a folder named exactly that `id`. Upload the files with simple names: `logo.png`, `1.jpg`, `2.jpg` and so on.
5. **Back in the row**, fill in:
   - `logo_path`: `<id>/logo.png`
   - `photo_paths`: `["<id>/1.jpg","<id>/2.jpg", ...]`, best photo first
   - `hours`: `["Mon to Thu, 5 PM to 2 AM","Fri and Sat, 5 PM to 3 AM"]`
   - `website_url` and `booking_url`: starting with https. `instagram`: the name without the @
   - `permission_signed_on`: the date on the form
6. **Turn on `is_active`.** It's refused without the signed date and at least 5 photos.
7. **Look at it in the app:** search for the place in Explore, open it, and tap through to its page. It can take 10 minutes to show. Check the name, every photo and every link, then send the venue a screenshot.

**To take one down:** turn `is_active` off. The page and its files stop opening for anyone who loads them after that. A phone with the app open can show what it already loaded for up to an hour. If the venue wants its files gone, delete its folder in `venue-media` and then its row.

## A month's total

In the SQL Editor, for a month that has ended (from the 3rd of the next month):

```sql
select * from public.venue_month_total('<id>', '2027-01-01');
```

It answers with nights rounded down to a ten, or with nothing when fewer than 10 people are behind it. Then say "there isn't enough to share yet" and nothing more: don't say how close it was, and don't look the nights up another way. The app can't call this.
