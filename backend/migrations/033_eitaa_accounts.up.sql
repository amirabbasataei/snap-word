-- Accounts that sign in through the Eitaa messenger (the mini app, docs/eitaa.md).
-- The id comes from Eitaa's signed init data, checked by the server; it is up to
-- 52 bits long. NULL for everyone else, and the unique index ignores NULL.
ALTER TABLE users ADD COLUMN eitaa_id BIGINT;
ALTER TABLE users ADD CONSTRAINT users_eitaa_id_key UNIQUE (eitaa_id);
