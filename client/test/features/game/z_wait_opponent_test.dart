import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/game/bloc/game_bloc.dart';
import 'package:wordchain/features/game/data/game_constants.dart';
import 'package:wordchain/features/game/view/widgets/z_wait_opponent.dart';
import 'package:wordchain/features/game/view/widgets/z_wait_opponent_gate.dart';

import '../../helpers/game_fakes.dart';
import '../../helpers/z_test_app.dart';

GameActive _active({String? opponent = 'سارا'}) => GameActive(
  localMatchId: -1,
  mode: 'classic',
  opponentType: 'multiplayer',
  wordChain: const [],
  wordScores: const [],
  score: 0,
  streak: 0,
  turnTimeRemaining: 15,
  guestHintUsesLeft: 999,
  continueUsed: false,
  isMyTurn: true,
  myPlayerId: 'me',
  opponentId: 'them',
  opponentUsername: opponent,
  opponentScore: 0,
  wordOwners: const [],
  powerupCounts: const {},
);

Widget _view(
  ZWaitPhase phase, {
  int left = 28,
  bool canWaitMore = true,
  VoidCallback? onCancel,
  VoidCallback? onStart,
  VoidCallback? onWaitMore,
}) => zTestApp(
  ZWaitOpponentView(
    phase: phase,
    secondsLeft: left,
    totalSeconds: 30,
    myName: 'آرش',
    opponentName: 'سارا',
    canWaitMore: canWaitMore,
    onCancel: onCancel,
    onStart: onStart,
    onWaitMore: onWaitMore,
  ),
  reduceMotion: true,
);

/// Hosts the gate; [state] drives it like the bloc would.
class _Host extends StatefulWidget {
  final ValueNotifier<GameState> state;
  final VoidCallback onCancel;
  const _Host({required this.state, required this.onCancel});

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<GameState>(
    valueListenable: widget.state,
    builder:
        (context, s, _) => ZWaitOpponentGate(
          state: s,
          opponentName: 'سارا',
          onCancel: widget.onCancel,
          builder: (_) => Text('MATCH ${s.runtimeType}'),
        ),
  );
}

void main() {
  setUpAll(loadVazirmatn);
  setUp(() {
    GetIt.I.registerSingleton<AuthCubit>(
      FakeAuthCubit(
        const AuthAuthenticated(userId: 'me', username: 'آرش', coins: 0),
      ),
    );
  });
  tearDown(() => GetIt.I.reset());

  group('view', () {
    testWidgets('waiting: seconds, copy, «در راه», cancel', (t) async {
      var cancelled = 0;
      await t.pumpWidget(
        _view(ZWaitPhase.waiting, onCancel: () => cancelled++),
      );
      expect(find.text('۲۸'), findsOneWidget);
      expect(find.text('منتظریم حریفت بیاد تو بازی…'), findsOneWidget);
      expect(find.text('در راه'), findsOneWidget);
      expect(find.text('آماده'), findsOneWidget);
      expect(find.text('شروع بازی'), findsNothing);
      await t.tap(find.text('بی‌خیال'));
      expect(cancelled, 1);
      await t.tap(find.bySemanticsLabel('بی‌خیال').first);
      expect(cancelled, 2);
    });

    testWidgets('found: start button, no cancel', (t) async {
      var started = 0;
      await t.pumpWidget(_view(ZWaitPhase.found, onStart: () => started++));
      expect(find.text('حریفت اومد!'), findsOneWidget);
      expect(find.text('آمد'), findsOneWidget);
      expect(find.text('بی‌خیال'), findsNothing);
      await t.tap(find.text('شروع بازی'));
      expect(started, 1);
    });

    testWidgets('found: the ✕ is not offered', (t) async {
      await t.pumpWidget(_view(ZWaitPhase.found, onCancel: () {}));
      expect(find.bySemanticsLabel('بی‌خیال'), findsNothing);
    });

    testWidgets('timeout: wait more + give up, or give up only', (t) async {
      var more = 0, cancelled = 0;
      await t.pumpWidget(
        _view(
          ZWaitPhase.timeout,
          left: 0,
          onWaitMore: () => more++,
          onCancel: () => cancelled++,
        ),
      );
      expect(find.text('حریفت نیومد'), findsOneWidget);
      expect(find.text('وقت تمام شد'), findsOneWidget);
      expect(find.text('نیومد'), findsOneWidget);
      await t.tap(find.text('کمی دیگه صبر کن'));
      await t.tap(find.text('بی‌خیال').last);
      expect((more, cancelled), (1, 1));

      await t.pumpWidget(
        _view(ZWaitPhase.timeout, left: 0, canWaitMore: false),
      );
      expect(find.text('کمی دیگه صبر کن'), findsNothing);
      expect(find.textContaining('سکه‌ای از تو کم نشد'), findsOneWidget);
      expect(find.text('بی‌خیال'), findsOneWidget);
    });
  });

  group('gate', () {
    Future<ValueNotifier<GameState>> pumpGate(
      WidgetTester t, {
      GameState initial = const GameLoading(),
      VoidCallback? onCancel,
    }) async {
      final state = ValueNotifier<GameState>(initial);
      await t.pumpWidget(
        zTestApp(
          _Host(state: state, onCancel: onCancel ?? () {}),
          reduceMotion: true,
        ),
      );
      return state;
    }

    testWidgets('hidden for the reveal delay, then waiting', (t) async {
      await pumpGate(t);
      expect(find.text('منتظریم حریفت بیاد تو بازی…'), findsNothing);
      await t.pump(GameConstants.roomWaitRevealDelay);
      expect(find.text('منتظریم حریفت بیاد تو بازی…'), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
      // The countdown runs from the full wait, minus what already passed.
      expect(find.text('منتظریم حریفت بیاد تو بازی…'), findsOneWidget);
    });

    testWidgets('a game_start inside the reveal delay never shows the screen', (
      t,
    ) async {
      final state = await pumpGate(t);
      await t.pump(const Duration(milliseconds: 500));
      state.value = _active();
      await t.pump();
      expect(find.text('MATCH GameActive'), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
      expect(find.text('حریفت اومد!'), findsNothing);
    });

    testWidgets(
      'game_start while waiting shows «found», then opens the match',
      (t) async {
        final state = await pumpGate(t);
        await t.pump(GameConstants.roomWaitRevealDelay);
        state.value = _active(opponent: 'مهدی');
        await t.pump();
        expect(find.text('حریفت اومد!'), findsOneWidget);
        expect(find.text('مهدی'), findsOneWidget);
        expect(find.text('MATCH GameActive'), findsNothing);
        await t.pump(GameConstants.roomFoundHold);
        expect(find.text('MATCH GameActive'), findsOneWidget);
      },
    );

    testWidgets('«شروع بازی» opens the match at once', (t) async {
      final state = await pumpGate(t);
      await t.pump(GameConstants.roomWaitRevealDelay);
      state.value = _active();
      await t.pump();
      await t.tap(find.text('شروع بازی'));
      await t.pump();
      expect(find.text('MATCH GameActive'), findsOneWidget);
      await t.pump(GameConstants.roomFoundHold);
    });

    testWidgets(
      'the countdown reaches 0: timeout, «کمی دیگه صبر کن» restarts it',
      (t) async {
        await pumpGate(t);
        await t.pump(GameConstants.roomWaitRevealDelay);
        await t.pump(const Duration(seconds: GameConstants.roomWaitTimeoutSec));
        expect(find.text('حریفت نیومد'), findsOneWidget);
        await t.tap(find.text('کمی دیگه صبر کن'));
        await t.pump();
        expect(find.text('منتظریم حریفت بیاد تو بازی…'), findsOneWidget);
        expect(
          find.text('۱۲۰'),
          findsOneWidget,
          reason: 'the new period starts from the full time',
        );
      },
    );

    testWidgets(
      'server cancel (opponent_unavailable): timeout, nothing to wait for',
      (t) async {
        final state = await pumpGate(t);
        state.value = const GameError(
          'حریف وارد بازی نشد. سکه‌ای از تو کم نشد.',
          opponentUnavailable: true,
        );
        await t.pump();
        expect(find.text('حریفت نیومد'), findsOneWidget);
        expect(find.text('کمی دیگه صبر کن'), findsNothing);
        expect(find.text('بی‌خیال'), findsOneWidget);
      },
    );

    testWidgets('other errors and results go to the screen builder', (t) async {
      final state = await pumpGate(t);
      await t.pump(GameConstants.roomWaitRevealDelay);
      state.value = const GameError('سکهٔ کافی برای ورودی بازی نداری.');
      await t.pump();
      expect(find.text('MATCH GameError'), findsOneWidget);
    });

    testWidgets('cancel from the waiting screen is forwarded', (t) async {
      var cancelled = 0;
      await pumpGate(t, onCancel: () => cancelled++);
      await t.pump(GameConstants.roomWaitRevealDelay);
      await t.tap(find.text('بی‌خیال'));
      expect(cancelled, 1);
    });
  });
}
