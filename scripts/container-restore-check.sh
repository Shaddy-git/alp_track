#!/usr/bin/env bash
set -Eeuo pipefail
source "$(dirname "$0")/lib/lab4-docker.sh"
lab4_init

backup_file="${1:-}"
[[ -n "$backup_file" && -r "$backup_file" && -s "$backup_file" ]] || {
    echo 'Usage: make container-restore-check BACKUP_FILE=/full/path/to/backup.dump' >&2
    exit 1
}
# Отдельный проект = отдельная PostgreSQL и отдельный Docker volume.
restore_project="${ALPTRACK_RESTORE_PROJECT:-${LAB4_PROJECT}_restore}"
lab4_restore_compose "$restore_project"

# Не изменять существующие окружения при повторном запуске.
existing_containers=$("${LAB4_RDC[@]}" ps -aq)
existing_volumes=$("${LAB4_DOCKER[@]}" volume ls -q --filter "label=com.docker.compose.project=$restore_project")
[[ -z "$existing_containers" && -z "$existing_volumes" ]] || {
    echo "ERROR: проект восстановления '$restore_project' уже существует. Выбери другое имя ALPTRACK_RESTORE_PROJECT." >&2
    exit 1
}

source_id=$("${LAB4_DC[@]}" ps -q db)
[[ -n "$source_id" ]] || { echo 'ERROR: основной контейнер db не запущен' >&2; exit 1; }
source_volume=$(lab4_container_volume "$source_id")
[[ -n "$source_volume" ]] || { echo 'ERROR: исходный volume не найден' >&2; exit 1; }

"${LAB4_RDC[@]}" config --quiet
"${LAB4_RDC[@]}" up -d db
restored_id=$("${LAB4_RDC[@]}" ps -q db)
[[ -n "$restored_id" ]] || { echo 'ERROR: контейнер восстановления не создался' >&2; exit 1; }
restore_volume=$(lab4_container_volume "$restored_id")
[[ -n "$restore_volume" && "$restore_volume" != "$source_volume" ]] || {
    echo 'ERROR: исходный и восстановленный volume совпадают! Восстановление отменено.' >&2
    exit 1
}

echo "Основной volume: $source_volume"
echo "НОВЫЙ volume:   $restore_volume"
for _ in $(seq 1 45); do
    state=$("${LAB4_DOCKER[@]}" inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{end}}' "$restored_id")
    [[ "$state" == healthy ]] && break
    [[ "$state" == unhealthy ]] && { echo 'ERROR: восстановительная PostgreSQL unhealthy' >&2; exit 1; }
    sleep 2
done
[[ "$state" == healthy ]] || { echo 'ERROR: PostgreSQL не стала healthy' >&2; exit 1; }

"${LAB4_RDC[@]}" exec -T db sh -euc \
    'exec pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists --no-owner --no-privileges --single-transaction --exit-on-error' < "$backup_file"

# Проверяем не только старт контейнера, но и восстановленные записи.
source_counts=$("${LAB4_DC[@]}" exec -T db sh -euc \
    'exec psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Atc "SELECT (SELECT count(*) FROM users), (SELECT count(*) FROM mountains), (SELECT count(*) FROM ascents)"')
restored_counts=$("${LAB4_RDC[@]}" exec -T db sh -euc \
    'exec psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Atc "SELECT (SELECT count(*) FROM users), (SELECT count(*) FROM mountains), (SELECT count(*) FROM ascents)"')

echo "Записи сейчас (users/mountains/ascents): исходная=$source_counts; восстановленная=$restored_counts"
# Если база изменилась после backup, числа могут отличаться; не изменяем ни одну базу для выравнивания.
if [[ "$source_counts" != "$restored_counts" ]]; then
    echo 'WARNING: количества различаются. Сравни с данными НА МОМЕНТ создания backup.' >&2
fi

"${LAB4_RDC[@]}" down
"${LAB4_RDC[@]}" up -d db
restored_id=$("${LAB4_RDC[@]}" ps -q db)
for _ in $(seq 1 45); do
    state=$("${LAB4_DOCKER[@]}" inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{end}}' "$restored_id")
    [[ "$state" == healthy ]] && break
    [[ "$state" == unhealthy ]] && { echo 'ERROR: PostgreSQL unhealthy после пересоздания' >&2; exit 1; }
    sleep 2
done
[[ "$state" == healthy ]] || { echo 'ERROR: PostgreSQL не готова после пересоздания' >&2; exit 1; }
"${LAB4_RDC[@]}" exec -T db sh -euc \
    'exec psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Atc "SELECT count(*) FROM users"'
echo "Готово: новый том $restore_volume сохранён после пересоздания контейнера."
echo "Для очистки только тестового проекта используй команду docker compose --env-file lab4-compose.env -p $restore_project -f compose.yaml down -v"
