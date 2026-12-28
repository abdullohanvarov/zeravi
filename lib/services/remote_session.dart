import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

import '../data/app_store.dart';
import '../data/connection.dart';

class HostKeyChanged implements Exception {
  const HostKeyChanged();
  @override
  String toString() =>
      'The server host key changed. Verify the server identity before connecting.';
}

class CommandResult {
  const CommandResult(this.exitCode, this.stdout, this.stderr);
  final int? exitCode;
  final String stdout, stderr;
  bool get ok => exitCode == 0;
}

class CommandFailed implements Exception {
  const CommandFailed(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Quotes [value] as one literal POSIX shell word.
String shellQuote(String value) {
  if (value.contains('\u0000')) throw ArgumentError('Unexpected NUL byte');
  return "'${value.replaceAll("'", "'\"'\"'")}'";
}

typedef TrustHost = Future<bool> Function(String type, String fingerprint);

class RemoteSession {
  RemoteSession._(this.connection, this.client, this.sftp);
  final ServerConnection connection;
  final SSHClient client;
  final SftpClient sftp;

  /// Unlocking a key is deliberately slow, so it runs off the UI thread. This
  /// stays a separate method: the closure must capture nothing but the strings.
  static Future<List<SSHKeyPair>> _unlock(String pem, String secret) =>
      Isolate.run(
        () => SSHKeyPair.fromPem(pem, secret.isEmpty ? null : secret),
      );

  static Future<RemoteSession> connect(
    ServerConnection connection,
    AppStore store,
    String secret,
    TrustHost trustHost, {
    RemoteSession? through,
  }) async {
    List<SSHKeyPair>? keys;
    if (connection.authMethod == AuthMethod.privateKey) {
      final pem = await File(expandHome(connection.keyPath)).readAsString();
      keys = await _unlock(pem, secret);
    }
    // A jump host carries the connection inside its own encrypted channel; the
    // target's host key is still verified separately below.
    final SSHSocket socket = through == null
        ? await SSHSocket.connect(
            connection.host,
            connection.port,
            timeout: const Duration(seconds: 15),
          )
        : await through.client
              .forwardLocal(connection.host, connection.port)
              .timeout(const Duration(seconds: 15));
    // Reading the trust prompt must not count towards the handshake limit.
    Timer? watchdog;
    Object? problem;
    late final SSHClient client;
    client = SSHClient(
      socket,
      username: connection.username,
      identities: keys,
      onPasswordRequest: connection.authMethod == AuthMethod.password
          ? () => secret
          : null,
      keepAliveInterval: const Duration(seconds: 20),
      onVerifyHostKey: (type, bytes) async {
        watchdog?.cancel();
        final fingerprint = utf8.decode(bytes);
        final known = store.trustedKey(connection.host, connection.port);
        if (known != null) {
          if (known != '$type $fingerprint') {
            problem = const HostKeyChanged();
            return false;
          }
          return true;
        }
        if (!await trustHost(type, fingerprint)) {
          problem = const ConnectCancelled();
          return false;
        }
        store.trust(connection.host, connection.port, type, fingerprint);
        return true;
      },
    );
    // Consume transport errors even if authentication or SFTP setup fails first.
    client.done.ignore();
    watchdog = Timer(const Duration(seconds: 20), () {
      problem = TimeoutException('No SSH response');
      client.close();
    });
    try {
      await client.authenticated;
      final sftp = await client.sftp();
      return RemoteSession._(connection, client, sftp);
    } catch (_) {
      client.close();
      if (problem != null) throw problem!;
      rethrow;
    } finally {
      watchdog.cancel();
    }
  }

  bool get isRoot => connection.username == 'root';

  /// Prefix for administrative commands. `-n` never waits for a password.
  String get sudo => isRoot ? '' : 'sudo -n ';

  Future<CommandResult> run(
    String command, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final result = await client.runWithResult(command).timeout(timeout);
    return CommandResult(
      result.exitCode,
      utf8.decode(result.stdout, allowMalformed: true),
      utf8.decode(result.stderr, allowMalformed: true),
    );
  }

  /// Runs [command] and throws a readable error if it fails.
  Future<String> check(
    String command, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final result = await run(command, timeout: timeout);
    if (!result.ok) {
      final detail = result.stderr.trim().isEmpty
          ? result.stdout.trim()
          : result.stderr.trim();
      if (detail.contains('sudo:')) {
        throw const CommandFailed(
          'This needs administrator rights, and sudo on this server asks for a password. Run it in the terminal instead.',
        );
      }
      throw CommandFailed(
        detail.isEmpty
            ? 'The command failed with exit code ${result.exitCode}.'
            : detail,
      );
    }
    return result.stdout;
  }

  /// Permanently removes [paths]. Refuses the root and top-level folders.
  Future<void> deletePaths(List<String> paths) async {
    for (final path in paths) {
      final parts = path.split('/').where((part) => part.isNotEmpty);
      if (!path.startsWith('/') ||
          parts.length < 2 ||
          parts.contains('..') ||
          parts.contains('.')) {
        throw CommandFailed('Refusing to delete a protected folder: $path');
      }
    }
    await check(
      'rm -rf -- ${paths.map(shellQuote).join(' ')}',
      timeout: const Duration(minutes: 5),
    );
  }

  /// Server-side copy or move that never replaces an existing item.
  Future<void> paste(
    List<String> sources,
    String directory, {
    required bool move,
  }) async {
    for (final source in sources) {
      final name = source.split('/').last;
      final target = directory == '/' ? '/$name' : '$directory/$name';
      if (directory == source || directory.startsWith('$source/')) {
        throw CommandFailed('Cannot place $name inside itself.');
      }
      final test =
          '[ ! -e ${shellQuote(target)} ] && [ ! -L ${shellQuote(target)} ]';
      if (!(await run(test)).ok) {
        throw CommandFailed('$name already exists in $directory.');
      }
      await check(
        '${move ? 'mv -n' : 'cp -a'} -- ${shellQuote(source)} ${shellQuote(target)}',
        timeout: const Duration(minutes: 10),
      );
    }
  }

  /// Renames [source], refusing to replace an existing [target].
  Future<void> rename(String source, String target) async {
    try {
      await sftp.stat(target, followLink: false);
    } on SftpStatusError catch (error) {
      if (error.code != SftpStatusCode.noSuchFile) rethrow;
      return sftp.rename(source, target);
    }
    throw const CommandFailed('That name already exists.');
  }

  Future<void> createFile(String path) async {
    final file = await sftp.open(
      path,
      mode:
          SftpFileOpenMode.write |
          SftpFileOpenMode.create |
          SftpFileOpenMode.exclusive,
    );
    await file.close();
  }

  Future<List<SftpName>> list(String path) async {
    final entries = (await sftp.listdir(path))
        .where((entry) => entry.filename != '.' && entry.filename != '..')
        .toList();
    entries.sort((a, b) {
      if (a.attr.isDirectory != b.attr.isDirectory) {
        return a.attr.isDirectory ? -1 : 1;
      }
      return a.filename.toLowerCase().compareTo(b.filename.toLowerCase());
    });
    return entries;
  }

  static const maxEditorBytes = 1024 * 1024;

  Future<String> readText(String path) async {
    final file = await sftp.open(path);
    try {
      final attrs = await file.stat();
      if (!attrs.isFile || (attrs.size ?? 0) > maxEditorBytes) {
        throw StateError(
          'The editor supports regular text files up to 1 MiB. Open this file in VS Code.',
        );
      }
      final bytes = await file.readBytes(length: maxEditorBytes + 1);
      if (bytes.length > maxEditorBytes || bytes.contains(0)) {
        throw StateError('This file is too large or contains binary data.');
      }
      return utf8.decode(bytes);
    } finally {
      await file.close();
    }
  }

  Future<void> saveText(String path, String original, String updated) async {
    if (utf8.encode(updated).length > maxEditorBytes) {
      throw StateError('The editor supports files up to 1 MiB.');
    }
    if (await readText(path) != original) {
      throw StateError(
        'This file changed on the server. Reopen it before saving to avoid overwriting someone else’s changes.',
      );
    }
    final file = await sftp.open(path, mode: SftpFileOpenMode.write);
    try {
      final bytes = Uint8List.fromList(utf8.encode(updated));
      await file.writeBytes(bytes);
      await file.setStat(SftpFileAttrs(size: bytes.length));
    } finally {
      await file.close();
    }
  }

  Future<void> upload(
    String localPath,
    String remotePath,
    void Function(int) progress,
  ) async {
    final file = await sftp.open(
      remotePath,
      mode:
          SftpFileOpenMode.write |
          SftpFileOpenMode.create |
          SftpFileOpenMode.truncate,
    );
    try {
      await file.write(
        File(localPath).openRead().map(Uint8List.fromList),
        onProgress: progress,
      );
    } finally {
      await file.close();
    }
  }

  Future<void> download(
    String remotePath,
    String localPath,
    void Function(int) progress,
  ) async {
    final remote = await sftp.open(remotePath);
    final local = File(localPath).openWrite();
    try {
      await local.addStream(remote.read(onProgress: progress));
      await local.flush();
    } finally {
      await local.close();
      await remote.close();
    }
  }

  void close() => client.close();
}

class ConnectCancelled implements Exception {
  const ConnectCancelled();
}

/// Explains a rejected secret, or returns null if [error] is something else.
String? secretProblem(
  Object error,
  ServerConnection connection,
  String? secret,
) {
  if (connection.authMethod == AuthMethod.password) {
    return error is SSHAuthError
        ? 'The server did not accept that password.'
        : null;
  }
  if (error is SSHKeyDecryptError) return 'That passphrase is not correct.';
  // dartssh2 reports an encrypted key without a passphrase as ArgumentError.
  if (error is ArgumentError && '$error'.contains('passphrase')) {
    return 'This key is protected by a passphrase.';
  }
  return null;
}

String friendlyError(Object error) {
  if (error is SocketException) {
    final code = error.osError?.errorCode;
    if (code == 111) return 'The server refused the connection on that port.';
    if (code == 113 || code == 101) return 'The network cannot reach it.';
    if (error.message.contains('host lookup')) {
      return 'The hostname could not be found.';
    }
    return 'It did not answer in time. Check the address, port and firewall.';
  }
  if (error is TimeoutException) return 'It did not answer in time.';
  if (error is SSHAuthError) {
    return 'The server rejected the login. Check the username and key.';
  }
  if (error is PathNotFoundException) {
    return 'The private key file was not found: ${error.path}';
  }
  if (error is SSHHostkeyError) return 'The host key was not accepted.';
  return '$error';
}
