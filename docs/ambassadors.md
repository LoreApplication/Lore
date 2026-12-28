# Lore ambassadors

The people Noah and Ben pick. Their profile photo carries a small gold seal with a pastel ring, with "Lore ambassador" beside it, and the first time they open Lore after getting it they see one screen that tells them. The seal shows nowhere else in the app.

First, once: apply `supabase/migrations/20261229120000_ambassador_seal.sql`. Until then the app shows nothing. The people you pick need a version of Lore that has the seal (after 1.0.1); on an older one nothing changes until they update.

## Give it

1. Open Lore's project in the Supabase dashboard, then **SQL Editor**, then a new query.
2. Put in the usernames, each in single quotes with commas between, and press **Run**:

```sql
select * from give_ambassador_seal('sam', 'ava', 'jo');
```

3. Read the result. There's one line for each name: "Seal given.", "Already has the seal." or "No account with that username. Nothing changed." An @ and capitals don't matter. A name that isn't found doesn't stop the others.

## Take it away (the undo)

```sql
select * from take_ambassador_seal('sam');
```

It goes the next time their profile loads. Nobody is told. If you give it back later the seal returns, but the welcome doesn't show a second time to someone who has seen it.

## Who has it

```sql
select u.username, a.given_at, a.welcomed_at
from lore_private.ambassadors a join public.users u on u.id = a.user_id
where a.active order by a.given_at;
```

`welcomed_at` is when they saw the welcome; empty means they haven't yet.

## What protects it

- The seal is a row in `lore_private.ambassadors`, not a column on `public.users`. So nothing an account may change about itself, and no function that writes `users`, can reach it.
- The table isn't in the API, and the app's roles have no rights on it. Only the service role and the SQL editor can call the two functions, and they refuse any call made as a signed-in person.
- `ambassador_welcomed()` is the one thing the app may write: that you saw your own welcome. It never gives the seal.
- Tests: `supabase/tests/ambassador_seal.sql`.

## Who sees it

Anyone who can open the profile, including a private account's profile they don't follow. The seal is about the account, like the name, photo and bio that page already shows, and says nothing about a night. Someone who blocked them, or whom they blocked, sees nothing.
