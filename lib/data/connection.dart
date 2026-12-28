enum AuthMethod { privateKey, password }

/// Colour labels help tell environments apart (for example red = production).
enum ServerLabel { none, red, amber, green, blue, violet }

class ServerConnection {
  const ServerConnection({
    required this.id,
    required this.name,
    required this.host,
    required this.username,
    this.port = 22,
    this.authMethod = AuthMethod.privateKey,
    this.keyPath = '',
    this.vscodeAlias = '',
    this.group = '',
    this.label = ServerLabel.none,
    this.favorite = false,
    this.jumpId = '',
    this.lastUsed = 0,
  });

  final String id, name, host, username;
  final int port;
  final AuthMethod authMethod;
  final String keyPath, vscodeAlias, group;
  final ServerLabel label;
  final bool favorite;

  /// Id of another saved server to connect through, or empty.
  final String jumpId;

  /// Milliseconds since epoch of the last successful connection.
  final int lastUsed;

  String get address => '$username@$host${port == 22 ? '' : ':$port'}';

  ServerConnection copyWith({
    String? id,
    String? name,
    bool? favorite,
    int? lastUsed,
  }) => ServerConnection(
    id: id ?? this.id,
    name: name ?? this.name,
    host: host,
    username: username,
    port: port,
    authMethod: authMethod,
    keyPath: keyPath,
    vscodeAlias: vscodeAlias,
    group: group,
    label: label,
    favorite: favorite ?? this.favorite,
    jumpId: jumpId,
    lastUsed: lastUsed ?? this.lastUsed,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'host': host,
    'username': username,
    'port': port,
    'auth_method': authMethod.name,
    'key_path': keyPath,
    'vscode_alias': vscodeAlias,
    'grp': group,
    'label': label.name,
    'favorite': favorite ? 1 : 0,
    'jump_id': jumpId,
    'last_used': lastUsed,
  };

  factory ServerConnection.fromMap(Map<String, Object?> map) =>
      ServerConnection(
        id: map['id'] as String,
        name: map['name'] as String,
        host: map['host'] as String,
        username: map['username'] as String,
        port: map['port'] as int,
        authMethod: AuthMethod.values.byName(map['auth_method'] as String),
        keyPath: map['key_path'] as String,
        vscodeAlias: map['vscode_alias'] as String,
        group: map['grp'] as String? ?? '',
        label: ServerLabel.values.asNameMap()[map['label']] ?? ServerLabel.none,
        favorite: map['favorite'] == 1,
        jumpId: map['jump_id'] as String? ?? '',
        lastUsed: map['last_used'] as int? ?? 0,
      );
}

/// A saved shell command. [connectionId] is empty when it applies everywhere.
class Snippet {
  const Snippet({
    required this.id,
    required this.title,
    required this.command,
    this.connectionId = '',
  });
  final String id, title, command, connectionId;
}

/// Makes [remoteHost]:[remotePort], as seen by the server, reachable on
/// 127.0.0.1:[localPort].
class TunnelConfig {
  const TunnelConfig({
    required this.id,
    required this.connectionId,
    required this.name,
    required this.localPort,
    required this.remoteHost,
    required this.remotePort,
    this.autoStart = false,
  });
  final String id, connectionId, name, remoteHost;
  final int localPort, remotePort;
  final bool autoStart;
}

String newId() => DateTime.now().microsecondsSinceEpoch.toString();

String? validateHost(String? value) {
  final host = value?.trim() ?? '';
  if (host.isEmpty) return 'Enter a hostname or IP address';
  if (host.startsWith('-') || RegExp(r'[\s/\\\x00]').hasMatch(host)) {
    return 'Use a hostname or IP address, without a URL or username';
  }
  return null;
}

String? validatePort(String? value) {
  final port = int.tryParse(value ?? '');
  return port == null || port < 1 || port > 65535
      ? 'Use a port from 1 to 65535'
      : null;
}

String? validateFileName(String? value) {
  if (value == null ||
      value.trim().isEmpty ||
      value == '.' ||
      value == '..' ||
      value.contains('/') ||
      value.contains('\u0000')) {
    return 'Enter a name without /';
  }
  return null;
}
