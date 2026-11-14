-- Username-only accounts (Phase 28). A player now creates an account with just a
-- username; the phone number is asked for only when they buy coins or a
-- subscription, and is then attached to that same account.
--
--   phone               NULL for an account that has not given a number yet.
--                       The unique index and the format check both ignore NULL.
--   phone_verified_at   now means "this account's phone is verified" (no longer
--                       "signup finished").
--   signed_up_at        when the account became a real player (finished signup,
--                       by phone or by username). The admin panel's "registered
--                       users" are exactly the rows where it is set; a phone
--                       row that only requested a code has none.

ALTER TABLE users ALTER COLUMN phone DROP NOT NULL;

ALTER TABLE users ADD COLUMN IF NOT EXISTS signed_up_at TIMESTAMPTZ;
UPDATE users SET signed_up_at = phone_verified_at WHERE phone_verified_at IS NOT NULL AND signed_up_at IS NULL;

-- A phone signup (CompleteSignup, or a hand-written row) only sets
-- phone_verified_at; this keeps signed_up_at in step without every writer
-- having to know about it.
CREATE OR REPLACE FUNCTION users_default_signed_up_at() RETURNS trigger AS $$
BEGIN
    IF NEW.signed_up_at IS NULL AND NEW.phone_verified_at IS NOT NULL THEN
        NEW.signed_up_at := NEW.phone_verified_at;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS users_default_signed_up_at ON users;
CREATE TRIGGER users_default_signed_up_at
    BEFORE INSERT OR UPDATE ON users
    FOR EACH ROW EXECUTE FUNCTION users_default_signed_up_at();
