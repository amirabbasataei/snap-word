-- Two more in-app messages for a new username account, beside the «register your
-- phone» one (023): the Dey tournament and the group rooms. Shared system
-- campaigns; who gets which is decided in AuthService.signupPromos.
-- The rooms message has no route: a build from before the rooms has no /rooms.
INSERT INTO notification_campaigns
    (id, title, body, route, push, inapp, audience_type, audience, created_by, push_status)
VALUES
    ('00000000-0000-4000-8000-0000000000a3',
     'تورنمنت بزرگ دی ماه',
     'با شرکت در تورنمنت بزرگ دی ماه شانس خودتو برای به دست آوردن ۲۰۰ گیگ اینترنت ۶ ماهه امتحان کن. برای ثبت نام رایگان به قسمت تورنمنت مراجعه کن. دوستاتم به این چالش بزرگ دعوت کن تا باهم رقابت کنید.',
     '/tournaments', false, true, 'users', '{"type":"users"}', 'system', 'none'),
    ('00000000-0000-4000-8000-0000000000a4',
     'با دوستات اتاق بساز',
     'اتاق بساز، دوستاتو دعوت کن و ساعت‌ها سرگرم شو. قوانین اتاق شبیه قوانین بازی uno هست، مثلاً اگه تو کلمه‌ای بگی که آخرش حرف «ش» باشه، نوبت نفر بعدی می‌پره. خیلی باحاله، حتماً با دوستات امتحان کن، کلی سرگرم می‌شید.',
     '', false, true, 'users', '{"type":"users"}', 'system', 'none')
ON CONFLICT (id) DO NOTHING;
