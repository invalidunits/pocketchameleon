import '../../constants.dart';
import '../../server.dart';

/// Client-side view of a match hosted on the PocketChameleon server.
class GameServer {
  /// Match id assigned by the server: the 6-character join code.
  final String id;

  /// Name we gave the match when creating it, until the server reports one.
  final String? _localName;

  /// Display name, as stored on the server so every player sees the same one.
  String get name {
    final synced = status?.name?.trim();
    if (synced != null && synced.isNotEmpty) return synced;
    return _localName ?? defaultName(id);
  }

  /// Latest status from `GET /match/{id}/status`.
  MatchStatus? status;

  /// Our player slot once connected (null when spectating or not joined).
  int? playerIndex;

  /// True if we created this match from this device.
  final bool createdByMe;

  /// Whether we asked for a private match, until the server reports it.
  final bool _localPrivate;

  /// Private matches aren't listed on the Join screen; players need the code.
  bool get isPrivate => status?.isPrivate ?? _localPrivate;

  GameServer({
    required this.id,
    String? name,
    this.status,
    this.playerIndex,
    this.createdByMe = false,
    bool isPrivate = false,
  }) : _localName = name == null || name.trim().isEmpty ? null : name.trim(),
       _localPrivate = isPrivate;

  factory GameServer.fromStatus(MatchStatus status) =>
      GameServer(id: status.id, status: status);

  static String defaultName(String id) => 'Match ${id.toUpperCase()}';

  /// Code other players enter to join (the match id).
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
