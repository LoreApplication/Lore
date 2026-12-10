#!/usr/bin/env bash
# DRAFT, DO NOT RUN WITHOUT BEN'S OK. Not applied by anyone (issue #81).
# Makes the live migration history match the file names in supabase/migrations/.
# Needs `supabase login` and `supabase link --project-ref uuvmkntzriiwnrqbjdtg` (done by Ben, no secrets here).
# This only edits supabase_migrations.schema_migrations bookkeeping. It runs no schema SQL.
set -euo pipefail
[ "${1:-}" = "--yes" ] || { echo "Dry run. Re-run with --yes to execute."; DRY=echo; }
DRY="${DRY:-}"

# 1. Remove the 22 versions recorded under the time they were applied.
$DRY supabase migration repair --status reverted 20261209014948 20261209015011 20261209015019 20261209015032 20261209015143 20261209015939 20261209015958 20261209020014 20261209020030 20261209020046 20261209020114 20261209020144 20261209020149 20261209021623 20261209024139 20261209030559 20261209051042 20261209051059 20261209051108 20261209051118 20261209051135 20261209051156

# 2. Record the same migrations under their file-name versions.
$DRY supabase migration repair --status applied 20261208045900 20261208033000 20261208040000 20261208043000 20261208050000 20261208050100 20261208060000 20261208060001 20261208070000 20261208070100 20261208080000 20261208090000 20261208095000 20261208210000 20261208091000 20261208082000 20261209050000 20261209034500 20261209040000 20261209070000 20261209080000 20261208120000

# 3. Check: every local file except 20261208213500 should show as applied on both sides.
$DRY supabase migration list
