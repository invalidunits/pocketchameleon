import '../../constants.dart';
import '../../server.dart';

/// Client-side view of a match hosted on the PocketChameleon server.
class GameServer {
  /// Match GUID assigned by the server. Doubles as the join code.
  final String id;

  /// Display name. The server doesn't store names, so this is local only.
  String name;

  /// Latest status from `GET /match/{id}/status`.
  MatchStatus? status;

  /// Our player slot once connected (null when spectating or not joined).
  int? playerIndex;

  /// True if we created this match from this device.
  final bool createdByMe;

  GameServer({
    required this.id,
    String? name,
    this.status,
    this.playerIndex,
    this.createdByMe = false,
  }) : name = name == null || name.trim().isEmpty ? defaultName(id) : name.trim();

  factory GameServer.fromStatus(MatchStatus status) =>
      GameServer(id: status.id, status: status);

  static String defaultName(String id) =>
      'Match ${id.split('-').first.toUpperCase()}';

  /// Code other players enter to join (the full match id).
  String get code => id;

  int get connectedPlayers => status?.connectedPlayers ?? 0;

  int get maxPlayers {
    final max = status?.maxPlayers ?? 0;
    return max > 0 ? max : Constants.maxPlayers;
  }

  bool get canJoinAsPlayer => status?.canJoinAsPlayer ?? false;

  MatchState get state => status?.state ?? MatchState.unknown;

  bool get isSpectating => playerIndex == null;

  String get stateLabel {
    switch (state) {
      case MatchState.waitingForPlayers:
        return 'Waiting for players';
      case MatchState.ready:
        return 'Ready';
      case MatchState.runningGame:
        return 'In game';
      case MatchState.unknown:
        return 'Unknown';
    }
  }
}
