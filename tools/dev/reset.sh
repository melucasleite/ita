#!/bin/sh
# Wipe the LOCAL database, re-apply migrations and seed the two-person farm.
set -e
cd "$(dirname "$0")/../.."
supabase db reset --yes >/dev/null 2>&1
python3 tools/dev/seed.py
