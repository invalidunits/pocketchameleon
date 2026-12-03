import 'dart:async';

import 'package:ar_flutter_plugin_plus/datatypes/config_planedetection.dart';
import 'package:ar_flutter_plugin_plus/datatypes/hittest_result_types.dart';
import 'package:ar_flutter_plugin_plus/datatypes/node_types.dart';
import 'package:ar_flutter_plugin_plus/managers/ar_anchor_manager.dart';
import 'package:ar_flutter_plugin_plus/managers/ar_location_manager.dart';
import 'package:ar_flutter_plugin_plus/managers/ar_object_manager.dart';
import 'package:ar_flutter_plugin_plus/managers/ar_session_manager.dart';
import 'package:ar_flutter_plugin_plus/models/ar_anchor.dart';
import 'package:ar_flutter_plugin_plus/models/ar_hittest_result.dart';
import 'package:ar_flutter_plugin_plus/models/ar_node.dart';
import 'package:ar_flutter_plugin_plus/utils/json_converters.dart';
import 'package:ar_flutter_plugin_plus/widgets/ar_view.dart';
import 'package:flutter/material.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../models/matchmaking/game_server.dart';
import '../models/matchmaking/server_manager.dart';

/// Shared AR scene for everyone in the active match, using ARCore Cloud Anchors
/// (through ar_flutter_plugin_plus, on both Android and iOS).
///
/// 1. The first player taps a surface. That spot is hosted as a cloud anchor
///    and its id is sent to the match server.
/// 2. Everyone else gets the id from the server and resolves the anchor, so all
///    devices agree on the same physical spot and orientation.
/// 3. Tapping a surface places (or moves) your object. Its position is sent
///    relative to the anchor, and each device attaches it to its copy of the
///    anchor, so everyone sees it in the same spot.
///
/// Server messages used (see Match.cs):
///   client -> server  {"type":"setCloudAnchor","id"}
///   client -> server  {"type":"placeObject","x","y","z","yaw"}   (anchor-local)
///   client -> server  {"type":"getObjects"}
///   server -> client  {"type":"cloudAnchor","id"}       (objects are cleared)
///   server -> client  {"type":"objects","cloudAnchorId","objects":[...]}
///   server -> client  {"type":"objectPlaced","player","x","y","z","yaw"}
///   server -> client  {"type":"objectRemoved","player"}
class SharedArScreen extends StatefulWidget {
  final GameServer server;
  final ServerManager serverManager;

  const SharedArScreen({
    super.key,
    required this.server,
    required this.serverManager,
  });

  @override
  State<SharedArScreen> createState() => _SharedArScreenState();
}

enum _Phase {
  /// AR view or server state not ready yet.
  starting,

  /// No anchor in this match yet: tapping hosts one.
  needHost,

  /// Uploading our anchor to Google.
  hosting,

  /// Downloading the match's anchor from Google.
  resolving,

  /// Anchor present: tapping places objects.
  ready,
}

class _SharedObject {
  final vm.Vector3 position; // anchor-local, metres
  final double yaw;
  const _SharedObject(this.position, this.yaw);
}

class _SharedArScreenState extends State<SharedArScreen> {
  /// Cubes are centred on their origin; lift them so they sit on the surface.
  static const double _objectHalfHeight = 0.05;

  /// How long hosted anchors live on Google's servers, in days. API-key /
  /// keyless auth allows 1; OAuth allows up to 365.
  static const int _anchorTtlDays = 1;

  /// Gives up on hosting if the plugin hasn't answered by then.
  static const Duration _hostTimeout = Duration(seconds: 60);
  Timer? _hostTimer;

  ARSessionManager? _session;
  ARObjectManager? _objects;
  ARAnchorManager? _anchors;
  StreamSubscription<Map<String, dynamic>>? _messagesSub;

  _Phase _phase = _Phase.starting;
  bool _viewReady = false;

  /// The anchor our objects hang off (hosted here or resolved).
  ARPlaneAnchor? _anchor;

  /// Cloud anchor id the server currently says everyone should use.
  String? _serverAnchorId;

  /// True once the server has told us its anchor state at least once.
  bool _serverStateKnown = false;

  /// Latest object per player slot, in anchor-local coordinates.
  final Map<int, _SharedObject> _sharedObjects = {};

  /// Nodes currently in the scene, per player slot.
  final Map<int, ARNode> _nodes = {};

  bool _busy = false;

  int? get _myIndex => widget.server.playerIndex;
  bool get _isSpectator => _myIndex == null;

  @override
  void initState() {
    super.initState();
    _messagesSub = widget.serverManager.messages.listen(_onMessage);
    widget.serverManager.addListener(_onManagerChanged);
  }

  @override
  void dispose() {
    _messagesSub?.cancel();
    _hostTimer?.cancel();
    widget.serverManager.removeListener(_onManagerChanged);
    _session?.dispose();
    super.dispose();
  }

  void _onManagerChanged() {
    // On disconnect the lobby screen underneath pops back to the main menu.
    if (mounted) setState(() {});
  }

  void _send(Map<String, dynamic> message) {
    try {
      widget.serverManager.send(message);
    } catch (_) {
      // Not connected; the lobby will navigate away.
    }
  }

  // ---------------------------------------------------------------------------
  // AR setup
  // ---------------------------------------------------------------------------

  void _onARViewCreated(
    ARSessionManager session,
    ARObjectManager objects,
    ARAnchorManager anchors,
    ARLocationManager _,
  ) {
    _session = session;
    _objects = objects;
    _anchors = anchors;

    session.onInitialize(
      showFeaturePoints: false,
      showPlanes: true,
      showWorldOrigin: false,
      handleTaps: true,
      handlePans: false,
      handleRotation: false,
    );
    // Our models are modelled at real size, so don't let the plugin shrink them.
    objects.onInitialize(iosScaleFactor: 1.0, androidScaleFactor: 1.0);
    anchors.initGoogleCloudAnchorMode();

    session.onPlaneOrPointTap = _onTap;
    session.onErrorReceived = _onPluginError;
    anchors.onAnchorUploaded = _onAnchorUploaded;
    anchors.onAnchorDownloaded = _onAnchorDownloaded;

    _viewReady = true;
    _send({'type': 'getObjects'});
    _syncWithServer();
  }

  // ---------------------------------------------------------------------------
  // Anchor hosting / resolving
  // ---------------------------------------------------------------------------

  /// Moves towards whatever anchor the server says the match uses.
  void _syncWithServer() {
    if (!_viewReady || !_serverStateKnown) return;
    if (_phase == _Phase.hosting) return; // our upload will set the server's id

    final id = _serverAnchorId;
    if (id == null) {
      _setPhase(_Phase.needHost);
      return;
    }
    if (_anchor?.cloudanchorid == id) {
      _setPhase(_Phase.ready);
      return;
    }

    _clearScene();
    _setPhase(_Phase.resolving);
    _anchors?.downloadAnchor(id);
  }

  Future<void> _hostAnchorAt(ARHitTestResult hit) async {
    final anchors = _anchors;
    if (anchors == null) return;

    _clearScene();
    final anchor = ARPlaneAnchor(
      transformation: hit.worldTransform,
      ttl: _anchorTtlDays,
    );
    final added = await anchors.addAnchor(anchor) ?? false;
    if (!added) {
      _snack('Could not create an anchor there. Try another spot.');
      return;
    }
    _anchor = anchor;
    _setPhase(_Phase.hosting);
    _hostTimer?.cancel();
    _hostTimer = Timer(_hostTimeout, () {
      if (_phase != _Phase.hosting || !identical(_anchor, anchor)) return;
      _snack('Saving the anchor took too long. Move around the spot, then tap it again.');
      _abandonHosting();
    });

    final uploading = await anchors.uploadAnchor(anchor) ?? false;
    if (!uploading) {
      _snack('Could not start uploading the anchor.');
      _clearScene();
      _setPhase(_Phase.needHost);
    }
    // Hosting takes a few seconds; keep the area in view.
  }

  /// Drops the anchor we were hosting so the next tap can try again.
  void _abandonHosting() {
    _hostTimer?.cancel();
    _clearScene();
    _setPhase(_Phase.needHost);
  }

  /// The plugin already shows its own snackbar; this only gets the screen out
  /// of a phase that will never finish.
  void _onPluginError(String message) {
    final anchor = _anchor;
    if (_phase == _Phase.hosting &&
        anchor != null &&
        message.contains('uploading anchor') &&
        message.contains('(anchor ${anchor.name})')) {
      _abandonHosting();
    }
  }

  void _onAnchorUploaded(ARAnchor anchor) {
    if (!identical(anchor, _anchor)) return;
    _hostTimer?.cancel();
    final id = (anchor as ARPlaneAnchor).cloudanchorid;
    if (id == null || id.isEmpty) return;
    // The server clears old objects and echoes {"type":"cloudAnchor"} to
    // everyone (us included), which moves us to ready.
    _send({'type': 'setCloudAnchor', 'id': id});
  }

  ARAnchor _onAnchorDownloaded(Map<String, dynamic> serialized) {
    final id = serialized['cloudanchorid'] as String?;
    final anchor = ARPlaneAnchor(
      transformation: const MatrixConverter().fromJson(
        serialized['transformation'] as List,
      ),
      cloudanchorid: id,
    );

    if (id == null || id != _serverAnchorId || _phase != _Phase.resolving) {
      // A stale resolve finished after the match moved on; drop it once the
      // plugin has registered it under this name.
      Future<void>.delayed(Duration.zero, () => _anchors?.removeAnchor(anchor));
      return anchor;
    }

    _anchor = anchor;
    _setPhase(_Phase.ready);
    _renderAllObjects();
    return anchor;
  }

  /// Removes our anchor (and with it every object node attached to it).
  void _clearScene() {
    final anchor = _anchor;
    if (anchor != null) _anchors?.removeAnchor(anchor);
    _anchor = null;
    _nodes.clear();
  }

  // ---------------------------------------------------------------------------
  // Taps
  // ---------------------------------------------------------------------------

  Future<void> _onTap(List<ARHitTestResult> hits) async {
    if (_busy || hits.isEmpty || _isSpectator) return;
    final hit = hits.firstWhere(
      (h) => h.type == ARHitTestResultType.plane,
      orElse: () => hits.first,
    );

    _busy = true;
    try {
      switch (_phase) {
        case _Phase.needHost:
          await _hostAnchorAt(hit);
        case _Phase.ready:
          await _placeObjectAt(hit);
        case _Phase.starting:
        case _Phase.hosting:
        case _Phase.resolving:
          break;
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> _placeObjectAt(ARHitTestResult hit) async {
    final anchor = _anchor;
    final session = _session;
    if (anchor == null || session == null) return;

    final anchorPose = await session.getPose(anchor);
    if (anchorPose == null) {
      _snack('Lost the shared anchor. Point your phone back at it.');
      return;
    }

    final local = vm.Matrix4.inverted(anchorPose).transformed3(
      hit.worldTransform.getTranslation(),
    );
    // The server echoes objectPlaced back to us; we render it then, so every
    // device shows exactly what the server stored.
    _send({
      'type': 'placeObject',
      'x': local.x,
      'y': local.y,
      'z': local.z,
      'yaw': 0.0,
    });
  }

  /// Hosts a fresh anchor at the next tap, replacing the match's current one.
  void _rehost() {
    _clearScene();
    _setPhase(_Phase.needHost);
  }

  // ---------------------------------------------------------------------------
  // Networking
  // ---------------------------------------------------------------------------

  void _onMessage(Map<String, dynamic> message) {
    switch (message['type']) {
      case 'cloudAnchor':
        final id = message['id'] as String?;
        if (id == null) return;
        _serverAnchorId = id;
        _serverStateKnown = true;
        _sharedObjects.clear();
        for (final node in _nodes.values) {
          _objects?.removeNode(node);
        }
        _nodes.clear();
        if (_phase == _Phase.hosting && _anchor?.cloudanchorid == id) {
          _setPhase(_Phase.ready); // our own upload came back
        } else {
          if (_phase == _Phase.hosting) _clearScene(); // someone else won
          _setPhase(_Phase.starting);
          _syncWithServer();
        }
      case 'objects':
        _serverAnchorId = message['cloudAnchorId'] as String?;
        _serverStateKnown = true;
        final list = message['objects'];
        if (list is List) {
          for (final entry in list.whereType<Map<String, dynamic>>()) {
            _applyObject(entry);
          }
        }
        _syncWithServer();
      case 'objectPlaced':
        _applyObject(message);
      case 'objectRemoved':
        final player = (message['player'] as num?)?.toInt();
        if (player == null) return;
        _sharedObjects.remove(player);
        final node = _nodes.remove(player);
        if (node != null) _objects?.removeNode(node);
        if (mounted) setState(() {});
    }
  }

  void _applyObject(Map<String, dynamic> json) {
    final player = (json['player'] as num?)?.toInt();
    final x = (json['x'] as num?)?.toDouble();
    final y = (json['y'] as num?)?.toDouble();
    final z = (json['z'] as num?)?.toDouble();
    if (player == null || x == null || y == null || z == null) return;
    final yaw = (json['yaw'] as num?)?.toDouble() ?? 0;

    final object = _SharedObject(vm.Vector3(x, y, z), yaw);
    _sharedObjects[player] = object;
    if (mounted) setState(() {});
    _renderObject(player, object);
  }

  // ---------------------------------------------------------------------------
  // Rendering
  // ---------------------------------------------------------------------------

  vm.Matrix4 _objectTransform(_SharedObject object) {
    return vm.Matrix4.compose(
      object.position + vm.Vector3(0, _objectHalfHeight, 0),
      vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), object.yaw),
      vm.Vector3.all(1),
    );
  }

  Future<void> _renderObject(int player, _SharedObject object) async {
    final anchor = _anchor;
    final objects = _objects;
    if (_phase != _Phase.ready || anchor == null || objects == null) return;

    final existing = _nodes[player];
    if (existing != null) {
      // The plugin forwards transform changes to the native node.
      existing.transform = _objectTransform(object);
      return;
    }

    final node = ARNode(
      type: NodeType.localGLB,
      uri: 'assets/models/player_${player % 4}.glb',
      name: 'shared_obj_p$player',
      transformation: _objectTransform(object),
    );
    _nodes[player] = node;
    final added = await objects.addNode(node, planeAnchor: anchor) ?? false;
    if (!added && identical(_nodes[player], node)) _nodes.remove(player);
  }

  void _renderAllObjects() {
    for (final entry in _sharedObjects.entries) {
      _renderObject(entry.key, entry.value);
    }
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  void _setPhase(_Phase phase) {
    if (_phase == phase) return;
    if (phase != _Phase.hosting) _hostTimer?.cancel();
    if (mounted) setState(() => _phase = phase);
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  String get _instruction {
    switch (_phase) {
      case _Phase.starting:
        return 'Starting AR…';
      case _Phase.needHost:
        return _isSpectator
            ? 'Waiting for a player to set the shared anchor…'
            : 'Move your phone slowly over the play area until surfaces '
                  'appear, then tap the spot everyone will share.';
      case _Phase.hosting:
        return 'Saving the shared anchor to the cloud… keep that spot in view '
            'and move around it a little.';
      case _Phase.resolving:
        return 'Finding the shared anchor… point your phone at the spot the '
            'other player chose and move around it slowly.';
      case _Phase.ready:
        return _isSpectator
            ? 'Spectating.'
            : 'Tap a surface to place your cube. Tap again to move it.';
    }
  }

  String _playerName(int index) {
    if (index == _myIndex) return 'You';
    for (final p in widget.server.status?.players ?? const []) {
      if (p.index == index) return p.name;
    }
    return 'Player ${index + 1}';
  }

  @override
  Widget build(BuildContext context) {
    final placed = _sharedObjects.keys.toList()..sort();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Shared AR'),
        backgroundColor: const Color(0xFF276B50),
        foregroundColor: Colors.white,
        actions: [
          if (!_isSpectator &&
              (_phase == _Phase.ready ||
                  _phase == _Phase.resolving ||
                  _phase == _Phase.hosting))
            IconButton(
              tooltip: 'Set a new shared anchor',
              icon: const Icon(Icons.restart_alt),
              onPressed: _rehost,
            ),
          if (_phase == _Phase.resolving)
            IconButton(
              tooltip: 'Retry finding the anchor',
              icon: const Icon(Icons.refresh),
              onPressed: () {
                final id = _serverAnchorId;
                if (id != null) _anchors?.downloadAnchor(id);
              },
            ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          ARView(
            onARViewCreated: _onARViewCreated,
            planeDetectionConfig: PlaneDetectionConfig.horizontalAndVertical,
          ),
          Positioned(
            left: 12,
            right: 12,
            top: 12,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    if (_phase == _Phase.hosting ||
                        _phase == _Phase.resolving) ...[
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: Text(
                        _instruction,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (placed.isNotEmpty)
            Positioned(
              left: 12,
              bottom: 24,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final i in placed)
                        Text(
                          '${_playerName(i)}: '
                          '(${_sharedObjects[i]!.position.x.toStringAsFixed(2)}, '
                          '${_sharedObjects[i]!.position.z.toStringAsFixed(2)}) m '
                          'from anchor',
                          style: const TextStyle(color: Colors.white),
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
