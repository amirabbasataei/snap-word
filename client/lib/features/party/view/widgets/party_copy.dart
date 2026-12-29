import 'package:wordchain/core/utils/error_messages.dart';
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
  static const resume = 'برگرد به اتاقت';

  // Leaving, losing the connection, a room closing.
  static const leftGame = 'از بازی رفت';
  static const reconnecting = 'داره دوباره وصل می‌شه…';
  static const offline = 'اتصالت قطع شده';
  static const retry = 'امتحان کن';
  static const notConnected = 'الان وصل نیستی، یه لحظه صبر کن';
  static const roomIsClosed = 'اتاق بسته شده';
  static const idleRemoved = 'چند نوبت چیزی ننوشتی، از بازی بیرون رفتی';
  static const removed = 'از بازی بیرون رفتی';

  /// Why the room is gone (`room_closed`, or what cost the seat).
  static String closedReason(String reason) => switch (reason) {
    'wait_timeout' => 'کسی بازی رو شروع نکرد، اتاق بسته شد',
    'game_started' => 'بازی بدون تو شروع شد',
    'host_gone' => roomIsClosed,
    'gone' => 'این اتاق دیگه نیست',
    _ => errorMessageFor(reason, fallback: roomIsClosed),
  };

  /// Why the player's own word was turned down.
  static String rejectedWord(String reason) => switch (reason) {
    'not_in_dictionary' => 'تو لیست کلمه‌ها نیست',
    'wrong_letter' => 'با حرف درست شروع نمی‌شه',
    'already_used' => 'این کلمه قبلاً گفته شده',
    'too_short' => 'خیلی کوتاهه',
    'invalid_characters' => 'فقط حرف فارسی قبوله',
    'too_short_rule' => 'این نوبت کلمهٔ بلندتر می‌خواد',
    _ => 'این کلمه قبول نشد',
  };

  // Sharing and invitations.
  static String shareRoom(String code) =>
      'بیا توی اتاقم توی زنجیر. کد اتاق: $code';

  /// The title of the server's invitation push (`service/party.go`).
  static const invitePushTitle = 'دعوت به اتاق';
  static String invitedYou(String name) => '$name دعوتت کرده به اتاق';
  static String inviteDetail(PartyMode m, int fee) =>
      '${mode(m)} · ${fee == 0 ? free : 'ورودی ${toPersianDigits(fee)} سکه'}';
  static const inviteAccept = 'بیا تو';

  static String mode(PartyMode m) => switch (m) {
    PartyMode.race => 'تعدادی',
    PartyMode.elimination => 'حذفی',
  };

  static String modeHint(PartyMode m) => switch (m) {
    PartyMode.race => 'هر کی زودتر حروفش رو تموم کنه، اوله',
    PartyMode.elimination => 'وقتت تموم شه، حذف می‌شی',
  };

  static String rule(PartyRuleKind k) => switch (k) {
    PartyRuleKind.reverse => 'برعکس',
    PartyRuleKind.skip => 'پرش',
    PartyRuleKind.choose => 'انتخاب',
    PartyRuleKind.plus => 'جریمه',
  };

  static String ruleHint(
    PartyRuleKind k,
    PartyMode mode, {
    int plusPenalty = GameConstants.partyPlusPenalty,
    int plusMinLetters = GameConstants.partyPlusMinLetters,
  }) => switch (k) {
    PartyRuleKind.reverse => 'جهت بازی می‌چرخه',
    PartyRuleKind.skip => 'نفر بعدی رد می‌شه',
    PartyRuleKind.choose => 'خودت می‌گی نوبت کیه',
    PartyRuleKind.plus =>
      mode == PartyMode.race
          ? '${toPersianDigits(plusPenalty)} تا به عدد نفر بعدی اضافه می‌شه'
          : 'کلمهٔ بعدی دست‌کم ${toPersianDigits(plusMinLetters)} حرف',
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
  static const back = 'بازگشت';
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
  static const seatKept = 'جات توی اتاق محفوظه';
  static const seatKeptBody = 'بازی که شروع شه، خودمون می‌بریمت سر میز.';
  static const seatGone = 'دیگه توی اون اتاق نیستی';
  static String joinedRoom(String name) => '$name اومد توی اتاق';
  static const leaveTitle = 'از اتاق می‌ری؟';
  static const leaveBody =
      'اگه بری، جات خالی می‌شه. اگه فقط می‌خوای یه سر بری جای دیگهٔ بازی، دکمهٔ برگشت رو بزن.';
  static const stay = 'می‌مونم';
  static const emptySeat = 'جای خالی';
  static const codeLabel = 'کد اتاق';
  static const shareCode = 'فرستادن کد';
  static const publicRoom = 'اتاق عمومی';
  static const publicHint = 'هرکی بخواد می‌تونه بیاد';
  static const invite = 'دعوت دوستان';
  static const start = 'شروع';
  static const waitingForHost = 'منتظریم میزبان شروع کنه…';
  static String needPlayers =
      'دست‌کم ${toPersianDigits(GameConstants.partyMinSeats)} نفر لازمه';
  static String startsIn(int s) =>
      'اتاق پر شد! ${toPersianDigits(s)} ثانیه دیگه شروع می‌شه';
  static const host = 'میزبان';

  // Bots in the free seats.
  static const addBots = 'پر کردن با ربات';
  static const botLevelTitle = 'ربات‌ها چطور باشن؟';
  static const botLevelStart = 'بیان تو';
  static const botsHint = 'روی ربات بزنی می‌ره. اگه یکی بیاد هم جاش رو بهش می‌ده.';
  static const aloneWithBots = 'تنها با ربات‌ها، ورودی نمی‌دی و جایزه هم نداره.';
  static String removeBot(String name) => 'برداشتن $name';
  static String bots(int n) => '${toPersianDigits(n)} ربات';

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
  static const visibilityField = 'کی می‌تونه بیاد؟';
  static const public = 'همه';
  static const private = 'با کد';
  static const feeField = 'ورودی';
  static const targetField = 'تعداد حروف';
  static const turnField = 'وقت هر نوبت';
  static const dropField = 'هر دور کم می‌شه';
  static const floorField = 'کمترین وقت';
  static const rulesTitle = 'قانون‌های حرف';
  static const rulesHint = 'کلمه‌ای که به این حرف تموم شه، قانونش اجرا می‌شه.';
  static String prizeHintFor(int firstPercent) =>
      'نفر اول ${toPersianDigits(firstPercent)}٪ جایزه رو می‌بره، نفر دوم بقیه‌ش رو.';
  static const submit = 'بساز';

  // Result.
  static const again = 'دوباره';
  static String againFee(int fee) => 'ورودی ${toPersianDigits(fee)} سکه';
  static const reportWord = 'گزارش کلمهٔ غلط';
  static String resultTitle(int place) => switch (place) {
    1 => 'بردی!',
    2 => 'دوم شدی!',
    _ => 'این دفعه نشد',
  };
  static String won(int coins) => '${toPersianDigits(coins)} سکه گرفتی';
  static String place(int p) => 'نفر ${toPersianDigits(p)}';
  static String left(int count) =>
      count <= 0 ? 'حروفش تموم شد' : '${toPersianDigits(count)} تا مونده';
}
