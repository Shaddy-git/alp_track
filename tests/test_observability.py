def test_metrics_endpoint_returns_prometheus_metrics(client):
    response = client.get("/metrics")

    assert response.status_code == 200
    assert b"alptrack_http_requests_total" in response.data
    assert b"alptrack_http_request_duration_seconds" in response.data
    assert b"alptrack_ascents_total" in response.data


def test_request_id_is_returned(client):
    request_id = "lr8-test-001"

    response = client.get(
        "/health",
        headers={"X-Request-ID": request_id},
    )

    assert response.status_code == 200
    assert response.headers["X-Request-ID"] == request_id
