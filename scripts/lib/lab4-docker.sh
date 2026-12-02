#!/usr/bin/env bash
# Общие параметры Docker Compose ЛР4. Подключать через source из bash-скриптов.
lab4_init() {
    LAB4_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
    cd "$LAB4_ROOT"

    if docker info >/dev/null 2>&1; then
        LAB4_DOCKER=(docker)
    elif command -v sudo >/dev/null 2>&1 && sudo docker info >/dev/null 2>&1; then
        LAB4_DOCKER=(sudo docker)
    else
        echo "ERROR: Docker не запущен или нет прав на docker socket" >&2
        return 1
    fi

    LAB4_COMMON=(--project-directory "$LAB4_ROOT")
    if [[ -f "$LAB4_ROOT/lab4-compose.env" ]]; then
        LAB4_COMMON+=(--env-file "$LAB4_ROOT/lab4-compose.env")
    fi

    LAB4_DC=("${LAB4_DOCKER[@]}" compose "${LAB4_COMMON[@]}" -f "$LAB4_ROOT/compose.yaml")
    LAB4_PROJECT=$("${LAB4_DC[@]}" config --format json | python3 -c 'import json,sys; print(json.load(sys.stdin)["name"])')
    [[ -n "$LAB4_PROJECT" ]] || { echo "ERROR: Не определено имя Compose-проекта" >&2; return 1; }
}

lab4_test_compose() {
    LAB4_TEST_PROJECT="${LAB4_PROJECT}_ci"
    LAB4_TDC=("${LAB4_DOCKER[@]}" compose "${LAB4_COMMON[@]}" -p "$LAB4_TEST_PROJECT" -f "$LAB4_ROOT/compose.test.yaml")
}

lab4_restore_compose() {
    local restore_project="$1"
    [[ "$restore_project" != "$LAB4_PROJECT" ]] || { echo 'ERROR: нельзя восстанавливать в основной проект' >&2; return 1; }
    [[ "$restore_project" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || { echo 'ERROR: некорректное имя проекта восстановления' >&2; return 1; }
    LAB4_RDC=("${LAB4_DOCKER[@]}" compose "${LAB4_COMMON[@]}" -p "$restore_project" -f "$LAB4_ROOT/compose.yaml")
}

lab4_container_volume() {
    local container_id="$1"
    "${LAB4_DOCKER[@]}" inspect "$container_id" \
        --format '{{range .Mounts}}{{if and (eq .Type "volume") (eq .Destination "/var/lib/postgresql/data")}}{{.Name}}{{end}}{{end}}'
}
