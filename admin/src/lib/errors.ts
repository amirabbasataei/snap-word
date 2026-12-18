// Backend admin error codes are English (operator-only); the panel shows Persian.
const MESSAGES: Record<string, string> = {
  invalid_credentials: 'نام کاربری یا گذرواژه نادرست است.',
  rate_limited: 'تعداد تلاش‌های ناموفق زیاد بوده است. کمی بعد دوباره تلاش کنید.',
  csrf_required: 'درخواست نامعتبر است. صفحه را تازه‌سازی کنید.',
  admin_unauthorized: 'نشست شما منقضی شده است. دوباره وارد شوید.',
  invalid_admin_key: 'کلید دسترسی نامعتبر است.',
  insufficient_role: 'دسترسی لازم برای این کار را ندارید.',
  validation_error: 'اطلاعات واردشده معتبر نیست.',
  not_found: 'مورد درخواستی پیدا نشد.',
  user_not_found: 'کاربر پیدا نشد.',
  match_not_found: 'مسابقه پیدا نشد.',
  party_match_not_found: 'بازی اتاق پیدا نشد.',
  reason_required: 'دلیل را بنویسید (حداقل ۳ و حداکثر ۲۰۰ نویسه).',
  invalid_amount: 'مقدار سکه باید عددی صحیح و غیرصفر، حداکثر ۱٬۰۰۰٬۰۰۰ باشد (هدیه فقط مثبت).',
  invalid_days: 'تعداد روز باید بین ۱ و ۳۶۵۰ باشد.',
  invalid_username: 'نام کاربری باید ۳ تا ۲۰ حرف، عدد یا _ باشد.',
  username_taken: 'این نام کاربری قبلاً گرفته شده است.',
  insufficient_coins: 'موجودی کاربر برای این کسر کافی نیست.',
  already_banned: 'این کاربر از قبل مسدود است.',
  not_banned: 'این کاربر مسدود نیست.',
  invalid_id: 'شناسه باید با حرف کوچک انگلیسی شروع شود و فقط حرف کوچک، عدد و _ داشته باشد.',
  invalid_text: 'متن تیکه باید حداقل یک و حداکثر ۶۰ نویسه باشد.',
  invalid_image: 'تصویر باید PNG، JPEG یا WebP و حداکثر ۲۵۶ کیلوبایت باشد.',
  catalog_changed: 'فهرست در این فاصله تغییر کرده است. صفحه را تازه کنید و دوباره تلاش کنید.',
  invalid_date: 'تاریخ نامعتبر است یا خارج از بازهٔ مجاز قرار دارد.',
  invalid_letter: 'این حرف برای شروع چالش روزانه مجاز نیست.',
  date_not_editable: 'فقط حرف شروع روزهای آینده قابل تغییر است.',
  no_daily_challenge: 'برای این روز چالشی ساخته نشده است.',
  invalid_action: 'عملیات یا نتیجهٔ انتخاب‌شده نامعتبر است.',
  already_reviewed: 'این پیشنهاد قبلاً بررسی شده است.',
  invalid_title: 'عنوان باید بین ۱ تا ۶۰ نویسه باشد.',
  invalid_body: 'متن پیام باید بین ۱ تا ۲۴۰ نویسه باشد.',
  invalid_channels: 'حداقل یکی از «اعلان فوری» یا «پیام درون‌برنامه» را انتخاب کنید.',
  invalid_route: 'مقصد انتخاب‌شده نامعتبر است.',
  invalid_audience: 'مخاطبان انتخاب‌شده نامعتبر است.',
  unknown_user: 'یکی از کاربران انتخاب‌شده وجود ندارد یا مسدود است.',
  fcm_not_configured: 'ارسال اعلان فوری روی سرور تنظیم نشده است (کلید Firebase).',
  no_recipients: 'هیچ کاربری با این مخاطبان مطابقت ندارد.',
  no_push_recipients: 'هیچ‌یک از مخاطبان اعلان فوری را فعال نکرده‌اند. پیام درون‌برنامه بفرستید.',
  duplicate_recent: 'همین اعلان همین الان ارسال شد. کمی صبر کنید.',
  invalid_release: 'شمارهٔ بیلد، نام نسخه (تا ۲۰ نویسه)، توضیحات (تا ۲۰۰۰ نویسه) یا لینک فروشگاه (http، https، bazaar، myket یا market) معتبر نیست.',
  release_exists: 'نسخه‌ای با این شمارهٔ بیلد قبلاً ثبت شده است.',
  invalid_tournament: 'عنوان (تا ۸۰ نویسه)، زمان شروعِ آینده، ظرفیت (۴ تا ۲۵۶، توان ۲)، طول دور (۵ تا ۲۴۰ دقیقه)، مهلت حضور (کمتر از طول دور) و جایزه‌های غیرمنفی را درست وارد کنید.',
  capacity_too_small: 'تعداد ثبت‌نام‌شده‌ها از این ظرفیت بیشتر است. اول بازیکن‌های اضافه را حذف کنید.',
  player_not_in_tournament: 'این بازیکن دیگر در تورنمنت نیست.',
  tournament_not_editable: 'تورنمنت قبلاً قرعه‌کشی، لغو یا تمام شده و دیگر قابل ویرایش نیست.',
  internal_error: 'خطای داخلی سرور. کمی بعد دوباره تلاش کنید.',
  // client-side
  network_error: 'ارتباط با سرور برقرار نشد. اتصال اینترنت را بررسی کنید.',
  unknown_error: 'خطایی رخ داد. دوباره تلاش کنید.',
}

export function errorMessageFor(code: string | undefined | null): string {
  return (code && MESSAGES[code]) || MESSAGES.unknown_error
}

/** Error thrown by `api()` for any non-2xx response or network failure. */
export class ApiError extends Error {
  readonly status: number
  readonly code: string
  /** Seconds from `Retry-After`, when the server sent one. */
  readonly retryAfter?: number

  constructor(status: number, code: string, retryAfter?: number) {
    super(errorMessageFor(code))
    this.name = 'ApiError'
    this.status = status
    this.code = code
    this.retryAfter = retryAfter
  }
}

/** Persian text for anything thrown by the data layer. */
export function messageOf(err: unknown): string {
  if (err instanceof ApiError) return err.message
  return errorMessageFor('unknown_error')
}
