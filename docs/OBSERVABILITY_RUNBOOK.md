# Инструкция по диагностике и восстановлению AlpTrack

## 1. Назначение

Документ описывает порядок мониторинга, диагностики неисправностей
и восстановления работоспособности AlpTrack и связанных компонентов.

## 2. Состав инфраструктуры

| Узел | IP-адрес | Назначение |
|---|---|---|
| server1 | 192.168.241.10 | AlpTrack, PostgreSQL, Node Exporter, cAdvisor, Alloy |
| serverok2 | 192.168.241.11 | Prometheus, Grafana, Loki |

## 3. Проверка приложения

Проверка доступности:

    curl http://192.168.241.10:8001/health

Проверка версии:

    curl http://192.168.241.10:8001/version

Проверка контейнеров:

    cd ~/alp_track
    sudo docker compose --env-file lab4-compose.env ps

Просмотр журналов приложения:

    sudo docker compose --env-file lab4-compose.env logs --tail 100 app

## 4. Диагностика базы данных

Проверка состояния PostgreSQL:

    sudo docker compose --env-file lab4-compose.env ps db

Просмотр журналов:

    sudo docker compose --env-file lab4-compose.env logs --tail 100 db

Проверка подключения приложения к БД:

    curl http://127.0.0.1:8001/health

## 5. Проверка системы мониторинга

На serverok2:

    cd ~/lr8-monitoring
    sudo docker compose ps

Проверка Prometheus:

    curl http://192.168.241.11:9090/-/healthy

Проверка Loki:

    curl http://192.168.241.11:3100/ready

Проверка Grafana:

    curl http://192.168.241.11:3000/api/health

## 6. Проверка сборщиков метрик и журналов

На server1:

    sudo docker compose -p alptrack-observability -f compose.observability.yaml ps

Просмотр журналов Alloy:

    sudo docker logs --tail 100 lr8-alloy

Проверка Node Exporter:

    curl http://192.168.241.10:9100/metrics

Проверка cAdvisor:

    curl http://192.168.241.10:8080/metrics

## 7. Восстановление приложения

Если контейнер приложения остановлен:

    cd ~/alp_track
    sudo docker compose --env-file lab4-compose.env start app

Если приложение работает некорректно:

    sudo docker compose --env-file lab4-compose.env restart app

После восстановления:

    curl http://192.168.241.10:8001/health

## 8. Восстановление системы мониторинга

На serverok2:

    cd ~/lr8-monitoring
    sudo docker compose up -d

Проверить состояние:

    sudo docker compose ps

На server1 перезапустить сборщики:

    cd ~/alp_track
    sudo docker compose -p alptrack-observability -f compose.observability.yaml restart

## 9. Проверка после восстановления

После устранения неисправности необходимо убедиться, что:

- приложение отвечает на HTTP-запросы;
- PostgreSQL доступен;
- необходимые контейнеры находятся в рабочем состоянии;
- Prometheus получает метрики;
- Loki принимает журналы;
- Grafana отображает актуальные данные;
- правило AlpTrackDown возвращается в состояние Normal.

## 10. Меры предосторожности

- Не удалять постоянные Docker Volumes при обычном перезапуске.
- Не выполнять docker compose down -v без необходимости.
- Не хранить пароли и токены в Git.
- Не публиковать PostgreSQL и внутренние интерфейсы мониторинга
  в общедоступную сеть.
- Перед обновлением приложения проверять успешность CI.

## 11. Проверка прокси метрик Nginx

Nginx предоставляет Prometheus доступ только к endpoint /metrics.
Основное приложение AlpTrack остаётся доступным только через localhost.

Проверка метрик через прокси:

    curl http://192.168.241.10:8002/metrics

Ожидаемый HTTP-код: 200.

Проверка недоступности остальных API через прокси:

    curl -i http://192.168.241.10:8002/health

Ожидаемый HTTP-код: 404.

Проверка состояния прокси:

    sudo docker logs --tail 50 lr8-metrics-proxy

При необходимости перезапуск:

    sudo docker restart lr8-metrics-proxy

## 12. Проверка сбора метрик

В Prometheus должны иметь состояние UP следующие задания:

- prometheus;
- alptrack;
- node-exporter;
- cadvisor.

Проверка доступности Prometheus:

    curl http://192.168.241.11:9090/-/healthy
