import 'package:flutter/material.dart';

import '../../models/matchmaking/server_manager.dart';
import '../components/app_drawer.dart';
import 'main_menu.dart';

class ShopScreen extends StatelessWidget {
  final ServerManager serverManager;
  final bool musicEnabled;
  final bool sfxEnabled;
  final bool darkModeEnabled;
  final String playerName;
  final Function(bool, bool, bool, String) onSettingsChanged;
  final VoidCallback onSignOut;

  const ShopScreen({
    super.key,
    required this.serverManager,
    required this.musicEnabled,
    required this.sfxEnabled,
    required this.darkModeEnabled,
    required this.playerName,
    required this.onSettingsChanged,
    required this.onSignOut,
  });

  static const Map<String, Color> nameColors = {
    'Red': Colors.red,
    'Blue': Colors.blue,
    'Yellow': Colors.yellow,
    'Orange': Colors.orange,
    'Green': Colors.green,
    'Purple': Colors.purple,
  };

  String _formatDuration(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60);
    final seconds = duration.inSeconds.remainder(60);

    return '${hours}h ${minutes}m ${seconds}s';
  }

  void _showMessage(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      drawer: AppDrawer(
        serverManager: serverManager,
        currentScreen: AppScreen.shop,
        musicEnabled: musicEnabled,
        sfxEnabled: sfxEnabled,
        darkModeEnabled: darkModeEnabled,
        playerName: playerName,
        onSettingsChanged: onSettingsChanged,
        onSignOut: onSignOut,
      ),
      appBar: AppBar(
        title: const Text('Shop'),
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
              onPressed: () {
                Navigator.pushAndRemoveUntil(
                  context,
                  MaterialPageRoute(
                    builder: (_) => MainMenu(
                      serverManager: serverManager,
                      musicEnabled: musicEnabled,
                      sfxEnabled: sfxEnabled,
                      darkModeEnabled: darkModeEnabled,
                      onSettingsChanged: onSettingsChanged,
                      onSignOut: onSignOut,
                    ),
                  ),
                  (route) => false,
                );
              },
            ),
          ],
        ),
      ),
      body: AnimatedBuilder(
        animation: serverManager,
        builder: (context, child) {
          final canClaim = serverManager.canClaimDailyReward;

          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              // Jimmies balance
              Center(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.diamond,
                      color: Colors.blue,
                      size: 32,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '${serverManager.jimmies}',
                      style: const TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 30),

              // Daily reward
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      const Icon(
                        Icons.card_giftcard,
                        size: 45,
                        color: Color(0xFFD9A441),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Daily Reward',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text('Collect 100 Jimmies every 24 hours.'),
                      const SizedBox(height: 15),
                      ElevatedButton(
                        onPressed: canClaim
                            ? () {
                                serverManager.claimDailyReward();
                                _showMessage(
                                  context,
                                  'You received 100 Jimmies!',
                                );
                              }
                            : null,
                        child: Text(
                          canClaim
                              ? 'COLLECT 100 JIMMIES'
                              : 'AVAILABLE IN ${_formatDuration(serverManager.dailyRewardTimeRemaining)}',
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 30),

              const Text(
                'Username Colours',
                style: TextStyle(
                  fontSize: 23,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              const Text('Purchase colours for your username.'),

              const SizedBox(height: 15),

              ...nameColors.entries.map((entry) {
                final owned =
                    serverManager.ownedNameColors.contains(entry.key);

                return Card(
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: entry.value,
                    ),
                    title: Text(entry.key),
                    subtitle: Text(
                      owned ? 'Already purchased' : '100 Jimmies',
                    ),
                    trailing: owned
                        ? const Icon(
                            Icons.check_circle,
                            color: Colors.green,
                          )
                        : ElevatedButton(
                            onPressed: serverManager.jimmies >= 100
                                ? () {
                                    final success =
                                        serverManager.purchaseNameColor(
                                      entry.key,
                                    );

                                    if (success) {
                                      _showMessage(
                                        context,
                                        '${entry.key} username colour purchased!',
                                      );
                                    }
                                  }
                                : null,
                            child: const Text('BUY'),
                          ),
                  ),
                );
              }),
            ],
          );
        },
      ),
    );
  }
}
