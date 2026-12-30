-- Run only against a disposable development database. All fixtures roll back.
\set ON_ERROR_STOP on
BEGIN;
DO $$
DECLARE
  origin uuid := open_wallet('demo_' || substr(md5(random()::text),1,16), 'Demo Test', null);
  dest uuid := (SELECT id FROM wallets WHERE handle='diego');
  initial bigint := (SELECT balance FROM wallets WHERE id=origin);
  other bigint := (SELECT balance FROM wallets WHERE id=dest);
  k uuid := gen_random_uuid();
  token text := gen_random_uuid()::text;
  result record;
BEGIN
  INSERT INTO sessions VALUES(sha256(convert_to(token,'UTF8')),origin,now()+interval '5 minutes');
  BEGIN
    SELECT * INTO result FROM send_money(token,'diego',99,'Transacción interrumpida',k);
    IF result.transfer_id IS NULL OR (SELECT balance FROM wallets WHERE id=origin) <> initial-99
      THEN RAISE EXCEPTION 'Posting not applied inside transaction'; END IF;
    RAISE EXCEPTION USING ERRCODE = 'P0910', MESSAGE = 'Simulated rollback before commit';
  EXCEPTION WHEN SQLSTATE 'P0910' THEN
    NULL;
  END;
  IF (SELECT balance FROM wallets WHERE id=origin) <> initial
      OR (SELECT balance FROM wallets WHERE id=dest) <> other
      OR EXISTS (SELECT 1 FROM journal WHERE sender=origin AND request_key=k)
    THEN RAISE EXCEPTION 'Partial transfer after rollback'; END IF;
  UPDATE sessions SET expires_at=now()-interval '1 second' WHERE wallet_id=origin;
  SELECT * INTO result FROM send_money(token,'diego',99,'Sesión vencida',k);
  IF result.problem IS DISTINCT FROM 'UNAUTHORIZED' THEN RAISE EXCEPTION 'Expired session accepted'; END IF;
END $$;
ROLLBACK;
