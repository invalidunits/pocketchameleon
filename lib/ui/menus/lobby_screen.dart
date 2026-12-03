import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/matchmaking/game_server.dart';
import '../../models/matchmaking/server_manager.dart';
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
  bool _leaving = false;

  GameServer get server => widget.server;

  @override
  void initState() {
    super.initState();

    widget.serverManager.addListener(_onManagerChanged);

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
                  leading: const Icon(Icons.key),
                  title: const Text('Match Code'),
                  subtitle: SelectableText(
                    server.code,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1,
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
                    '${server.isSpectating ? server.connectedPlayers : (server.connectedPlayers < 1 ? 1 : server.connectedPlayers)}'
                    '/${server.maxPlayers}',
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: ListView(
                  children: _buildPlayerTiles(),
                ),
              ),
              SizedBox(
                width: double.infinity,
                height: 55,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF276B50),
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.view_in_ar),
                  label: const Text('OPEN SHARED AR'),
                  onPressed: _leaving
                      ? null
                      : () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => SharedArScreen(
                              server: server,
                              serverManager: widget.serverManager,
                            ),
                          ),
                        ),
                ),
              ),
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
