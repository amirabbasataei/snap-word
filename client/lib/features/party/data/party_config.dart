import 'package:equatable/equatable.dart';
import 'package:wordchain/features/game/data/game_constants.dart';
import 'package:wordchain/features/party/data/party_models.dart';

/// A numeric room setting's bounds.
class PartyRange extends Equatable {
  final int min;
  final int max;
  final int step;
  final int def;

  const PartyRange(this.min, this.max, this.def, {this.step = 1});

  factory PartyRange.fromJson(Map<String, dynamic> j) => PartyRange(
    j['min'] as int,
    j['max'] as int,
    j['default'] as int,
    step: j['step'] as int,
  );

  /// The nearest allowed value.
  int fit(int value) {
    final inside = value.clamp(min, max);
    if (step <= 1) return inside;
    return (min + ((inside - min) / step).round() * step).clamp(min, max);
  }

  @override
  List<Object?> get props => [min, max, step, def];
}

/// `GET /api/v1/rooms/config`: the kill switch and every range and default.
/// The server is the authority; [fallback] (from [GameConstants]) only stands in
/// when there is no answer, and it is closed.
class PartyConfig extends Equatable {
  final bool enabled;
  final PartyMode defaultMode;
  final PartyRange seats;
  final PartyRange turnSeconds;
  final PartyRange floorSeconds;
  final PartyRange target;
  final List<int> feeOptions;
  final int defaultFee;
  final List<int> dropMsOptions;
  final int defaultDropMs;
  final List<String> ruleLetters;

  /// Each rule's letter in a new room, and which rules start switched on.
  final Map<PartyRuleKind, String> ruleDefaults;
  final Set<PartyRuleKind> rulesOn;

  final int firstPrizePercent;
  final int chooseSeconds;
  final int timeoutPenalty;
  final int plusPenalty;
  final int plusMinLetters;
  final int reconnectSeconds;

  /// The levels of the bots a host can fill free seats with; empty on a server
  /// that has none.
  final List<String> botLevels;

  const PartyConfig({
    required this.enabled,
    required this.defaultMode,
    required this.seats,
    required this.turnSeconds,
    required this.floorSeconds,
    required this.target,
    required this.feeOptions,
    required this.defaultFee,
    required this.dropMsOptions,
    required this.defaultDropMs,
    required this.ruleLetters,
    required this.ruleDefaults,
    required this.rulesOn,
    required this.firstPrizePercent,
    required this.chooseSeconds,
    required this.timeoutPenalty,
    required this.plusPenalty,
    required this.plusMinLetters,
    required this.reconnectSeconds,
    this.botLevels = const [],
  });

  static final PartyConfig fallback = PartyConfig(
    enabled: false,
    defaultMode: PartyMode.race,
    seats: const PartyRange(
      GameConstants.partyMinSeats,
      GameConstants.partyMaxSeats,
      GameConstants.partyDefaultSeats,
    ),
    turnSeconds: const PartyRange(
      GameConstants.partyTurnSecMin,
      GameConstants.partyTurnSecMax,
      GameConstants.partyTurnSecDefault,
    ),
    floorSeconds: const PartyRange(
      GameConstants.partyFloorSecMin,
      GameConstants.partyFloorSecMax,
      GameConstants.partyFloorSecDefault,
    ),
    target: const PartyRange(
      GameConstants.partyTargetMin,
      GameConstants.partyTargetMax,
      GameConstants.partyTargetDefault,
      step: GameConstants.partyTargetStep,
    ),
    feeOptions: GameConstants.partyFeeOptions,
    defaultFee: GameConstants.partyDefaultFee,
    dropMsOptions: [
      for (final s in GameConstants.partyDropOptions) (s * 1000).round(),
    ],
    defaultDropMs: (GameConstants.partyDropDefault * 1000).round(),
    ruleLetters: GameConstants.partyRuleLetters,
    ruleDefaults: const PartySettings().letters,
    rulesOn: const PartySettings().enabled,
    firstPrizePercent: GameConstants.partyFirstPrizePercent,
    chooseSeconds: GameConstants.partyChooseSec,
    timeoutPenalty: GameConstants.partyTimeoutPenalty,
    plusPenalty: GameConstants.partyPlusPenalty,
    plusMinLetters: GameConstants.partyPlusMinLetters,
    reconnectSeconds: GameConstants.partyReconnectSec,
  );

  factory PartyConfig.fromJson(Map<String, dynamic> j) {
    final rules = j['rules'] as Map<String, dynamic>;
    final defaults = <PartyRuleKind, String>{};
    final on = <PartyRuleKind>{};
    for (final kind in PartyRuleKind.values) {
      final rule = rules[kind.name] as Map<String, dynamic>?;
      if (rule == null) continue;
      defaults[kind] = rule['letter'] as String;
      if (rule['on'] as bool) on.add(kind);
    }
    return PartyConfig(
      enabled: j['enabled'] as bool,
      defaultMode: PartyMode.values.byName(j['default_mode'] as String),
      seats: PartyRange.fromJson(j['seats'] as Map<String, dynamic>),
      turnSeconds: PartyRange.fromJson(j['turn_sec'] as Map<String, dynamic>),
      floorSeconds: PartyRange.fromJson(j['floor_sec'] as Map<String, dynamic>),
      target: PartyRange.fromJson(j['target'] as Map<String, dynamic>),
      feeOptions: (j['fee_options'] as List).cast<int>(),
      defaultFee: j['default_fee'] as int,
      dropMsOptions: (j['drop_ms_options'] as List).cast<int>(),
      defaultDropMs: j['default_drop_ms'] as int,
      ruleLetters: (j['rule_letters'] as List).cast<String>(),
      ruleDefaults: defaults,
      rulesOn: on,
      firstPrizePercent: (j['prize_split'] as List).first as int,
      chooseSeconds: j['choose_sec'] as int,
      timeoutPenalty: j['timeout_penalty'] as int,
      plusPenalty: j['plus_penalty'] as int,
      plusMinLetters: j['plus_min_letters'] as int,
      reconnectSeconds: j['reconnect_sec'] as int,
      botLevels: (j['bot_levels'] as List?)?.cast<String>() ?? const [],
    );
  }

  /// A new room as the server would make it.
  PartySettings get defaultSettings => PartySettings(
    mode: defaultMode,
    seats: seats.def,
    fee: defaultFee,
    turnSeconds: turnSeconds.def,
    dropSeconds: defaultDropMs / 1000,
    floorSeconds: floorSeconds.def,
    target: target.def,
    letters: ruleDefaults,
    enabled: rulesOn,
  );

  /// [s] pulled inside the ranges, every rule that is on with its own letter
  /// from the pool (the server rejects anything else).
  PartySettings normalize(PartySettings s) {
    final letters = {...ruleDefaults, ...s.letters};
    final enabled = <PartyRuleKind>{};
    final taken = <String>{};
    for (final kind in PartyRuleKind.values) {
      if (!s.enabled.contains(kind)) continue;
      var letter = letters[kind];
      if (!ruleLetters.contains(letter) || taken.contains(letter)) {
        letter = ruleLetters.where((l) => !taken.contains(l)).firstOrNull;
      }
      if (letter == null) continue;
      letters[kind] = letter;
      taken.add(letter);
      enabled.add(kind);
    }
    final dropMs = (s.dropSeconds * 1000).round();
    return s.copyWith(
      seats: seats.fit(s.seats),
      fee: feeOptions.contains(s.fee) ? s.fee : defaultFee,
      turnSeconds: turnSeconds.fit(s.turnSeconds),
      dropSeconds:
          (dropMsOptions.contains(dropMs) ? dropMs : defaultDropMs) / 1000,
      floorSeconds: floorSeconds.fit(s.floorSeconds),
      target: target.fit(s.target),
      letters: letters,
      enabled: enabled,
    );
  }

  @override
  List<Object?> get props => [
    enabled,
    defaultMode,
    seats,
    turnSeconds,
    floorSeconds,
    target,
    feeOptions,
    defaultFee,
    dropMsOptions,
    defaultDropMs,
    ruleLetters,
    ruleDefaults,
    rulesOn,
    firstPrizePercent,
    chooseSeconds,
    timeoutPenalty,
    plusPenalty,
    plusMinLetters,
    reconnectSeconds,
    botLevels,
  ];
}
