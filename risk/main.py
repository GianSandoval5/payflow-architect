"""Read-only monitoring endpoints and a separate, authenticated review console."""
import csv
from contextlib import asynccontextmanager
import io
import os
import secrets
import threading
from typing import Literal
from uuid import UUID

from fastapi import Depends, FastAPI, Header, HTTPException, Response
from fastapi.staticfiles import StaticFiles
from opentelemetry import trace
from opentelemetry.exporter.otlp.proto.http.trace_exporter import OTLPSpanExporter
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.resources import Resource
from opentelemetry.sdk.trace.export import BatchSpanProcessor
from prometheus_client import Gauge, generate_latest, CONTENT_TYPE_LATEST
from pydantic import BaseModel

from engine import connection, workers

token = os.environ["RISK_TOKEN"]
if len(token) < 24:
    raise RuntimeError("Set RISK_TOKEN to at least 24 random characters")

gauges = {name: Gauge("payflow_risk_" + name, name) for name in ("checked", "pending", "open", "oldest_seconds")}


@asynccontextmanager
async def lifespan(app):
    provider = None
    if os.getenv("OTEL_EXPORTER_OTLP_ENDPOINT"):
        provider = TracerProvider(resource=Resource.create({"service.name": "payflow-risk"}))
        provider.add_span_processor(BatchSpanProcessor(OTLPSpanExporter(timeout=3)))
        trace.set_tracer_provider(provider)
    stop = threading.Event()
    app.state.threads = workers(stop)
    try:
        yield
    finally:
        stop.set()
        for thread in app.state.threads:
            thread.join(timeout=8)
        if provider:
            provider.shutdown()


app = FastAPI(lifespan=lifespan, docs_url=None, redoc_url=None, openapi_url=None)


@app.middleware("http")
async def protect(request, call_next):
    response = await call_next(request)
    response.headers["Content-Security-Policy"] = "default-src 'self'; frame-ancestors 'none'; base-uri 'none'"
    response.headers["Cache-Control"] = "no-store"
    return response


def admin(authorization: str = Header(default="")):
    if not secrets.compare_digest(authorization.encode(), ("Bearer " + token).encode()):
        raise HTTPException(401, "Acceso restringido")


def counters(db):
    return db.execute("""
        SELECT count(c.id) AS checked, count(*) FILTER (WHERE c.id IS NULL) AS pending,
          count(*) FILTER (WHERE cardinality(reasons)>0 AND decision IS NULL) AS open,
          coalesce(max(extract(epoch FROM now()-happened)) FILTER (WHERE c.id IS NULL),0)::int AS oldest_seconds
        FROM risk_outbox o LEFT JOIN risk_checks c USING (id)
    """).fetchone()


@app.get("/health")
def health():
    with connection() as db:
        db.execute("SELECT 1 FROM risk_outbox LIMIT 0")
    if not all(t.is_alive() for t in app.state.threads):
        raise HTTPException(503, "Worker stopped")
    return {"ready": True}


@app.get("/metrics")
def metrics():
    with connection() as db:
        for name, value in counters(db).items():
            gauges[name].set(value)
    return Response(content=generate_latest(), media_type=CONTENT_TYPE_LATEST)


ALERTS = """
    SELECT id, happened, cents, reasons, decision, reviewed
    FROM risk_outbox JOIN risk_checks USING(id)
    WHERE cardinality(reasons)>0
    ORDER BY (decision IS NULL) DESC, seq DESC
"""


@app.get("/api/alerts", dependencies=[Depends(admin)])
def summary():
    with connection() as db:
        return {"totals": counters(db), "alerts": db.execute(ALERTS+" LIMIT 100").fetchall()}


class Review(BaseModel):
    decision: Literal["dismissed", "escalated"]


@app.post("/api/alerts/{ident}", dependencies=[Depends(admin)])
def decide(ident: UUID, body: Review):
    with connection() as db:
        result = db.execute("""
            UPDATE risk_checks SET decision=%s, reviewed=now()
            WHERE id=%s AND decision IS NULL AND cardinality(reasons)>0 RETURNING id,decision
        """, (body.decision, ident)).fetchone()
        if not result:
            raise HTTPException(409, "La alerta ya cambió o no existe")
        return result


@app.get("/api/report.csv", dependencies=[Depends(admin)])
def report():
    output = io.StringIO()
    writer = csv.writer(output)
    writer.writerow(["id","fecha","centimos","motivos","decision","revision"])
    with connection() as db:
        for row in db.execute(ALERTS):
            writer.writerow([row["id"], row["happened"], row["cents"], "|".join(row["reasons"]),
                             row["decision"], row["reviewed"]])
    return Response(output.getvalue(), media_type="text/csv",
                    headers={"Content-Disposition": 'attachment; filename="alertas.csv"'})


app.mount("/", StaticFiles(directory="static", html=True), name="dashboard")
