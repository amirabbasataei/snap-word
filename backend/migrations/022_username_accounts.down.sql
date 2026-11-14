-- Accounts that never gave a phone cannot exist in the old schema; this fails
-- while any remain (delete or give them a number first).
DROP TRIGGER IF EXISTS users_default_signed_up_at ON users;
DROP FUNCTION IF EXISTS users_default_signed_up_at();
ALTER TABLE users DROP COLUMN IF EXISTS signed_up_at;
ALTER TABLE users ALTER COLUMN phone SET NOT NULL;
