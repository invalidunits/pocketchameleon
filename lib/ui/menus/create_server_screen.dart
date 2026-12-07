import 'package:flutter/material.dart';

import '../../constants.dart';
import '../../models/matchmaking/game_server.dart';
import '../../models/matchmaking/server_manager.dart';
import '../../server.dart';
import '../components/app_drawer.dart';
import 'lobby_screen.dart';

class CreateServerScreen extends StatefulWidget {
  final ServerManager serverManager;

  const CreateServerScreen({super.key, required this.serverManager});

  @override
  State<CreateServerScreen> createState() => _CreateServerScreenState();
}

class _CreateServerScreenState extends State<CreateServerScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();

  bool _creating = false;

  Future<void> create() async {
    if (_creating || !_formKey.currentState!.validate()) {
      return;
    }

    setState(() => _creating = true);

    final GameServer server;
    try {
      server = await widget.serverManager.createServer(
        name: _nameController.text.trim(),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _creating = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e')),
      );
      return;
    }

    if (!mounted) return;

    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) =>
            LobbyScreen(server: server, serverManager: widget.serverManager),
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
      appBar: AppBar(
        title: const Text('Create Server'),
        centerTitle: true,
        backgroundColor: const Color(0xFF276B50),
        foregroundColor: Colors.white,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.add_circle_outline,
                size: 60,
                color: Color(0xFF276B50),
              ),
              const SizedBox(height: 15),
              const Text(
                'Create a Server',
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 25),
              const Text(
                'Server Name',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _nameController,
                maxLength: Constants.maxServerNameLength,
                decoration: const InputDecoration(
                  hintText: 'Optional',
                  helperText:
                      'Only shown on your device — the server assigns a match code.',
                  prefixIcon: Icon(Icons.edit),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 30),
              SizedBox(
                width: double.infinity,
                height: 55,
                child: ElevatedButton(
                  onPressed: _creating ? null : create,
                  child: _creating
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2.5),
                        )
                      : const Text(
                          'CREATE SERVER',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
