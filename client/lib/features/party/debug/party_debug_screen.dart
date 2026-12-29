import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_theme.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/widgets/z_bottom_nav.dart';
import 'package:wordchain/core/widgets/z_toast.dart';
import 'package:wordchain/features/home/view/widgets/home_board_button.dart';
import 'package:wordchain/features/home/view/widgets/home_scene_background.dart';
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/debug/party_fakes.dart';
import 'package:wordchain/features/party/view/party_code_dialog.dart';
import 'package:wordchain/features/party/view/party_create_sheet.dart';
import 'package:wordchain/features/party/view/party_game_screen.dart';
import 'package:wordchain/features/party/view/party_invite_dialog.dart';
import 'package:wordchain/features/party/view/party_list_screen.dart';
import 'package:wordchain/features/party/view/party_over_screen.dart';
import 'package:wordchain/features/party/view/party_waiting_screen.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';
import 'package:wordchain/features/party/view/widgets/party_parts.dart';

/// `/debug/party` (debug builds only): every group room screen on fake data,
/// with arrows to step through the states and a light/dark switch. Stepping
/// between table states plays the real animations (reverse, count down).
class PartyDebugScreen extends StatefulWidget {
  const PartyDebugScreen({super.key});

  @override
  State<PartyDebugScreen> createState() => _PartyDebugScreenState();
}

class _PartyDebugScreenState extends State<PartyDebugScreen> {
  int _index = 0;
  bool _dark = false;

  /// Where the switcher was dragged to, from its resting place at the top.
  Offset _moved = Offset.zero;

  void _say(String what) => ZToast.show(context, what);

  Widget _game(PartyTableState state, {String draft = ''}) => PartyGameView(
    // One element for all table states, so changes animate.
    key: ValueKey('game-$draft'),
    state: state,
    initialDraft: draft,
    onLeave: () => _say('خروج'),
    onSubmit: (w) => _say(w),
    onChoose: (id) => _say(state.player(id)?.name ?? id),
    onTaunt: () => _say('طعنه'),
    premium: true,
    onMessage: (text) {
      _say(text);
      return true;
    },
  );

  Widget _list(
    PartyListStatus status, {
    List<PartyRoomSummary> rooms = const [],
  }) => Scaffold(
    body: PartyListView(
      status: status,
      rooms: rooms,
      onQuickJoin: () => _say('ورود سریع'),
      onCreate: () async {
        final made = await showPartyCreateSheet(context);
        if (made != null && mounted) _say('${made.seats} نفر');
      },
      // Any code but K7PM2Q is turned down.
      onJoinCode:
          () => showPartyCodeDialog(
            context,
            onSubmit:
                (code) async =>
                    code == 'K7PM2Q' ? null : PartyCopy.codeNotFound,
          ),
      onJoin: _say,
      onRetry: () => _say('دوباره'),
    ),
    bottomNavigationBar: ZBottomNav(
      currentIndex: ZBottomNav.roomsIndex,
      onTap: (_) {},
    ),
  );

  Widget _waiting(PartyWaitingState state) => PartyWaitingView(
    state: state,
    onBack: () => _say('برگشت'),
    onLeave: () => _say('خروج'),
    onShareCode: () => _say('کد'),
    onInvite:
        () => showPartyInviteDialog(
          context,
          friends: PartyFakes.friends,
          inRoom: {for (final p in state.players) p.id},
          freeSeats: state.settings.seats - state.players.length,
          onInvite: (_) {},
        ),
    onStart: () => _say('شروع'),
  );

  Widget _over(PartyResult result) => PartyOverView(
    result: result,
    onAgain: () => _say('دوباره'),
    onExit: () => _say('خروج'),
    onReport: () => _say(PartyCopy.reportWord),
  );

  late final List<(String, Widget Function())> _states = [
    for (var n = 3; n <= 6; n++)
      ('race $n', () => _game(PartyFakes.table(seats: n))),
    ('4, direction flipped', () {
      return _game(
        PartyFakes.table(
          clockwise: false,
          myTurn: false,
          notice: const PartyNotice(PartyNoticeKind.reversed),
        ),
      );
    }),
    (
      'skip + penalty',
      () => _game(
        PartyFakes.table(
          myTurn: false,
          skippedId: 'p2',
          deltas: const {'p3': 5},
          notice: const PartyNotice(PartyNoticeKind.skipped, playerId: 'p2'),
        ),
      ),
    ),
    (
      'word flies, count drops',
      () => _game(
        PartyFakes.table(
          myTurn: false,
          deltas: const {'p0': -6},
          flight: const PartyFlight(seq: 1, word: 'نردبان', toId: 'p0'),
        ),
      ),
    ),
    (
      'taunts',
      () => _game(
        PartyFakes.table(seats: 5, myTurn: false, taunts: PartyFakes.taunts),
      ),
    ),
    ('typing a rule letter', () => _game(PartyFakes.table(), draft: 'نمک')),
    (
      'choose (me)',
      () => _game(PartyFakes.table(chooseSecondsLeft: 4)),
    ),
    (
      'choose (other)',
      () => _game(PartyFakes.table(myTurn: false, chooseSecondsLeft: 4)),
    ),
    for (var n = 3; n <= 6; n++)
      (
        'elimination $n',
        () => _game(
          PartyFakes.table(
            seats: n,
            mode: PartyMode.elimination,
            myTurn: false,
            out: {if (n > 3) 2},
          ),
        ),
      ),
    (
      'watching (I am out)',
      () => _game(
        PartyFakes.table(
          mode: PartyMode.elimination,
          myTurn: false,
          out: {0},
        ),
      ),
    ),
    ('list', () => _list(PartyListStatus.loaded, rooms: PartyFakes.rooms)),
    ('list empty', () => _list(PartyListStatus.loaded)),
    ('list loading', () => _list(PartyListStatus.loading)),
    ('list failed', () => _list(PartyListStatus.failed)),
    ('list closed', () => _list(PartyListStatus.closed)),
    ('waiting (host)', () => _waiting(PartyFakes.waiting())),
    ('waiting (guest)', () => _waiting(PartyFakes.waiting(host: false))),
    (
      'waiting, full',
      () => _waiting(
        PartyFakes.waiting(joined: 6, seats: 6, private: false, startsIn: 3),
      ),
    ),
    ('result 1st', () => _over(PartyFakes.result())),
    ('result 2nd', () => _over(PartyFakes.result(myPlace: 2))),
    (
      'result lost',
      () => _over(
        PartyFakes.result(myPlace: 4, mode: PartyMode.elimination),
      ),
    ),
    ('home button', _home),
  ];

  Widget _home() => Scaffold(
    body: Stack(
      children: [
        const Positioned.fill(child: HomeSceneBackground()),
        Center(child: HomeBoardButton(onTap: () => _say('جدول'))),
      ],
    ),
  );

  void _step(int by) =>
      setState(() => _index = (_index + by) % _states.length);

  @override
  Widget build(BuildContext context) {
    final (name, build) = _states[_index];
    return Theme(
      data: _dark ? AppTheme.dark : AppTheme.light,
      child: Builder(
        builder:
            (context) => Stack(
              children: [
                Positioned.fill(child: build()),
                // The switcher floats on top; drag it out of the way.
                Positioned(
                  top: MediaQuery.paddingOf(context).top + _moved.dy,
                  left: _moved.dx,
                  right: -_moved.dx,
                  child: Center(
                    child: GestureDetector(
                      onPanUpdate:
                          (d) => setState(() => _moved += d.delta),
                      child: Material(
                        type: MaterialType.transparency,
                        child: ChunkyBox(
                        fill: context.z.inkSurface.withValues(alpha: .85),
                        depth: 0,
                        radius: 999,
                        borderWidth: 1,
                        highlight: false,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _arrow(context, '‹', () => _step(-1)),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 150),
                              child: Text(
                                name,
                                key: const ValueKey('party-debug-state'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textDirection: TextDirection.ltr,
                                style: partyText(
                                  11,
                                  FontWeight.w700,
                                  context.z.onInkSurface,
                                ),
                              ),
                            ),
                            _arrow(context, '›', () => _step(1)),
                            _arrow(
                              context,
                              '◐',
                              () => setState(() => _dark = !_dark),
                            ),
                          ],
                        ),
                      ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
      ),
    );
  }

  Widget _arrow(BuildContext context, String glyph, VoidCallback onTap) =>
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
          child: Text(
            glyph,
            style: partyText(16, FontWeight.w900, context.z.onInkSurface),
          ),
        ),
      );
}
