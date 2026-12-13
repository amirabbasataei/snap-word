import 'package:shamsi_date/shamsi_date.dart';
import 'package:wordchain/core/utils/iran_time.dart';
import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/features/tournament/data/tournament_models.dart';

/// Persian copy and formatting of the tournament pages. The strings are the ones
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
String tournamentClockLabel(DateTime t) {
  final i = _iran(t);
  return toPersianDigits('${_two(i.hour)}:${_two(i.minute)}');
}

/// «جمعه ۲۹ آبان · ساعت ۲۱:۰۰»
String tournamentWhenLabel(DateTime t) {
  final i = _iran(t);
  final j = Jalali.fromDateTime(DateTime(i.year, i.month, i.day));
  return '${_weekdayNames[i.weekday - 1]} '
      '${toPersianDigits(j.day)} ${j.formatter.mN}'
      ' · ساعت ${tournamentClockLabel(t)}';
}

/// «۰۰:۱۸:۴۰»
String tournamentHmsLabel(Duration d) {
  final s = d.isNegative ? 0 : d.inSeconds;
  return toPersianDigits(
    '${_two(s ~/ 3600)}:${_two(s % 3600 ~/ 60)}:${_two(s % 60)}',
  );
}

/// «۰۹:۲۰»
String tournamentMsLabel(Duration d) {
  final s = d.isNegative ? 0 : d.inSeconds;
  return toPersianDigits('${_two(s ~/ 60)}:${_two(s % 60)}');
}

/// Short column / schedule name of the round with [size] players left:
/// «دور ۶۴» … «یک‌هشتم», «یک‌چهارم», «نیمه‌نهایی», «فینال».
String tournamentRoundShort(int size) => switch (size) {
  2 => 'فینال',
  4 => 'نیمه‌نهایی',
  8 => 'یک‌چهارم',
  16 => 'یک‌هشتم',
  _ => 'دور ${toPersianDigits(size)}',
};

/// Full name used in sentences: «دور ۶۴ نفره» … «یک‌هشتم نهایی» … «فینال».
String tournamentRoundLong(int size) => switch (size) {
  2 => 'فینال',
  4 => 'نیمه‌نهایی',
  8 => 'یک‌چهارم نهایی',
  16 => 'یک‌هشتم نهایی',
  _ => 'دور ${toPersianDigits(size)} نفره',
};

/// «بستهٔ اینترنت ۳۰ گیگی» for 30.
String _dataLabel(int gb) => 'بستهٔ اینترنت ${formatPersianNumber(gb)} گیگی';

/// «بستهٔ اینترنت ۳۰ گیگی + ۱٬۰۰۰ سکه» · «۵۰۰ سکه» · «۲۰۰ سکه · نشان «تورنمنت»»
String tournamentPrizeLabel(TournamentPrize p) {
  final coins = '${formatPersianNumber(p.coins)} سکه';
  if (p.dataGb != null) {
    return '${_dataLabel(p.dataGb!)} + $coins';
  }
  if (p.badge) return '$coins · نشان «تورنمنت»';
  return coins;
}

String tournamentPrizeTitle(TournamentPrizeTier t) => switch (t) {
  TournamentPrizeTier.champion => 'قهرمان',
  TournamentPrizeTier.finalist => 'فینالیست',
  TournamentPrizeTier.semiFinalist => 'نیمه‌نهایی',
};
