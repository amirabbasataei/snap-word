import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/features/friends/data/friends_repository.dart';
import 'package:wordchain/features/party/data/party_models.dart';

/// Made-up states of the group room screens, for `/debug/party` and the golden
/// tests. Nothing here ships: the route exists in debug builds only.
abstract final class PartyFakes {
  static const _names = ['آرش', 'سارا', 'امیررضا', 'مینا', 'کیان', 'نیلوفر'];

  static const rules = [
    PartyRule(PartyRuleKind.reverse, 'ق'),
    PartyRule(PartyRuleKind.skip, 'ش'),
    PartyRule(PartyRuleKind.choose, 'ک'),
  ];

  static const allRules = [...rules, PartyRule(PartyRuleKind.plus, 'ف')];

  static List<PartyPlayer> players(
    int n, {
    List<int> counts = const [42, 31, 55, 18, 47, 60],
    Set<int> out = const {},
  }) => [
    for (var i = 0; i < n; i++)
      PartyPlayer(
        id: 'p$i',
        name: _names[i],
        count: counts[i],
        out: out.contains(i),
      ),
  ];

  /// Ends in «ن», so the next word starts with it.
  static const words = ['ماهی', 'یخچال', 'لیوان', 'نردبان'];

  static PartyTableState table({
    int seats = 4,
    PartyMode mode = PartyMode.race,
    bool myTurn = true,
    Set<int> out = const {},
    bool clockwise = true,
    int round = 3,
    int secondsLeft = 9,
    String? skippedId,
    int? chooseSecondsLeft,
    PartyNotice? notice,
    Map<String, int> deltas = const {},
    List<PartyRule> rules = PartyFakes.rules,
    int minLetters = 0,
    PartyFlight? flight,
    Map<String, PartyTaunt> taunts = const {},
  }) => PartyTableState(
    mode: mode,
    players: players(seats, out: out),
    currentId: myTurn ? 'p0' : 'p1',
    round: round,
    secondsLeft: secondsLeft,
    turnSeconds: 12,
    rules: rules,
    words: words,
    nextLetter: 'ن',
    clockwise: clockwise,
    skippedId: skippedId,
    chooseSecondsLeft: chooseSecondsLeft,
    notice: notice,
    deltas: deltas,
    minLetters: minLetters,
    flight: flight,
    taunts: taunts,
  );

  /// A preset taunt, and a written message of the greatest length.
  static const taunts = {
    'p0': PartyTaunt(1, 'زود باش!'),
    'p1': PartyTaunt(
      2,
      'بچه‌ها این دور رو من می‌برم، از الان گفته باشم که بعد نگید نگ',
    ),
    'p2': PartyTaunt(3, 'داری فکر می‌کنی یا خوابیدی؟'),
    'p3': PartyTaunt(4, 'این که خیلی راحت بود 😎'),
    'p4': PartyTaunt(5, 'دمت گرم! 🙌'),
    'p5': PartyTaunt(6, 'لاک‌پشت از تو تندتره 🐢'),
  };

  /// Friends for the invite picker: online, playing and offline, one of them
  /// already seated in [waiting]'s room.
  static const friends = [
    FriendModel(
      userId: 'p1',
      username: 'سارا',
      weeklyScore: 0,
      online: true,
    ),
    FriendModel(
      userId: 'f1',
      username: 'رها',
      weeklyScore: 0,
      online: true,
    ),
    FriendModel(
      userId: 'f2',
      username: 'محمدحسین',
      weeklyScore: 0,
      online: true,
      playing: true,
    ),
    FriendModel(
      userId: 'f3',
      username: 'پویا',
      weeklyScore: 0,
      online: true,
      invited: true,
    ),
    FriendModel(userId: 'f4', username: 'mahsa_92', weeklyScore: 0),
  ];

  static const rooms = [
    PartyRoomSummary(
      id: 'r1',
      mode: PartyMode.race,
      taken: 3,
      seats: 4,
      fee: 20,
      turnSeconds: 12,
      rules: rules,
    ),
    PartyRoomSummary(
      id: 'r2',
      mode: PartyMode.elimination,
      taken: 2,
      seats: 6,
      fee: 0,
      turnSeconds: 10,
      rules: allRules,
    ),
    PartyRoomSummary(
      id: 'r3',
      mode: PartyMode.race,
      taken: 1,
      seats: 3,
      fee: 100,
      turnSeconds: 15,
    ),
    PartyRoomSummary(
      id: 'r4',
      mode: PartyMode.elimination,
      taken: 4,
      seats: 5,
      fee: 50,
      turnSeconds: 8,
      rules: rules,
    ),
  ];

  static PartyWaitingState waiting({
    bool host = true,
    int joined = 3,
    int seats = 4,
    bool private = true,
    int? startsIn,
    int bots = 0,
  }) => PartyWaitingState(
    settings: PartySettings(seats: seats, private: private),
    players: [
      ...players(joined),
      for (var i = 1; i <= bots; i++)
        PartyPlayer(
          id: 'bot:$i',
          name: 'ربات ${toPersianDigits(i)}',
          bot: true,
        ),
    ],
    hostId: host ? 'p0' : 'p1',
    code: private ? 'K7PM2Q' : null,
    startsIn: startsIn,
  );

  /// A five-player game with a fee of 20; [myPlace] is where the local player
  /// (`p0`) finished.
  static PartyResult result({
    int myPlace = 1,
    PartyMode mode = PartyMode.race,
    int fee = 20,
  }) {
    const players = 5;
    final pot = fee * players;
    final first = pot * 70 ~/ 100;
    // The others fill the places around mine.
    var next = 1;
    final order = [
      for (var place = 1; place <= players; place++)
        place == myPlace ? 0 : next++,
    ];
    const counts = [0, 7, 19, 26, 41];
    return PartyResult(
      mode: mode,
      myId: 'p0',
      fee: fee,
      placings: [
        for (var i = 0; i < players; i++)
          PartyPlacing(
            place: i + 1,
            payout: i == 0 ? first : (i == 1 ? pot - first : 0),
            player: PartyPlayer(
              id: 'p${order[i]}',
              name: _names[order[i]],
              count: counts[i],
            ),
          ),
      ],
    );
  }
}
