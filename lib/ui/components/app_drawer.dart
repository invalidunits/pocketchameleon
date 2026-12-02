import 'package:flutter/material.dart';

import '../../models/matchmaking/server_manager.dart';
import '../menus/main_menu.dart';
import '../menus/settings_screen.dart';
import '../menus/join_server_screen.dart';
import '../menus/create_server_screen.dart';
import '../menus/shop_screen.dart';

enum AppScreen {
  mainMenu,
  settings,
  joinServer,
  createServer,
  lobby,
  shop,
}

class AppDrawer extends StatelessWidget {
  final ServerManager serverManager;
  final AppScreen currentScreen;
  final bool musicEnabled;
  final bool sfxEnabled;
  final bool darkModeEnabled;
  final String playerName;
  final Function(bool, bool, bool, String) onSettingsChanged;
  final VoidCallback onSignOut;
  final VoidCallback? onLeavingLobby;

  const AppDrawer({
    super.key,
    required this.serverManager,
    required this.currentScreen,
    required this.musicEnabled,
    required this.sfxEnabled,
    required this.darkModeEnabled,
    required this.playerName,
    required this.onSettingsChanged,
    required this.onSignOut,
    this.onLeavingLobby,
  });

  Future<void> _confirmSignOut(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirm Log out'),
        content: const Text('Are you sure you want to log out?'),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(dialogContext, rootNavigator: true).pop(false);
            },
            child: const Text('Cancel'),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Colors.red,
            ),
            onPressed: () {
              Navigator.of(dialogContext, rootNavigator: true).pop(true);
            },
            child: const Text('Log out'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      onSignOut();
    }
  }

  Future<void> _navigate(
    BuildContext context,
    AppScreen destination,
  ) async {
    if (destination == currentScreen) {
      Navigator.pop(context);
      return;
    }

    final navigator = Navigator.of(context);

    if (currentScreen == AppScreen.lobby) {
      onLeavingLobby?.call();

      try {
        await serverManager.leaveServer();
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Could not leave the server: $error'),
            ),
          );
        }
        return;
      }
    }

    if (!context.mounted) return;

    navigator.pop();

    Widget screen;

    switch (destination) {
      case AppScreen.mainMenu:
        screen = MainMenu(
          serverManager: serverManager,
          musicEnabled: musicEnabled,
          sfxEnabled: sfxEnabled,
          darkModeEnabled: darkModeEnabled,
          onSettingsChanged: onSettingsChanged,
          onSignOut: onSignOut,
        );
        break;

      case AppScreen.settings:
        screen = SettingsScreen(
          musicEnabled: musicEnabled,
          sfxEnabled: sfxEnabled,
          darkModeEnabled: darkModeEnabled,
          playerName: playerName,
          serverManager: serverManager,
          onSettingsChanged: onSettingsChanged,
          onSignOut: onSignOut,
        );
        break;

      case AppScreen.joinServer:
        screen = JoinServerScreen(
          serverManager: serverManager,
          musicEnabled: musicEnabled,
          sfxEnabled: sfxEnabled,
          darkModeEnabled: darkModeEnabled,
          playerName: playerName,
          onSettingsChanged: onSettingsChanged,
          onSignOut: onSignOut,
        );
        break;

      case AppScreen.createServer:
        screen = CreateServerScreen(
          serverManager: serverManager,
          musicEnabled: musicEnabled,
          sfxEnabled: sfxEnabled,
          darkModeEnabled: darkModeEnabled,
          playerName: playerName,
          onSettingsChanged: onSettingsChanged,
          onSignOut: onSignOut,
        );
        break;

      case AppScreen.lobby:
        return;

      case AppScreen.shop:
        screen = ShopScreen(
          serverManager: serverManager,
          musicEnabled: musicEnabled,
          sfxEnabled: sfxEnabled,
          darkModeEnabled: darkModeEnabled,
          playerName: playerName,
          onSettingsChanged: onSettingsChanged,
          onSignOut: onSignOut,
        );
        break;
    }

    navigator.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => screen),
      (route) => false,
    );
  }

  Widget _navigationItem(
    BuildContext context,
    String title,
    IconData icon,
    AppScreen destination,
  ) {
    final selected = currentScreen == destination;

    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      selected: selected,
      selectedTileColor: Theme.of(context).colorScheme.primaryContainer,
      onTap: () => _navigate(context, destination),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Drawer(
      child: SafeArea(
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: 28,
              ),
              color: const Color(0xFF276B50),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.remove_red_eye,
                    color: Color(0xFFD9A441),
                    size: 42,
                  ),
                  SizedBox(height: 12),
                  Text(
                    'AR CHAMELEON',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w900,
                      fontSize: 18,
                      letterSpacing: 2,
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 8),

            _navigationItem(
              context,
              'Main Menu',
              Icons.home_outlined,
              AppScreen.mainMenu,
            ),

            _navigationItem(
              context,
              'Settings',
              Icons.settings_outlined,
              AppScreen.settings,
            ),

            _navigationItem(
              context,
              'Join Server',
              Icons.people_outline,
              AppScreen.joinServer,
            ),

            _navigationItem(
              context,
              'Create Server',
              Icons.add_circle_outline,
              AppScreen.createServer,
            ),
            _navigationItem(
              context,
              'Shop',
              Icons.shopping_bag_outlined,
              AppScreen.shop,
            ),

            const Divider(height: 30),

            const Spacer(),

            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Player: $playerName',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),

            ListTile(
              leading: const Icon(
                Icons.logout,
                color: Colors.red,
              ),
              title: const Text(
                'Sign Out',
                style: TextStyle(color: Colors.red),
              ),
              onTap: () async {
                await _confirmSignOut(context);
              },
            ),
          ],
        ),
      ),
    );
  }
}
