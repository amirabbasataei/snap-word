import 'dart:async';
import 'dart:convert';

import 'package:logger/logger.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class WebSocketEvent {
  final String type;
  final Map<String, dynamic> data;

  const WebSocketEvent(this.type, this.data);
}

class WebSocketService {
  WebSocketService({WebSocketChannel Function(Uri uri)? channelFactory})
    : _factory = channelFactory ?? WebSocketChannel.connect;

  final Logger _log = Logger();
  final WebSocketChannel Function(Uri uri) _factory;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  final _controller = StreamController<WebSocketEvent>.broadcast();
  final _openedController = StreamController<void>.broadcast();
  final _closedController = StreamController<void>.broadcast();
  bool _disposed = false;

  Stream<WebSocketEvent> get events => _controller.stream;

  /// Fires once the handshake of the current connection succeeded.
  Stream<void> get opened => _openedController.stream;

  /// Fires when the current connection ended or never opened. Not fired by
  /// [disconnect]: only an unrequested loss is news.
  Stream<void> get closed => _closedController.stream;

  void connect(String url) {
    disconnect();
    _log.i('WebSocket connecting to $url');
    try {
      final channel = _factory(Uri.parse(url));
      _channel = channel;
      var closedFired = false;
      void fireClosed() {
        if (closedFired || !identical(_channel, channel) || _disposed) return;
        closedFired = true;
        _closedController.add(null);
      }

      channel.ready.then(
        (_) {
          if (identical(_channel, channel) && !_disposed) {
            _openedController.add(null);
          }
        },
        // A failed handshake also ends the stream; that reports the loss.
        onError: (Object e) {
          _log.w('WebSocket handshake failed: $e');
          fireClosed();
        },
      );
      _sub = channel.stream.listen(
        (raw) {
          try {
            final json = jsonDecode(raw as String) as Map<String, dynamic>;
            final type = json['type'] as String? ?? '';
            _controller.add(WebSocketEvent(type, json));
          } catch (e) {
            _log.w('WebSocket parse error: $e');
          }
        },
        onError: (Object e) => _log.e('WebSocket error: $e'),
        onDone: () {
          _log.i('WebSocket connection closed');
          fireClosed();
        },
      );
    } catch (e) {
      _log.e('WebSocket connect failed: $e');
    }
  }

  void send(Map<String, dynamic> message) {
    if (_channel == null) {
      _log.w('WebSocket send called but channel is null');
      return;
    }
    try {
      _channel!.sink.add(jsonEncode(message));
    } catch (e) {
      _log.e('WebSocket send error: $e');
    }
  }

  void disconnect() {
    _sub?.cancel();
    _sub = null;
    _channel?.sink.close();
    _channel = null;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    disconnect();
    _controller.close();
    _openedController.close();
    _closedController.close();
  }
}
