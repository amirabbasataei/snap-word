import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/debug/party_fakes.dart';
import 'package:wordchain/features/party/view/party_game_screen.dart';

import '../../helpers/z_test_app.dart';
import 'party_golden_support.dart';

Widget _game(PartyTableState state, {String draft = ''}) => PartyGameView(
  state: state,
  initialDraft: draft,
  onLeave: () {},
  onSubmit: (_) {},
  onChoose: (_) {},
  onTaunt: () {},
  premium: true,
  onMessage: (_) => true,
);

void main() {
  setUpAll(loadVazirmatn);

  // 3 to 6 seats in both modes, on my turn and on someone else's.
  for (final mode in PartyMode.values) {
    for (var seats = 3; seats <= 6; seats++) {
      for (final myTurn in [true, false]) {
        partyGoldens(
          'table_${mode.name}_${seats}_${myTurn ? 'mine' : 'theirs'}',
          () => _game(
            PartyFakes.table(seats: seats, mode: mode, myTurn: myTurn),
          ),
        );
      }
    }
  }

  partyGoldens(
    'table_eliminated_seat',
    () => _game(
      PartyFakes.table(
        seats: 5,
        mode: PartyMode.elimination,
        myTurn: false,
        out: {2},
        notice: const PartyNotice(PartyNoticeKind.eliminated, playerId: 'p2'),
      ),
    ),
  );

  partyGoldens(
    'table_watching',
    () => _game(
      PartyFakes.table(mode: PartyMode.elimination, myTurn: false, out: {0}),
    ),
  );

  partyGoldens(
    'table_choose_mine',
    () => _game(PartyFakes.table(seats: 5, chooseSecondsLeft: 4)),
  );

  partyGoldens(
    'table_choose_theirs',
    () => _game(
      PartyFakes.table(seats: 5, myTurn: false, chooseSecondsLeft: 4),
    ),
  );

  partyGoldens(
    'table_skip_penalty',
    () => _game(
      PartyFakes.table(
        myTurn: false,
        rules: PartyFakes.allRules,
        skippedId: 'p2',
        deltas: const {'p3': 5},
        notice: const PartyNotice(PartyNoticeKind.skipped, playerId: 'p2'),
      ),
    ),
  );

  partyGoldens(
    'table_rule_lit',
    () => _game(PartyFakes.table(), draft: 'نمک'),
  );

  // Half way through the 400 ms spin: the arrows point across the ring and
  // «برعکس» is popping in.
  partyGoldens(
    'table_reverse_mid',
    () => _game(PartyFakes.table(myTurn: false)),
    motion: true,
    after: (tester, wrap) async {
      await tester.pumpWidget(
        wrap(
          _game(
            PartyFakes.table(
              myTurn: false,
              clockwise: false,
              notice: const PartyNotice(PartyNoticeKind.reversed),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
    },
  );
}
