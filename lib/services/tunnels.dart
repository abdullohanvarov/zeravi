import 'dart:async';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';

import '../data/connection.dart';
import 'remote_session.dart';

/// Local port forwards for one session. Listeners bind to loopback only.
class TunnelManager extends ChangeNotifier {
  final _servers = <String, ServerSocket>{};
  final _errors = <String, String>{};
  final _sockets = <String, Set<Socket>>{};
  bool _disposed = false;

  bool isActive(String id) => _servers.containsKey(id);
  String? error(String id) => _errors[id];
  int connections(String id) => _sockets[id]?.length ?? 0;
  int get activeCount => _servers.length;

  Future<void> start(TunnelConfig config, RemoteSession remote) async {
    if (isActive(config.id)) return;
    _errors.remove(config.id);
    try {
      final server = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        config.localPort,
      );
      if (_disposed) {
        await server.close();
        return;
      }
      _servers[config.id] = server;
      _sockets[config.id] = {};
      server.listen((socket) => _forward(config, remote, socket));
    } on SocketException catch (error) {
      _errors[config.id] = _portTaken(error)
          ? 'Local port ${config.localPort} is already in use.'
          : error.osError?.errorCode == 13
          ? 'Local ports below 1024 need administrator rights. Choose a higher one.'
          : error.message;
    }
    _notify();
  }

  // Dart words this differently when this same process holds the port.
  static bool _portTaken(SocketException error) =>
      error.osError?.errorCode == 98 || '$error'.contains('shared flag');

  Future<void> _forward(
    TunnelConfig config,
    RemoteSession remote,
    Socket socket,
  ) async {
    _sockets[config.id]?.add(socket);
    _notify();
    SSHForwardChannel? channel;
    try {
      channel = await remote.client
          .forwardLocal(config.remoteHost, config.remotePort)
          .timeout(const Duration(seconds: 15));
      _errors.remove(config.id);
      await Future.wait([
        channel.sink.addStream(socket).then((_) => channel!.sink.close()),
        socket
            .addStream(channel.stream.cast<List<int>>())
            .then((_) => socket.close()),
      ]);
    } catch (error) {
      if (channel == null && isActive(config.id)) {
        _errors[config.id] =
            'The server could not reach ${config.remoteHost}:${config.remotePort}.';
      }
    } finally {
      channel?.destroy();
      socket.destroy();
      _sockets[config.id]?.remove(socket);
      _notify();
    }
  }

  Future<void> stop(String id) async {
    final server = _servers.remove(id);
    final sockets = _sockets.remove(id);
    _errors.remove(id);
    for (final socket in [...?sockets]) {
      socket.destroy();
    }
    await server?.close();
    _notify();
  }

  Future<void> stopAll() async {
    for (final id in _servers.keys.toList()) {
      await stop(id);
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    stopAll();
    super.dispose();
  }
}
