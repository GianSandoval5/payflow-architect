"""Check live Prometheus targets, a provisioned dashboard and a published OTLP trace."""
import base64
import json
import os
import time
import urllib.request


def fetch(port, path, auth=False):
    req = urllib.request.Request(f"http://127.0.0.1:{port}{path}")
    if auth:
        base = base64.b64encode(f"admin:{os.environ['GRAFANA_PASSWORD']}".encode()).decode()
        req.add_header("Authorization", "Basic " + base)
    with urllib.request.urlopen(req,timeout=4) as response:
        return json.load(response)


def ready():
    targets = fetch(9090, "/api/v1/targets")["data"]["activeTargets"]
    assert {t["labels"]["job"] for t in targets if t["health"]=="up"} >= {"gateway","risk"}, "targets"
    dashboard = fetch(3000, "/api/dashboards/uid/payflow", True)["dashboard"]
    assert len(dashboard["panels"]) == 8, "dashboard"
    rules = fetch(9090,"/api/v1/rules")["data"]["groups"]
    assert any(g["name"]=="payflow" and len(g["rules"])==3 for g in rules), "rules"
    traces = fetch(16686,"/api/traces?service=payflow-risk&limit=100")["data"]
    assert any({"outbox.send","risk.evaluate"} <= {s["operationName"] for s in t["spans"]}
               for t in traces), "trace across Kafka"


for attempt in range(45):
    try:
        ready()
        print("OK · 2 targets, 8 panels, 3 rules and an end-to-end risk trace")
        break
    except (OSError, AssertionError, ValueError, KeyError) as exc:
        if attempt==44:
            raise
        time.sleep(2)
