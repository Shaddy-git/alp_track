#!/usr/bin/env bash
set -Eeuo pipefail
source "$(dirname "$0")/lib/lab4-docker.sh"
lab4_init

backup_dir="${ALPTRACK_BACKUP_DIR:-$LAB4_ROOT/backups/container}"
umask 077
mkdir -p "$backup_dir"
chmod 700 "$backup_dir"

id=$("${LAB4_DC[@]}" ps -q db)
[[ -n "$id" && "$("${LAB4_DOCKER[@]}" inspect -f '{{.State.Running}}' "$id")" == true ]] || {
    echo 'ERROR: основной контейнер PostgreSQL не запущен' >&2
    exit 1
}

filename="$(date -u +%Y%m%dT%H%M%SZ)_${LAB4_PROJECT}.dump"
output="$backup_dir/$filename"
temp="$(mktemp "$backup_dir/.lab4_backup.XXXXXXXX")"
trap 'rm -f "$temp"' EXIT

echo "Создание backup базы проекта $LAB4_PROJECT..."
"${LAB4_DC[@]}" exec -T db sh -euc \
    'exec pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc --no-owner --no-acl' > "$temp"
"${LAB4_DC[@]}" exec -T db pg_restore --list < "$temp" >/dev/null
[[ -s "$temp" ]] || { echo 'ERROR: архив пуст' >&2; exit 1; }

mv -- "$temp" "$output"
chmod 600 "$output"
trap - EXIT
echo "Backup проверен: $output"
