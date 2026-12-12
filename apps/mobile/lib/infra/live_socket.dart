// Live socket — Cloudflare Durable Objects WebSocket (Mr. Wrong, 2026-12-05).
//
// Room messages, DM, games, DP, name, entry effect, frame, chat bubble,
// seats, room DP/name, gifts, game bets, wallet, diamonds — jo jo live ho
// sakta hai, sab live. The server (Worker) broadcasts an event to the
// channel right after the matching HTTP write succeeds; this socket
// delivers it instantly, with the 3s poll kept as a fallback (poll
// results merge by message id, so a live event arriving twice is
// harmless).
//
// Channels: room:<roomId>, user:<userId>, game:<gameKey>.
// URL: the Worker origin with wss:// and ?token=<session JWT>.
// Several channels can be live at once (a room + a DM + a game), and
// several screens can listen to the same channel (room + conversation
// both watch the user channel for wallet updates), so each channel keeps
// its own socket and a set of handlers.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:vybed/infra/backend_api.dart';

typedef LiveEventHandler = void Function(Map<String, dynamic> event);

class _ChannelConn {
  WebSocket? socket;
  Timer? reconnectTimer;
  Timer? pingTimer;
  final Set<LiveEventHandler> handlers = {};
  bool wantConnected = false;
  int backoffMs = 1000;
}

class LiveSocket {
  LiveSocket._();

  static final LiveSocket instance = LiveSocket._();

  final Map<String, _ChannelConn> _channels = {};

  bool isConnected(String channel) => _channels[channel]?.socket != null;

  /// Listen to a channel. Adds the handler; the socket is shared when
  /// another screen already listens to the same channel.
  Future<void> connect(String channel, LiveEventHandler onEvent) async {
    final conn = _channels.putIfAbsent(channel, _ChannelConn.new);
    conn.handlers.add(onEvent);
    conn.wantConnected = true;
    if (conn.socket != null) return;
    await _open(channel);
  }

  Future<void> _open(String channel) async {
    final conn = _channels[channel];
    if (conn == null) return;
    final token = BackendApi.sessionToken;
    if (token == null || token.isEmpty) return;
    final origin = BackendApi.origin;
    if (origin.isEmpty) return;
    // https://worker.dev -> wss://worker.dev/ws/<channel-path>?token=...
    final wsOrigin = origin.startsWith('https://')
        ? origin.replaceFirst('https://', 'wss://')
        : origin.replaceFirst('http://', 'ws://');
    final path = channel.startsWith('room:')
        ? 'rooms/${Uri.encodeComponent(channel.substring(5))}'
        : channel.startsWith('user:')
            ? 'users/${Uri.encodeComponent(channel.substring(5))}'
            : 'games/${Uri.encodeComponent(channel.substring(5))}';
    final url = '$wsOrigin/ws/$path?app=${BackendApi.appId}'
        '&token=${Uri.encodeQueryComponent(token)}';
    try {
      final socket = await WebSocket.connect(url);
      conn.socket = socket;
      conn.backoffMs = 1000;
      socket.listen(
        (data) {
          if (data is! String) return;
          try {
            final decoded = jsonDecode(data);
            if (decoded is Map<String, dynamic>) {
              for (final handler in conn.handlers.toList()) {
                handler(decoded);
              }
            }
          } catch (_) {
            // A non-JSON frame (e.g. pong) is not an event.
          }
        },
        onError: (_) => _scheduleReconnect(channel),
        onDone: () => _scheduleReconnect(channel),
        cancelOnError: true,
      );
      conn.pingTimer?.cancel();
      conn.pingTimer = Timer.periodic(const Duration(seconds: 25), (_) {
        try {
          conn.socket?.add(jsonEncode({'type': 'ping'}));
        } catch (_) {}
      });
    } catch (_) {
      _scheduleReconnect(channel);
    }
  }

  void _scheduleReconnect(String channel) {
    final conn = _channels[channel];
    if (conn == null) return;
    conn.socket = null;
    conn.pingTimer?.cancel();
    if (!conn.wantConnected) return;
    conn.reconnectTimer?.cancel();
    final delay = Duration(milliseconds: conn.backoffMs);
    conn.backoffMs = (conn.backoffMs * 2).clamp(1000, 30000);
    conn.reconnectTimer = Timer(delay, () {
      if (conn.wantConnected) unawaited(_open(channel));
    });
  }

  /// Stop listening to a channel with this handler. The socket closes
  /// only when the last handler leaves. Pass no handler to drop the
  /// whole channel.
  Future<void> disconnect(String channel,
      [LiveEventHandler? onEvent]) async {
    final conn = _channels[channel];
    if (conn == null) return;
    if (onEvent != null) conn.handlers.remove(onEvent);
    if (onEvent == null || conn.handlers.isEmpty) {
      _channels.remove(channel);
      conn.wantConnected = false;
      conn.reconnectTimer?.cancel();
      conn.pingTimer?.cancel();
      try {
        await conn.socket?.close();
      } catch (_) {}
      conn.socket = null;
    }
  }

  /// Drop every channel. Used on sign-out.
  Future<void> disconnectAll() async {
    for (final channel in _channels.keys.toList()) {
      await disconnect(channel);
    }
  }
}
