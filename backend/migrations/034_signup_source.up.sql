-- Where an account was made, for the admin panel: the Android app (sold on Cafe
-- Bazaar), the web version or the Eitaa mini app. NULL = not known.
ALTER TABLE users ADD COLUMN signup_source TEXT
    CHECK (signup_source IN ('android', 'web', 'eitaa'));

-- Accounts from before this column. The web version opened on 2026-12-29 (Iran
-- time): whoever is older came from the app. Of the newer ones the first device
-- the analytics saw tells it; the web version reports itself as "other".
UPDATE users u SET signup_source = CASE
    WHEN u.eitaa_id IS NOT NULL THEN 'eitaa'
    WHEN u.signed_up_at < '2026-12-29 00:00:00+03:30' THEN 'android'
    ELSE (SELECT CASE i.platform WHEN 'android' THEN 'android' WHEN 'other' THEN 'web' WHEN 'web' THEN 'web' END
          FROM analytics_installs i WHERE i.user_id = u.id
          ORDER BY i.first_seen, i.install_id LIMIT 1)
    END
WHERE u.signed_up_at IS NOT NULL AND u.id <> '00000000-0000-0000-0000-000000000001';
