import 'package:flutter/material.dart';

import 'auth/cognito_auth_service.dart';
import 'models/matchmaking/server_manager.dart';
import 'ui/menus/main_menu.dart';
import 'ui/menus/sign_in_screen.dart';

class MyApp extends StatefulWidget {
  final CognitoAuthService authService;
  final String? configurationError;

  const MyApp({
    super.key,
    required this.authService,
    required this.configurationError,
  });

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  final ServerManager serverManager = ServerManager();

  bool? _isSignedIn;
  String? _authError;

  bool musicEnabled = true;
  bool sfxEnabled = true;
  bool darkModeEnabled = false;

  @override
  void initState() {
    super.initState();
    _authError = widget.configurationError;
    serverManager.loadWallet();
    _restoreSession();
  }

  Future<void> _restoreSession() async {
    if (!widget.authService.isConfigured) {
      setState(() => _isSignedIn = false);
      return;
    }

    try {
      final isSignedIn = await widget.authService.isSignedIn();

      if (mounted) {
        setState(() => _isSignedIn = isSignedIn);
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _isSignedIn = false;
          _authError = error.toString();
        });
      }
    }
  }

  Future<void> _signOut() async {
    try {
      await widget.authService.signOut();

      if (!mounted) return;

      // Reset the entire app to the signed-out state.
      setState(() {
        _isSignedIn = false;
        _authError = null;
      });

    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not sign out: $error'),
        ),
      );
    }
  }

  void updateSettings(
    bool music,
    bool sfx,
    bool dark,
    String playerName,
  ) {
    setState(() {
      musicEnabled = music;
      sfxEnabled = sfx;
      darkModeEnabled = dark;

      serverManager.updatePlayerName(playerName);
    });
  }

  ThemeData _buildTheme(bool dark) {
    const green = Color(0xFF276B50);

    final colorScheme = ColorScheme.fromSeed(
      seedColor: green,
      brightness: dark ? Brightness.dark : Brightness.light,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: dark ? Brightness.dark : Brightness.light,
      colorScheme: colorScheme,
      scaffoldBackgroundColor:
          dark ? const Color(0xFF121212) : const Color(0xFFF3F5EF),
      appBarTheme: const AppBarTheme(
        backgroundColor: green,
        foregroundColor: Colors.white,
        iconTheme: IconThemeData(color: Colors.white),
      ),
      cardTheme: CardThemeData(
        color: dark ? const Color(0xFF242424) : Colors.white,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: dark ? const Color(0xFF242424) : Colors.white,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: dark ? const Color(0xFF242424) : Colors.white,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith<Color?>(
          (states) {
            if (states.contains(WidgetState.selected)) {
              return green;
            }

            return dark ? Colors.grey.shade400 : Colors.grey.shade600;
          },
        ),
        trackColor: WidgetStateProperty.resolveWith<Color?>(
          (states) {
            if (states.contains(WidgetState.selected)) {
              return dark
                  ? green.withValues(alpha: 0.55)
                  : green.withValues(alpha: 0.30);
            }

            return dark
                ? Colors.white24
                : Colors.black12;
          },
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith<Color?>(
          (states) {
            if (states.contains(WidgetState.selected)) {
              return green;
            }

            return dark ? Colors.white38 : Colors.black26;
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      key: ValueKey(_isSignedIn),
      debugShowCheckedModeBanner: false,
      title: 'AR Chameleon',
      theme: _buildTheme(false),
      darkTheme: _buildTheme(true),
      themeMode: darkModeEnabled ? ThemeMode.dark : ThemeMode.light,
      home: _isSignedIn == null
          ? const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            )
          : _isSignedIn!
              ? MainMenu(
                  serverManager: serverManager,
                  musicEnabled: musicEnabled,
                  sfxEnabled: sfxEnabled,
                  darkModeEnabled: darkModeEnabled,
                  onSettingsChanged: updateSettings,
                  onSignOut: _signOut,
                )
              : SignInScreen(
                  authService: widget.authService,
                  configurationError: _authError,
                  onSignedIn: () {
                    setState(() {
                      _isSignedIn = true;
                      _authError = null;
                    });
                  },
                ),
    );
  }
}
