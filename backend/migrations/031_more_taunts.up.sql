-- 21 more preset taunts for 1v1 matches and group rooms, after whatever the
-- operators have in the catalogue by now (they edit it in the panel).
INSERT INTO taunts (id, text, sort_order)
SELECT v.id, v.text, (SELECT COALESCE(MAX(sort_order), 0) FROM taunts) + v.n
FROM (VALUES
    ('tick_tock', 'تیک‌تاک، تیک‌تاک… ⏰', 1),
    ('wake_up', 'بیدار شو! 😴', 2),
    ('too_slow', 'لاک‌پشت از تو تندتره 🐢', 3),
    ('need_dictionary', 'لغت‌نامه لازم داری؟ 📖', 4),
    ('is_that_a_word', 'این هم شد کلمه؟ 🤨', 5),
    ('where_from', 'اینو از کجا آوردی؟ 😂', 6),
    ('hard_letter', 'با این حرف چی‌کار می‌کنی؟ 😈', 7),
    ('watch_and_learn', 'نگاه کن یاد بگیر 😉', 8),
    ('sweating', 'عرق کردی؟ 😅', 9),
    ('bring_it', 'بچرخ تا بچرخیم! 😏', 10),
    ('no_way', 'عمراً ببری!', 11),
    ('mine_already', 'این بازی مال خودمه 😎', 12),
    ('give_up', 'تسلیم شو دیگه! 🏳️', 13),
    ('good_luck', 'موفق باشی، لازمت می‌شه 😏', 14),
    ('on_fire', 'امروز رو دورم! 🔥', 15),
    ('close_one', 'وای، نزدیک بود! 😬', 16),
    ('well_played', 'دمت گرم! 🙌', 17),
    ('beginner_luck', 'شانس تازه‌کارهاست 🍀', 18),
    ('distracted', 'حواسم پرت شد! 🙈', 19),
    ('laughing', 'مردم از خنده 😂', 20),
    ('one_more', 'یه دست دیگه؟ 😁', 21)
) AS v (id, text, n)
ON CONFLICT (id) DO NOTHING;
