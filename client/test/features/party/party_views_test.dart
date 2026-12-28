import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/core/services/audio_service.dart';
import 'package:wordchain/core/services/analytics_service.dart';
import 'package:wordchain/core/widgets/z_countdown_ring.dart';
import 'package:wordchain/core/widgets/z_mascot.dart';
import 'package:wordchain/features/party/audio/party_sounds.dart';
import 'package:wordchain/features/party/cubit/party_game_state.dart';
import 'package:wordchain/features/party/data/party_config.dart';
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/data/party_protocol.dart';
import 'package:wordchain/features/party/view/party_create_sheet.dart';
import 'package:wordchain/features/party/view/party_over_screen.dart';
import 'package:wordchain/features/party/view/widgets/party_choose_picker.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';

import '../../helpers/z_test_app.dart';
import 'party_data_support.dart';

Future<void> _pump(WidgetTester tester, Widget child) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(393, 852);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(zTestApp(child, reduceMotion: true));
  await tester.pump(const Duration(milliseconds: 100));
}

PartyPlacing _placing(String id, int place, {int payout = 0}) => PartyPlacing(
  player: PartyPlayer(id: id, name: 'نام $id'),
  place: place,
  payout: payout,
);

void main() {
  setUpAll(loadVazirmatn);

  group('a player who left (place 0)', () {
    Widget over(String myId) => PartyOverView(
      result: PartyResult(
        mode: PartyMode.race,
        myId: myId,
        fee: 20,
        placings: [
          _placing('a', 1, payout: 60),
          _placing('gone', 0),
          _placing('me', 0),
        ],
      ),
      onAgain: () {},
      onExit: () {},
    );

    testWidgets('gets the sad mascot and no podium', (tester) async {
      await _pump(tester, over('me'));
      expect(
        tester.widget<ZMascot>(find.byType(ZMascot)).mood,
        ZMascotMood.sad,
      );
      expect(find.text(PartyCopy.resultTitle(0)), findsOneWidget);
      // Listed below, without a place number.
      expect(find.text('–'), findsNWidgets(2));
      expect(find.text('۰'), findsNothing);
    });

    testWidgets('does not take a pedestal from the others', (tester) async {
      await _pump(tester, over('a'));
      expect(
        tester.widget<ZMascot>(find.byType(ZMascot)).mood,
        ZMascotMood.happy,
      );
      expect(find.text('–'), findsNWidgets(2));
    });
  });

  group('the create sheet follows the server', () {
    final narrow = PartyConfig.fromJson({
      ...configJson(),
      'seats': {'min': 4, 'max': 5, 'step': 1, 'default': 4},
      'fee_options': [0, 30],
      'default_fee': 30,
      'target': {'min': 50, 'max': 70, 'step': 20, 'default': 50},
      'rule_letters': ['م', 'ن', 'ر'],
      'rules': {
        'reverse': {'letter': 'م', 'on': true},
        'skip': {'letter': 'ن', 'on': false},
        'choose': {'letter': 'ر', 'on': false},
        'plus': {'letter': 'ن', 'on': false},
      },
      'prize_split': [60, 40],
    });

    testWidgets('ranges, fees, letters, defaults and the split', (
      tester,
    ) async {
      PartySettings? made;
      await _pump(
        tester,
        Material(
          child: SingleChildScrollView(
            child: PartyCreateSheet(
              config: narrow,
              onCreate: (s) => made = s,
              onClose: () {},
            ),
          ),
        ),
      );

      expect(find.textContaining('۶۰٪'), findsOneWidget);
      expect(find.text('۳۰'), findsOneWidget);
      expect(find.text('۱۰۰'), findsNothing);

      // Seats 4 → 5, and no further.
      await tester.tap(find.bySemanticsLabel('چند نفر؟، بیشتر'));
      await tester.tap(find.bySemanticsLabel('چند نفر؟، بیشتر'));
      // The target steps by the server's 20.
      await tester.tap(find.bySemanticsLabel('تعداد حروف، بیشتر'));
      await tester.pump();
      await tester.tap(find.text(PartyCopy.submit));

      expect(made!.seats, 5);
      expect(made!.target, 70);
      expect(made!.fee, 30);
      expect(made!.rules, const [PartyRule(PartyRuleKind.reverse, 'م')]);
    });
  });

  testWidgets('the choose ring runs over the server’s window', (tester) async {
    await _pump(
      tester,
      const Center(child: PartyChoosePicker(secondsLeft: 4, totalSeconds: 8)),
    );
    expect(
      tester.widget<ZCountdownRing>(find.byType(ZCountdownRing)).progress,
      .5,
    );
  });

  group('sounds', () {
    PartyGameState started({String mode = 'race'}) => reducePartyGame(
      const PartyGameState(myId: 'me'),
      PartyServerEvent.parse(gameStart(mode: mode))!,
    );

    PartyGameState then(PartyGameState s, Map<String, dynamic> message) =>
        reducePartyGame(s, PartyServerEvent.parse(message)!);

    test('a game starting', () {
      expect(soundsForParty(const PartyGameState(myId: 'me'), started()), [
        Sound.matchFound,
      ]);
    });

    test('my word, another’s, and a long one', () {
      final s = started();
      expect(soundsForParty(s, then(s, accepted('me', 'کتاب', count: 56))), [
        Sound.accepted,
        Sound.tileLand,
      ]);
      expect(soundsForParty(s, then(s, accepted('a', 'کتاب', count: 56))), [
        Sound.oppWord,
        Sound.tileLand,
      ]);
      expect(
        soundsForParty(s, then(s, accepted('me', 'کتابخانه', count: 52))),
        [Sound.longWord, Sound.tileLand],
      );
    });

    test('a rejected word sounds only for its writer', () {
      final s = started();
      final mine = {
        'type': 'word_rejected',
        'player_id': 'me',
        'reason': 'wrong_letter',
      };
      expect(soundsForParty(s, then(s, mine)), [Sound.rejected]);
      expect(soundsForParty(s, then(s, {...mine, 'player_id': 'a'})), isEmpty);
    });

    test('a rule, a timeout, the last seconds', () {
      final s = started();
      expect(soundsForParty(s, then(s, ruleFired('reverse'))), [Sound.toggle]);
      expect(
        soundsForParty(
          s,
          then(s, {
            'type': 'timeout',
            'player_id': 'a',
            'penalty': 5,
            'count': 65,
          }),
        ),
        [Sound.timeout],
      );
      final late = then(s, {
        'type': 'timer_update',
        'player_id': 'me',
        'remaining_ms': 3000,
      });
      expect(soundsForParty(s, late), [Sound.tick]);
    });

    test('the end: top two win', () {
      final s = started();
      expect(
        soundsForParty(
          s,
          then(s, gameOver([('a', 1, 42), ('me', 2, 18), ('b', 3, 0)])),
        ),
        [Sound.win],
      );
      expect(
        soundsForParty(
          s,
          then(s, gameOver([('a', 1, 60), ('b', 2, 0), ('me', 0, 0)])),
        ),
        [Sound.lose],
      );
    });
  });

  test('a room id is not part of the screen name', () {
    expect(screenNameForPath('/rooms'), '/rooms');
    expect(screenNameForPath('/rooms/abc123'), '/rooms/detail');
    expect(screenNameForPath('/party-game'), '/party-game');
  });
}
