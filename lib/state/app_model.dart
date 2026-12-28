import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../data/app_store.dart';
import '../data/connection.dart';
import '../data/preferences.dart';
import '../services/credentials.dart';
import '../services/export_cache.dart';
import '../services/file_transfer.dart';
import '../services/remote_session.dart';
import 'server_session.dart';
import 'transfers.dart';

class SecretAnswer {
  const SecretAnswer(this.secret, {this.remember = false});
  final String secret;
  final bool remember;
}

/// Questions the model needs a person to answer.
abstract interface class AppPrompts {
  Future<SecretAnswer?> secret(ServerConnection connection, {String? problem});
  Future<bool> trustHost(
    ServerConnection connection,
    String type,
    String fingerprint,
  );
  Future<bool> confirmOverwrite(TransferPlan plan, String destination);
  void message(String text, {bool error});
}

class AppModel extends ChangeNotifier {
  AppModel(this.store, {this.credentials = const Credentials()})
    : prefs = Preferences.load(store),
      connections = store.connections();

  final AppStore store;
  final Credentials credentials;
  final Preferences prefs;
  final transfers = TransferQueue();
  final exports = ExportCache();
  late AppPrompts prompts;
  List<ServerConnection> connections;
  final sessions = <String, ServerSession>{};
  final _secrets = <String, String>{};
  final _connecting = <String>{};
  String? activeId;

  ServerSession? get active => sessions[activeId];
  ServerConnection? byId(String id) =>
      connections.where((item) => item.id == id).firstOrNull;
  bool isConnecting(String id) => _connecting.contains(id);
  bool get hasUnsaved => sessions.values.any((session) => session.hasUnsaved);

  void setPrefs(void Function(Preferences prefs) change) {
    change(prefs);
    prefs.save(store);
    notifyListeners();
  }

  void show(String? id) {
    activeId = id;
    notifyListeners();
  }

  void reload() {
    connections = store.connections();
    for (final session in sessions.values) {
      session.connection = byId(session.connection.id) ?? session.connection;
    }
    notifyListeners();
  }

  void saveConnection(ServerConnection connection) {
    store.save(connection);
    _secrets.remove(connection.id);
    reload();
  }

  Future<void> removeConnection(ServerConnection connection) async {
    disconnect(connection.id);
    store.delete(connection.id);
    _secrets.remove(connection.id);
    await credentials.remove(connection.id);
    reload();
  }

  bool _needsSecret(ServerConnection connection) =>
      connection.authMethod == AuthMethod.password;

  /// Opens an SSH connection, asking for secrets only when they are needed.
  Future<RemoteSession> _open(
    ServerConnection connection, {
    required bool interactive,
    Set<String> chain = const {},
  }) async {
    if (chain.contains(connection.id)) {
      throw const CommandFailed(
        'The jump hosts refer to each other in a loop.',
      );
    }
    RemoteSession? through;
    final ownsJump = <RemoteSession>[];
    if (connection.jumpId.isNotEmpty) {
      final jump = byId(connection.jumpId);
      if (jump == null) throw const CommandFailed('The jump host is missing.');
      through = sessions[jump.id]?.remote;
      if (through == null) {
        through = await _open(
          jump,
          interactive: interactive,
          chain: {...chain, connection.id},
        );
        ownsJump.add(through);
      }
    }
    try {
      var secret =
          _secrets[connection.id] ?? await credentials.read(connection.id);
      var remember = false;
      if (secret == null && _needsSecret(connection)) {
        final answer = interactive ? await prompts.secret(connection) : null;
        if (answer == null) throw const ConnectCancelled();
        secret = answer.secret;
        remember = answer.remember;
      }
      while (true) {
        try {
          final remote = await RemoteSession.connect(
            connection,
            store,
            secret ?? '',
            (type, fingerprint) =>
                prompts.trustHost(connection, type, fingerprint),
            through: through,
          );
          for (final jump in ownsJump) {
            remote.client.done.whenComplete(jump.close).ignore();
          }
          _secrets[connection.id] = secret ?? '';
          if (remember && !await credentials.save(connection.id, secret!)) {
            prompts.message(
              'Connected, but the system keyring could not save the password.',
              error: true,
            );
          }
          return remote;
        } catch (error) {
          final retry = secretProblem(error, connection, secret);
          if (!interactive || retry == null) rethrow;
          final answer = await prompts.secret(
            connection,
            // A key that simply needs unlocking is not a mistake.
            problem: secret == null ? null : retry,
          );
          if (answer == null) throw const ConnectCancelled();
          secret = answer.secret;
          remember = answer.remember;
        }
      }
    } catch (_) {
      for (final jump in ownsJump) {
        jump.close();
      }
      rethrow;
    }
  }

  Future<void> connect(ServerConnection connection) async {
    final id = connection.id;
    final existing = sessions[id];
    if (existing != null) {
      show(id);
      if (existing.status == SessionStatus.disconnected) {
        existing.reconnectNow();
      }
      return;
    }
    if (!_connecting.add(id)) return;
    notifyListeners();
    var first = true;
    final session = ServerSession(
      connection,
      connector: () {
        final interactive = first;
        first = false;
        return _open(byId(id) ?? connection, interactive: interactive);
      },
      pollSeconds: () => prefs.pollSeconds,
      autoReconnect: () => prefs.autoReconnect,
      onMessage: (text, {error = false}) => prompts.message(text, error: error),
      startTunnels: store.tunnels(id).where((t) => t.autoStart).toList(),
    );
    try {
      final opening = session.connect();
      session.addListener(() {
        if (session.connected &&
            !sessions.containsKey(id) &&
            _connecting.contains(id)) {
          _connecting.remove(id);
          sessions[id] = session;
          activeId = id;
          store.save(
            (byId(id) ?? connection).copyWith(
              lastUsed: DateTime.now().millisecondsSinceEpoch,
            ),
          );
          reload();
        }
        notifyListeners();
      });
      await opening;
    } on ConnectCancelled {
      session.dispose();
    } catch (error) {
      session.dispose();
      prompts.message(
        'Could not connect to ${connection.name}. ${friendlyError(error)}',
        error: true,
      );
    } finally {
      _connecting.remove(id);
      notifyListeners();
    }
  }

  void disconnect(String id) {
    final session = sessions.remove(id);
    if (session == null) return;
    _secrets.remove(id);
    if (activeId == id) activeId = sessions.keys.lastOrNull;
    notifyListeners();
    // Let widgets detach from the session's controllers first.
    Timer(const Duration(milliseconds: 300), session.dispose);
  }

  /// Queues a copy between this computer and [session].
  Future<bool> transfer(
    ServerSession session,
    TransferDirection direction,
    List<String> sources,
    String destination,
  ) {
    final upload = direction == TransferDirection.upload;
    final what = sources.length == 1
        ? p.basename(sources.first)
        : '${sources.length} items';
    final job = transfers.add(
      '${upload ? 'Upload' : 'Download'} $what',
      session.connection.name,
      (job) async {
        final remote = session.remote;
        if (remote == null) throw const CommandFailed('Not connected.');
        final engine = FileTransfer(
          remote,
          isCancelled: () => job.cancelRequested,
        );
        final plan = await engine.prepare(direction, sources, destination);
        if (plan.items.isEmpty) {
          return 'Nothing to copy; links and special files are skipped';
        }
        final busy = session.documents.where(
          (doc) =>
              doc.dirty &&
              upload &&
              plan.items.any((item) => item.destination == doc.path),
        );
        if (busy.isNotEmpty) {
          throw CommandFailed(
            '${busy.first.name} has unsaved changes in the editor.',
          );
        }
        final collision = plan.overwrites > 0 || plan.merges > 0;
        if (collision && !await prompts.confirmOverwrite(plan, destination)) {
          throw const TransferCancelled();
        }
        await engine.execute(
          plan,
          overwriteApproved: collision,
          onProgress: (name, bytes, total) =>
              transfers.progress(job, p.basename(name), bytes, total),
        );
        return '${plan.files} file${plan.files == 1 ? '' : 's'}'
            '${plan.folders > 0 ? ', ${plan.folders} folder${plan.folders == 1 ? '' : 's'}' : ''}'
            '${plan.skipped > 0 ? ', ${plan.skipped} skipped' : ''}';
      },
    );
    return job.finished.then((ok) {
      if (upload && session.connected) unawaited(session.refresh());
      if (job.state == TransferState.failed) {
        prompts.message('${job.label} failed. ${job.detail}', error: true);
      }
      return ok;
    });
  }

  /// Prepares a complete local copy for a drag into the file manager.
  Future<Uri> export(ServerSession session, String path) async {
    Uri? result;
    final job = transfers.add(
      'Export ${p.posix.basename(path)}',
      session.connection.name,
      (job) async {
        final remote = session.remote;
        if (remote == null) throw const CommandFailed('Not connected.');
        result = await exports.prepare(
          remote,
          path,
          (name, bytes, total) =>
              transfers.progress(job, p.basename(name), bytes, total),
          isCancelled: () => job.cancelRequested,
        );
        return 'Ready';
      },
    );
    if (!await job.finished) throw CommandFailed(job.detail);
    return result!;
  }

  @override
  void dispose() {
    for (final session in sessions.values) {
      session.dispose();
    }
    transfers.dispose();
    super.dispose();
  }
}
