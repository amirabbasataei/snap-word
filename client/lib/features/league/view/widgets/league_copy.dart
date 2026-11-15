import 'package:shamsi_date/shamsi_date.dart';
import 'package:wordchain/core/utils/iran_time.dart';
import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/features/league/data/league_models.dart';

/// Persian copy and formatting of the league pages. The strings are the ones
/// in the canvas (pages 21a–21k) word for word; numbers come from the models.

const _weekdayNames = [
  'دوشنبه',
  'سه‌شنبه',
  'چهارشنبه',
  'پنجشنبه',
  'جمعه',
  'شنبه',
  'یکشنبه',
];

DateTime _iran(DateTime t) => t.toUtc().add(iranOffset);

String _two(int v) => v.toString().padLeft(2, '0');

/// «۲۱:۰۰» — the Iran-time clock of [t].
String leagueClockLabel(DateTime t) {
  final i = _iran(t);
  return toPersianDigits('${_two(i.hour)}:${_two(i.minute)}');
}

/// «جمعه ۲۹ آبان · ساعت ۲۱:۰۰»
String leagueWhenLabel(DateTime t) {
  final i = _iran(t);
  final j = Jalali.fromDateTime(DateTime(i.year, i.month, i.day));
  return '${_weekdayNames[i.weekday - 1]} '
      '${toPersianDigits(j.day)} ${j.formatter.mN}'
      ' · ساعت ${leagueClockLabel(t)}';
}

/// «۰۰:۱۸:۴۰»
String leagueHmsLabel(Duration d) {
  final s = d.isNegative ? 0 : d.inSeconds;
  return toPersianDigits(
    '${_two(s ~/ 3600)}:${_two(s % 3600 ~/ 60)}:${_two(s % 60)}',
  );
}

/// «۰۹:۲۰»
String leagueMsLabel(Duration d) {
  final s = d.isNegative ? 0 : d.inSeconds;
  return toPersianDigits('${_two(s ~/ 60)}:${_two(s % 60)}');
}

/// Short column / schedule name: «یک‌هشتم» … «فینال».
String leagueRoundShort(LeagueRoundKind k) => switch (k) {
  LeagueRoundKind.roundOf16 => 'یک‌هشتم',
  LeagueRoundKind.quarterFinal => 'یک‌چهارم',
  LeagueRoundKind.semiFinal => 'نیمه‌نهایی',
  LeagueRoundKind.final_ => 'فینال',
};

/// Full name used in sentences: «یک‌هشتم نهایی» … «فینال».
String leagueRoundLong(LeagueRoundKind k) => switch (k) {
  LeagueRoundKind.roundOf16 => 'یک‌هشتم نهایی',
  LeagueRoundKind.quarterFinal => 'یک‌چهارم نهایی',
  LeagueRoundKind.semiFinal => 'نیمه‌نهایی',
  LeagueRoundKind.final_ => 'فینال',
};

/// «۱۰۰ هزار تومانی» for 100000.
String _tomanLabel(int toman) =>
    toman % 1000 == 0
        ? '${formatPersianNumber(toman ~/ 1000)} هزار تومانی'
        : '${formatPersianNumber(toman)} تومانی';

/// «شارژ ۱۰۰ هزار تومانی + ۱٬۰۰۰ سکه» · «۵۰۰ سکه» · «۲۰۰ سکه · نشان «لیگ حذفی»»
String leaguePrizeLabel(LeaguePrize p) {
  final coins = '${formatPersianNumber(p.coins)} سکه';
  if (p.chargeToman != null) {
    return 'شارژ ${_tomanLabel(p.chargeToman!)} + $coins';
  }
  if (p.badge) return '$coins · نشان «لیگ حذفی»';
  return coins;
}

String leaguePrizeTitle(LeaguePrizeTier t) => switch (t) {
  LeaguePrizeTier.champion => 'قهرمان',
  LeaguePrizeTier.finalist => 'فینالیست',
  LeaguePrizeTier.semiFinalist => 'نیمه‌نهایی',
};
