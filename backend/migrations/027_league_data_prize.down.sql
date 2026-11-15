ALTER TABLE league_prizes   RENAME COLUMN data_paid_by TO toman_paid_by;
ALTER TABLE league_prizes   RENAME COLUMN data_paid_at TO toman_paid_at;
ALTER TABLE league_prizes   RENAME COLUMN data_gb TO charge_toman;
ALTER TABLE league_editions RENAME COLUMN prize_champion_data_gb TO prize_champion_toman;
