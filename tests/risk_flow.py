"""Exercise the full outbox path in two stages, while Kafka is down and after it recovers."""
import json
import os
from pathlib import Path
import sys
import time
import urllib.request
import urllib.error
from api import new_user, send, balance

URL = "http://127.0.0.1:8090"
TOKEN = os.environ["RISK_TOKEN"]
state = Path(os.getenv("RISK_TEST_FILE", "test-results/risk.json"))


def get(path, token=TOKEN, decision=None, status=200):
    headers = {"Authorization": "Bearer " + token, "Content-Type": "application/json"}
    body = json.dumps({"decision": decision}).encode() if decision else None
    try:
        response = urllib.request.urlopen(urllib.request.Request(URL + path, body, headers), timeout=8)
    except urllib.error.HTTPError as exc:
        response = exc
    assert response.status == status, (path, response.status, status)
    text = response.read().decode()
    return text if path.endswith("csv") or path == "/metrics" else json.loads(text)


def outage():
    assert get("/api/alerts", "incorrect", status=401)
    _, cookie = new_user()
    target, other = new_user()
    ids = []
    for cents in (51000, 100, 100, 100, 100):
        code, data, _ = send(cookie, target, cents)
        assert code == 201, (code, data)
        ids.append(data["id"])
    assert (balance(cookie),balance(other)) == (48600,151400)
    assert get("/api/alerts")["totals"]["pending"] >= 5
    state.parent.mkdir(parents=True,exist_ok=True)
    state.write_text(json.dumps(ids))
    print("OK · 5 payments with Kafka unavailable, no missed debits")


def verify():
    ids = json.loads(state.read_text())
    for _ in range(90):
        data = get("/api/alerts")
        if data["totals"]["pending"] == 0:
            break
        time.sleep(1)
    else:
        raise AssertionError(data["totals"])
    matches = {e["id"]:e for e in data["alerts"] if e["id"] in ids}
    assert len(matches) == 2, matches
    assert matches[ids[0]]["reasons"] == ["HIGH_AMOUNT"]
    assert matches[ids[-1]]["reasons"] == ["VELOCITY"]
    path = "/api/alerts/" + ids[0]
    get(path, "bad", "dismissed", 401)
    get(path, decision="escalated")
    get(path, decision="dismissed", status=409)
    report = get("/api/report.csv")
    assert report.count(ids[0]) == 1 and "escalated" in report
    assert "payflow_risk_pending 0.0" in get("/metrics")
    print("OK · recovered both rules, authorized review, conflict, CSV and metrics")


def browser():
    from playwright.sync_api import sync_playwright, expect
    with sync_playwright() as p:
        b = p.chromium.launch()
        page = b.new_page()
        page.goto(URL)
        page.locator("#key").fill(TOKEN)
        page.locator("form button").click()
        expect(page.locator("#summary")).to_contain_text("Analizadas")
        expect(page.locator("#empty")).to_be_hidden()
        expect(page.locator("#list")).to_contain_text("Monto alto")
        expect(page.locator("#list")).to_contain_text("Frecuencia alta")
        page.on("dialog", lambda prompt: prompt.accept())
        page.get_by_role("button", name="Descartar").first.click()
        expect(page.locator("#list")).to_contain_text("Descartada")
        with page.expect_download() as download:
            page.locator("#csv").click()
        assert download.value.suggested_filename=="alertas.csv"
        page.locator("#exit").click()
        expect(page.locator("#key")).to_be_visible()
        b.close()
        print("OK · dashboard review and download")


if __name__ == "__main__":
    {"outage":outage,"verify":verify,"browser":browser}[sys.argv[1]]()
