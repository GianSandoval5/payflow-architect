\set ON_ERROR_STOP on
\getenv risk_password RISK_DB_PASSWORD
BEGIN;
SELECT pg_advisory_xact_lock(771018);
SELECT 'CREATE ROLE pf_risk LOGIN'
 WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='pf_risk') \gexec
ALTER ROLE pf_risk PASSWORD :'risk_password';
CREATE TABLE IF NOT EXISTS risk_outbox (
    id uuid PRIMARY KEY REFERENCES journal(id),
    sender uuid NOT NULL,
    cents bigint NOT NULL,
    happened timestamptz NOT NULL,
    seq bigint NOT NULL UNIQUE,
    published timestamptz
);
CREATE INDEX IF NOT EXISTS recent_sender ON risk_outbox(sender,happened);
CREATE INDEX IF NOT EXISTS pending_publish ON risk_outbox(published,seq);
CREATE TABLE IF NOT EXISTS risk_checks (
    id uuid PRIMARY KEY REFERENCES risk_outbox,
    reasons text[] NOT NULL,
    evaluated timestamptz NOT NULL DEFAULT now(),
    decision text CHECK (decision IN ('dismissed','escalated')),
    reviewed timestamptz,
    CHECK ((reviewed IS NULL) = (decision IS NULL))
);

CREATE OR REPLACE FUNCTION enqueue_transfer() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM wallets WHERE id = NEW.sender AND kind IN ('person','demo')) THEN
        INSERT INTO risk_outbox(id, sender, cents, happened, seq)
        VALUES (NEW.id, NEW.sender, NEW.cents, NEW.posted_at, NEW.seq);
    END IF;
    RETURN NEW;
END $$;
REVOKE EXECUTE ON FUNCTION enqueue_transfer() FROM PUBLIC;
CREATE OR REPLACE TRIGGER enqueue_transfer AFTER INSERT ON journal
FOR EACH ROW EXECUTE FUNCTION enqueue_transfer();

-- Include history from installations that previously ran only the basic stack.
INSERT INTO risk_outbox(id, sender, cents, happened, seq)
SELECT j.id,j.sender,j.cents,j.posted_at,j.seq FROM journal j JOIN wallets w ON w.id=j.sender
 WHERE w.kind IN ('person','demo') ON CONFLICT (id) DO NOTHING;
GRANT SELECT, UPDATE(published) ON risk_outbox TO pf_risk;
GRANT SELECT, INSERT(id,reasons), UPDATE(decision,reviewed) ON risk_checks TO pf_risk;
COMMIT;
