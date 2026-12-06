import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../constants.dart';

import '../../models/matchmaking/game_server.dart';
import '../../models/matchmaking/server_manager.dart';
import '../../server.dart';
import '../components/app_drawer.dart';
import 'lobby_screen.dart';

class JoinServerScreen extends StatefulWidget {
  final ServerManager serverManager;
  final bool musicEnabled;
  final bool sfxEnabled;
  final bool darkModeEnabled;
  final String playerName;
  final Function(bool, bool, bool, String) onSettingsChanged;
  final VoidCallback onSignOut;

  const JoinServerScreen({
    super.key,
    required this.serverManager,
    required this.musicEnabled,
    required this.sfxEnabled,
    required this.darkModeEnabled,
    required this.playerName,
    required this.onSettingsChanged,
    required this.onSignOut,
  });

  @override
  State<JoinServerScreen> createState() => _JoinServerScreenState();
}

class _JoinServerScreenState extends State<JoinServerScreen> {
  final _codeController = TextEditingController();

  List<GameServer> _servers = [];
  bool _loading = true;
  String? _loadError;

  bool _joining = false;
  Completer<void>? _quickMatchCancel;

  bool get _busy => _joining || _quickMatchCancel != null;

  /// Keeps names and player counts in the list current.
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _refresh();
    _pollTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _refresh(silent: true),
    );
  }

  /// Reloads the match list; [silent] skips the spinner and keeps the old
  /// list if the request fails.
  Future<void> _refresh({bool silent = false}) async {
    if (silent && (_loading || _busy)) return;
    if (!silent && mounted) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }

    try {
      final servers = await widget.serverManager.fetchServers();

      if (!mounted) return;

      setState(() {
        _servers = servers;
        _loading = false;
      });
    } on ServerException catch (e) {
      if (!mounted || silent) return;

      setState(() {
        _loadError = e.message;
        _loading = false;
      });
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  void _goToLobby(GameServer server) {
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => LobbyScreen(
          server: server,
          serverManager: widget.serverManager,
          musicEnabled: widget.musicEnabled,
          sfxEnabled: widget.sfxEnabled,
          darkModeEnabled: widget.darkModeEnabled,
          playerName: widget.playerName,
          onSettingsChanged: widget.onSettingsChanged,
          onSignOut: widget.onSignOut,
        ),
      ),
    );
  }

  Future<void> openLobby(
    GameServer server, {
    bool spectate = false,
  }) async {
    if (_busy) return;

    setState(() => _joining = true);

    try {
      final joined = await widget.serverManager.joinServer(
        server,
        spectate: spectate,
      );

      if (!mounted) return;

      _goToLobby(joined);
    } on ServerException catch (e) {
      if (!mounted) return;

      setState(() => _joining = false);
      _showMessage(e.message);
      _refresh();
    }
  }

  Future<void> joinWithCode() async {
    if (_busy) return;

    final code = _codeController.text.trim();

    if (code.isEmpty) {
      _showMessage('Please enter a match code.');
      return;
    }
    if (code.length != Constants.matchCodeLength) {
      _showMessage(
        'Match codes are ${Constants.matchCodeLength} characters long.',
      );
      return;
    }

    setState(() => _joining = true);

    GameServer? server;

    try {
      server = await widget.serverManager.findServer(code);
    } on ServerException catch (e) {
      if (!mounted) return;

      setState(() => _joining = false);
      _showMessage(e.message);
      return;
    }

    if (!mounted) return;

    setState(() => _joining = false);

    if (server == null) {
      _showMessage('Match not found.');
      return;
    }

    openLobby(server, spectate: !server.canJoinAsPlayer);
  }

  Future<void> quickMatch() async {
    if (_busy) return;

    final cancel = Completer<void>();

    setState(() => _quickMatchCancel = cancel);

    try {
      final server = await widget.serverManager.quickMatch(
        cancel: cancel.future,
      );

      if (!mounted) return;

      setState(() => _quickMatchCancel = null);

      if (server != null) {
        _goToLobby(server);
      }
    } on ServerException catch (e) {
      if (!mounted) return;

      setState(() => _quickMatchCancel = null);
      _showMessage(e.message);
    }
  }

  void cancelQuickMatch() {
    final cancel = _quickMatchCancel;

    if (cancel != null && !cancel.isCompleted) {
      cancel.complete();
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    cancelQuickMatch();
    _codeController.dispose();
    super.dispose();
  }

  Widget _buildServerList() {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(),
      );
    }

    if (_loadError != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off, size: 55, color: Colors.grey),
            const SizedBox(height: 10),
            Text(_loadError!, textAlign: TextAlign.center),
            const SizedBox(height: 10),
            TextButton(
              onPressed: _refresh,
              child: const Text('RETRY'),
            ),
          ],
        ),
      );
    }

    if (_servers.isEmpty) {
      return RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          children: const [
            SizedBox(height: 80),
            Icon(Icons.search_off, size: 55, color: Colors.grey),
            SizedBox(height: 10),
            Center(child: Text('No matches available.')),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView.builder(
        itemCount: _servers.length,
        itemBuilder: (context, index) {
          final server = _servers[index];
          final canJoin = server.canJoinAsPlayer;

          return Card(
            child: ListTile(
              leading: const CircleAvatar(
                child: Icon(Icons.groups),
              ),
              title: Text(server.name),
              subtitle: Text(
                '${server.connectedPlayers}/${server.maxPlayers} players'
                ' · ${server.stateLabel}',
              ),
              trailing: ElevatedButton(
                onPressed: _busy
                    ? null
                    : () => openLobby(
                          server,
                          spectate: !canJoin,
                        ),
                child: Text(canJoin ? 'JOIN' : 'WATCH'),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final searching = _quickMatchCancel != null;

    return Scaffold(
      drawer: AppDrawer(
        serverManager: widget.serverManager,
        currentScreen: AppScreen.joinServer,
        musicEnabled: widget.musicEnabled,
        sfxEnabled: widget.sfxEnabled,
        darkModeEnabled: widget.darkModeEnabled,
        playerName: widget.playerName,
        onSettingsChanged: widget.onSettingsChanged,
        onSignOut: widget.onSignOut,
      ),
      appBar: AppBar(
        title: const Text('Join Server'),
        centerTitle: true,
        leadingWidth: 104,
        leading: Row(
          children: [
            Builder(
              builder: (context) => IconButton(
                tooltip: 'Open menu',
                icon: const Icon(Icons.menu),
                onPressed: () => Scaffold.of(context).openDrawer(),
              ),
            ),
            IconButton(
              tooltip: 'Back to Main Menu',
              icon: const Icon(Icons.arrow_back),
              onPressed: () => Navigator.popUntil(
                context,
                (route) => route.isFirst,
              ),
            ),
          ],
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton.icon(
                onPressed: searching
                    ? cancelQuickMatch
                    : (_busy ? null : quickMatch),
                icon: searching
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.bolt),
                label: Text(
                  searching
                      ? 'SEARCHING… TAP TO CANCEL'
                      : 'QUICK MATCH',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
            const SizedBox(height: 25),
            const Text(
              'Join with a Code',
              style: TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _codeController,
                    autocorrect: false,
                    enableSuggestions: false,
                    textCapitalization: TextCapitalization.characters,
                    maxLength: Constants.matchCodeLength,
                    inputFormatters: [_MatchCodeFormatter()],
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 4,
                    ),
                    decoration: const InputDecoration(
                      hintText: 'ABC234',
                      counterText: '',
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => joinWithCode(),
                  ),
                ),
                const SizedBox(width: 10),
                ElevatedButton(
                  onPressed: _busy ? null : joinWithCode,
                  child: const Text('JOIN'),
                ),
              ],
            ),
            const SizedBox(height: 25),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Open Matches',
                    style: TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh',
                  onPressed: _loading ? null : _refresh,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Expanded(child: _buildServerList()),
          ],
        ),
      ),
    );
  }
}

/// Keeps the code field to upper-case match-code characters, so pasting
/// "k7m2-qx" gives "K7M2QX". Characters codes never contain are dropped.
class _MatchCodeFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = Constants.normalizeMatchCode(newValue.text)
        .split('')
        .where(Constants.matchCodeAlphabet.contains)
        .take(Constants.matchCodeLength)
        .join();
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}
