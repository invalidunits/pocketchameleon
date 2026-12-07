import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/matchmaking/game_server.dart';
import '../../models/matchmaking/server_manager.dart';
import '../../models/name_colors.dart';
import '../../server.dart';
import '../../game/shared_ar_screen.dart';
import '../components/app_drawer.dart';

class LobbyScreen extends StatefulWidget {
  final GameServer server;
  final ServerManager serverManager;

  final bool musicEnabled;
  final bool sfxEnabled;
  final bool darkModeEnabled;
  final String playerName;
  final Function(bool, bool, bool, String) onSettingsChanged;
  final VoidCallback onSignOut;

  const LobbyScreen({
    super.key,
    required this.server,
    required this.serverManager,
    required this.musicEnabled,
    required this.sfxEnabled,
    required this.darkModeEnabled,
    required this.playerName,
    required this.onSettingsChanged,
    required this.onSignOut,
  });

  @override
  State<LobbyScreen> createState() => _LobbyScreenState();
}

class _LobbyScreenState extends State<LobbyScreen> {
  static const _pollInterval = Duration(seconds: 5);

  Timer? _pollTimer;
  StreamSubscription<Map<String, dynamic>>? _messagesSub;
  bool _leaving = false;

  /// The AR screen is open on top of us.
  bool _inGame = false;

  GameServer get server => widget.server;

  @override
  void initState() {
    super.initState();

    widget.serverManager.addListener(_onManagerChanged);
    _messagesSub = widget.serverManager.messages.listen(_onMessage);

    _pollTimer = Timer.periodic(
      _pollInterval,
      (_) => _poll(),
    );
  }

  Future<void> _poll() async {
    if (_leaving) return;

    try {
      await widget.serverManager.refreshActiveStatus();
    } on ServerException {
      // Transient; try again next tick.
    }
  }

  void _onManagerChanged() {
    if (!mounted || _leaving) return;

    if (!identical(widget.serverManager.activeServer, server)) {
      _leaving = true;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Disconnected from the match.'),
        ),
      );

      Navigator.popUntil(
        context,
        (route) => route.isFirst,
      );

      return;
    }

    setState(() {});
  }

  void _onMessage(Map<String, dynamic> message) {
    // Someone pressed Start game: everyone goes to the AR screen.
    if (message['type'] == 'gameStarted') _openGame();
  }

  /// Opens the shared AR screen; we're back at the lobby when it closes.
  Future<void> _openGame() async {
    if (_inGame || _leaving || !mounted) return;
    setState(() => _inGame = true);
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SharedArScreen(
          server: server,
          serverManager: widget.serverManager,
        ),
      ),
    );
    if (mounted) setState(() => _inGame = false);
  }

  void _startGame() {
    try {
      widget.serverManager.send({'type': 'startGame'});
    } on ServerException catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())),
      );
    }
  }

  /// The main button: start a game, rejoin one in progress, or wait.
  Widget _buildGameButton() {
    final round = widget.serverManager.round;
    final players = server.status?.players ?? const <MatchPlayer>[];
    final minPlayers = round?.minPlayers ?? 2;

    String label;
    IconData icon = Icons.play_arrow;
    VoidCallback? onPressed;
    String? hint;

    if (round == null) {
      label = 'CONNECTING…';
    } else if (round.inProgress) {
      label = server.isSpectating ? 'WATCH GAME' : 'RETURN TO GAME';
      icon = Icons.view_in_ar;
      onPressed = _openGame;
    } else {
      final away = players
          .where((p) => !round.atLobby.contains(p.index))
          .map((p) => p.name)
          .toList();
      if (round.isFinished || away.isNotEmpty) {
        label = 'START GAME';
        hint = 'Waiting for ${away.isEmpty ? 'everyone' : away.join(', ')} '
            'to return to the lobby…';
      } else if (players.length < minPlayers) {
        label = 'START GAME';
        hint = 'Need at least $minPlayers players to start.';
      } else if (server.isSpectating) {
        label = 'START GAME';
        hint = 'Waiting for a player to start the game.';
      } else {
        label = 'START GAME';
        onPressed = _startGame;
      }
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (hint != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(hint, textAlign: TextAlign.center),
          ),
        SizedBox(
          width: double.infinity,
          height: 55,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF276B50),
              foregroundColor: Colors.white,
            ),
            icon: Icon(icon),
            label: Text(label),
            onPressed: _leaving || _inGame ? null : onPressed,
          ),
        ),
      ],
    );
  }

  Future<void> leaveLobby() async {
    if (_leaving) return;

    _leaving = true;

    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);

    try {
      await widget.serverManager.leaveServer();
    } catch (error) {
      _leaving = false;

      if (!mounted) return;

      messenger.showSnackBar(
        SnackBar(
          content: Text('Could not leave the server: $error'),
        ),
      );

      return;
    }

    if (!mounted) return;

    messenger.showSnackBar(
      const SnackBar(
        content: Text('You left the match.'),
      ),
    );

    navigator.popUntil((route) => route.isFirst);
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _messagesSub?.cancel();

    widget.serverManager.removeListener(_onManagerChanged);

    super.dispose();
  }

  List<Widget> _buildPlayerTiles() {
    final me = widget.serverManager.currentPlayer;
    final players = server.status?.players ?? const <MatchPlayer>[];

    final tiles = <Widget>[];

    for (var slot = 0; slot < server.maxPlayers; slot++) {
      final isMe = slot == server.playerIndex;

      MatchPlayer? player;

      for (final p in players) {
        if (p.index == slot) {
          player = p;
        }
      }

      if (player == null && !isMe) {
        tiles.add(
          const ListTile(
            leading: CircleAvatar(
              child: Icon(Icons.hourglass_empty),
            ),
            title: Text(
              'Waiting for player…',
              style: TextStyle(color: Colors.grey),
            ),
          ),
        );

        continue;
      }

      tiles.add(
        ListTile(
          leading: CircleAvatar(
            child: Icon(
              isMe ? Icons.person : Icons.person_outline,
            ),
          ),
          title: Text(
            isMe ? '${me.name} (you)' : player!.name,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              // Our own pick shows at once; others' come from the server.
              color: NameColors.of(
                isMe ? widget.serverManager.selectedNameColor : player!.color,
              ),
            ),
          ),
          trailing: Text(
            'P${slot + 1}',
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              color: Color(0xFF276B50),
            ),
          ),
        ),
      );
    }

    final spectators = server.status?.spectators ?? 0;

    if (spectators > 0) {
      tiles.add(
        ListTile(
          leading: const Icon(Icons.visibility),
          title: Text('$spectators watching'),
        ),
      );
    }

    return tiles;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Scaffold(
        drawer: AppDrawer(
          serverManager: widget.serverManager,
          currentScreen: AppScreen.lobby,
          musicEnabled: widget.musicEnabled,
          sfxEnabled: widget.sfxEnabled,
          darkModeEnabled: widget.darkModeEnabled,
          playerName: widget.playerName,
          onSettingsChanged: widget.onSettingsChanged,
          onSignOut: widget.onSignOut,
          onLeavingLobby: () {
            _leaving = true;
          },
        ),
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: const Text('Server Lobby'),
          centerTitle: true,
          backgroundColor: const Color(0xFF276B50),
          foregroundColor: Colors.white,
          leading: Builder(
            builder: (context) => IconButton(
              icon: const Icon(Icons.menu),
              onPressed: () => Scaffold.of(context).openDrawer(),
            ),
          ),
        ),
        body: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Column(
                  children: [
                    const Icon(
                      Icons.groups,
                      size: 65,
                      color: Color(0xFF276B50),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      server.name,
                      style: const TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(server.stateLabel),
                    const SizedBox(height: 8),
                    Text(
                      server.isSpectating
                          ? 'You are spectating'
                          : server.createdByMe
                              ? 'You created this match'
                              : 'You are a Player',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF276B50),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 25),
              Card(
                child: ListTile(
                  leading: Icon(server.isPrivate ? Icons.lock : Icons.key),
                  title: Text(
                    server.isPrivate
                        ? 'Match Code · Private (share it to invite friends)'
                        : 'Match Code',
                  ),
                  subtitle: SelectableText(
                    server.code,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 4,
                    ),
                  ),
                  trailing: IconButton(
                    tooltip: 'Copy match code',
                    icon: const Icon(Icons.copy),
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: server.code),
                      );

                      if (!context.mounted) return;

                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Match code copied to clipboard!',
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Players',
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  Text(
                    '${server.connectedPlayers}/${server.maxPlayers}',
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: ListView(
                  children: _buildPlayerTiles(),
                ),
              ),
              _buildGameButton(),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 55,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _leaving ? null : leaveLobby,
                  child: const Text('LEAVE SERVER'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
