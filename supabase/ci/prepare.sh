#!/usr/bin/env bash
# supabase/ci/prepare.sh
#
# CI ONLY (.github/workflows/db-tests.yml). Turns a fresh checkout's supabase/ folder into
# something `supabase db start` can build on an empty local Postgres. It edits the runner's
# checkout only; nothing is committed, and nothing here talks to the live project.
#
# Three things stop the repo's migrations applying to an empty database as they are (and a
# fourth, step 4 below, is needed for the tests):
#
# 1. No supabase/config.toml. `supabase init` writes the default one.
#
# 2. No baseline schema. users, nights, stops, night_photos, invites and follows were created
#    in the dashboard before migrations existed; the first migration ALTERs night_photos.
#    supabase/ci/bootstrap_schema.sql recreates them (from a live schema read, see its header) and
#    is copied in as the earliest migration. It lives outside supabase/migrations so that
#    `supabase db push` can never send it to the live project.
#
# 3. The files' version numbers are not the order live applied them in. Live recorded 22
#    migrations under the time they were applied (docs/migration-history-repair.md), and
#    some files depend on that order: 20261208120000_friend_profiles.sql refuses to run until
#    20261209050000_db_review_fixes.sql has been applied, which on live happened first
#    (20261209051042 before 20261209051156). This script reads the mapping table in that doc
#    and renames those 22 files to their live versions, so the runner applies everything in
#    the order live did. Files not in the table keep their own versions.
set -euo pipefail

cd "$(dirname "$0")/../.."

if [ ! -f supabase/config.toml ]; then
  echo "No supabase/config.toml in the repo: writing the default one for this run."
  supabase init < /dev/null
fi

cp supabase/ci/bootstrap_schema.sql supabase/migrations/00000000000000_ci_bootstrap_schema.sql

doc=docs/migration-history-repair.md
renamed=0
# Table rows look like: | `20261209014948` | `20261208045900` | signup_fks_to_auth_users |
while IFS='|' read -r _ live file name _; do
  live=$(echo "$live" | tr -d ' `')
  file=$(echo "$file" | tr -d ' `')
  name=$(echo "$name" | tr -d ' ')
  [[ "$live" =~ ^[0-9]{14}$ && "$file" =~ ^[0-9]{14}$ ]] || continue
  src="supabase/migrations/${file}_${name}.sql"
  dst="supabase/migrations/${live}_${name}.sql"
  if [ ! -f "$src" ]; then
    echo "::error::$doc maps $live to $src, but that file does not exist"
    exit 1
  fi
  mv "$src" "$dst"
  echo "Live order: ${file}_${name}.sql -> ${live}_${name}.sql"
  renamed=$((renamed + 1))
done < <(grep -E '^\| *`[0-9]{14}` *\| *`[0-9]{14}` *\|' "$doc")

if [ "$renamed" -eq 0 ]; then
  echo "::error::Found no live-version mapping rows in $doc"
  exit 1
fi
echo "Renamed $renamed migrations to their live versions."

# 4. Held migrations. supabase/held/ has migrations kept off live (and out of the CLI's replay)
#    until an app build ships. Their tests expect them applied after every migration (see the
#    header of supabase/tests/compare_night_tagged.sql), so they go last, in name order.
n=0
for f in supabase/held/*.sql; do
  [ -e "$f" ] || continue
  n=$((n + 1))
  dst=$(printf 'supabase/migrations/9999999999%04d_ci_held_%s' "$n" "$(basename "$f")")
  cp "$f" "$dst"
  echo "Held, applied last: $f -> $dst"
done
