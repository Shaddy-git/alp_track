#!/bin/sh
set -eu

export PROMETHEUS_MULTIPROC_DIR="${PROMETHEUS_MULTIPROC_DIR:-/tmp/prometheus-multiproc}"

mkdir -p "$PROMETHEUS_MULTIPROC_DIR"

find "$PROMETHEUS_MULTIPROC_DIR" \
    -mindepth 1 -maxdepth 1 -type f -delete

exec gunicorn \
    --config /app/backend/gunicorn.conf.py \
    --no-control-socket \
    --workers 2 \
    --bind 0.0.0.0:8000 \
    --error-logfile - \
    "app:create_app()"
