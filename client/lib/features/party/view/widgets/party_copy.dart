import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/features/game/data/game_constants.dart';
import 'package:wordchain/features/party/data/party_models.dart';

/// Every player-facing string of the group rooms, in one place.
abstract final class PartyCopy {
  static const tab = 'اتاق';
  static const title = 'اتاق‌ها';
  static const quickJoin = 'ورود سریع';
  static const create = 'ساخت اتاق';
  static const joinCode = 'ورود با کد';
  static const openRooms = 'اتاق‌های باز';
  static const join = 'بیا تو';
  static const free = 'رایگان';
  static const emptyList = 'الان اتاق بازی نیست. خودت یکی بساز!';
  static const closed = 'اتاق‌ها فعلاً بسته‌ست، به‌زودی باز می‌شه.';
  static const listFailed = 'اتاق‌ها لود نشد';

  static String mode(PartyMode m) => switch (m) {
    PartyMode.race => 'شمارش معکوس',
    PartyMode.elimination => 'حذفی',
  };

  static String modeHint(PartyMode m) => switch (m) {
    PartyMode.race => 'هر کلمه از عددت کم می‌کنه',
    PartyMode.elimination => 'وقتت تموم شه، حذف می‌شی',
  };

  static String rule(PartyRuleKind k) => switch (k) {
    PartyRuleKind.reverse => 'برعکس',
    PartyRuleKind.skip => 'پرش',
    PartyRuleKind.choose => 'انتخاب',
    PartyRuleKind.plus => 'جریمه',
  };

  static String ruleHint(PartyRuleKind k, PartyMode mode) => switch (k) {
    PartyRuleKind.reverse => 'جهت بازی می‌چرخه',
    PartyRuleKind.skip => 'نفر بعدی رد می‌شه',
    PartyRuleKind.choose => 'خودت می‌گی نوبت کیه',
    PartyRuleKind.plus =>
      mode == PartyMode.race
          ? '${toPersianDigits(GameConstants.partyTimeoutPenalty)} تا به عدد نفر بعدی اضافه می‌شه'
          : 'کلمهٔ بعدی دست‌کم ${toPersianDigits(GameConstants.partyPlusMinLetters)} حرف',
  };

  static String seconds(int s) => '${toPersianDigits(s)} ثانیه';

  /// «۰٫۵ ثانیه», «۱ ثانیه»; zero means the timer never drops.
  static String drop(double s) {
    if (s == 0) return 'کم نمی‌شه';
    final text =
        s == s.roundToDouble() ? '${s.round()}' : s.toStringAsFixed(1);
    return '${toPersianDigits(text).replaceAll('.', '٫')} ثانیه';
  }

  static String seatsOf(int taken, int seats) =>
      '${toPersianDigits(taken)} از ${toPersianDigits(seats)}';

  // In game.
  static String round(int r) => 'دور ${toPersianDigits(r)}';
  static const leaveRoom = 'خروج از اتاق';
  static const you = 'تو';

  /// Spoken only: on screen an eliminated seat is greyed with a ✕.
  static const outPill = 'حذف شد';
  static const skippedChip = 'پرید';
  static const chooseTitle = 'کی بعدی باشه؟';
  static String choosing(String name) => '$name داره انتخاب می‌کنه…';
  static String minLetters(int n) => 'دست‌کم ${toPersianDigits(n)} حرف';
  static const spectating = 'حذف شدی، ولی می‌تونی تماشا کنی.';
  static const leave = 'خروج';
  static const taunt = 'طعنه';

  static String notice(PartyNotice n, String name) => switch (n.kind) {
    PartyNoticeKind.reversed => 'جهت عوض شد!',
    PartyNoticeKind.skipped => 'نوبت $name پرید!',
    PartyNoticeKind.chose => 'نوبت $name شد!',
    PartyNoticeKind.plusCount =>
      '${toPersianDigits(GameConstants.partyTimeoutPenalty)} تا جریمه برای $name!',
    PartyNoticeKind.plusLength =>
      'کلمهٔ بعدی دست‌کم ${toPersianDigits(GameConstants.partyPlusMinLetters)} حرف!',
    PartyNoticeKind.rejected => 'کلمهٔ $name قبول نشد',
    PartyNoticeKind.timeout => 'وقت $name تموم شد!',
    PartyNoticeKind.eliminated => '$name حذف شد!',
  };

  // Waiting room.
  static const waitingTitle = 'اتاق';
  static const emptySeat = 'جای خالی';
  static const codeLabel = 'کد اتاق';
  static const shareCode = 'فرستادن کد';
  static const publicRoom = 'اتاق عمومی';
  static const publicHint = 'هرکی بخواد می‌تونه بیاد';
  static const invite = 'دعوت دوستا';
  static const start = 'شروع';
  static const waitingForHost = 'منتظریم میزبان شروع کنه…';
  static String needPlayers =
      'دست‌کم ${toPersianDigits(GameConstants.partyMinSeats)} نفر لازمه';
  static String startsIn(int s) =>
      'اتاق پر شد! ${toPersianDigits(s)} ثانیه دیگه شروع می‌شه';
  static const host = 'میزبان';

  // Join by code.
  static const codePill = 'اتاق خصوصی';
  static const codeTitle = 'کد اتاق رو داری؟';
  static String codeBody =
      'کد ${toPersianDigits(GameConstants.partyCodeLength)} تایی رو از کسی که اتاق رو ساخته بگیر.';
  static const codeHint = 'کد رو بزن';
  static const cancel = 'بی‌خیال';
  static const codeNotFound = 'اتاقی با این کد پیدا نشد.';

  // Invite friends.
  static String freeSeats(int n) => '${toPersianDigits(n)} جای خالی مونده';
  static const inRoom = 'توی اتاقه';
  static const noFriends = 'هنوز دوستی نداری';
  static const noFriendsBody = 'از تب «دوستان» دوستات رو پیدا کن.';
  static const friendsFailed = 'دوستات لود نشدن';

  // Create sheet.
  static const seatsField = 'چند نفر؟';
  static const visibilityField = 'کی بیاد؟';
  static const public = 'همه';
  static const private = 'با کد';
  static const feeField = 'ورودی';
  static const targetField = 'عدد شروع';
  static const turnField = 'وقت هر نوبت';
  static const dropField = 'هر دور کم می‌شه';
  static const floorField = 'کمترین وقت';
  static const rulesTitle = 'قانون‌های حرف';
  static const rulesHint = 'کلمه‌ای که به این حرف تموم شه، قانونش اجرا می‌شه.';
  static String prizeHint =
      'نفر اول ${toPersianDigits(GameConstants.partyFirstPrizePercent)}٪ جایزه رو می‌بره، نفر دوم بقیه‌ش رو.';
  static const submit = 'بساز';

  // Result.
  static const again = 'دوباره';
  static String againFee(int fee) => 'ورودی ${toPersianDigits(fee)} سکه';
  static String resultTitle(int place) => switch (place) {
    1 => 'بردی!',
    2 => 'دوم شدی!',
    _ => 'این دفعه نشد',
  };
  static String won(int coins) => '${toPersianDigits(coins)} سکه گرفتی';
  static String place(int p) => 'نفر ${toPersianDigits(p)}';
  static String left(int count) =>
      count <= 0 ? 'رسید به صفر' : '${toPersianDigits(count)} تا مونده';
}
