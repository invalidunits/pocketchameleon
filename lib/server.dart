import 'dart:async';
import 'dart:convert';

import 'package:amplify_auth_cognito/amplify_auth_cognito.dart';
import 'package:amplify_flutter/amplify_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

/// Mirrors `Match.MatchState` on the C# server.
enum MatchState { waitingForPlayers, ready, runningGame, unknown }

MatchState _parseMatchState(dynamic value) {
  // System.Text.Json serializes enums as numbers by default, but accept
  // strings too in case a JsonStringEnumConverter is added later.
  if (value is int && value >= 0 && value < MatchState.values.length - 1) {
    return MatchState.values[value];
  }
  if (value is String) {
    switch (value.toLowerCase()) {
      case 'waitingforplayers':
        return MatchState.waitingForPlayers;
      case 'ready':
        return MatchState.ready;
      case 'runninggame':
        return MatchState.runningGame;
    }
  }
  return MatchState.unknown;
}

/// A player in one of the match's slots.
class MatchPlayer {
  final int index;
  final String name;

  /// Username colour the player picked ("Default" or a NameColors name).
  final String color;

  const MatchPlayer({
    required this.index,
    required this.name,
    this.color = 'Default',
  });

  factory MatchPlayer.fromJson(Map<String, dynamic> json) {
    final index = (json['index'] as num?)?.toInt() ?? 0;
    return MatchPlayer(
      index: index,
      name: json['name'] as String? ?? 'Player ${index + 1}',
      color: json['color'] as String? ?? 'Default',
    );
  }
}

/// Response of `GET /match/{id}/status`, also built from `lobby` websocket messages.
class MatchStatus {
  final String id;

  /// Match name set by its creator (null from servers that don't send one).
  final String? name;

  /// Private matches aren't listed; they can only be joined with the code.
  final bool isPrivate;
  final MatchState state;
  final int connectedPlayers;
  final int spectators;
  final int maxPlayers;
  final DateTime? createdAt;
  final bool canJoinAsPlayer;
  final List<MatchPlayer> players;

  const MatchStatus({
    required this.id,
    this.name,
    this.isPrivate = false,
    required this.state,
    required this.connectedPlayers,
    required this.spectators,
    required this.maxPlayers,
    required this.createdAt,
    required this.canJoinAsPlayer,
    required this.players,
  });

  static List<MatchPlayer> _parsePlayers(dynamic value) {
    if (value is! List) return const [];
    return value
        .whereType<Map<String, dynamic>>()
        .map(MatchPlayer.fromJson)
        .toList();
  }

  factory MatchStatus.fromJson(Map<String, dynamic> json) {
    return MatchStatus(
      id: json['id'] as String,
      name: json['name'] as String?,
      isPrivate: json['isPrivate'] as bool? ?? false,
      state: _parseMatchState(json['state']),
      connectedPlayers: (json['connectedPlayers'] as num?)?.toInt() ?? 0,
      spectators: (json['spectators'] as num?)?.toInt() ?? 0,
      maxPlayers: (json['maxPlayers'] as num?)?.toInt() ?? 0,
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? ''),
      canJoinAsPlayer: json['canJoinAsPlayer'] as bool? ?? false,
      players: _parsePlayers(json['players']),
    );
  }

  /// Builds a status from a `lobby` message pushed over the websocket.
  /// [previous] supplies fields the lobby message doesn't include.
  factory MatchStatus.fromLobby(
    Map<String, dynamic> json, {
    MatchStatus? previous,
  }) {
    final state = _parseMatchState(json['state']);
    final connected = (json['connectedPlayers'] as num?)?.toInt() ?? 0;
    final max = (json['maxPlayers'] as num?)?.toInt() ?? 0;
    return MatchStatus(
      id: json['matchId'] as String,
      name: json['name'] as String? ?? previous?.name,
      isPrivate: json['isPrivate'] as bool? ?? previous?.isPrivate ?? false,
      state: state,
      connectedPlayers: connected,
      spectators: (json['spectators'] as num?)?.toInt() ?? 0,
      maxPlayers: max,
      createdAt: previous?.createdAt,
      canJoinAsPlayer: state == MatchState.waitingForPlayers && connected < max,
      players: _parsePlayers(json['players']),
    );
  }
}

/// The `joinedMatch` message the server sends right after a websocket connects.
class JoinedMatch {
  final String matchId;

  /// Player slot index, or null if the server had no free slot.
  final int? playerIndex;
  final bool spectate;

  const JoinedMatch({
    required this.matchId,
    required this.playerIndex,
    required this.spectate,
  });

  factory JoinedMatch.fromJson(Map<String, dynamic> json) {
    return JoinedMatch(
      matchId: json['matchId'] as String,
      playerIndex: (json['player'] as num?)?.toInt(),
      spectate: json['spectate'] as bool? ?? false,
    );
  }
}

class ServerException implements Exception {
  final String message;
  final int? statusCode;

  const ServerException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

/// Returns the access token to send to the server, or null if signed out.
typedef AccessTokenProvider = Future<String?> Function();

/// Gets the signed-in user's Cognito access token from Amplify.
Future<String?> cognitoAccessToken() async {
  if (!Amplify.isConfigured) return null;
  try {
    final session = await Amplify.Auth.fetchAuthSession() as CognitoAuthSession;
    if (!session.isSignedIn) return null;
    return session.userPoolTokensResult.value.accessToken.raw;
  } on Exception {
    return null;
  }
}

/// Thin client for the PocketChameleon ASP.NET server (`MatchmakingController`).
///
/// Every request is authenticated with a Cognito access token: sent as
/// `Authorization: Bearer <token>` over HTTP and as `?access_token=<token>`
/// on the websocket URL.
///
/// Websocket messages:
///   server -> client  {"type":"joinedMatch","matchId","player","spectate"}
///   server -> client  {"type":"lobby","matchId","state","connectedPlayers",
///                      "spectators","maxPlayers","players":[{"index","name"}]}
///   client -> server  {"type":"setName","name"}
///   client -> server  {"type":"getLobby"}
///
/// Endpoints:
///   OPTIONS /match               -> list of match ids
///   POST    /match               -> create match, returns id
///   GET     /match               -> long-poll matchmaking queue
///   GET     /match/{id}/status   -> match status
///   GET     /match/{id}          -> websocket (?spectate=true|false)
class MatchServerClient {
  final Uri baseUri;
  final http.Client _http;
  final AccessTokenProvider _accessToken;

  static const Duration _requestTimeout = Duration(seconds: 10);

  MatchServerClient({
    Uri? baseUri,
    http.Client? httpClient,
    AccessTokenProvider? accessTokenProvider,
  }) : baseUri = baseUri ?? defaultBaseUri(),
       _http = httpClient ?? http.Client(),
       _accessToken = accessTokenProvider ?? cognitoAccessToken;

  Future<String> _requireToken() async {
    final token = await _accessToken();
    if (token == null || token.isEmpty) {
      throw const ServerException(
        'You need to be signed in to use online play.',
        statusCode: 401,
      );
    }
    return token;
  }

  Future<Map<String, String>> _authHeaders() async => {
    'Authorization': 'Bearer ${await _requireToken()}',
  };

  /// Uses `SERVER_URL` from assets/.env (or --dart-define), otherwise the
  /// default dev server port from launchSettings.json. The Android emulator
  /// reaches the host machine via 10.0.2.2 rather than localhost.
  static Uri defaultBaseUri() {
    String? configured;
    try {
      configured = dotenv.env['SERVER_URL'];
    } catch (_) {
      // dotenv not loaded (e.g. in tests).
    }
    configured ??= const String.fromEnvironment('SERVER_URL');
    if (configured.isNotEmpty) {
      return Uri.parse(configured);
    }

    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    return Uri.parse(
      isAndroid ? 'http://10.0.2.2:5177' : 'http://localhost:5177',
    );
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    final basePath = baseUri.path.endsWith('/')
        ? baseUri.path.substring(0, baseUri.path.length - 1)
        : baseUri.path;
    return baseUri.replace(path: '$basePath$path', queryParameters: query);
  }

  dynamic _decode(http.Response response) {
    if (response.body.isEmpty) return null;
    return jsonDecode(response.body);
  }

  Never _fail(String action, http.Response response) {
    if (response.statusCode == 401) {
      throw ServerException(
        '$action failed: your sign-in was rejected by the server. Try signing in again.',
        statusCode: 401,
      );
    }
    final body = response.body.trim();
    throw ServerException(
      '$action failed (${response.statusCode})${body.isEmpty ? '' : ': $body'}',
      statusCode: response.statusCode,
    );
  }

  Future<T> _guard<T>(String action, Future<T> Function() request) async {
    try {
      return await request();
    } on ServerException {
      rethrow;
    } on TimeoutException {
      throw ServerException(
        '$action timed out. Is the server running at $baseUri?',
      );
    } on http.ClientException catch (e) {
      throw ServerException(
        'Could not reach the server at $baseUri (${e.message}).',
      );
    } on FormatException catch (e) {
      // Report unexpected replies instead of leaving callers' spinners running.
      throw ServerException('$action failed: unexpected reply (${e.message}).');
    } on TypeError {
      throw ServerException(
        '$action failed: unexpected reply from the server.',
      );
    }
  }

  /// `OPTIONS /match`
  Future<List<String>> listMatchIds() {
    return _guard('Listing matches', () async {
      final request = http.Request('OPTIONS', _uri('/match'))
        ..headers.addAll(await _authHeaders());
      final streamed = await _http.send(request).timeout(_requestTimeout);
      final response = await http.Response.fromStream(streamed);
      if (response.statusCode != 200) _fail('Listing matches', response);
      final decoded = _decode(response);
      return (decoded as List? ?? const []).map((e) => e.toString()).toList();
    });
  }

  /// `POST /match`: creates a match called [name] (the server picks
  /// "Match CODE" if it's empty) and returns its code. A [isPrivate] match is
  /// left out of the match list and can only be joined with its code.
  Future<String> createMatch({String? name, bool isPrivate = false}) {
    return _guard('Creating match', () async {
      var uri = _uri('/match');
      final trimmed = name?.trim() ?? '';
      uri = uri.replace(
        queryParameters: {
          ...uri.queryParameters,
          if (trimmed.isNotEmpty) 'name': trimmed,
          if (isPrivate) 'private': 'true',
        },
      );
      final response = await _http
          .post(uri, headers: await _authHeaders())
          .timeout(_requestTimeout);
      if (response.statusCode != 200) _fail('Creating match', response);
      // The code arrives as a JSON string, but older servers sent bare text.
      final body = response.body.trim();
      String? code;
      try {
        final decoded = jsonDecode(body);
        if (decoded is String) code = decoded;
        if (decoded is Map && decoded['id'] is String) {
          code = decoded['id'] as String;
        }
      } on FormatException {
        code = body;
      }
      if (code == null || code.isEmpty) {
        throw const ServerException('The server did not return a match code.');
      }
      return code;
    });
  }

  /// `GET /match/{id}/status`. Returns null if the match doesn't exist.
  Future<MatchStatus?> getMatchStatus(String matchId) {
    return _guard('Fetching match status', () async {
      final response = await _http
          .get(
            _uri('/match/${Uri.encodeComponent(matchId)}/status'),
            headers: await _authHeaders(),
          )
          .timeout(_requestTimeout);
      if (response.statusCode == 404 || response.statusCode == 400) return null;
      if (response.statusCode != 200) _fail('Fetching match status', response);
      return MatchStatus.fromJson(_decode(response) as Map<String, dynamic>);
    });
  }

  /// Lists every match with its status (matches that vanish in between are skipped).
  Future<List<MatchStatus>> listMatches() async {
    final ids = await listMatchIds();
    final statuses = await Future.wait(ids.map(getMatchStatus));
    return statuses.whereType<MatchStatus>().toList();
  }

  /// `GET /match` — waits in the server's matchmaking queue until another
  /// player is also waiting. Returns the new match id, or null if cancelled.
  ///
  /// Complete [cancel] to leave the queue.
  Future<String?> waitForMatch({Future<void>? cancel}) async {
    final headers = await _authHeaders();
    // Dedicated client so closing it aborts only this long-poll request.
    final client = http.Client();
    var cancelled = false;
    cancel?.then((_) {
      cancelled = true;
      client.close();
    });

    try {
      final response = await client.get(_uri('/match'), headers: headers);
      if (response.statusCode == 204) return null;
      if (response.statusCode != 200) _fail('Matchmaking', response);
      final json = _decode(response) as Map<String, dynamic>;
      return json['id'] as String;
    } on http.ClientException catch (e) {
      if (cancelled) return null;
      throw ServerException(
        'Could not reach the server at $baseUri (${e.message}).',
      );
    } finally {
      client.close();
    }
  }

  Uri matchSocketUri(
    String matchId, {
    bool spectate = false,
    String? accessToken,
  }) {
    final httpUri = _uri('/match/${Uri.encodeComponent(matchId)}', {
      'spectate': spectate.toString(),
      'access_token': ?accessToken,
    });
    return httpUri.replace(scheme: httpUri.scheme == 'https' ? 'wss' : 'ws');
  }

  /// Opens the match websocket and waits for the server's `joinedMatch` message.
  Future<MatchConnection> connect(
    String matchId, {
    bool spectate = false,
  }) async {
    final uri = matchSocketUri(
      matchId,
      spectate: spectate,
      accessToken: await _requireToken(),
    );
    final channel = WebSocketChannel.connect(uri);
    try {
      await channel.ready.timeout(_requestTimeout);
    } catch (e) {
      channel.sink.close();
      throw ServerException(
        'Could not open a connection to match $matchId ($e).',
      );
    }

    final connection = MatchConnection._(channel);
    try {
      await connection.joined.timeout(_requestTimeout);
    } catch (e) {
      await connection.close();
      if (e is ServerException) rethrow;
      throw ServerException(
        'The server did not confirm joining match $matchId.',
      );
    }
    return connection;
  }

  void dispose() => _http.close();
}

/// A live websocket connection to one match.
class MatchConnection {
  final WebSocketChannel _channel;
  final _messages = StreamController<Map<String, dynamic>>.broadcast();
  final _joined = Completer<JoinedMatch>();
  final _done = Completer<void>();

  MatchConnection._(this._channel) {
    _channel.stream.listen(
      (data) {
        final text = data is String ? data : utf8.decode(data as List<int>);
        Map<String, dynamic> message;
        try {
          message = jsonDecode(text) as Map<String, dynamic>;
        } catch (_) {
          return;
        }
        if (message['type'] == 'joinedMatch' && !_joined.isCompleted) {
          _joined.complete(JoinedMatch.fromJson(message));
        }
        _messages.add(message);
      },
      onError: (Object error) {
        if (!_joined.isCompleted) {
          _joined.completeError(ServerException('Connection error: $error'));
        }
        _messages.addError(error);
      },
      onDone: () {
        if (!_joined.isCompleted) {
          final reason = _channel.closeReason;
          _joined.completeError(
            ServerException(
              reason == null || reason.isEmpty
                  ? 'The server closed the connection.'
                  : 'The server rejected the connection: $reason',
            ),
          );
        }
        _messages.close();
        if (!_done.isCompleted) _done.complete();
      },
    );
  }

  Future<JoinedMatch> get joined => _joined.future;

  /// Every JSON message from the server (including `joinedMatch`).
  Stream<Map<String, dynamic>> get messages => _messages.stream;

  /// Completes when the socket closes (from either side).
  Future<void> get done => _done.future;

  bool get isClosed => _done.isCompleted;

  /// Sends a JSON text message (server limit: 64 KB).
  void send(Map<String, dynamic> message) {
    _channel.sink.add(jsonEncode(message));
  }

  Future<void> close() async {
    await _channel.sink.close(1000, 'client-left');
  }
}
