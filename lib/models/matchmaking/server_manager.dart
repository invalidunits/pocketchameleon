import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../constants.dart';
import '../../server.dart';
import '../wallet_storage.dart';
import 'game_server.dart';
import 'player.dart';
import 'round_info.dart';

/// Owns the connection to the match server and the match we're currently in.
class ServerManager extends ChangeNotifier {
  final Random _random = Random.secure();
  final MatchServerClient client;

  late final Player currentPlayer;

    // Shop data
  int jimmies = 0;

  final Set<String> ownedNameColors = {};

  String selectedNameColor = 'Default';

  DateTime? _lastDailyRewardClaim;

  bool get canClaimDailyReward {
    if (_lastDailyRewardClaim == null) return true;

    return DateTime.now().difference(_lastDailyRewardClaim!) >=
        const Duration(hours: 24);
  }

  Duration get dailyRewardTimeRemaining {
    if (_lastDailyRewardClaim == null) return Duration.zero;

    final remaining = const Duration(hours: 24) -
        DateTime.now().difference(_lastDailyRewardClaim!);

    return remaining.isNegative ? Duration.zero : remaining;
  }

  bool claimDailyReward() {
    if (!canClaimDailyReward) return false;

    jimmies += 100;
    _lastDailyRewardClaim = DateTime.now();

    _saveWallet();
    notifyListeners();
    return true;
  }

  /// Latest round state of the active match (null until the server sends one).
  RoundInfo? round;

  /// Jimmies earned in the last round we were rewarded for.
  int lastReward = 0;

  /// Highest round number of the active match we've been rewarded for.
  int _rewardedRound = 0;

  /// Credits our reward for a finished round, once per round.
  void _applyRound(Map<String, dynamic> message) {
    final info = RoundInfo.fromJson(message);
    round = info;
    final me = _activeServer?.playerIndex;
    if (me != null &&
        info.results.isNotEmpty &&
        info.roundNumber > _rewardedRound) {
      _rewardedRound = info.roundNumber;
      for (final result in info.results) {
        if (result.player != me) continue;
        lastReward = result.reward;
        jimmies += result.reward;
        if (result.reward != 0) _saveWallet();
      }
    }
    notifyListeners();
  }

  /// Tells the server whether we're in the AR screen ("game") or not ("lobby").
  void reportScreen(String screen) {
    final connection = _connection;
    if (connection == null || connection.isClosed) return;
    connection.send({'type': 'screen', 'screen': screen});
  }

  bool purchaseNameColor(String color) {
    if (ownedNameColors.contains(color)) return false;
    if (jimmies < 100) return false;

    jimmies -= 100;
    ownedNameColors.add(color);

    _saveWallet();
    notifyListeners();
    return true;
  }

  bool selectNameColor(String color) {
    if (color != 'Default' && !ownedNameColors.contains(color)) {
      return false;
    }

    selectedNameColor = color;
    _sendNameColor();
    _saveWallet();
    notifyListeners();
    return true;
  }

  // ---------------------------------------------------------------------------
  // Saving the shop data (jimmies, colours, daily reward) on this device
  // ---------------------------------------------------------------------------

  final WalletStorage _walletStorage;

  /// Saves run one after another, each writing the state at the time it runs.
  Future<void> _walletSave = Future.value();

  /// The wallet changed before [loadWallet] finished: keep what's in memory.
  bool _walletChangedBeforeLoad = false;
  bool _walletLoaded = false;

  /// Restores jimmies, owned colours, the selected colour and the last daily
  /// reward claim from local storage. Call once at startup.
  Future<void> loadWallet() async {
    try {
      final saved = await _walletStorage.load();
      if (_walletChangedBeforeLoad) {
        _walletLoaded = true;
        _saveWallet();
        return;
      }
      jimmies = saved.jimmies;
      ownedNameColors
        ..clear()
        ..addAll(saved.ownedNameColors);
      selectedNameColor = saved.selectedNameColor;
      _lastDailyRewardClaim = saved.lastDailyRewardClaim;
      _sendNameColor();
    } catch (e) {
      debugPrint('Could not load the saved wallet: $e');
    }
    _walletLoaded = true;
    notifyListeners();
  }

  void _saveWallet() {
    if (!_walletLoaded) {
      _walletChangedBeforeLoad = true;
      return;
    }
    _walletSave = _walletSave.then((_) async {
      try {
        await _walletStorage.save(
          Wallet(
            jimmies: jimmies,
            ownedNameColors: {...ownedNameColors},
            selectedNameColor: selectedNameColor,
            lastDailyRewardClaim: _lastDailyRewardClaim,
          ),
        );
      } catch (e) {
        debugPrint('Could not save the wallet: $e');
      }
    });
  }

  GameServer? _activeServer;
  MatchConnection? _connection;
  StreamSubscription<Map<String, dynamic>>? _messageSub;
  final _messages = StreamController<Map<String, dynamic>>.broadcast();

  ServerManager({MatchServerClient? client, WalletStorage? walletStorage})
    : client = client ?? MatchServerClient(),
      _walletStorage = walletStorage ?? const WalletStorage() {
    currentPlayer = Player(id: _generatePlayerId(), name: generateRandomName());
  }

  GameServer? get activeServer => _activeServer;

  bool get isConnected => _connection != null && !_connection!.isClosed;

  /// Messages from the server for the active match (game events etc.).
  Stream<Map<String, dynamic>> get messages => _messages.stream;

  // ---------------------------------------------------------------------------
  // Player identity (local only — the server has no concept of names yet)
  // ---------------------------------------------------------------------------

  String generateRandomName() {
    final adjective = Constants
        .nameAdjectives[_random.nextInt(Constants.nameAdjectives.length)];

    final noun = Constants
        .nameNouns[_random.nextInt(Constants.nameNouns.length)];

    final number =
        Constants.randomNameNumberMin +
        _random.nextInt(
          Constants.randomNameNumberMax -
              Constants.randomNameNumberMin +
              1,
        );

    return '$adjective$noun$number';
  }

  String _generatePlayerId() {
    final timestamp = DateTime.now().microsecondsSinceEpoch;
    final randomPart = _random.nextInt(1000000000);

    return '$timestamp-$randomPart';
  }

  bool updatePlayerName(String newName) {
    final trimmedName = newName.trim();

    if (trimmedName.isEmpty ||
        trimmedName.length > Constants.maxPlayerNameLength) {
      return false;
    }

    currentPlayer.name = trimmedName;
    _sendName();
    notifyListeners();
    return true;
  }

  // ---------------------------------------------------------------------------
  // Server calls
  // ---------------------------------------------------------------------------

  /// The public matches on the server (private ones are joined by code).
  Future<List<GameServer>> fetchServers() async {
    // The server already leaves private matches out; filter anyway in case
    // it's an older server that lists them.
    final statuses = (await client.listMatches())
        .where((status) => !status.isPrivate)
        .toList();
    statuses.sort(
      (a, b) => (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)),
    );
    return statuses.map(GameServer.fromStatus).toList();
  }

  /// Looks up a match by its code. Returns null if it doesn't exist.
  Future<GameServer?> findServer(String code) async {
    final id = Constants.normalizeMatchCode(code);
    if (id.length != Constants.matchCodeLength) return null;
    final status = await client.getMatchStatus(id);
    return status == null ? null : GameServer.fromStatus(status);
  }

  /// Creates a new match on the server and joins it as a player. A private
  /// match isn't listed on the Join screen; others join it with the code.
  Future<GameServer> createServer({String? name, bool isPrivate = false}) async {
    _ensureNotInMatch();
    final id = await client.createMatch(name: name, isPrivate: isPrivate);
    final server = GameServer(
      id: id,
      name: name,
      createdByMe: true,
      isPrivate: isPrivate,
    );
    return _join(server, spectate: false);
  }

  /// Joins an existing match as a player (or as a spectator).
  Future<GameServer> joinServer(GameServer server, {bool spectate = false}) {
    _ensureNotInMatch();
    return _join(server, spectate: spectate);
  }

  /// Waits in the server's matchmaking queue, then joins the match it assigns.
  /// Complete [cancel] to leave the queue; returns null if cancelled.
  Future<GameServer?> quickMatch({Future<void>? cancel}) async {
    _ensureNotInMatch();
    final id = await client.waitForMatch(cancel: cancel);
    if (id == null) return null;
    return _join(GameServer(id: id), spectate: false);
  }

  /// Refreshes the status of the active match.
  Future<MatchStatus?> refreshActiveStatus() async {
    final server = _activeServer;
    if (server == null) return null;
    final status = await client.getMatchStatus(server.id);
    if (status != null && identical(server, _activeServer)) {
      server.status = status;
      notifyListeners();
    }
    return status;
  }

  /// Sends a JSON message to the server for the active match.
  void send(Map<String, dynamic> message) {
    final connection = _connection;
    if (connection == null || connection.isClosed) {
      throw const ServerException('Not connected to a match.');
    }
    connection.send(message);
  }

  Future<void> leaveServer() async {
    final connection = _connection;
    _clearActive();
    notifyListeners();
    await connection?.close();
  }

  // ---------------------------------------------------------------------------
  // Internals
  // ---------------------------------------------------------------------------

  void _ensureNotInMatch() {
    if (_activeServer != null) {
      throw const ServerException('You are already in a match.');
    }
  }

  Future<GameServer> _join(GameServer server, {required bool spectate}) async {
    final connection = await client.connect(server.id, spectate: spectate);
    final joined = await connection.joined;

    if (!spectate && joined.playerIndex == null) {
      await connection.close();
      throw const ServerException('This match is full.');
    }

    server.playerIndex = joined.playerIndex;
    _activeServer = server;
    _connection = connection;
    round = null;
    lastReward = 0;
    _rewardedRound = 0;

    _messageSub = connection.messages.listen(
      (message) {
        if (message['type'] == 'lobby') _applyLobby(server, message);
        if (message['type'] == 'round' && identical(server, _activeServer)) {
          _applyRound(message);
        }
        _messages.add(message);
      },
      onError: (Object e) => _messages.addError(e),
    );
    connection.done.then((_) {
      // Server closed the socket (or we did). Drop the match if it's still ours.
      if (identical(_connection, connection)) {
        _clearActive();
        notifyListeners();
      }
    });

    _sendName();
    _sendNameColor();
    connection.send({'type': 'getRound'});
    notifyListeners();

    // Best effort: pull the initial status so the lobby has player counts.
    try {
      await refreshActiveStatus();
    } on ServerException {
      // Lobby will retry.
    }
    return server;
  }

  /// Tells the server our display name (players only; spectators are anonymous).
  void _sendName() {
    final server = _activeServer;
    final connection = _connection;
    if (server == null || server.isSpectating) return;
    if (connection == null || connection.isClosed) return;
    connection.send({'type': 'setName', 'name': currentPlayer.name});
  }

  /// Tells the server our username colour so the others see it too.
  void _sendNameColor() {
    final server = _activeServer;
    final connection = _connection;
    if (server == null || server.isSpectating) return;
    if (connection == null || connection.isClosed) return;
    connection.send({'type': 'setNameColor', 'color': selectedNameColor});
  }

  void _applyLobby(GameServer server, Map<String, dynamic> message) {
    if (!identical(server, _activeServer)) return;
    try {
      server.status = MatchStatus.fromLobby(message, previous: server.status);
    } catch (_) {
      return; // Malformed message; polling will catch up.
    }
    notifyListeners();
  }

  void _clearActive() {
    _messageSub?.cancel();
    _messageSub = null;
    _connection = null;
    _activeServer = null;
  }

  @override
  void dispose() {
    _connection?.close();
    _clearActive();
    _messages.close();
    client.dispose();
    super.dispose();
  }
}
