\set ON_ERROR_STOP on
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM journal) THEN RAISE EXCEPTION 'Empty ledger'; END IF;
    IF EXISTS (SELECT 1 FROM wallets w LEFT JOIN postings p ON p.wallet_id=w.id
               GROUP BY w.id HAVING w.balance <> COALESCE(sum(p.delta),0))
        THEN RAISE EXCEPTION 'Balance mismatch'; END IF;
    IF EXISTS (SELECT transfer_id FROM postings GROUP BY transfer_id
               HAVING count(*) <> 2 OR sum(delta) <> 0)
        THEN RAISE EXCEPTION 'Unbalanced entry'; END IF;
    IF (SELECT sum(balance) FROM wallets) <> 0 THEN RAISE EXCEPTION 'Unexpected issuance'; END IF;
    IF has_table_privilege('pf_ledger','wallets','UPDATE')
        OR has_table_privilege('pf_users','journal','INSERT')
        OR has_table_privilege('pf_ledger','credentials','SELECT')
        THEN RAISE EXCEPTION 'Unexpected privilege'; END IF;
END $$;
SELECT count(*) AS reconciled_transfers FROM journal;
