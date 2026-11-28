#!/usr/bin/env bash
set -euo pipefail

lab_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
seed_dir="$lab_dir/seed"

if (( $# > 0 )); then
  printf 'Cách dùng: bash docs/database/labs/reset.sh\n' >&2
  exit 2
fi

if [[ -n "${LAB_URL:-}" ]]; then
  psql -X -v ON_ERROR_STOP=1 --single-transaction --dbname="$LAB_URL" \
    -f "$seed_dir/01-schema.sql" -f "$seed_dir/02-seed-data.sql" -f "$seed_dir/99-verify.sql"
else
  cd "$lab_dir/../../.."
  bundle="$(mktemp)"
  trap 'rm -f -- "$bundle"' EXIT
  cat "$seed_dir/01-schema.sql" "$seed_dir/02-seed-data.sql" "$seed_dir/99-verify.sql" > "$bundle"
  docker compose exec -T postgres +    psql -X -v ON_ERROR_STOP=1 --single-transaction -U lab -d lab -f - < "$bundle"
fi
