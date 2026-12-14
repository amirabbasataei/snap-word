import 'package:equatable/equatable.dart';
import 'package:wordchain/core/services/user_socket_service.dart';
import 'package:wordchain/core/services/websocket_service.dart';
import 'package:wordchain/features/party/data/party_models.dart';

/// `room_invite` on the user socket: a friend invited this player to their room.
class PartyInvite extends Equatable {
  final String roomId;
  final String code;
  final String hostName;
  final PartyMode mode;
  final int fee;

  const PartyInvite({
    required this.roomId,
    required this.code,
    required this.hostName,
    required this.mode,
    required this.fee,
  });

  /// Null unless [event] is a well-formed invitation.
  static PartyInvite? from(WebSocketEvent event) {
    if (event.type != 'room_invite') return null;
    final roomId = event.data['room_id'];
    final code = event.data['code'];
    final mode = PartyMode.values.asNameMap()[event.data['mode']];
    final fee = event.data['fee'];
    if (roomId is! String || code is! String || mode == null || fee is! int) {
      return null;
    }
    return PartyInvite(
      roomId: roomId,
      code: code,
      hostName: event.data['host_username'] as String? ?? '',
      mode: mode,
      fee: fee,
    );
  }

  @override
  List<Object?> get props => [roomId, code, hostName, mode, fee];
}

extension PartyUserEvents on UserSocketService {
  Stream<PartyInvite> get roomInvites =>
      events.map(PartyInvite.from).where((i) => i != null).cast<PartyInvite>();
}
