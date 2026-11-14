-- The message every username-only account gets when it is created: register a
-- phone number or the account may be lost (nothing can sign back in to it).
-- Shared system campaign, counters bumped per account like the welcome gift's.
INSERT INTO notification_campaigns
    (id, title, body, route, push, inapp, audience_type, audience, created_by, push_status)
VALUES
    ('00000000-0000-4000-8000-0000000000a2',
     'شمارهٔ موبایلت رو ثبت کن',
     'تا شماره‌ات ثبت نشده، اگه برنامه پاک بشه یا از حسابت خارج بشی، سکه‌ها و پیشرفتت از دست می‌رن و ممکنه حسابت پاک بشه. همین الان شمارهٔ موبایلت رو ثبت کن تا حسابت امن بمونه. ۷ روز اشتراک ویژه هم هدیه می‌گیری.',
     '/profile', false, true, 'users', '{"type":"users"}', 'system', 'none')
ON CONFLICT (id) DO NOTHING;
