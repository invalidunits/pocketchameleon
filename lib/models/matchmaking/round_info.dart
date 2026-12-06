/// One row of a finished round's leaderboard (best first).
class RoundResult {
  final int player;
  final String name;

  /// Username colour ("Default" or a NameColors name).
  final String color;
  final int found;

  /// Jimmies earned this round.
  final int reward;
  final bool winner;

  /// Had no hiding spot, so sat the round out.
  final bool spectated;

  const RoundResult({
    required this.player,
    required this.name,
    this.color = 'Default',
    required this.found,
    required this.reward,
    required this.winner,
    required this.spectated,
  });

  static RoundResult? tryParse(Object? json) {
    if (json is! Map) return null;
    final player = (json['player'] as num?)?.toInt();
    if (player == null) return null;
    return RoundResult(
      player: player,
      name: json['name'] as String? ?? 'Player ${player + 1}',
      color: json['color'] as String? ?? 'Default',
      found: (json['found'] as num?)?.toInt() ?? 0,
      reward: (json['reward'] as num?)?.toInt() ?? 0,
      winner: json['winner'] as bool? ?? false,
      spectated: json['spectated'] as bool? ?? false,
    );
  }
}

/// The parts of the server's `round` message the lobby needs (see Round.cs).
class RoundInfo {
  /// lobby, setup, hiding, searching or finished.
  final String phase;
  final int roundNumber;

  /// Players at the lobby screen (not in the AR screen).
  final Set<int> atLobby;
  final int minPlayers;

  /// The last finished round's leaderboard, until the next game starts.
  final List<RoundResult> results;

  const RoundInfo({
    required this.phase,
    required this.roundNumber,
    required this.atLobby,
    required this.minPlayers,
    required this.results,
  });

  bool get isLobby => phase == 'lobby';
  bool get isFinished => phase == 'finished';

  /// A game is under way (setup, hiding or searching).
  bool get inProgress =>
      phase == 'setup' || phase == 'hiding' || phase == 'searching';

  factory RoundInfo.fromJson(Map<String, dynamic> json) {
    final atLobby = json['atLobby'];
    final results = json['results'];
    return RoundInfo(
      phase: json['phase'] as String? ?? 'lobby',
      roundNumber: (json['roundNumber'] as num?)?.toInt() ?? 0,
      atLobby: atLobby is List
          ? atLobby.whereType<num>().map((n) => n.toInt()).toSet()
          : <int>{},
      minPlayers: (json['minPlayers'] as num?)?.toInt() ?? 2,
      results: results is List
          ? results.map(RoundResult.tryParse).whereType<RoundResult>().toList()
          : const [],
    );
  }
}
