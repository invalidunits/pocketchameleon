import 'package:flutter/material.dart';

import '../../constants.dart';
import '../../models/matchmaking/server_manager.dart';
import '../components/app_drawer.dart';
import 'main_menu.dart';

class SettingsScreen extends StatefulWidget {
  final bool musicEnabled;
  final bool sfxEnabled;
  final bool darkModeEnabled;
  final String playerName;
  final ServerManager serverManager;
  final Function(bool, bool, bool, String) onSettingsChanged;
  final VoidCallback onSignOut;

  const SettingsScreen({
    super.key,
    required this.musicEnabled,
    required this.sfxEnabled,
    required this.darkModeEnabled,
    required this.playerName,
    required this.serverManager,
    required this.onSettingsChanged,
    required this.onSignOut,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
    static const Map<String, Color> nameColors = {
    'Default': Colors.black,
    'Red': Colors.red,
    'Blue': Colors.blue,
    'Yellow': Colors.yellow,
    'Orange': Colors.orange,
    'Green': Colors.green,
    'Purple': Colors.purple,
  };
  late bool music;
  late bool sfx;
  late bool darkMode;
  late String playerName;

  late TextEditingController _nameController;

    Color get selectedUsernameColor {
    final colorName = widget.serverManager.selectedNameColor;

    if (colorName == 'Default') {
      return Theme.of(context).colorScheme.onSurface;
    }

    return nameColors[colorName] ??
        Theme.of(context).colorScheme.onSurface;
  }

  @override
  void initState() {
    super.initState();

    music = widget.musicEnabled;
    sfx = widget.sfxEnabled;
    darkMode = widget.darkModeEnabled;
    playerName = widget.playerName;

    _nameController = TextEditingController(
      text: playerName,
    );
  }

  @override
  void didUpdateWidget(covariant SettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);

    // Only synchronize values when the parent actually changes them.
    // This prevents unnecessary resets during rebuilds.
    if (oldWidget.musicEnabled != widget.musicEnabled) {
      music = widget.musicEnabled;
    }

    if (oldWidget.sfxEnabled != widget.sfxEnabled) {
      sfx = widget.sfxEnabled;
    }

    if (oldWidget.darkModeEnabled != widget.darkModeEnabled) {
      darkMode = widget.darkModeEnabled;
    }

    if (oldWidget.playerName != widget.playerName) {
      playerName = widget.playerName;
      _nameController.text = playerName;
    }
  }

  void updateSettings() {
    widget.onSettingsChanged(
      music,
      sfx,
      darkMode,
      playerName,
    );
  }

  void savePlayerName() {
    final newName = _nameController.text.trim();

    if (newName.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Player name cannot be empty.'),
        ),
      );
      return;
    }

    if (newName.length > Constants.maxPlayerNameLength) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Player name is too long.'),
        ),
      );
      return;
    }

    setState(() {
      playerName = newName;
    });

    updateSettings();

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Player name updated!'),
      ),
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      drawer: AppDrawer(
        serverManager: widget.serverManager,
        currentScreen: AppScreen.settings,
        musicEnabled: music,
        sfxEnabled: sfx,
        darkModeEnabled: darkMode,
        playerName: playerName,
        onSettingsChanged: widget.onSettingsChanged,
        onSignOut: widget.onSignOut,
      ),

      appBar: AppBar(
        title: const Text('Settings'),
        centerTitle: true,
        leadingWidth: 104,
        leading: Row(
          children: [
            Builder(
              builder: (context) => IconButton(
                tooltip: 'Open menu',
                icon: const Icon(Icons.menu),
                onPressed: () {
                  Scaffold.of(context).openDrawer();
                },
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
                      serverManager: widget.serverManager,
                      musicEnabled: music,
                      sfxEnabled: sfx,
                      darkModeEnabled: darkMode,
                      onSettingsChanged: widget.onSettingsChanged,
                      onSignOut: widget.onSignOut,
                    ),
                  ),
                  (route) => false,
                );
              },
            ),
          ],
        ),
      ),

      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Icon(
            Icons.settings,
            size: 65,
            color: Color(0xFF276B50),
          ),

          const SizedBox(height: 20),

          const Text(
            'Player Settings',
            style: TextStyle(
              fontSize: 23,
              fontWeight: FontWeight.bold,
            ),
          ),

          const SizedBox(height: 15),

          const Text(
            'Player Name',
            style: TextStyle(
              fontWeight: FontWeight.bold,
            ),
          ),

          const SizedBox(height: 8),

          TextField(
            controller: _nameController,
            maxLength: Constants.maxPlayerNameLength,
            style: TextStyle(color: selectedUsernameColor),
            decoration: const InputDecoration(
              hintText: 'Enter your player name',
              prefixIcon: Icon(Icons.person),
              border: OutlineInputBorder(),
            ),
          ),

          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: savePlayerName,
              child: const Text('SAVE PLAYER NAME'),
            ),
          ),
                    const SizedBox(height: 20),

          const Text(
            'Username Colour',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),

          const SizedBox(height: 10),

          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: nameColors.entries.map((entry) {
              final isDefault = entry.key == 'Default';

              final owned = isDefault ||
                  widget.serverManager.ownedNameColors.contains(entry.key);

              final selected =
                  widget.serverManager.selectedNameColor == entry.key;

              return ChoiceChip(
                label: Text(entry.key),
                selected: selected,
                avatar: CircleAvatar(
                  backgroundColor: entry.value,
                  radius: 9,
                ),
                onSelected: owned
                    ? (value) {
                        if (value) {
                          setState(() {
                            widget.serverManager.selectNameColor(entry.key);
                          });
                        }
                      }
                    : null,
              );
            }).toList(),
          ),

          const SizedBox(height: 10),

          Text(
            'Preview: $playerName',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: selectedUsernameColor,
            ),
          ),

          const SizedBox(height: 30),

          const Text(
            'Audio Settings',
            style: TextStyle(
              fontSize: 23,
              fontWeight: FontWeight.bold,
            ),
          ),

          const SizedBox(height: 15),

          SwitchListTile(
            secondary: const Icon(Icons.music_note),
            title: const Text('Music'),
            subtitle: const Text(
              'Turn background music on or off.',
            ),
            value: music,
            onChanged: (value) {
              setState(() {
                music = value;
              });

              updateSettings();
            },
          ),

          const Divider(),

          SwitchListTile(
            secondary: const Icon(Icons.volume_up),
            title: const Text('Sound Effects'),
            subtitle: const Text(
              'Turn sound effects on or off.',
            ),
            value: sfx,
            onChanged: (value) {
              setState(() {
                sfx = value;
              });

              updateSettings();
            },
          ),

          const Divider(),

          SwitchListTile(
            secondary: Icon(
              darkMode ? Icons.dark_mode : Icons.light_mode,
            ),
            title: const Text('Dark Mode'),
            subtitle: const Text(
              'Use a dark appearance throughout the app.',
            ),
            value: darkMode,
            onChanged: (value) {
              setState(() {
                darkMode = value;
              });

              updateSettings();
            },
          ),

          const SizedBox(height: 30),

          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'AR Chameleon',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  SizedBox(height: 5),
                  Text('Development Version 0.1'),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
