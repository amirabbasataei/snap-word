import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:wordchain/features/party/data/party_config.dart';
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/data/party_protocol.dart';
import 'package:wordchain/features/party/data/party_repository.dart';

class PartyCreateState extends Equatable {
  final PartyConfig config;
  final PartySettings settings;
  final bool submitting;

  /// The room that was made, to open.
  final PartyRoomRef? room;
  final String? errorCode;
  final String? errorMessage;

  const PartyCreateState({
    required this.config,
    required this.settings,
    this.submitting = false,
    this.room,
    this.errorCode,
    this.errorMessage,
  });

  /// [room], [errorCode] and [errorMessage] are dropped unless given.
  PartyCreateState copyWith({
    PartySettings? settings,
    bool? submitting,
    PartyRoomRef? room,
    String? errorCode,
    String? errorMessage,
  }) => PartyCreateState(
    config: config,
    settings: settings ?? this.settings,
    submitting: submitting ?? this.submitting,
    room: room,
    errorCode: errorCode,
    errorMessage: errorMessage,
  );

  @override
  List<Object?> get props => [
    config,
    settings,
    submitting,
    room,
    errorCode,
    errorMessage,
  ];
}

/// A new room's settings, kept inside the server's ranges, and its creation.
class PartyCreateCubit extends Cubit<PartyCreateState> {
  PartyCreateCubit({required PartyRepository repository, PartyConfig? config})
    : _repo = repository,
      super(_initial(config ?? repository.lastConfig));

  final PartyRepository _repo;

  static PartyCreateState _initial(PartyConfig config) =>
      PartyCreateState(config: config, settings: config.defaultSettings);

  void edit(PartySettings settings) =>
      emit(state.copyWith(settings: state.config.normalize(settings)));

  /// Answers the new room, or null with the reason in the state. [settings] is
  /// what a form returns, when it keeps its own fields.
  Future<PartyRoomRef?> create([PartySettings? settings]) async {
    if (state.submitting) return null;
    final wanted = state.config.normalize(settings ?? state.settings);
    emit(state.copyWith(settings: wanted, submitting: true));
    try {
      final room = await _repo.create(wanted);
      if (!isClosed) emit(state.copyWith(submitting: false, room: room));
      return room;
    } on PartyException catch (e) {
      if (!isClosed) {
        emit(
          state.copyWith(
            submitting: false,
            errorCode: e.code,
            errorMessage: e.message,
          ),
        );
      }
      return null;
    }
  }
}
