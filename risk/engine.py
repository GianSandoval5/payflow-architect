"""Post-settlement screening. Kafka carries an identifier, never a name or a note."""
from contextlib import contextmanager
import logging
import os
import threading
from uuid import UUID

from confluent_kafka import Consumer, KafkaException, Producer
from opentelemetry import propagate, trace
from opentelemetry.trace import SpanKind
from prometheus_client import Counter
import psycopg
from psycopg.rows import dict_row

TOPIC = "payflow.transfers.v1"
log = logging.getLogger("uvicorn.error")
tracer = trace.get_tracer("payflow.risk")
failures = Counter("payflow_worker_errors", "Worker errors", ["stage"])
handled = Counter("payflow_messages", "Delivery attempts", ["result"])


@contextmanager
def connection():
    with psycopg.connect(host=os.getenv("PGHOST", "db"), dbname="payflow", user="pf_risk",
                         password=os.environ["RISK_DB_PASSWORD"], connect_timeout=4,
                         row_factory=dict_row) as db:
        yield db


def classify(cents, count):
    reasons = []
    if cents >= 50000:
        reasons.append("HIGH_AMOUNT")
    if count >= 5:
        reasons.append("VELOCITY")
    return reasons


def evaluate(db, ident):
    # Use event time and the immutable sequence. Redelivery order does not affect the rule.
    event = db.execute("""
        SELECT e.cents, (SELECT count(*) FROM risk_outbox r
          WHERE r.sender=e.sender AND r.seq <= e.seq
          AND r.happened BETWEEN e.happened - interval '60 seconds' AND e.happened) AS n
        FROM risk_outbox e WHERE e.id=%s
    """, (ident,)).fetchone()
    if not event:
        return "unknown"
    reasons = classify(event["cents"], event["n"])
    inserted = db.execute("""
        INSERT INTO risk_checks(id,reasons) VALUES (%s,%s)
        ON CONFLICT (id) DO NOTHING RETURNING id
    """, (ident, reasons)).fetchone()
    return "new" if inserted else "duplicate"


def relay(producer):
    # Never lock wallet rows while contacting Kafka. Unchecked messages expire for republish.
    with connection() as db:
        batch = db.execute("""
            SELECT id,sender FROM risk_outbox o WHERE
              (published IS NULL OR published < now()-interval '60 seconds')
              AND NOT EXISTS (SELECT 1 FROM risk_checks c WHERE c.id=o.id)
            ORDER BY seq LIMIT 100 FOR UPDATE SKIP LOCKED
        """).fetchall()
        if not batch:
            return False
        confirmed = []

        def ack(error, msg):
            if error is None:
                confirmed.append(UUID(msg.value().decode()))
            else:
                failures.labels("delivery").inc()

        with tracer.start_as_current_span("outbox.send", kind=SpanKind.PRODUCER) as span:
            span.set_attribute("messaging.batch.message_count", len(batch))
            context = {}
            propagate.inject(context)
            for event in batch:
                producer.produce(TOPIC, key=str(event["sender"]), value=str(event["id"]),
                                 headers=context, on_delivery=ack)
            if producer.flush(7) or not confirmed:
                raise RuntimeError("Kafka did not acknowledge the batch")
            db.execute("UPDATE risk_outbox SET published=now() WHERE id = ANY(%s)", (confirmed,))
        return True


def publish(stop):
    client = Producer({"bootstrap.servers": os.environ["KAFKA_BOOTSTRAP"],
                       "enable.idempotence": True, "message.timeout.ms": 5000})
    while not stop.is_set():
        try:
            if not relay(client):
                stop.wait(1)
        except Exception as exc:
            failures.labels("publish").inc()
            log.warning("Outbox retry (%s)", type(exc).__name__)
            stop.wait(3)


def consume(stop):
    while not stop.is_set():
        client = Consumer({"bootstrap.servers": os.environ["KAFKA_BOOTSTRAP"],
                           "group.id": "payflow-risk-v1", "auto.offset.reset": "earliest",
                           "enable.auto.commit": False})
        try:
            client.subscribe([TOPIC])
            while not stop.is_set():
                msg = client.poll(1)
                if msg is None:
                    continue
                if msg.error():
                    raise KafkaException(msg.error())
                try:
                    ident = UUID((msg.value() or b"").decode("ascii"))
                except ValueError:
                    handled.labels("invalid").inc()
                else:
                    ctx = propagate.extract({k: v.decode("ascii", "ignore") for k, v in msg.headers() or []
                                             if k == "traceparent" and v})
                    with tracer.start_as_current_span("risk.evaluate", context=ctx, kind=SpanKind.CONSUMER):
                        with connection() as db:
                            result = evaluate(db, ident)
                        handled.labels(result).inc()
                # Database context commits before the offset. A crash here replays safely.
                client.commit(message=msg, asynchronous=False)
        except Exception as exc:
            failures.labels("consume").inc()
            log.warning("Rejoining consumer group (%s)", type(exc).__name__)
            stop.wait(2)
        finally:
            client.close()


def workers(stop):
    threads = [threading.Thread(target=target, args=(stop,), daemon=True) for target in (publish, consume)]
    for worker in threads:
        worker.start()
    return threads
