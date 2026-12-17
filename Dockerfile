# Фиксированная версия Python


FROM python:3.14.10-slim-bookworm

ARG SECURITY_REFRESH=2026-12-16

RUN echo "Debian security refresh: ${SECURITY_REFRESH}" && \
    apt-get update && \
    apt-get upgrade -y && \
    rm -rf /var/lib/apt/lists/*

LABEL org.opencontainers.image.title="AlpTrack" \
      org.opencontainers.image.version="0.1.0" \
      org.opencontainers.image.description="AlpTrack application - Laboratory Work 4"




# Настройки Python
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PROMETHEUS_MULTIPROC_DIR=/tmp/prometheus-multiproc \
    PIP_DISABLE_PIP_VERSION_CHECK=1

# Рабочая директория
WORKDIR /app

# Создание непривилегированного пользователя
RUN groupadd --system app && \
    useradd --system \
      --gid app \
      --home-dir /app \
      --no-create-home \
      --shell /usr/sbin/nologin \
      app

# Установка зависимостей
COPY requirements.txt /app/requirements.txt

RUN pip install --no-cache-dir -r requirements.txt

RUN python -m pip uninstall -y setuptools wheel pip

# Копирование проекта
COPY --chown=app:app . /app
RUN install -d -o app -g app /tmp/prometheus-multiproc && \
    chmod 755 /app/scripts/start-app.sh
# Переход в каталог backend
WORKDIR /app/backend

# Запуск от непривилегированного пользователя
USER app

# Порт приложения
EXPOSE 8000

# Корректная обработка сигнала остановки
STOPSIGNAL SIGTERM

# Запуск Gunicorn
CMD ["/app/scripts/start-app.sh"]
