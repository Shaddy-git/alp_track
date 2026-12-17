#!/usr/bin/env python3
"""End-to-end staging smoke test using only Python stdlib."""
import json
import secrets
import sys
import time
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

BASE = 'http://127.0.0.1:8002'
EXPECTED = sys.argv[1]


def api(path, method='GET', payload=None, token=None):
    headers = {'Accept': 'application/json'}
    data = None
    if payload is not None:
        data = json.dumps(payload).encode('utf-8')
        headers['Content-Type'] = 'application/json'
    if token:
        headers['Authorization'] = f'Bearer {token}'
    request = Request(BASE + path, data=data, headers=headers, method=method)
    with urlopen(request, timeout=5) as response:
        body = response.read().decode('utf-8')
        return response.status, json.loads(body)

last_error = None

for attempt in range(30):
    try:
        code, health = api('/health')
        if (
            code == 200
            and health.get('status') == 'ok'
            and health.get('database') == 'connected'
        ):
            break
        last_error = f'Unexpected health: {health}'

    except (HTTPError, URLError, OSError, ValueError) as exc:
        last_error = f'{type(exc).__name__}: {exc}'

    time.sleep(2)
else:
    raise SystemExit(f'FAIL: /health unavailable: {last_error}')

code, version = api('/version')
assert code == 200 and version.get('version') == EXPECTED, f'Wrong release version: {version}'

# Проверка доступности и содержимого Prometheus-метрик.
with urlopen(BASE + '/metrics', timeout=5) as response:
    metrics_body = response.read().decode('utf-8')
    assert response.status == 200, 'Metrics endpoint returned an error'

required_metrics = (
    'alptrack_http_requests_total',
    'alptrack_ascents_total',
)

missing_metrics = [
    metric for metric in required_metrics
    if metric not in metrics_body
]

assert not missing_metrics, (
    f'Missing Prometheus metrics: {missing_metrics}'
)
# Real user scenario: register, login, read protected mountain catalogue.
suffix = secrets.token_hex(6)
username = f'ci_{suffix}'
password = secrets.token_hex(18)
code, registered = api('/api/auth/register', 'POST', {
    'username': username,
    'email': f'{username}@example.invalid',
    'password': password,
    'experience_level': 1,
})
assert code == 201 and registered['user']['username'] == username, 'Registration failed'
code, logged_in = api('/api/auth/login', 'POST', {'username': username, 'password': password})
assert code == 200 and logged_in.get('access_token'), 'Login failed'
code, mountains = api('/api/mountains', token=logged_in['access_token'])
assert code == 200 and isinstance(mountains, list), 'Main user scenario failed'

print(
    f'PASS: health, metrics, release {EXPECTED[:12]}, '
    'registration, login, mountains API'
)
