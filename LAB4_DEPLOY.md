# ЛР №4 AlpTrack: единая контейнеризация для обоих участников

Этот пакет обновляет исходную реализацию **без изменения Flask-приложения и миграций**.
Созданные архивы и постоянные тома нельзя удалять без согласия владельца.
Новые конфигурационные файлы и пароли не должны попадать в Git.

## Что было исправлено

1. `compose.yaml` и `compose.test.yaml`: удалены фиксированные `container_name`, фиксированные имена сетей и volumes. Compose теперь создаёт изолированные ресурсы для каждого проекта, что нужно для ЛР №4 (restore) и ЛР №5 (CI).
2. Путь к конфигурации изменён с жёсткого `/etc/alp_track_docker` на `${ALPTRACK_CONFIG_DIR:-./docker-config}`. На сервере разрешено оставить `/etc/alp_track_docker`, у другого участника - локальную папку.
3. Внешний порт приложения задаётся `${ALPTRACK_APP_PORT:-8001}`. На твоём `alp-app` остался `127.0.0.1:8001`; рабочий Gunicorn на 8000 и Nginx на 80 не трогаем.
4. `.dockerignore` исключает `docker-config` и `lab4-compose.env` - секреты не попадут в слой `COPY . /app`.
5. `container-check.sh` проверяет фактическую конфигурацию Compose, собирает образы, выполняет миграции основного контейнера, тесты в отдельной PostgreSQL и удаляет **только** временный тестовый том.
6. Healthcheck PostgreSQL проверяет TCP `127.0.0.1`, а не только Unix socket: он не объявляет БД готовой во время временного сервера `initdb` до выполнения init SQL.
7. `container-backup.sh` больше не требует `pg_restore` на Ubuntu-хосте и обращается к контейнеру по имени службы `db`, а не `alp-track-db`.
8. Добавлен `container-restore-check.sh`: восстанавливает dump в **новый отдельный volume**, сравнивает счётчики записей, пересоздаёт только демонстрационный контейнер и повторно проверяет сохранность.

## 0. ВАЖНО: если контейнеры друга уже работали

Исходный Compose использовал постоянный том `alp_track_pgdata` и контейнер `alp-track-db`. Новый Compose **не подключит этот том автоматически**, чтобы избежать опасной совместной записи и проблем CI.

Прежде чем обновлять работающий Docker-стенд, сохраните его данные:

```bash
docker ps -a
docker volume ls
docker exec alp-track-db sh -c 'pg_dump -U "${POSTGRES_USER}" -d "${POSTGRES_DB}" -Fc --no-owner --no-acl' > "$HOME/alptrack_old_volume.dump"
```

Сделайте `pg_restore --list` и отдельное тестовое восстановление. Не используйте `docker compose down -v` для основного проекта. Старый volume останется существовать, пока его явно не удалят.

## 1. Настройка на своём Ubuntu-сервере

Предварительно требуется установленный и запущенный Docker Engine, Docker Compose v2, `python3`, `curl` и GNU Make. Скрипты умеют пользоваться `sudo docker`, если прямой доступ недоступен. Команды выполнять в корне проекта.

```bash
cp lab4-compose.env.example lab4-compose.env
cp -a docker-config.example docker-config
chmod 700 docker-config
chmod 600 docker-config/*.env
```
SQL-файлам первоначальной инициализации PostgreSQL необходимо отдельно предоставить права чтения для пользователя `postgres` внутри контейнера. Назначение всем SQL-файлам прав `600` может привести к ошибке `Permission denied`

Отредактируйте значения в `docker-config/postgres.env`, `docker-config/app.env`, `docker-config/01-create-app-user.sql`, а также в `test-postgres.env`, `test-app.env`, `02-create-test-db.sql`:
- `REPLACE_WITH_STRONG_POSTGRES_PASSWORD` и тестовый вариант - уникальные пароли администратора PostgreSQL;
- `REPLACE_WITH_APP_PASSWORD` - **одинаковый** пароль в `app.env` и `01-create-app-user.sql`;
- `REPLACE_WITH_TEST_APP_PASSWORD` - **одинаковый** пароль в `test-app.env` и `02-create-test-db.sql`;
- `SECRET_KEY` и `JWT_SECRET_KEY` - независимые длинные случайные строки. Например, `python3 -c 'import secrets; print(secrets.token_hex(32))'` дважды;
- не меняйте `@db:5432/appdb` и `@test-db:5432/alptrack_test` на `localhost` или адрес сервера `alp-db`. Используйте URL-кодирование для спецсимволов в паролях URL.

`lab4-compose.env` (игнорируется Git) задаёт имя проекта, путь к конфигурации и внешний порт. Если используете серверный каталог `/etc/alp_track_docker`, укажите в `lab4-compose.env`: `ALPTRACK_CONFIG_DIR=/etc/alp_track_docker` и убедитесь, что там есть все ШЕСТЬ файлов конфигурации.

У каждого участника может быть свой конфигурационный путь и порт, но один и тот же Compose/Dockerfile. Изменять приложение при переносе не нужно.

## 2. Предварительная проверка и запуск

```bash
sudo ss -lntp | grep ':8001 ' || true
docker compose --env-file lab4-compose.env config --quiet
make container-check
```

`make container-check` самостоятельно:
1. проверит безопасность обоих Compose;
2. соберёт два Python-образа;
3. запустит основную контейнерную PostgreSQL в отдельном volume;
4. применит **все** Alembic-миграции в основной контейнерной БД;
5. запустит Flask/Gunicorn и проверит `/health` и `/`;
6. поднимет отдельный `test-db`, применит миграции, выполнит Ruff, Bandit и pytest с порогом покрытия 40%;
7. удалит только тестовое окружение с его volume и повторно проверит основное приложение.

После успешной проверки:

```bash
curl http://127.0.0.1:8001/health
docker compose --env-file lab4-compose.env ps
```

Если выбран другой порт, подставьте его вместо 8001. С Windows доступ к `alp-app` через SSH-туннель:
`ssh -L 8001:127.0.0.1:8001 alp-track-app@192.168.80.155` - затем браузер `http://localhost:8001`.

## 3. Backup и восстановление в новый Docker volume

```bash
make container-backup
make container-restore-check BACKUP_FILE=/абсолютный/путь/к/файлу.dump
```

Первый скрипт печатает путь к резервной копии (по умолчанию внутри `backups/container` - исключён Git). Второй проверяет, что восстановление не направлено в основной проект и что том действительно новый. Он оставляет проверочный volume для демонстрации. **ВНИМАНИЕ:** если база изменилась после создания backup, число записей исходной и восстановленной БД может отличаться -

 сравнивать нужно данные на момент резервирования.

`make container-restore-check` может использовать имя проекта из `ALPTRACK_RESTORE_PROJECT`, по умолчанию `<основной_проект>_restore`. При повторном запуске он ОТКАЖЕТСЯ перезаписать существующий тестовый том.

## 4. Что не меняем

- Действующий Nginx и Gunicorn под systemd на `alp-app`.
- Сервер PostgreSQL `alp-db` (192.168.20.143), его рабочую базу `appdb` и секреты `/etc/myapp/app.env`.
- Flask, файлы миграций и тестовую бизнес-логику.

## 5. Для друга после Git pull

1. Сначала сохранить backup **старого volume** при наличии данных.
2. Обновить tracked-файлы через Git.
3. Создать свои `lab4-compose.env` и `docker-config` из шаблонов либо указать существующий `/etc/alp_track_docker`.
4. Проверить `docker compose --env-file lab4-compose.env config --quiet`.
5. Выполнить `make container-check`, затем отдельно backup/restore по необходимости.

На разных Docker-хостах одинаковое `COMPOSE_PROJECT_NAME` не конфликтует. На одном хосте для нескольких копий следует использовать разные имена и разные порты. Не переносите в Git файлы с реальными секретами.

## Ограничения проведённой проверки

Изучены исходные файлы Git-архива, выполнена статическая проверка YAML и Bash. **Реальный Docker Engine и локальные secret-файлы в среде анализа отсутствуют**, поэтому успешная сборка, миграции и тесты на ваших Ubuntu-хостах ещё требуют выполнения на реальном стенде.
