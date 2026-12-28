import 'dart:io';

import 'package:path/path.dart' as p;

import 'connection.dart';

/// Reads concrete `Host` entries from OpenSSH client configuration. Wildcards,
/// `Match` blocks and Zeravi's own managed entries are left out.
List<ServerConnection> parseSshConfig(String text, {String defaultUser = ''}) {
  final result = <ServerConnection>[];
  var names = <String>[];
  var values = <String, String>{};
  void flush() {
    for (final name in names) {
      if (name.contains(RegExp(r'[*?!]')) || name.startsWith('zeravi-')) {
        continue;
      }
      final host = (values['hostname'] ?? name).replaceAll('%h', name);
      if (validateHost(host) != null) continue;
      final key = values['identityfile'] ?? '';
      result.add(
        ServerConnection(
          id: 'ssh-config-$name',
          name: name,
          host: host,
          username: values['user'] ?? defaultUser,
          port: int.tryParse(values['port'] ?? '') ?? 22,
          authMethod: key.isEmpty ? AuthMethod.password : AuthMethod.privateKey,
          keyPath: key,
          vscodeAlias: RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]*$').hasMatch(name)
              ? name
              : '',
        ),
      );
    }
    names = [];
    values = {};
  }

  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final match = RegExp(r'^(\w+)(?:\s*=\s*|\s+)(.+)$').firstMatch(line);
    if (match == null) continue;
    final key = match[1]!.toLowerCase();
    final value = match[2]!.trim();
    if (key == 'host' || key == 'match') {
      flush();
      if (key == 'host') names = value.split(RegExp(r'\s+'));
    } else {
      // OpenSSH uses the first value it finds.
      values.putIfAbsent(key, () => value.replaceAll('"', ''));
    }
  }
  flush();
  return result;
}

Future<List<ServerConnection>> readSshConfig() async {
  final env = Platform.environment;
  final file = File(p.join(env['HOME'] ?? '', '.ssh', 'config'));
  if (!await file.exists()) return [];
  return parseSshConfig(
    await file.readAsString(),
    defaultUser: env['USER'] ?? '',
  );
}
