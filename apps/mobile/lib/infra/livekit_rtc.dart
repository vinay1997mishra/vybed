import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:livekit_client/livekit_client.dart';

import '../ui/tinni_style.dart';
import 'backend_http.dart';
import 'realtime.dart';

/// LiveKit RTC adapter — the only voice engine in the app.
/// It implements [RtcAdapter], so Party Rooms,
/// Game Rooms and Direct Calls all use it through `voice_factory.dart`.
/// [join] leaves any previous session first, and [leave] fully
/// disconnects and disposes the room.
///
/// Voice goes through the self-hosted LiveKit server (never LiveKit
/// Cloud). Tokens come from the VybeD Worker (`POST /livekit/token`),
/// minted with seat-based privileges: a seatless party listener can
/// only join and subscribe, a direct call is audio-only, seated
/// members and the room owner get full publish rights. Video runs
/// over LiveKit too: [setCameraPublished] publishes the local camera
/// track, and [localVideoTrack] / [remoteVideoTracks] feed the
/// live-room video stage.
class LiveKitRtcAdapter implements RtcAdapter {
  LiveKitRtcAdapter({
    required this.apiBase,
    this.channelType = 'party',
    this.deviceKey = '',
    HttpClient? httpClient,
  }) : _httpClient = httpClient ?? HttpClient();

  final Uri apiBase;
  final String channelType;
  // The device key the server's device-ban check needs: the token
  // fetch sends x-device-id.
  final String deviceKey;
  final HttpClient _httpClient;

  Room? _room;
  String _roomName = '';
  String _userAccount = '';
  String _authToken = '';
  String _lastRoomId = '';
  String _lastToken = '';
  bool _publishing = false;
  bool _publishingCamera = false;
  bool _speakerphoneOn = true;
  bool _disposed = false;
  RtcConnectionState _state = RtcConnectionState.idle;
  Timer? _renewTimer;

  final ValueNotifier<Map<String, double>> _speakingLevels =
      ValueNotifier<Map<String, double>>(const <String, double>{});
  final ValueNotifier<int> _mediaRevision = ValueNotifier<int>(0);
  final StreamController<LiveKitGiftEvent> _giftEvents =
      StreamController<LiveKitGiftEvent>.broadcast();
  EventsListener<RoomEvent>? _roomEvents;

  static bool _liveKitInitialized = false;

  @override
  RtcConnectionState get state => _state;

  @override
  bool get publishingMic => _publishing;

  @override
  ValueListenable<Map<String, double>> get speakingLevelsListenable =>
      _speakingLevels;

  ValueListenable<int> get mediaRevisionListenable => _mediaRevision;
  bool get speakerphoneOn => _speakerphoneOn;
  String get roomName => _roomName;

  /// Live gift events received over the data channel (topic 'gift').
  Stream<LiveKitGiftEvent> get giftEvents => _giftEvents.stream;

  /// Local camera track, when the camera is published.
  VideoTrack? get localVideoTrack {
    final room = _room;
    final local = room?.localParticipant;
    if (local == null) return null;
    for (final publication in local.trackPublications.values) {
      if (publication.kind != TrackType.VIDEO) continue;
      if (publication.isScreenShare) continue;
      final track = publication.track;
      if (track is LocalVideoTrack && !publication.muted) return track;
    }
    return null;
  }

  /// Remote camera tracks keyed by participant identity (user id).
  Map<String, VideoTrack> get remoteVideoTracks {
    final room = _room;
    if (room == null) return const <String, VideoTrack>{};
    final result = <String, VideoTrack>{};
    for (final participant in room.remoteParticipants.values) {
      final identity = participant.identity.trim();
      if (identity.isEmpty) continue;
      for (final publication in participant.trackPublications.values) {
        if (publication.kind != TrackType.VIDEO) continue;
        if (publication.isScreenShare) continue;
        final track = publication.track;
        if (track is RemoteVideoTrack && !publication.muted) {
          result[identity] = track;
        }
      }
    }
    return result;
  }

  bool get publishingCamera => _publishingCamera;

  @override
  Future<void> join(
    String roomId,
    String userId, {
    String? authToken,
  }) async {
    if (roomId.trim().isEmpty || userId.trim().isEmpty) {
      _state = RtcConnectionState.failed;
      throw StateError('roomId and userId are required');
    }
    if (authToken == null || authToken.trim().isEmpty) {
      _state = RtcConnectionState.failed;
      throw StateError('VybeD session is required for voice');
    }
    await leave();
    _state = RtcConnectionState.joining;
    _authToken = authToken;
    _userAccount = userId.trim();
    _lastRoomId = roomId;

    try {
      final credentials = await _fetchCredentials(roomId: roomId);
      final url = credentials['url']?.toString() ??
          credentials['server_url']?.toString() ??
          '';
      final token = credentials['token']?.toString() ?? '';
      final roomName = credentials['room']?.toString() ?? roomId;
      if (url.isEmpty || token.isEmpty) {
        throw StateError('LiveKit voice credentials are incomplete');
      }
      _roomName = roomName;

      if (!_liveKitInitialized) {
        // Must run before any WebRTC use (field trials for WARP and
        // zero-playout-delay only apply when set before init).
        await LiveKitClient.initialize();
        _liveKitInitialized = true;
      }

      final room = Room();
      _room = room;
      room.addListener(_onRoomChanged);
      _roomEvents = room.createListener();
      _roomEvents!.on<DataReceivedEvent>((event) {
        if (event.topic != 'gift') return;
        try {
          final decoded = jsonDecode(utf8.decode(event.data));
          if (decoded is! Map) return;
          final packet =
              decoded.map((key, value) => MapEntry(key.toString(), value));
          if (packet['type'] != 'gift') return;
          final sender = event.participantIdentity.trim().isNotEmpty
              ? event.participantIdentity
              : (event.participant?.identity ?? '');
          _giftEvents.add(
            LiveKitGiftEvent(packet: packet, senderIdentity: sender),
          );
        } catch (_) {
          // A malformed data packet never breaks voice.
        }
      });
      await room.connect(
        url,
        token,
        roomOptions: const RoomOptions(
          adaptiveStream: true,
          dynacast: true,
        ),
      );
      _state = RtcConnectionState.joined;
      _lastToken = token;
      // The mic stays off until the user unmutes.
      await room.setSpeakerOn(true);
      _speakerphoneOn = true;
      _scheduleRenewal(credentials['expires_at']);
      _notifyMediaChanged();
    } catch (_) {
      _state = RtcConnectionState.failed;
      await _destroyRoom();
      rethrow;
    }
  }

  void _onRoomChanged() {
    final room = _room;
    if (room == null) return;
    // Active speakers drive the speaking highlight. LiveKit reports
    // speakers, not a per-speaker level, so an active speaker reads
    // as 0.6.
    final next = <String, double>{};
    for (final speaker in room.activeSpeakers) {
      final identity = speaker.identity.trim();
      if (identity.isEmpty || identity == _userAccount) continue;
      next[identity] = 0.6;
    }
    final current = _speakingLevels.value;
    if (current.length != next.length ||
        current.keys.any((key) => next[key] != current[key])) {
      _speakingLevels.value = Map<String, double>.unmodifiable(next);
    }
    _notifyMediaChanged();
  }

  void _scheduleRenewal(dynamic expiresAt) {
    _renewTimer?.cancel();
    final expiry = int.tryParse(expiresAt?.toString() ?? '') ??
        (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
    final delaySeconds = (expiry -
            (DateTime.now().millisecondsSinceEpoch ~/ 1000) -
            90)
        .clamp(30, 3500)
        .toInt();
    _renewTimer = Timer(Duration(seconds: delaySeconds), () {
      unawaited(refreshToken());
    });
  }

  /// Re-mint the voice token now (seat changes): the server mints
  /// listener-tier tokens for seatless members and full tokens for
  /// seated members and the owner, so the token must follow the seat.
  /// A re-minted token only takes effect on the next join — the
  /// LiveKit server refreshes tokens for a live session itself — so
  /// this keeps a fresh token ready for a reconnect and re-schedules
  /// the renewal. A failed re-mint keeps the old token.
  @override
  Future<void> refreshToken() async {
    if (_state != RtcConnectionState.joined || _authToken.isEmpty) return;
    try {
      final credentials = await _fetchCredentials(roomId: _lastRoomId);
      final token = credentials['token']?.toString() ?? '';
      if (token.isEmpty) return;
      _lastToken = token;
      _scheduleRenewal(credentials['expires_at']);
    } catch (error) {
      debugPrint('VybeD LiveKit token renewal failed: $error');
    }
  }

  String get lastToken => _lastToken;

  Future<Map<String, dynamic>> _fetchCredentials({
    required String roomId,
  }) async {
    _lastRoomId = roomId;
    final request = await openBackendRequest(
      _httpClient,
      'POST',
      apiBase.replace(path: '/livekit/token'),
    );
    request.headers.contentType = ContentType.json;
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_authToken');
    final device = deviceKey.trim();
    if (device.isNotEmpty) request.headers.set('x-device-id', device);
    request.write(jsonEncode(<String, dynamic>{
      'room_id': roomId,
      'room_type': channelType,
    }));
    final response = await closeBackendRequest(request);
    final raw = await readBackendResponse(response);
    final decoded = raw.trim().isEmpty ? <String, dynamic>{} : jsonDecode(raw);
    final data = decoded is Map
        ? decoded.map((key, value) => MapEntry(key.toString(), value))
        : <String, dynamic>{};
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(
        cleanErrorMessage(
          data['error']?.toString(),
          fallback: 'Unable to connect voice',
        ),
      );
    }
    return data;
  }

  @override
  Future<void> setMicPublished(bool enabled) async {
    final room = _room;
    if (_state != RtcConnectionState.joined || room == null) {
      throw StateError('LiveKit voice channel is not joined');
    }
    final local = room.localParticipant;
    if (local == null) {
      throw StateError('LiveKit voice channel is not joined');
    }
    try {
      await local.setMicrophoneEnabled(enabled);
    } catch (error) {
      // A listener-tier token has no publish grant: publishing then
      // fails here instead of silently pretending the mic is live.
      throw StateError('LiveKit microphone publish failed: $error');
    }
    _publishing = enabled;
  }

  @override
  Future<void> setRemoteAudioEnabled(bool enabled) async {
    final room = _room;
    if (room == null) return;
    for (final participant in room.remoteParticipants.values) {
      for (final publication in participant.trackPublications.values) {
        if (publication.kind != TrackType.AUDIO) continue;
        try {
          if (enabled) {
            await publication.subscribe();
          } else {
            await publication.unsubscribe();
          }
        } catch (_) {
          // One track failing must not block the rest.
        }
      }
    }
  }

  @override
  Future<void> setSpeakerphoneOn(bool enabled) async {
    await _room?.setSpeakerOn(enabled);
    _speakerphoneOn = enabled;
  }

  @override
  Future<void> setCameraPublished(bool enabled) async {
    final room = _room;
    if (_state != RtcConnectionState.joined || room == null) {
      throw StateError('LiveKit voice channel is not joined');
    }
    final local = room.localParticipant;
    if (local == null) {
      throw StateError('LiveKit voice channel is not joined');
    }
    try {
      await local.setCameraEnabled(enabled);
    } catch (error) {
      throw StateError('LiveKit camera publish failed: $error');
    }
    _publishingCamera = enabled;
    _notifyMediaChanged();
  }

  @override
  Future<void> publishGiftEvent(Map<String, dynamic> event) async {
    final room = _room;
    if (_state != RtcConnectionState.joined || room == null) {
      throw StateError('LiveKit gift data stream is unavailable');
    }
    final local = room.localParticipant;
    if (local == null) {
      throw StateError('LiveKit gift data stream is unavailable');
    }
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(event)));
    if (bytes.length > 1024) {
      throw StateError('Gift event exceeds data-stream packet limit');
    }
    // The room also receives gift events on this topic (see the
    // DataReceivedEvent listener in join); the gift-events poll stays
    // the recovery path if a packet is lost.
    await local.publishData(bytes, topic: 'gift', reliable: true);
  }

  void _notifyMediaChanged() {
    _mediaRevision.value = _mediaRevision.value + 1;
  }

  @override
  Future<void> leave() async {
    _renewTimer?.cancel();
    _renewTimer = null;
    _publishing = false;
    _publishingCamera = false;
    _roomName = '';
    _lastToken = '';
    await _destroyRoom();
    _state = RtcConnectionState.idle;
    if (_speakingLevels.value.isNotEmpty) {
      _speakingLevels.value = const <String, double>{};
    }
    _notifyMediaChanged();
  }

  Future<void> _destroyRoom() async {
    final room = _room;
    _room = null;
    if (room == null) return;
    try {
      room.removeListener(_onRoomChanged);
    } catch (_) {}
    try {
      _roomEvents?.dispose();
    } catch (_) {}
    _roomEvents = null;
    try {
      await room.disconnect();
    } catch (_) {}
    try {
      await room.dispose();
    } catch (error) {
      debugPrint('VybeD LiveKit room cleanup failed: $error');
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _renewTimer?.cancel();
    unawaited(_destroyRoom());
    _speakingLevels.dispose();
    _mediaRevision.dispose();
    unawaited(_giftEvents.close());
    _httpClient.close(force: true);
  }
}

/// A live gift event received over the LiveKit data channel, with the
/// same packet shape the sender published (and the Worker gift feed
/// carries).
class LiveKitGiftEvent {
  const LiveKitGiftEvent({required this.packet, required this.senderIdentity});

  final Map<String, dynamic> packet;
  final String senderIdentity;
}
