import json
import logging
import os
import re
import sys
import time
import uuid
from datetime import datetime, timezone

from flask import Response, g, request
from prometheus_client import (
    CONTENT_TYPE_LATEST,
    CollectorRegistry,
    Counter,
    Gauge,
    Histogram,
    REGISTRY,
    generate_latest,
    multiprocess,
)
from sqlalchemy import func

from extensions import db
from models.ascent import Ascent


HTTP_REQUESTS = Counter(
    "alptrack_http_requests",
    "Total HTTP requests handled by AlpTrack",
    ["method", "endpoint", "status_code"],
)

HTTP_REQUEST_DURATION = Histogram(
    "alptrack_http_request_duration_seconds",
    "HTTP request duration in seconds",
    ["method", "endpoint"],
)

HTTP_REQUESTS_IN_PROGRESS = Gauge(
    "alptrack_http_requests_in_progress",
    "Number of HTTP requests currently being processed",
    multiprocess_mode="livesum",
)

ASCENTS_TOTAL = Gauge(
    "alptrack_ascents_total",
    "Total number of ascents stored in the database",
    multiprocess_mode="mostrecent",
)


class JsonFormatter(logging.Formatter):
    """Форматирование журналов в JSON."""

    def format(self, record):
        entry = {
            "timestamp": datetime.fromtimestamp(
                record.created,
                tz=timezone.utc,
            ).isoformat(timespec="milliseconds"),
            "level": record.levelname,
            "logger": record.name,
            "message": record.getMessage(),
        }

        event_fields = getattr(record, "event_fields", {})
        if isinstance(event_fields, dict):
            entry.update(event_fields)

        return json.dumps(entry, ensure_ascii=False)


def init_observability(app):
    """Подключение журналирования и метрик к Flask."""

    logger = app.logger
    logger.handlers.clear()

    handler = logging.StreamHandler(sys.stdout)
    handler.setFormatter(JsonFormatter())

    logger.addHandler(handler)
    logger.setLevel(logging.INFO)
    logger.propagate = False

    @app.before_request
    def before_request():
        incoming_id = request.headers.get("X-Request-ID", "")

        if re.fullmatch(r"[A-Za-z0-9._-]{1,64}", incoming_id):
            request_id = incoming_id
        else:
            request_id = uuid.uuid4().hex

        g.request_id = request_id
        g.request_started_at = time.perf_counter()
        g.skip_observability = request.path == "/metrics"

        if not g.skip_observability:
            HTTP_REQUESTS_IN_PROGRESS.inc()

    @app.after_request
    def after_request(response):
        response.headers["X-Request-ID"] = getattr(
            g, "request_id", ""
        )

        if not getattr(g, "skip_observability", False):
            duration = time.perf_counter() - g.request_started_at

            endpoint = (
                request.url_rule.rule
                if request.url_rule
                else "unmatched"
            )

            status = response.status_code

            HTTP_REQUESTS.labels(
                method=request.method,
                endpoint=endpoint,
                status_code=str(status),
            ).inc()

            HTTP_REQUEST_DURATION.labels(
                method=request.method,
                endpoint=endpoint,
            ).observe(duration)

            HTTP_REQUESTS_IN_PROGRESS.dec()

            level = (
                logging.ERROR if status >= 500
                else logging.WARNING if status >= 400
                else logging.INFO
            )

            logger.log(
                level,
                "http_request",
                extra={
                    "event_fields": {
                        "event_type": "http_request",
                        "request_id": g.request_id,
                        "operation": endpoint,
                        "method": request.method,
                        "status_code": status,
                        "result": (
                            "success" if status < 400 else "error"
                        ),
                        "duration_ms": round(duration * 1000, 3),
                    }
                },
            )

        return response

    @app.get("/metrics")
    def metrics_endpoint():
        try:
            total = (
                db.session.query(func.count(Ascent.id)).scalar() or 0
            )
            ASCENTS_TOTAL.set(total)

        except Exception:
            db.session.rollback()
            logger.error(
                "business_metric_collection_failed",
                extra={
                    "event_fields": {
                        "event_type": "metric_collection_error"
                    }
                },
            )

        if os.getenv("PROMETHEUS_MULTIPROC_DIR"):
            registry = CollectorRegistry()
            multiprocess.MultiProcessCollector(registry)
        else:
            registry = REGISTRY

        return Response(
            generate_latest(registry),
            content_type=CONTENT_TYPE_LATEST,
        )
