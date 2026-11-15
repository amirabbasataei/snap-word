import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/core/theme/app_theme.dart';
import 'package:wordchain/features/league/cubit/league_state.dart';
import 'package:wordchain/features/league/data/league_models.dart';
import 'package:wordchain/features/league/view/league_bracket_screen.dart';
import 'package:wordchain/features/league/view/league_registration_screen.dart';
import 'package:wordchain/features/league/view/widgets/league_bracket_parts.dart';
import 'package:wordchain/features/league/view/widgets/league_copy.dart';
import 'package:wordchain/features/league/view/widgets/league_registration_cards.dart';
import 'package:wordchain/features/league/view/widgets/league_registration_info.dart';

import '../../helpers/z_test_app.dart';
import 'league_test_support.dart';

Future<void> _pump(WidgetTester tester, Widget view) async {
  await loadVazirmatn();
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(396, 812);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      builder:
          (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: child!,
            ),
          ),
      home: view,
    ),
  );
  await tester.pump();
}

class _Taps {
  final log = <String>[];

  LeagueRegistrationActions get actions => LeagueRegistrationActions(
    onRegister: () => log.add('register'),
    onCancel: () => log.add('cancel'),
    onWaitingList: () => log.add('waiting'),
    onOpenBracket: () => log.add('bracket'),
    onVerifyPhone: () => log.add('verify'),
  );
}

LeagueRegistrationView _reg(LeagueRegistrationState state, _Taps taps) =>
    LeagueRegistrationView(
      state: state,
      now: () => leagueGoldenNow,
      onBack: () => taps.log.add('back'),
      onRetry: () => taps.log.add('retry'),
      actions: taps.actions,
      onReminder: (on) => taps.log.add('reminder:$on'),
    );

LeagueBracketView _bracketView(
  LeagueBracketState state,
  List<String> log, {
  DateTime? now,
}) => LeagueBracketView(
  state: state,
  now: () => now ?? leagueGoldenNow,
  onBack: () => log.add('back'),
  onRetry: () => log.add('retry'),
  onStart: () => log.add('start'),
  onWatch: () => log.add('watch'),
  onClaim: () => log.add('claim'),
  onHome: () => log.add('home'),
);

void main() {
  group('registration page', () {
    Future<LeagueRegistrationState> loaded(LeagueRegistrationStatus s) async =>
        LeagueRegistrationState(
          load: LeagueLoad.loaded,
          registration: await goldenRepo(start: s).fetchRegistration(),
        );

    testWidgets('shows loading, empty and failed loads', (t) async {
      final taps = _Taps();
      await _pump(t, _reg(const LeagueRegistrationState(), taps));
      expect(find.text('کمی صبر کن…'), findsOneWidget);

      await _pump(
        t,
        _reg(const LeagueRegistrationState(load: LeagueLoad.empty), taps),
      );
      expect(find.text('فعلاً لیگی در کار نیست'), findsOneWidget);

      await _pump(
        t,
        _reg(
          const LeagueRegistrationState(
            load: LeagueLoad.failed,
            message: 'لود نشد',
          ),
          taps,
        ),
      );
      expect(find.text('لود نشد'), findsOneWidget);
      await t.tap(find.text('تلاش دوباره'));
      expect(taps.log, ['retry']);
      // Back stays reachable in every state.
      await t.tap(find.bySemanticsLabel('بازگشت'));
      expect(taps.log, ['retry', 'back']);
    });

    testWidgets('open: counts, countdown and the register button', (t) async {
      final taps = _Taps();
      await _pump(t, _reg(await loaded(LeagueRegistrationStatus.open), taps));
      expect(find.text('لیگ حذفی جمعه‌شب'), findsOneWidget);
      expect(find.text('۱۱ از ۱۶ نفر'), findsOneWidget);
      expect(find.text('جمعه ۲۹ آبان · ساعت ۲۱:۰۰'), findsOneWidget);
      // 3 h 24 m 15 s to go.
      for (final v in ['۰۳', '۲۴', '۱۵']) {
        expect(
          find.descendant(
            of: find.byType(LeagueCountdownTiles),
            matching: find.text(v),
          ),
          findsOneWidget,
          reason: v,
        );
      }
      expect(find.text('فقط ۵ جای خالی مانده · ورود رایگان'), findsOneWidget);
      await t.tap(find.text('ثبت‌نام در لیگ'));
      expect(taps.log, ['register']);
    });

    testWidgets('registered: banner, own seat, bracket and cancel', (t) async {
      final taps = _Taps();
      await _pump(
        t,
        _reg(await loaded(LeagueRegistrationStatus.registered), taps),
      );
      expect(find.text('ثبت‌نامت انجام شد!'), findsOneWidget);
      expect(
        find.text('قرعه‌کشی ۵ دقیقه قبل از شروع انجام می‌شود'),
        findsOneWidget,
      );
      expect(find.textContaining('جای تو: صندلی ۱۲'), findsOneWidget);
      await t.tap(find.text('جدول لیگ'));
      await t.tap(find.text('لغو ثبت‌نام'));
      expect(taps.log, ['bracket', 'cancel']);
    });

    testWidgets('full, closed and unverified bars', (t) async {
      var taps = _Taps();
      await _pump(t, _reg(await loaded(LeagueRegistrationStatus.full), taps));
      expect(find.text('تکمیل · ۱۶ از ۱۶'), findsOneWidget);
      expect(
        find.text('ظرفیت تکمیل شد · ۷ نفر در لیست انتظارند'),
        findsOneWidget,
      );
      await t.tap(find.text('ورود به لیست انتظار'));
      expect(taps.log, ['waiting']);

      taps = _Taps();
      await _pump(t, _reg(await loaded(LeagueRegistrationStatus.closed), taps));
      expect(
        find.text('لیگ شروع شده · یک‌هشتم نهایی در جریان است'),
        findsOneWidget,
      );
      expect(
        find.text('ثبت‌نام بسته شد · دور بعد جمعه‌ی آینده'),
        findsOneWidget,
      );
      await t.tap(find.text('تماشای جدول زنده'));
      expect(taps.log, ['bracket']);

      taps = _Taps();
      await _pump(
        t,
        _reg(await loaded(LeagueRegistrationStatus.needsVerification), taps),
      );
      await t.tap(find.text('تأیید شماره‌ی موبایل'));
      expect(taps.log, ['verify']);
    });

    testWidgets('the reminder switch reports the new value', (t) async {
      final taps = _Taps();
      await _pump(
        t,
        _reg(await loaded(LeagueRegistrationStatus.registered), taps),
      );
      await t.scrollUntilVisible(
        find.text('یادآوری شروع دور'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await t.tap(find.bySemanticsLabel('یادآوری شروع دور').last);
      expect(taps.log, ['reminder:false']);
    });
  });

  group('bracket page', () {
    Future<LeagueBracketState> state(
      int stage,
      bool live, {
      bool alive = true,
    }) async => LeagueBracketState(
      load: LeagueLoad.loaded,
      bracket:
          await goldenRepo(
            stage: stage,
            live: live,
            alive: alive,
          ).fetchBracket(),
    );

    testWidgets('loading, empty and failed loads', (t) async {
      final log = <String>[];
      await _pump(t, _bracketView(const LeagueBracketState(), log));
      expect(find.text('کمی صبر کن…'), findsOneWidget);
      await _pump(
        t,
        _bracketView(const LeagueBracketState(load: LeagueLoad.empty), log),
      );
      expect(find.text('هنوز جدولی کشیده نشده'), findsOneWidget);
      await _pump(
        t,
        _bracketView(
          const LeagueBracketState(load: LeagueLoad.failed, message: 'لود نشد'),
          log,
        ),
      );
      await t.tap(find.text('تلاش دوباره'));
      expect(log, ['retry']);
    });

    testWidgets('waiting for the next round: muted button, no tap', (t) async {
      final log = <String>[];
      await _pump(t, _bracketView(await state(2, false), log));
      expect(find.text('دور ۲ تمام شد'), findsOneWidget);
      expect(find.text('حریف تو: نوید ا.'), findsOneWidget);
      expect(find.text('بازی ساعت ۲۲:۰۰ شروع می‌شود'), findsOneWidget);
      expect(find.text('شروع بازی'), findsNothing);
    });

    testWidgets('live round: the start button works', (t) async {
      final log = <String>[];
      await _pump(
        t,
        _bracketView(
          await state(1, true),
          log,
          now: leagueGoldenFirstRound.add(
            const Duration(minutes: 50, seconds: 40),
          ),
        ),
      );
      expect(find.text('یک‌چهارم نهایی · زنده'), findsOneWidget);
      expect(find.text('۴ بازی در جریان · ۸ بازیکن'), findsOneWidget);
      expect(find.text('۰۹:۲۰ مانده'), findsOneWidget);
      await t.tap(find.text('شروع بازی'));
      expect(log, ['start']);
    });

    testWidgets('champion claims; a claimed prize is muted', (t) async {
      final log = <String>[];
      final repo = goldenRepo(stage: 4, live: false);
      await _pump(
        t,
        _bracketView(
          LeagueBracketState(
            load: LeagueLoad.loaded,
            bracket: await repo.fetchBracket(),
          ),
          log,
        ),
      );
      expect(find.text('تو قهرمان شدی!'), findsOneWidget);
      expect(
        find.text('جایزه: شارژ ۱۰۰ هزار تومانی + ۱٬۰۰۰ سکه'),
        findsOneWidget,
      );
      await t.tap(find.text('دریافت جایزه'));
      expect(log, ['claim']);

      final claimed = await repo.claimPrize();
      await _pump(
        t,
        _bracketView(
          LeagueBracketState(load: LeagueLoad.loaded, bracket: claimed),
          log,
        ),
      );
      expect(find.text('دریافت جایزه'), findsNothing);
      expect(find.text('جایزه‌ات رو گرفتی'), findsOneWidget);
    });
  });

  group('bracket copy', () {
    Future<LeagueBracketCopy> copy(
      int stage,
      bool live, {
      bool alive = true,
    }) async => LeagueBracketCopy.of(
      (await goldenRepo(
        stage: stage,
        live: live,
        alive: alive,
      ).fetchBracket())!,
    );

    test('knocked out: where, to whom and what is left to do', () async {
      final c = await copy(2, true, alive: false);
      expect(c.stripTitle, 'در یک‌چهارم نهایی حذف شدی');
      expect(c.stripSub, startsWith('به سینا ر. باختی · '));
      expect(c.stripMeOut, isTrue);
      expect(c.action, LeagueBracketAction.watch);
      expect(c.actionLabel, 'تماشای زنده‌ی نیمه‌نهایی');
      expect(
        (await copy(2, false, alive: false)).actionLabel,
        'یادآوری نیمه‌نهایی',
      );
    });

    test('someone else took the cup', () async {
      final c = await copy(4, false, alive: false);
      expect(c.statusSub, isNot('قهرمان: تو!'));
      expect(c.stripTitle, startsWith('قهرمان: '));
      expect(c.stripSub, 'تو در یک‌چهارم نهایی حذف شدی');
      expect(c.action, LeagueBracketAction.home);
    });

    test('a spectator gets no strip and no button', () async {
      final b = (await goldenRepo(stage: 1, live: true).fetchBracket())!;
      final watcher = LeagueBracket(
        editionId: b.editionId,
        players: b.players,
        rounds: b.rounds,
        myId: 'someone-else',
      );
      expect(LeagueBracketCopy.of(watcher).spectator, isTrue);
    });

    test('Persian labels', () {
      expect(
        leagueHmsLabel(const Duration(minutes: 18, seconds: 40)),
        '۰۰:۱۸:۴۰',
      );
      expect(leagueMsLabel(const Duration(minutes: 9, seconds: 20)), '۰۹:۲۰');
      expect(leagueHmsLabel(const Duration(seconds: -5)), '۰۰:۰۰:۰۰');
      expect(
        leaguePrizeLabel(
          const LeaguePrize(
            tier: LeaguePrizeTier.semiFinalist,
            coins: 200,
            badge: true,
          ),
        ),
        '۲۰۰ سکه · نشان «لیگ حذفی»',
      );
    });
  });
}
