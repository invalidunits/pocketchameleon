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
import '../models/matchmaking/round_info.dart';
import '../models/matchmaking/server_manager.dart';
import '../models/name_colors.dart';
import '../server.dart';
import 'hider_pose.dart';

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
///   client -> server  {"type":"hosting"}                 about to host (others wait)
///   client -> server  {"type":"setCloudAnchor","id"}
///   client -> server  {"type":"placeObject","x","y","z","qx","qy","qz","qw"}
///                      (position and rotation, relative to the anchor)
///   client -> server  {"type":"getObjects"}
///   server -> client  {"type":"cloudAnchor","id"}       (objects are cleared)
///   server -> client  {"type":"objects","cloudAnchorId","objects":[...]}
///   server -> client  {"type":"objectPlaced","player","x","y","z","qx","qy","qz","qw"}
///   server -> client  {"type":"objectRemoved","player"}
///
/// Hide-and-seek round (see Round.cs). Once every player (at least
/// minPlayers) has the anchor, the server starts a 1-minute hiding phase, then
/// a 1-minute searching phase:
///   client -> server  {"type":"synced","anchorId"}   we have the match's anchor
///   client -> server  {"type":"startHiding"}         start without players still
///                                                    looking for the anchor
///   client -> server  {"type":"cancelSpot"}          drop our spot (not locked in)
///   client -> server  {"type":"doneHiding"}          lock in our spot
///   client -> server  {"type":"find","player"}       tapped that player's guy
///   client -> server  {"type":"screen","screen"}     "game" on open, "lobby" on close
///   client -> server  {"type":"getRound"}
///   server -> client  {"type":"round","phase","remainingMs","durationMs",
///                      "synced":[...],"doneHiding":[...],"spectating":[...],
///                      "found":[{"seeker","players"}],"winner","endReason",
///                      "minPlayers","hosting"}
///   server -> client  {"type":"playerFound","seeker","player"}
/// While hiding, the server only shows each player their own object. Tapping a
/// surface picks a spot (shown with a ring); the player then locks it in or
/// cancels it and picks another. Searching starts early once everyone is locked
/// in. When hiding time runs out a picked spot locks in by itself, and a player
/// with no spot spectates the rest of the round.
///
/// When the round ends a leaderboard shows what everyone found and the Jimmies
/// they earned (ServerManager credits ours); dismissing it goes back to the
/// lobby, where the next game starts once everyone is back. While searching, tapping another
/// player's guy finds them; the round ends the moment one player has found
/// everyone else.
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

  /// We placed the anchor locally and are waiting for ARCore to map the spot
  /// well enough to host it (uploading too early fails or resolves slowly).
  mapping,

  /// Uploading our anchor to Google.
  hosting,

  /// Downloading the match's anchor from Google.
  resolving,

  /// Anchor present: tapping places objects.
  ready,
}

/// Server-side round phase.
enum _Round { lobby, setup, hiding, searching, finished }

class _SharedObject {
  final vm.Vector3 position; // anchor-local, metres
  final vm.Quaternion rotation; // anchor-local
  const _SharedObject(this.position, this.rotation);
}

class _SharedArScreenState extends State<SharedArScreen> {
  /// Hiders are centred on their origin; lift them so they sit on the surface.

  /// How long hosted anchors live on Google's servers, in days. API-key /
  /// keyless auth allows 1; OAuth allows up to 365.
  static const int _anchorTtlDays = 1;

  /// Gives up on hosting if the plugin hasn't answered by then.
  static const Duration _hostTimeout = Duration(seconds: 60);
  Timer? _hostTimer;

  /// Upload once ARCore rates the spot "sufficient" or better, or after this
  /// long regardless.
  static const Duration _mappingMaxWait = Duration(seconds: 12);
  Timer? _mappingTicker;
  DateTime? _mappingSince;

  /// ARCore's hosting quality for what the camera sees: 0 insufficient,
  /// 1 sufficient, 2 good, -1 unknown.
  int _mappingQuality = -1;

  /// Failed uploads are retried on the same spot this many times in all.
  static const int _maxHostAttempts = 3;
  int _hostAttempts = 0;

  /// A failed resolve is retried after this.
  static const Duration _resolveRetryDelay = Duration(seconds: 2);
  Timer? _resolveRetry;
  int _resolveAttempts = 0;
  DateTime? _resolvingSince;

  /// Redraws once a second during setup so hints can change with time.
  Timer? _setupTicker;

  /// Player who said they're hosting the anchor, and when we heard it.
  int? _hostingPlayer;
  DateTime? _hostingHeardAt;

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

  /// Leaderboard of the round that just finished, best first.
  List<RoundResult> _results = const [];

  _Round _round = _Round.setup;
  Set<int> _syncedPlayers = {};
  Set<int> _donePlayers = {};

  /// Who each seeker has found this round.
  Map<int, Set<int>> _found = {};

  /// Players sitting this round out because they had no spot when hiding ended.
  Set<int> _spectating = {};

  /// Why the round finished ("found", "time", "notEnoughHiders").
  String? _endReason;

  /// Ring around our spot until we lock it in.
  ARNode? _markerNode;

  /// The player who found everyone, once the round is over that way.
  int? _winner;
  int _minPlayers = 2;

  /// When the current hiding/searching phase ends, by our own clock.
  DateTime? _roundEndsAt;
  Timer? _countdownTicker;

  /// Anchor id we last told the server we have.
  String? _reportedSyncedId;

  int? get _myIndex => widget.server.playerIndex;
  bool get _isSpectator => _myIndex == null;

  @override
  void initState() {
    super.initState();
    _messagesSub = widget.serverManager.messages.listen(_onMessage);
    widget.serverManager.addListener(_onManagerChanged);
    // The server only starts a new game once everyone has left this screen.
    widget.serverManager.reportScreen('game');
  }

  @override
  void dispose() {
    _messagesSub?.cancel();
    _hostTimer?.cancel();
    _mappingTicker?.cancel();
    _resolveRetry?.cancel();
    _setupTicker?.cancel();
    _countdownTicker?.cancel();
    widget.serverManager.removeListener(_onManagerChanged);
    widget.serverManager.reportScreen('lobby');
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
    objects.onNodeTap = _onNodeTap;
    anchors.onAnchorUploaded = _onAnchorUploaded;
    anchors.onAnchorDownloaded = _onAnchorDownloaded;

    _viewReady = true;
    _send({'type': 'getObjects'});
    _send({'type': 'getRound'});
    _syncWithServer();
  }

  // ---------------------------------------------------------------------------
  // Anchor hosting / resolving
  // ---------------------------------------------------------------------------

  /// Moves towards whatever anchor the server says the match uses.
  void _syncWithServer() {
    if (!_viewReady || !_serverStateKnown) return;
    // Our upload will set the server's id.
    if (_phase == _Phase.hosting || _phase == _Phase.mapping) return;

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
    _resolveRetry?.cancel();
    _resolveAttempts = 1;
    _resolvingSince = DateTime.now();
    _setPhase(_Phase.resolving);
    _anchors?.downloadAnchor(id);
  }

  /// Tries resolving the match's anchor again (after a failure, or on request).
  void _retryResolve({Duration delay = Duration.zero}) {
    _resolveRetry?.cancel();
    _resolveRetry = Timer(delay, () {
      final id = _serverAnchorId;
      if (!mounted || _phase != _Phase.resolving || id == null) return;
      setState(() => _resolveAttempts++);
      _anchors?.downloadAnchor(id);
    });
  }

  /// Someone else told the server they're hosting, recently enough to trust.
  bool get _someoneElseHosting {
    final player = _hostingPlayer;
    final heard = _hostingHeardAt;
    if (player == null || player == _myIndex || heard == null) return false;
    return DateTime.now().difference(heard) < const Duration(seconds: 90);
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
    _hostAttempts = 0;
    // Tell the others so they wait for this anchor instead of hosting their own.
    _send({'type': 'hosting'});
    _startMapping();
  }

  /// Waits (polling ARCore) until the spot is mapped well enough, then uploads.
  void _startMapping() {
    _mappingSince = DateTime.now();
    _mappingQuality = -1;
    _setPhase(_Phase.mapping);
    _mappingTicker?.cancel();
    _mappingTicker = Timer.periodic(
      const Duration(milliseconds: 400),
      (_) => _checkMapping(),
    );
  }

  Future<void> _checkMapping() async {
    if (_phase != _Phase.mapping) {
      _mappingTicker?.cancel();
      return;
    }
    final quality = await _session?.estimateHostingQuality() ?? -1;
    if (!mounted || _phase != _Phase.mapping) return;
    if (quality != _mappingQuality) setState(() => _mappingQuality = quality);
    final since = _mappingSince ?? DateTime.now();
    final waited = DateTime.now().difference(since);
    if (quality >= 1 || waited >= _mappingMaxWait) _uploadAnchor();
  }

  Future<void> _uploadAnchor() async {
    final anchors = _anchors;
    final anchor = _anchor;
    if (anchors == null || anchor is! ARPlaneAnchor) return;
    _mappingTicker?.cancel();
    _hostAttempts++;
    _setPhase(_Phase.hosting);
    _hostTimer?.cancel();
    _hostTimer = Timer(_hostTimeout, () {
      if (_phase != _Phase.hosting || !identical(_anchor, anchor)) return;
      _snack(
        'Saving the anchor took too long. Move around the spot, then tap it again.',
      );
      _abandonHosting();
    });

    final uploading = await anchors.uploadAnchor(anchor) ?? false;
    if (!uploading && identical(_anchor, anchor)) {
      _retryHosting('Could not start uploading the anchor.');
    }
    // Hosting takes a few seconds; keep the area in view.
  }

  /// An upload failed: scan a bit more and try the same spot again, up to
  /// [_maxHostAttempts] times, before asking for a new tap.
  void _retryHosting(String reason) {
    if (_phase != _Phase.hosting) return;
    _hostTimer?.cancel();
    if (_hostAttempts >= _maxHostAttempts) {
      _snack('$reason Move around the spot, then tap it again.');
      _abandonHosting();
      return;
    }
    _snack('$reason Keep moving around the spot; trying again…');
    _send({'type': 'hosting'}); // still on it
    _startMapping();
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
      _retryHosting('Saving the anchor failed.');
    } else if (_phase == _Phase.resolving &&
        message.contains('downloading anchor')) {
      // Resolving gave up (or couldn't start): keep trying while we're here.
      _retryResolve(delay: _resolveRetryDelay);
    }
  }

  void _onAnchorUploaded(ARAnchor anchor) {
    // A late answer to an upload we already retried or gave up on.
    if (!identical(anchor, _anchor) || _phase != _Phase.hosting) return;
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
    _markerNode = null; // went with the anchor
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
          if (_someoneElseHosting) {
            _snack(
              '${_playerName(_hostingPlayer!)} is setting the anchor. Wait '
              'for it, then point at the same spot.',
            );
            break;
          }
          await _hostAnchorAt(hit);
        case _Phase.mapping:
          await _hostAnchorAt(hit); // move the spot before it's uploaded
        case _Phase.ready:
          if (_canHide && !_hasSpot) {
            await _placeObjectAt(hit);
          } else if (_canHide) {
            _snack('Lock in this spot, or cancel to pick another.');
          } else if (_round == _Round.hiding) {
            _snack('Your guy is locked in. Wait for the others.');
          } else if (_round == _Round.searching) {
            await _findNear(hit);
          }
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

    final world = _hiderPose(hit, await session.getCameraPose());
    final local = vm.Matrix4.inverted(anchorPose)..multiply(world);
    final position = local.getTranslation();
    final rotation = vm.Quaternion.fromRotation(local.getRotation())
      ..normalize();
    // The server echoes objectPlaced back to us; we render it then, so every
    // device shows exactly what the server stored.
    _send({
      'type': 'placeObject',
      'x': position.x,
      'y': position.y,
      'z': position.z,
      'qx': rotation.x,
      'qy': rotation.y,
      'qz': rotation.z,
      'qw': rotation.w,
    });
  }

  /// Pose for our hider at [hit] (see [hiderPose]).
  vm.Matrix4 _hiderPose(ARHitTestResult hit, vm.Matrix4? camera) {
    // A plane hit's Y axis is the plane's normal; feature points have none.
    final normal = hit.type == ARHitTestResultType.plane
        ? hit.worldTransform.getColumn(1).xyz
        : null;
    return hiderPose(
      point: hit.worldTransform.getTranslation(),
      surfaceNormal: normal,
      camera: camera,
    );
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
          // Someone else's anchor won.
          if (_phase == _Phase.hosting || _phase == _Phase.mapping) {
            _clearScene();
          }
          _setPhase(_Phase.starting);
          _syncWithServer();
        }
      case 'objects':
        _serverAnchorId = message['cloudAnchorId'] as String?;
        _serverStateKnown = true;
        final list = message['objects'];
        if (list is List) {
          // The server sends every object we may see right now, so drop the rest.
          final entries = list.whereType<Map<String, dynamic>>().toList();
          final keep = entries
              .map((e) => (e['player'] as num?)?.toInt())
              .whereType<int>()
              .toSet();
          for (final player in _sharedObjects.keys.toList()) {
            if (!keep.contains(player)) _removeObject(player);
          }
          for (final entry in entries) {
            _applyObject(entry);
          }
        }
        _syncWithServer();
      case 'round':
        _applyRound(message);
      case 'playerFound':
        final seeker = (message['seeker'] as num?)?.toInt();
        final player = (message['player'] as num?)?.toInt();
        if (seeker == null || player == null) return;
        if (seeker == _myIndex) {
          _snack('You found ${_playerName(player)}!');
        } else if (player == _myIndex) {
          _snack('${_playerName(seeker)} found you!');
        }
      case 'objectPlaced':
        _applyObject(message);
      case 'objectRemoved':
        final player = (message['player'] as num?)?.toInt();
        if (player == null) return;
        _removeObject(player);
    }
  }

  void _removeObject(int player) {
    _sharedObjects.remove(player);
    final node = _nodes.remove(player);
    if (node != null) _objects?.removeNode(node);
    if (mounted) setState(() {});
    _updateMarker();
  }

  // ---------------------------------------------------------------------------
  // Round (hiding / searching)
  // ---------------------------------------------------------------------------

  bool get _isDoneHiding => _myIndex != null && _donePlayers.contains(_myIndex);

  /// We have picked a spot this round (locked in or not).
  bool get _hasSpot => _myIndex != null && _sharedObjects.containsKey(_myIndex);

  /// We had no spot when hiding ended, so we sit this round out.
  bool get _isRoundSpectator =>
      _myIndex != null && _spectating.contains(_myIndex);

  /// Players [seeker] has to find: everyone else who hid their guy.
  Set<int> _hidersFor(int seeker) =>
      _sharedObjects.keys.where((p) => p != seeker).toSet();

  String get _resultText {
    final winner = _winner;
    if (_endReason == 'notEnoughHiders') {
      return 'Not enough players hid, so the round is over.';
    }
    if (winner == null) return 'Time\'s up! Nobody found everyone.';
    return winner == _myIndex
        ? 'You found everyone. You win!'
        : '${_playerName(winner)} found everyone and wins!';
  }

  /// Tapping a guy while searching finds that player.
  void _onNodeTap(List<String> names) {
    if (_isSpectator) return;
    for (final name in names) {
      if (name == _markerName && _canHide) {
        _snack('Lock in this spot, or cancel to pick another.');
        return;
      }
      final match = RegExp(r'^shared_obj_p(\d+)$').firstMatch(name);
      if (match == null) continue;
      final player = int.parse(match.group(1)!);

      if (_round == _Round.hiding && player == _myIndex) {
        if (_canHide) _snack('Lock in this spot, or cancel to pick another.');
        return;
      }
      if (_round != _Round.searching) return;
      _tryFind(player);
      return;
    }
  }

  void _tryFind(int player) {
    if (_isRoundSpectator) {
      _snack('You didn\'t hide in time, so you\'re spectating this round.');
    } else if (player == _myIndex) {
      _snack('That\'s your own guy.');
    } else if (_found[_myIndex]?.contains(player) ?? false) {
      _snack('You already found ${_playerName(player)}.');
    } else {
      _send({'type': 'find', 'player': player});
    }
  }

  /// A search tap that missed every model (it landed on a surface instead):
  /// still finds the hider nearest the tap, if he is within
  /// [findToleranceDegrees] of it as seen from the camera. The guys are tiny,
  /// so hitting the model exactly is too fiddly.
  Future<void> _findNear(ARHitTestResult hit) async {
    final me = _myIndex;
    final anchor = _anchor;
    final session = _session;
    if (me == null || anchor == null || session == null) return;
    if (_isRoundSpectator) {
      _snack('You didn\'t hide in time, so you\'re spectating this round.');
      return;
    }

    final anchorPose = await session.getPose(anchor);
    final camera = await session.getCameraPose();
    if (anchorPose == null || camera == null) return;

    final found = _found[me] ?? const <int>{};
    final centres = <int, vm.Vector3>{
      for (final entry in _sharedObjects.entries)
        if (entry.key != me && !found.contains(entry.key))
          entry.key: anchorPose.transformed3(
            _objectTransform(entry.value)
                .transformed3(vm.Vector3(0, HiderModel.halfHeight, 0)),
          ),
    };
    final player = nearestAlongRay(
      eye: camera.getTranslation(),
      through: hit.worldTransform.getTranslation(),
      targets: centres,
    );
    if (player != null) _tryFind(player);
  }

  bool get _canHide =>
      !_isSpectator && _round == _Round.hiding && !_isDoneHiding;

  void _applyRound(Map<String, dynamic> json) {
    if (!mounted) return;
    final round = _Round.values.firstWhere(
      (r) => r.name == json['phase'],
      orElse: () => _Round.setup,
    );
    Set<int> indices(Object? list) => list is List
        ? list.whereType<num>().map((n) => n.toInt()).toSet()
        : <int>{};

    final previous = _round;
    final remainingMs = (json['remainingMs'] as num?)?.toInt() ?? 0;
    final timed = round == _Round.hiding || round == _Round.searching;

    setState(() {
      _round = round;
      _syncedPlayers = indices(json['synced']);
      _donePlayers = indices(json['doneHiding']);
      _found = {
        for (final entry
            in (json['found'] as List? ?? const []).whereType<Map>())
          if (entry['seeker'] is num)
            (entry['seeker'] as num).toInt(): indices(entry['players']),
      };
      _winner = (json['winner'] as num?)?.toInt();
      _endReason = json['endReason'] as String?;
      _spectating = indices(json['spectating']);
      final results = json['results'];
      _results = results is List
          ? results.map(RoundResult.tryParse).whereType<RoundResult>().toList()
          : const [];
      _minPlayers = (json['minPlayers'] as num?)?.toInt() ?? _minPlayers;
      final hosting = (json['hosting'] as num?)?.toInt();
      // The server drops a claim that lapses; refresh our copy while it holds.
      _hostingHeardAt = hosting == null ? null : DateTime.now();
      _hostingPlayer = hosting;
      _roundEndsAt = timed
          ? DateTime.now().add(Duration(milliseconds: remainingMs))
          : null;
    });

    _countdownTicker?.cancel();
    if (timed) {
      _countdownTicker = Timer.periodic(const Duration(milliseconds: 500), (_) {
        if (mounted) setState(() {});
      });
    }

    if (round != previous) {
      switch (round) {
        case _Round.hiding:
          _snack(
            _isSpectator
                ? 'The players are hiding.'
                : 'Hide! Tap a surface to pick a sneaky spot for your guy.',
          );
        case _Round.searching:
          _snack('Time to search! Everyone\'s guy is now visible.');
        case _Round.finished:
          break; // the leaderboard takes over
        case _Round.lobby:
          // The game was called off (not enough players left to start).
          _snack('The game was called off.');
          _backToLobby();
          return;
        case _Round.setup:
          break;
      }
    }
    // The server may have forgotten we're synced (new anchor, new round).
    if (round == _Round.setup && !_syncedPlayers.contains(_myIndex)) {
      _reportedSyncedId = null;
    }
    _reportSynced();
    _updateMarker(); // locking in or the phase ending hides it
  }

  /// Tells the server once our device has the match's current anchor.
  void _reportSynced() {
    final id = _anchor?.cloudanchorid;
    if (_isSpectator || _phase != _Phase.ready || id == null) return;
    if (id != _serverAnchorId || id == _reportedSyncedId) return;
    _reportedSyncedId = id;
    _send({'type': 'synced', 'anchorId': id});
  }

  void _lockIn() {
    if (!_canHide || !_hasSpot) return;
    _send({'type': 'doneHiding'});
  }

  /// Drops our spot; the server echoes objectRemoved, which removes our guy.
  void _cancelSpot() {
    if (!_canHide || !_hasSpot) return;
    _send({'type': 'cancelSpot'});
  }

  String get _countdown {
    final endsAt = _roundEndsAt;
    if (endsAt == null) return '';
    var left = endsAt.difference(DateTime.now());
    if (left.isNegative) left = Duration.zero;
    final seconds = (left.inMilliseconds / 1000).ceil();
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  void _applyObject(Map<String, dynamic> json) {
    final player = (json['player'] as num?)?.toInt();
    final x = (json['x'] as num?)?.toDouble();
    final y = (json['y'] as num?)?.toDouble();
    final z = (json['z'] as num?)?.toDouble();
    if (player == null || x == null || y == null || z == null) return;
    double part(String key, double fallback) =>
        (json[key] as num?)?.toDouble() ?? fallback;
    final rotation = vm.Quaternion(
      part('qx', 0),
      part('qy', 0),
      part('qz', 0),
      part('qw', 1),
    );
    if (rotation.length2 < 1e-6) rotation.setValues(0, 0, 0, 1);
    rotation.normalize();

    final object = _SharedObject(vm.Vector3(x, y, z), rotation);
    _sharedObjects[player] = object;
    if (mounted) setState(() {});
    _renderObject(player, object);
    _updateMarker();
  }

  // ---------------------------------------------------------------------------
  // Rendering
  // ---------------------------------------------------------------------------

  vm.Matrix4 _objectTransform(_SharedObject object) {
    return vm.Matrix4.compose(
      object.position,
      object.rotation,
      vm.Vector3.all(HiderModel.scale),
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
      uri: HiderModel.uri,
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
    _updateMarker();
  }

  static const String _markerName = 'spot_marker';

  /// Shows the ring around our spot while it isn't locked in, and hides it
  /// otherwise. Only we ever see it.
  Future<void> _updateMarker() async {
    final mine = _myIndex == null ? null : _sharedObjects[_myIndex];
    final anchor = _anchor;
    final objects = _objects;
    final show =
        _canHide &&
        mine != null &&
        _phase == _Phase.ready &&
        anchor != null &&
        objects != null;

    final existing = _markerNode;
    if (!show) {
      if (existing != null) {
        _markerNode = null;
        objects?.removeNode(existing);
      }
      return;
    }

    final transform = _objectTransform(mine)..multiply(HiderModel.markerOffset);
    if (existing != null) {
      existing.transform = transform;
      return;
    }
    final node = ARNode(
      type: NodeType.localGLB,
      uri: HiderModel.markerUri,
      name: _markerName,
      transformation: transform,
    );
    _markerNode = node;
    final added = await objects.addNode(node, planeAnchor: anchor) ?? false;
    if (!added && identical(_markerNode, node)) _markerNode = null;
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  void _setPhase(_Phase phase) {
    if (_phase == phase) return;
    if (phase != _Phase.hosting) _hostTimer?.cancel();
    if (phase != _Phase.mapping) _mappingTicker?.cancel();
    if (phase != _Phase.resolving) _resolveRetry?.cancel();
    final settingUp =
        phase == _Phase.needHost ||
        phase == _Phase.mapping ||
        phase == _Phase.hosting ||
        phase == _Phase.resolving;
    _setupTicker?.cancel();
    _setupTicker = settingUp
        ? Timer.periodic(const Duration(seconds: 1), (_) {
            if (mounted) setState(() {});
          })
        : null;
    if (mounted) setState(() => _phase = phase);
    if (phase == _Phase.ready) _reportSynced();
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
        if (_someoneElseHosting) {
          return '${_playerName(_hostingPlayer!)} is setting the shared '
              'anchor. Look at the same area so your phone is ready to find it.';
        }
        return _isSpectator
            ? 'Waiting for a player to set the shared anchor…'
            : 'Move your phone slowly over the play area until surfaces '
                  'appear, then tap a spot with lots of detail (not a blank '
                  'floor or wall). Everyone will share it.';
      case _Phase.mapping:
        final quality = switch (_mappingQuality) {
          2 => 'good',
          1 => 'OK',
          0 => 'too low',
          _ => 'checking…',
        };
        return 'Scanning the spot: walk slowly around it so your phone sees it '
            'from different sides. Scan quality: $quality. Tap elsewhere to '
            'move it.';
      case _Phase.hosting:
        return 'Saving the shared anchor to the cloud… keep that spot in view'
            '${_hostAttempts > 1 ? ' (try $_hostAttempts of $_maxHostAttempts)' : ''}.';
      case _Phase.resolving:
        final since = _resolvingSince;
        final slow =
            since != null &&
            DateTime.now().difference(since) > const Duration(seconds: 20);
        final attempt = _resolveAttempts > 1 ? ' (try $_resolveAttempts)' : '';
        return slow
            ? 'Still looking for the shared anchor$attempt. Stand where it was '
                  'set and point at the same spot from about a metre away. If '
                  'it never shows up, tap ⟲ to set a new one here.'
            : 'Finding the shared anchor$attempt… point your phone at the spot '
                  'the other player chose and move around it slowly.';
      case _Phase.ready:
        return _roundInstruction;
    }
  }

  String get _roundInstruction {
    switch (_round) {
      case _Round.lobby:
        return 'Back to the lobby…';
      case _Round.setup:
        final players = widget.server.status?.players.length ?? 0;
        if (players < _minPlayers) {
          return 'Shared anchor ready. Waiting for at least $_minPlayers '
              'players to join…';
        }
        final waiting = _unsyncedPlayers;
        if (waiting.isNotEmpty) {
          return 'Shared anchor ready. Waiting for '
              '${waiting.map(_playerName).join(', ')} to find it…';
        }
        return 'Shared anchor ready. Hiding starts when every player has '
            'found it…';
      case _Round.hiding:
        if (_isSpectator) return 'Players are hiding their guys.';
        if (_isDoneHiding) return 'Locked in! Waiting for the others…';
        return _hasSpot
            ? 'Lock in this spot, or cancel to pick another. If time runs '
                  'out, it locks in by itself.'
            : 'Tap a surface to pick where your guy hides. No spot by the '
                  'time hiding ends means spectating this round.';
      case _Round.searching:
        if (_isSpectator) return 'Players are searching.';
        if (_isRoundSpectator) {
          return 'You didn\'t pick a spot in time, so you\'re spectating '
              'this round.';
        }
        final left = _hidersFor(_myIndex!).difference(_found[_myIndex] ?? {});
        return left.isEmpty
            ? 'Search! Tap a guy to find that player.'
            : 'Search! Tap a guy to find that player. '
                  '${left.length} left to find.';
      case _Round.finished:
        return _resultText;
    }
  }

  String _playerName(int index) {
    if (index == _myIndex) return 'You';
    for (final p in widget.server.status?.players ?? const []) {
      if (p.index == index) return p.name;
    }
    return 'Player ${index + 1}';
  }

  /// Username colour of the player in [index]'s slot (null = default).
  Color? _playerColor(int index) {
    if (index == _myIndex) {
      return NameColors.of(widget.serverManager.selectedNameColor);
    }
    for (final p in widget.server.status?.players ?? const []) {
      if (p.index == index) return NameColors.of(p.color);
    }
    return null;
  }

  /// Who has the anchor (setup), who is done hiding (hiding), or how many
  /// players each has found (searching / finished).
  Widget _buildPlayerStatus() {
    final players = [...?widget.server.status?.players]
      ..sort((a, b) => a.index.compareTo(b.index));
    if (players.isEmpty) return const SizedBox.shrink();

    String status(int index) {
      switch (_round) {
        case _Round.lobby:
          return '';
        case _Round.setup:
          return _syncedPlayers.contains(index) ? 'ready' : 'finding anchor…';
        case _Round.hiding:
          return _donePlayers.contains(index) ? 'locked in' : 'hiding…';
        case _Round.searching:
        case _Round.finished:
          if (_spectating.contains(index)) return 'spectating';
          final found = _found[index]?.length ?? 0;
          final total = _hidersFor(index).length;
          final crown = _winner == index ? '  🏆' : '';
          return 'found $found/$total$crown';
      }
    }

    return Positioned(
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
              for (final p in players)
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: _playerName(p.index),
                        style: TextStyle(
                          color: _playerColor(p.index) ?? Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      TextSpan(text: ': ${status(p.index)}'),
                    ],
                  ),
                  style: const TextStyle(color: Colors.white),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Players in the match whose device hasn't found the anchor yet.
  List<int> get _unsyncedPlayers => [
    for (final p in widget.server.status?.players ?? const <MatchPlayer>[])
      if (!_syncedPlayers.contains(p.index)) p.index,
  ];

  /// We have the anchor, enough others do too, and someone is still looking.
  bool get _canStartWithout =>
      _round == _Round.setup &&
      _syncedPlayers.contains(_myIndex) &&
      _syncedPlayers.length >= _minPlayers &&
      _unsyncedPlayers.isNotEmpty;

  /// "Lock in" / "Cancel" once we've picked a spot, or "Start without…" while
  /// someone can't find the anchor.
  Widget _buildRoundButton() {
    Widget? button;
    if (_canStartWithout) {
      final names = _unsyncedPlayers.map(_playerName).join(', ');
      button = FilledButton.icon(
        onPressed: () => _send({'type': 'startHiding'}),
        icon: const Icon(Icons.play_arrow),
        label: Text('Start without $names'),
      );
    } else if (_canHide && _hasSpot) {
      button = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          FilledButton.icon(
            onPressed: _lockIn,
            icon: const Icon(Icons.lock),
            label: const Text('Lock in'),
          ),
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            onPressed: _cancelSpot,
            icon: const Icon(Icons.close),
            label: const Text('Cancel'),
          ),
        ],
      );
    }
    if (button == null) return const SizedBox.shrink();
    return Positioned(right: 12, bottom: 24, child: button);
  }

  bool _leavingToLobby = false;

  /// Closes this screen; the lobby underneath tells the server we're back.
  void _backToLobby() {
    if (_leavingToLobby || !mounted) return;
    _leavingToLobby = true;
    Navigator.of(context).maybePop();
  }

  /// End-of-round leaderboard: who found whom and the Jimmies earned.
  Widget _buildLeaderboard() {
    final theme = Theme.of(context);
    final mine = _results.where((r) => r.player == _myIndex).firstOrNull;
    return Positioned.fill(
      child: ColoredBox(
        color: Colors.black.withValues(alpha: 0.6),
        child: SafeArea(
          child: Center(
            child: Card(
              margin: const EdgeInsets.all(20),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Leaderboard', style: theme.textTheme.headlineSmall),
                    const SizedBox(height: 6),
                    Text(_resultText, textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    for (var i = 0; i < _results.length; i++)
                      _leaderboardRow(i + 1, _results[i]),
                    if (_results.isEmpty) const Text('No results.'),
                    const SizedBox(height: 16),
                    if (mine != null)
                      Text(
                        mine.reward > 0
                            ? 'You earned ${mine.reward} Jimmies!'
                            : 'No Jimmies this time. Find someone next round!',
                        style: theme.textTheme.titleMedium,
                        textAlign: TextAlign.center,
                      ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _backToLobby,
                        icon: const Icon(Icons.meeting_room),
                        label: const Text('Back to lobby'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _leaderboardRow(int rank, RoundResult result) {
    final isMe = result.player == _myIndex;
    final detail = result.spectated
        ? 'spectated'
        : 'found ${result.found}${result.winner ? ' · found everyone' : ''}';
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        radius: 16,
        child: Text(result.winner ? '🏆' : '$rank'),
      ),
      title: Text(
        isMe ? '${result.name} (you)' : result.name,
        style: TextStyle(
          fontWeight: isMe ? FontWeight.bold : FontWeight.w600,
          color: NameColors.of(result.color),
        ),
      ),
      subtitle: Text(detail),
      trailing: Text(
        '+${result.reward}',
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Shared AR'),
        backgroundColor: const Color(0xFF276B50),
        foregroundColor: Colors.white,
        actions: [
          if (!_isSpectator &&
              _round == _Round.setup &&
              (_phase == _Phase.ready ||
                  _phase == _Phase.resolving ||
                  _phase == _Phase.mapping ||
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
              onPressed: _retryResolve,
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
                    if (_phase == _Phase.mapping ||
                        _phase == _Phase.hosting ||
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
          if (_roundEndsAt != null)
            Positioned(
              top: 100,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color:
                          (_round == _Round.hiding
                                  ? const Color(0xFF276B50)
                                  : const Color(0xFFB4532A))
                              .withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      '${_round == _Round.hiding ? 'HIDING' : 'SEARCHING'}  '
                      '$_countdown',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (_phase == _Phase.ready) _buildPlayerStatus(),
          if (_phase == _Phase.ready && !_isSpectator) _buildRoundButton(),
          if (_round == _Round.finished) _buildLeaderboard(),
        ],
      ),
    );
  }
}
