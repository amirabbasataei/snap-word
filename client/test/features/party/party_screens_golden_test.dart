import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/widgets/z_bottom_nav.dart';
import 'package:wordchain/features/friends/data/friends_repository.dart';
import 'package:wordchain/features/home/view/widgets/home_board_button.dart';
import 'package:wordchain/features/home/view/widgets/home_scene_background.dart';
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/debug/party_fakes.dart';
import 'package:wordchain/features/party/view/party_code_dialog.dart';
import 'package:wordchain/features/party/view/party_create_sheet.dart';
import 'package:wordchain/features/party/view/party_invite_dialog.dart';
import 'package:wordchain/features/party/view/party_list_screen.dart';
import 'package:wordchain/features/party/view/party_over_screen.dart';
import 'package:wordchain/features/party/view/party_waiting_screen.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';

import '../../helpers/z_test_app.dart';
import 'party_golden_support.dart';

/// The tab as the shell will frame it: the list above the new dock.
Widget _tab(
  PartyListStatus status, {
  List<PartyRoomSummary> rooms = const [],
}) => Scaffold(
  body: PartyListView(
    status: status,
    rooms: rooms,
    onQuickJoin: () {},
    onCreate: () {},
    onJoinCode: () {},
    onJoin: (_) {},
    onRetry: () {},
  ),
  bottomNavigationBar: ZBottomNav(
    roomsTab: true,
    currentIndex: ZBottomNav.roomsItem,
    friendsBadge: 2,
    onTap: (_) {},
  ),
);

/// The sheet as `showZDialog` frames it, over the scrim and the rooms tab.
Widget _sheet({
  PartySettings settings = const PartySettings(),
  double scroll = 0,
}) => Builder(
  builder:
      (context) => Stack(
        children: [
          _tab(PartyListStatus.loaded, rooms: PartyFakes.rooms),
          Positioned.fill(child: ColoredBox(color: context.zs.scrim)),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: Material(
                  type: MaterialType.transparency,
                  child: PartyCreateSheet(
                    initial: settings,
                    initialScrollOffset: scroll,
                    onCreate: (_) {},
                    onClose: () {},
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
);

Widget _waiting(PartyWaitingState state) => PartyWaitingView(
  state: state,
  onLeave: () {},
  onShareCode: () {},
  onInvite: () {},
  onStart: () {},
);

Widget _over(PartyResult result) =>
    PartyOverView(result: result, onAgain: () {}, onExit: () {});

void main() {
  setUpAll(loadVazirmatn);

  partyGoldens(
    'list_rooms',
    () => _tab(PartyListStatus.loaded, rooms: PartyFakes.rooms),
  );
  partyGoldens('list_empty', () => _tab(PartyListStatus.loaded));
  partyGoldens('list_loading', () => _tab(PartyListStatus.loading));
  partyGoldens('list_failed', () => _tab(PartyListStatus.failed));
  partyGoldens('list_closed', () => _tab(PartyListStatus.closed));

  partyGoldens('create_race', _sheet);
  // The end of the form, with the letter picker of one rule open.
  partyGoldens(
    'create_rules',
    () => _sheet(
      settings: const PartySettings(mode: PartyMode.elimination),
      scroll: 2000,
    ),
    after: (tester, wrap) async {
      await tester.tap(find.bySemanticsLabel('حرف قانون پرش: ش'));
      await tester.pump();
      await tester.drag(
        find
            .descendant(
              of: find.byType(PartyCreateSheet),
              matching: find.byType(SingleChildScrollView),
            )
            .first,
        const Offset(0, -600),
      );
      await settlePartyPictures(tester);
    },
  );

  partyGoldens('waiting_host', () => _waiting(PartyFakes.waiting()));
  partyGoldens(
    'waiting_guest',
    () => _waiting(PartyFakes.waiting(host: false, private: false)),
  );
  partyGoldens(
    'waiting_full',
    () => _waiting(
      PartyFakes.waiting(joined: 6, seats: 6, private: false, startsIn: 3),
    ),
  );

  partyGoldens('result_first', () => _over(PartyFakes.result()));
  partyGoldens('result_second', () => _over(PartyFakes.result(myPlace: 2)));
  partyGoldens(
    'result_lost',
    () => _over(
      PartyFakes.result(myPlace: 4, mode: PartyMode.elimination),
    ),
  );

  // Both dialogs are opened the way the app opens them, over the screen that
  // has their button.
  Future<void> openCode(WidgetTester tester, {String? type}) async {
    showPartyCodeDialog(
      tester.element(find.byType(PartyListView)),
      onSubmit: (_) async => PartyCopy.codeNotFound,
    );
    await settlePartyPictures(tester);
    if (type == null) return;
    await tester.enterText(find.byType(TextField), type);
    await tester.pump();
    await tester.tap(find.text(PartyCopy.join).last);
    await settlePartyPictures(tester);
  }

  partyGoldens(
    'code_empty',
    () => _tab(PartyListStatus.loaded, rooms: PartyFakes.rooms),
    after: (tester, _) => openCode(tester),
  );
  partyGoldens(
    'code_error',
    () => _tab(PartyListStatus.loaded, rooms: PartyFakes.rooms),
    after: (tester, _) => openCode(tester, type: 'ABC234'),
  );

  void inviteGolden(
    String name, {
    List<FriendModel> friends = PartyFakes.friends,
    PartyFriendsStatus status = PartyFriendsStatus.loaded,
  }) => partyGoldens(
    name,
    () => _waiting(PartyFakes.waiting()),
    after: (tester, _) async {
      showPartyInviteDialog(
        tester.element(find.byType(PartyWaitingView)),
        friends: friends,
        status: status,
        inRoom: const {'p1', 'p2'},
        freeSeats: 1,
        onInvite: (_) {},
      );
      await settlePartyPictures(tester);
    },
  );

  inviteGolden('invite_friends');
  inviteGolden('invite_empty', friends: const []);
  inviteGolden('invite_failed', status: PartyFriendsStatus.failed);

  partyGoldens(
    'dock_rooms',
    () => Scaffold(
      body: const SizedBox.expand(),
      bottomNavigationBar: ZBottomNav(
        roomsTab: true,
        currentIndex: 0,
        friendsBadge: 2,
        tournamentBadge: true,
        onTap: (_) {},
      ),
    ),
  );

  partyGoldens(
    'home_board_button',
    () => Scaffold(
      body: Stack(
        children: [
          const Positioned.fill(child: HomeSceneBackground()),
          PositionedDirectional(
            start: 12,
            bottom: 40,
            child: HomeBoardButton(onTap: () {}),
          ),
        ],
      ),
    ),
  );
}
