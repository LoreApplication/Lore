-- Copied from live migration history (supabase_migrations.schema_migrations) on Dec 15 2026
-- to align the repo with live. Everything below this header is the SQL live recorded for
-- 20261210222950_storage_night_cards_private, unchanged. Already applied on live.

update storage.buckets set public = false where id = 'night-cards';