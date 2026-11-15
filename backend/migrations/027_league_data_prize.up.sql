-- The champion's prize is an internet data package (GB) instead of a phone
-- top-up in Toman. Still paid by hand; the admin panel records it.
ALTER TABLE league_editions RENAME COLUMN prize_champion_toman TO prize_champion_data_gb;
ALTER TABLE league_prizes   RENAME COLUMN charge_toman TO data_gb;
ALTER TABLE league_prizes   RENAME COLUMN toman_paid_at TO data_paid_at;
ALTER TABLE league_prizes   RENAME COLUMN toman_paid_by TO data_paid_by;
-- Any old Toman amount becomes the 30 GB package.
UPDATE league_editions SET prize_champion_data_gb = 30 WHERE prize_champion_data_gb > 0;
UPDATE league_prizes   SET data_gb = 30 WHERE data_gb > 0;
