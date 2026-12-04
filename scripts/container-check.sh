#!/usr/bin/env bash
set -Eeuo pipefail
source "$(dirname "$0")/lib/lab4-docker.sh"
lab4_init
lab4_test_compose

fail() { echo "ERROR: $*" >&2; exit 1; }
wait_healthy() {
    local cid="$1" service="$2" state=""
    [[ -n "$cid" ]] || fail "Контейнер $service не запущен"
    for _ in $(seq 1 45); do
        state=$("${LAB4_DOCKER[@]}" inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{end}}' "$cid" 2>/dev/null || true)
        echo "$service: ${state:-starting}"
        [[ "$state" == healthy ]] && return 0
        if [[ "$state" == unhealthy ]]; then
            "${LAB4_DOCKER[@]}" logs --tail 40 "$cid" >&2
            fail "$service получил unhealthy"
        fi
        sleep 2
    done
    "${LAB4_DOCKER[@]}" logs --tail 40 "$cid" >&2
    fail "$service не стал healthy за время проверки"
}
CI_STAGE="${ALPTRACK_CI_STAGE:-all}"

case "$CI_STAGE" in
    all|build|migrate|test) ;;
    *) fail "Неизвестный этап CI: $CI_STAGE" ;;
esac

printf '===== ALPTRACK LAB4 CONTAINER CHECK =====\n'
echo '[1/8] Проверка Compose и изоляции'
"${LAB4_DC[@]}" config --quiet
"${LAB4_TDC[@]}" config --quiet
MAIN_JSON=$("${LAB4_DC[@]}" config --format json)
TEST_JSON=$("${LAB4_TDC[@]}" config --format json)

# Анализ реальной Docker Compose-конфигурации, а не поиск фиксированных имён в YAML.
MAIN_IMAGE=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["services"]["app"]["image"])' <<< "$MAIN_JSON")
TEST_IMAGE=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["services"]["test-runner"]["image"])' <<< "$TEST_JSON")
APP_PORT=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["services"]["app"]["ports"][0]["published"])' <<< "$MAIN_JSON")
TEST_VOLUME=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["volumes"]["test_postgres_data"]["name"])' <<< "$TEST_JSON")

python3 - <(printf '%s\n' "$MAIN_JSON") <(printf '%s\n' "$TEST_JSON") <<'PYCONFIG'
import json, sys
from urllib.parse import urlsplit
with open(sys.argv[1]) as f:
    main = json.load(f)
with open(sys.argv[2]) as f:
    test = json.load(f)
assert main["name"] != test["name"], "main и test project совпадают"
for cfg, dbservice, volume in [(main, "db", "postgres_data"), (test, "test-db", "test_postgres_data")]:
    s = cfg["services"]
    assert not s[dbservice].get("ports"), "Порт PostgreSQL опубликован наружу"
    assert s[dbservice].get("healthcheck"), "Нет healthcheck БД"
    assert cfg["volumes"][volume]["name"].startswith(cfg["name"] + "_"), "Volume не изолирован проектом"
    assert not cfg["volumes"][volume].get("external"), "Внешний volume запрещён для проверки"
    assert any(v.get("target") == "/var/lib/postgresql/data" and v.get("type") == "volume" for v in s[dbservice]["volumes"]), "Не подключён PGDATA volume"
    assert not s[dbservice].get("container_name"), "Фиксированное имя контейнера БД"
    for service in s.values():
        assert not service.get("container_name"), "Фиксированное имя контейнера"
        assert service.get("healthcheck") or service.get("image", "").endswith("-test:0.1.0") or service.get("build"), "Проверь healthcheck"
        img = service.get("image", "")
        assert not img.endswith(":latest") and ":" in img, "Незакреплённая версия образа"
app = main["services"]["app"]
assert app.get("healthcheck"), "Нет healthcheck приложения"
ports = app.get("ports", [])
assert len(ports) == 1 and ports[0].get("host_ip") == "127.0.0.1" and int(ports[0].get("target")) == 8000, "Порт приложения должен публиковаться только на localhost"
assert app.get("depends_on", {}).get("db", {}).get("condition") == "service_healthy"
assert all(main["services"][n].get("mem_limit") and main["services"][n].get("pids_limit") for n in ("app","db"))
assert urlsplit(app["environment"]["DATABASE_URL"]).hostname == "db", "Основное приложение должно использовать только контейнерную БД host=db"
t = test["services"]["test-runner"]["environment"]
u = urlsplit(t["TEST_DATABASE_URL"])
assert u.hostname == "test-db" and u.path == "/alptrack_test", "Тесты должны работать только с test-db/alptrack_test"
assert t["DATABASE_URL"] == t["TEST_DATABASE_URL"], "Миграции и тесты должны обращаться к одной тестовой БД"
PYCONFIG

if [[ "$CI_STAGE" == all || "$CI_STAGE" == build ]]; then
printf '[2/8] Анализ Dockerfile\n'
for file in Dockerfile Dockerfile.test; do
    grep -Eq '^USER[[:space:]]+app$' "$file" || fail "$file: нет USER app"
done
if grep -RniE '(^|[[:space:]])(FROM|image:)[[:space:]]+[^[:space:]]*:latest([[:space:]]|$)' Dockerfile Dockerfile.test compose.yaml compose.test.yaml; then
    fail 'Запрещён тег latest'
fi

printf '[3/8] Сборка образов\n'
# "${LAB4_DC[@]}" build app
# "${LAB4_TDC[@]}" build test-runner

if [[ "${ALPTRACK_CI_CACHE:-0}" == "1" ]]; then

    docker buildx create --name alptrack-ci-builder --driver docker-container --use
    docker buildx inspect --bootstrap

    build_cached() {
        local image="$1"
        local dockerfile="$2"
        local cache_name="$3"

        docker buildx build --builder alptrack-ci-builder --file "$dockerfile" --tag "$image" --cache-from "type=local,src=/buildx-cache/$cache_name" --cache-to "type=local,dest=/buildx-cache/${cache_name}-new,mode=max" --pull --load "$PWD"

        rm -rf "/buildx-cache/$cache_name"
        mv "/buildx-cache/${cache_name}-new" "/buildx-cache/$cache_name"
    }

    build_cached "$MAIN_IMAGE" Dockerfile app
    build_cached "$TEST_IMAGE" Dockerfile.test test

else

    "${LAB4_DC[@]}" build app
    "${LAB4_TDC[@]}" build test-runner

fi


printf '[4/8] Проверка непривилегированного пользователя и секретов\n'
[[ "$("${LAB4_DOCKER[@]}" image inspect --format '{{.Config.User}}' "$MAIN_IMAGE")" == app ]] || fail 'Основной образ не USER app'
[[ "$("${LAB4_DOCKER[@]}" image inspect --format '{{.Config.User}}' "$TEST_IMAGE")" == app ]] || fail 'Тестовый образ не USER app'
for image in "$MAIN_IMAGE" "$TEST_IMAGE"; do
    IMAGE_ENV=$("${LAB4_DOCKER[@]}" image inspect --format '{{json .Config.Env}}' "$image")
    if grep -Eq 'DATABASE_URL|SECRET_KEY|JWT_SECRET_KEY|POSTGRES_PASSWORD' <<< "$IMAGE_ENV"; then
        fail "Секретные переменные зашиты в образ $image"
    fi
    "${LAB4_DOCKER[@]}" run --rm --network none --entrypoint sh "$image" \
        -c 'test ! -e /app/.env && test ! -e /app/.env.test && test ! -e /app/docker-config' || fail "В образ попали локальные конфигурации: $image"
done

fi

if [[ "$CI_STAGE" == all || "$CI_STAGE" == migrate ]]; then
printf '[5/8] Запуск основной PostgreSQL, миграций и приложения\n'
"${LAB4_DC[@]}" up -d db
MAIN_DB_ID=$("${LAB4_DC[@]}" ps -q db)
wait_healthy "$MAIN_DB_ID" db
"${LAB4_DC[@]}" run --rm --no-deps --workdir /app app python -m flask --app manage.py db upgrade
"${LAB4_DC[@]}" up -d app
MAIN_APP_ID=$("${LAB4_DC[@]}" ps -q app)
wait_healthy "$MAIN_APP_ID" app
[[ "$("${LAB4_DC[@]}" exec -T app id -u)" != 0 ]] || fail 'Приложение работает от root'

MAIN_DB_VOLUME=$(lab4_container_volume "$MAIN_DB_ID")
[[ -n "$MAIN_DB_VOLUME" ]] || fail 'Не найден PostgreSQL volume'
[[ -z "$("${LAB4_DOCKER[@]}" inspect "$MAIN_DB_ID" --format '{{range .NetworkSettings.Ports}}{{if .}}{{.}}{{end}}{{end}}')" ]] || fail 'PostgreSQL опубликована на хост'

HEALTH=$(curl -fsS "http://127.0.0.1:$APP_PORT/health") || fail 'Не отвечает /health'
python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["status"]=="ok" and d["database"]=="connected"' "$HEALTH" || fail '/health не прошёл'
[[ "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$APP_PORT/")" == 200 ]] || fail 'Frontend не отвечает HTTP 200'

fi

if [[ "$CI_STAGE" == all || "$CI_STAGE" == test ]]; then
    MAIN_DB_ID=$("${LAB4_DC[@]}" ps -q db)
    [[ -n "$MAIN_DB_ID" ]] || fail "Основная БД не запущена"
    MAIN_DB_VOLUME=$(lab4_container_volume "$MAIN_DB_ID")
echo '[6/8] Подготовка изолированного тестового проекта'
[[ -z "$("${LAB4_TDC[@]}" ps -aq)" ]] || fail 'Тестовый контейнер уже существует; проверь прежде чем удалить'
if "${LAB4_DOCKER[@]}" volume inspect "$TEST_VOLUME" >/dev/null 2>&1; then
    fail "Тестовый volume $TEST_VOLUME уже существует; не удаляем автоматически"
fi
TEST_STARTED=1
cleanup() {
    local result=$?
    trap - EXIT
    if [[ "${TEST_STARTED:-0}" == 1 ]]; then
        echo "Удаляем только временный тестовый проект $LAB4_TEST_PROJECT"
        "${LAB4_TDC[@]}" down -v --remove-orphans || true
    fi
    exit "$result"
}
trap cleanup EXIT

"${LAB4_TDC[@]}" up -d test-db
TEST_DB_ID=$("${LAB4_TDC[@]}" ps -q test-db)
wait_healthy "$TEST_DB_ID" test-db

echo '[7/8] Миграции, Ruff, Bandit, pytest и покрытие >=40%'
if [[ -n "${ALPTRACK_CI_REPORTS_DIR:-}" ]]; then
    mkdir -p "$ALPTRACK_CI_REPORTS_DIR"
    chmod 777 "$ALPTRACK_CI_REPORTS_DIR"

    "${LAB4_TDC[@]}" run --rm --no-deps \
        -v "$ALPTRACK_CI_REPORTS_DIR:/reports" \
        -e "PYTEST_ADDOPTS=-p no:cacheprovider --junitxml=/reports/pytest.xml" \
        test-runner
else
    "${LAB4_TDC[@]}" run --rm --no-deps test-runner
fi

echo '[8/8] Проверка исходного volume и API после тестов'
"${LAB4_DOCKER[@]}" volume inspect "$MAIN_DB_VOLUME" >/dev/null || fail 'Исходный volume исчез'
HEALTH=$(curl -fsS "http://127.0.0.1:$APP_PORT/health") || fail 'Основное приложение недоступно'
echo "Состояние основной БД: $HEALTH"

"${LAB4_TDC[@]}" down -v --remove-orphans
TEST_STARTED=0
trap - EXIT
printf '===== CONTAINER CHECK PASSED =====\n'

fi
