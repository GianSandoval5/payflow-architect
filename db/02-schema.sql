BEGIN;
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
-- One wallet per alias. Only the fictional issuance account can be negative.
CREATE TABLE wallets (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    handle text NOT NULL UNIQUE CHECK (handle ~ '^[a-z][a-z0-9_]{2,29}$'),
    name text NOT NULL CHECK (length(name) BETWEEN 2 AND 60),
    kind text NOT NULL CHECK (kind IN ('person','demo','contact','fund')),
    balance bigint NOT NULL DEFAULT 0 CHECK (kind = 'fund' OR balance >= 0),
    CHECK ((kind = 'fund') = (handle = 'fondo'))
);
CREATE TABLE credentials (
    wallet_id uuid PRIMARY KEY REFERENCES wallets,
    password_hash text NOT NULL
);
CREATE TABLE sessions (
    token_hash bytea PRIMARY KEY,
    wallet_id uuid NOT NULL REFERENCES wallets,
    expires_at timestamptz NOT NULL
);
CREATE INDEX expires_idx ON sessions(expires_at);

CREATE TABLE journal (
    seq bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    sender uuid NOT NULL REFERENCES wallets,
    recipient uuid NOT NULL REFERENCES wallets,
    cents bigint NOT NULL CHECK (cents BETWEEN 1 AND 100000000),
    note text NOT NULL CHECK (length(note) <= 100),
    request_key uuid NOT NULL DEFAULT gen_random_uuid(),
    posted_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    CHECK (sender <> recipient),
    UNIQUE(sender, request_key)
);
CREATE INDEX by_sender ON journal(sender, seq DESC);
CREATE INDEX by_recipient ON journal(recipient, seq DESC);

-- Every immutable journal row defines exactly two opposing entries.
CREATE VIEW postings AS
    SELECT id AS transfer_id, sender AS wallet_id, -cents AS delta FROM journal
    UNION ALL
    SELECT id, recipient, cents FROM journal;

CREATE FUNCTION apply_entry() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
    UPDATE wallets SET balance = balance - NEW.cents WHERE id = NEW.sender;
    UPDATE wallets SET balance = balance + NEW.cents WHERE id = NEW.recipient;
    RETURN NEW;
END $$;
CREATE TRIGGER apply_entry AFTER INSERT ON journal
FOR EACH ROW EXECUTE FUNCTION apply_entry();

INSERT INTO wallets (handle,name,kind) VALUES
 ('fondo','Fondo de prueba','fund'), ('valeria','Valeria Flores','contact'),
 ('diego','Diego Ríos','contact'), ('lucia','Lucía Torres','contact'),
 ('mateo','Mateo Cruz','contact');

CREATE FUNCTION open_wallet(alias text, display_name text, pass_hash text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
    account uuid;
    fund uuid := (SELECT id FROM wallets WHERE handle='fondo');
    contact uuid := (SELECT id FROM wallets WHERE handle='valeria');
    demo boolean := pass_hash IS NULL;
BEGIN
    INSERT INTO wallets(handle,name,kind) VALUES
      (alias,display_name,CASE WHEN demo THEN 'demo' ELSE 'person' END)
      RETURNING id INTO account;
    IF NOT demo THEN
        INSERT INTO credentials VALUES(account,pass_hash);
    END IF;
    INSERT INTO journal(sender,recipient,cents,note)
      VALUES(fund,account,100000,'Saldo inicial de prueba');
    IF demo THEN
        -- Fund the sample incoming payment without consuming another user's money.
        INSERT INTO journal(sender, recipient, cents, note) VALUES
          (fund,contact,35000,'Fondos para demostración'),
          (account,(SELECT id FROM wallets WHERE handle='mateo'),1290,'Café'),
          (account,(SELECT id FROM wallets WHERE handle='lucia'),2400,'Taxi'),
          (contact,account,35000,'Pago de proyecto'),
          (account,(SELECT id FROM wallets WHERE handle='diego'),8550,'Cena');
    END IF;
    RETURN account;
END $$;

CREATE FUNCTION session_owner(token text) RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
    SELECT wallet_id FROM sessions WHERE token_hash = sha256(convert_to(token,'UTF8'))
      AND expires_at > now()
$$;

-- The database guards the invariant even if several ledger replicas run in parallel.
CREATE FUNCTION send_money(token text, target text, amount bigint, description text, idem uuid)
RETURNS TABLE (transfer_id uuid, replay boolean, problem text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
    src uuid := session_owner(token);
    dest uuid := (SELECT id FROM wallets WHERE handle=target AND kind <> 'fund');
    previous journal%ROWTYPE;
BEGIN
    IF src IS NULL THEN problem := 'UNAUTHORIZED';
    ELSIF dest IS NULL THEN problem := 'UNKNOWN_RECIPIENT';
    ELSIF src = dest THEN problem := 'SELF_TRANSFER';
    ELSE
        -- Same order for A→B and B→A. Check idempotency after acquiring both locks.
        PERFORM id FROM wallets WHERE id IN (src, dest) ORDER BY id FOR UPDATE;
        SELECT * INTO previous FROM journal WHERE sender=src AND request_key=idem;
        IF FOUND THEN
            IF (previous.recipient, previous.cents, previous.note)
               IS DISTINCT FROM (dest, amount, description) THEN
                problem := 'KEY_CONFLICT';
            ELSE
                transfer_id := previous.id;
                replay := true;
            END IF;
        ELSIF (SELECT balance FROM wallets WHERE id=src) < amount THEN
            problem := 'INSUFFICIENT_FUNDS';
        ELSE
            INSERT INTO journal(sender, recipient, cents, note, request_key)
              VALUES (src, dest, amount, description, idem) RETURNING id INTO transfer_id;
            replay := false;
        END IF;
    END IF;
    RETURN NEXT;
END $$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC;
GRANT EXECUTE ON FUNCTION open_wallet(text,text,text) TO pf_users;
GRANT SELECT (id,handle) ON wallets TO pf_users;
GRANT SELECT ON credentials TO pf_users;
GRANT INSERT, DELETE, SELECT ON sessions TO pf_users;
GRANT EXECUTE ON FUNCTION session_owner(text), send_money(text,text,bigint,text,uuid) TO pf_ledger;
GRANT SELECT ON wallets,journal TO pf_ledger;
COMMIT;
