-- The champion's phone top-up (charge_toman) is paid by hand; the admin panel
-- records who paid it and when, so nobody pays twice.
ALTER TABLE league_prizes
    ADD COLUMN toman_paid_at TIMESTAMPTZ,
    ADD COLUMN toman_paid_by TEXT NOT NULL DEFAULT '';
