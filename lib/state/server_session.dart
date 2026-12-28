import 'dart:async';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:re_editor/re_editor.dart';

import '../data/connection.dart';
import '../services/remote_session.dart';
import '../services/server_admin.dart';
import '../services/server_monitor.dart';
import '../services/tunnels.dart';
import 'terminal_tab.dart';

enum SessionStatus { connecting, connected, reconnecting, disconnected }

enum Section { overview, files, processes, services, containers, network }

class EditorDocument extends ChangeNotifier {
  EditorDocument(this.path, String text)
    : original = text,
      controller = CodeLineEditingController.fromText(
        text,
        CodeLineOptions(
          lineBreak: text.contains('\r\n')
              ? TextLineBreak.crlf
              : TextLineBreak.lf,
        ),
      ) {
    _clean = controller.text;
    controller.addListener(_changed);
  }
  final String path;

  /// Exact server contents at load/save time, used to detect conflicts.
  String original;
  late String _clean;
  final CodeLineEditingController controller;
  late final find = CodeFindController(controller);
  bool dirty = false, saving = false;
  String get name => p.posix.basename(path);

  void _changed() {
    final now = controller.text != _clean;
    if (now != dirty) {
      dirty = now;
      notifyListeners();
    }
  }

  void markSaved(String text) {
    original = text;
    _clean = text;
    _changed();
    notifyListeners();
  }

  @override
  void dispose() {
    find.dispose();
    controller.dispose();
    super.dispose();
  }
}

typedef Connector = Future<RemoteSession> Function();

/// Everything open for one server. Several sessions can be live at once.
class ServerSession extends ChangeNotifier {
  ServerSession(
    this.connection, {
    required this.connector,
    required this.pollSeconds,
    required this.autoReconnect,
    required this.onMessage,
    this.startTunnels = const [],
  });

  ServerConnection connection;
  final Connector connector;
  final int Function() pollSeconds;
  final bool Function() autoReconnect;
  final void Function(String message, {bool error}) onMessage;
  final List<TunnelConfig> startTunnels;

  SessionStatus status = SessionStatus.connecting;
  String? error;
  RemoteSession? remote;
  ServerMonitor? monitor;
  final tunnels = TunnelManager();
  Section section = Section.overview;
  bool _disposed = false;
  int attempt = 0;
  Timer? _retry;

  bool get connected => status == SessionStatus.connected && remote != null;
  ServerAdmin get admin => ServerAdmin(remote!);

  // Files
  String path = '', filter = '';
  String? home, fileError;
  List<SftpName> entries = [];
  final selection = <String>{};
  bool loading = false;
  final history = <String>[];
  int historyIndex = -1;
  int _listing = 0;

  // Editor
  final documents = <EditorDocument>[];
  EditorDocument? activeDocument;
  bool get hasUnsaved => documents.any((doc) => doc.dirty);

  // Terminals
  final terminals = <TerminalTab>[];
  int activeTerminal = 0, _nextTerminal = 1;
  TerminalTab? get terminal =>
      terminals.isEmpty ? null : terminals[activeTerminal];

  void update([VoidCallback? change]) {
    if (_disposed) return;
    change?.call();
    notifyListeners();
  }

  /// Rethrows only on the first connection so the caller can explain it.
  Future<void> connect() async {
    final first = remote == null && status == SessionStatus.connecting;
    try {
      final next = await connector();
      if (_disposed) {
        next.close();
        return;
      }
      remote = next;
      status = SessionStatus.connected;
      error = null;
      attempt = 0;
      final previous = monitor;
      monitor = ServerMonitor(
        next.client,
        seconds: pollSeconds(),
        paused: previous?.paused ?? false,
      );
      previous?.dispose();
      next.client.done.then(
        (_) => _lost(next),
        onError: (Object error) => _lost(next, error),
      );
      notifyListeners();
      if (terminals.isEmpty) openTerminal();
      for (final tab in terminals) {
        if (!tab.alive) unawaited(tab.start(next));
      }
      for (final config in startTunnels) {
        unawaited(tunnels.start(config, next));
      }
      await openDirectory(path.isEmpty ? '.' : path, record: path.isEmpty);
    } catch (failure) {
      if (_disposed) return;
      error = '$failure';
      status = SessionStatus.disconnected;
      notifyListeners();
      if (first) rethrow;
      _scheduleReconnect(failure);
    }
  }

  void _lost(RemoteSession lost, [Object? reason]) {
    if (_disposed || remote != lost) return;
    remote = null;
    loading = false;
    _listing++;
    error = reason == null ? 'Connection closed' : '$reason';
    monitor?.stop();
    unawaited(tunnels.stopAll());
    status = SessionStatus.disconnected;
    _scheduleReconnect(reason);
    notifyListeners();
  }

  void _scheduleReconnect(Object? reason) {
    // Never retry rejected credentials or an unexpected host key.
    if (!autoReconnect() ||
        attempt >= 6 ||
        reason is SSHAuthError ||
        reason is SSHHostkeyError ||
        reason is HostKeyChanged) {
      return;
    }
    const delays = [1, 2, 5, 10, 20, 30];
    status = SessionStatus.reconnecting;
    _retry?.cancel();
    _retry = Timer(Duration(seconds: delays[attempt++]), connect);
    notifyListeners();
  }

  void reconnectNow() {
    _retry?.cancel();
    attempt = 0;
    update(() => status = SessionStatus.reconnecting);
    unawaited(connect());
  }

  Future<void> openDirectory(String target, {bool record = true}) async {
    final current = remote;
    if (current == null) return;
    final generation = ++_listing;
    update(() {
      loading = true;
      fileError = null;
    });
    try {
      final resolved = await current.sftp.absolute(target);
      final result = await current.list(resolved);
      if (_disposed || generation != _listing || current != remote) return;
      update(() {
        home ??= resolved;
        if (record && (historyIndex < 0 || history[historyIndex] != resolved)) {
          history.removeRange(historyIndex + 1, history.length);
          history.add(resolved);
          historyIndex = history.length - 1;
        }
        if (path != resolved) {
          selection.clear();
          filter = '';
        }
        path = resolved;
        entries = result;
        selection.retainAll(result.map((entry) => full(entry.filename)));
        loading = false;
      });
    } catch (failure) {
      if (generation != _listing) return;
      update(() {
        fileError = failure is SftpStatusError
            ? 'Could not open $target: ${failure.message}'
            : '$failure';
        loading = false;
      });
    }
  }

  String full(String name) => p.posix.join(path, name);
  Future<void> refresh() => openDirectory(path, record: false);
  bool canGo(int offset) =>
      historyIndex + offset >= 0 && historyIndex + offset < history.length;

  Future<void> go(int offset) async {
    if (!canGo(offset) || loading) return;
    final next = historyIndex + offset;
    await openDirectory(history[next], record: false);
    if (path == history[next]) update(() => historyIndex = next);
  }

  Future<void> openFile(String target) async {
    final open = documents.where((doc) => doc.path == target).firstOrNull;
    if (open != null) {
      update(() {
        activeDocument = open;
        section = Section.files;
      });
      return;
    }
    final text = await remote!.readText(target);
    if (_disposed) return;
    final document = EditorDocument(target, text)..addListener(notifyListeners);
    update(() {
      documents.add(document);
      activeDocument = document;
      section = Section.files;
    });
  }

  Future<void> saveDocument(EditorDocument document) async {
    if (!document.dirty || document.saving) return;
    final current = remote;
    if (current == null) {
      throw const CommandFailed('Reconnect to the server before saving.');
    }
    final text = document.controller.text;
    update(() => document.saving = true);
    try {
      await current.saveText(document.path, document.original, text);
      document.markSaved(text);
    } finally {
      update(() => document.saving = false);
    }
  }

  void closeDocument(EditorDocument document) {
    final index = documents.indexOf(document);
    if (index < 0) return;
    update(() {
      documents.removeAt(index);
      if (activeDocument == document) {
        activeDocument = documents.isEmpty
            ? null
            : documents[index.clamp(0, documents.length - 1)];
      }
    });
    // The editor widget still refers to the controller during this frame.
    Timer(const Duration(milliseconds: 500), document.dispose);
  }

  TerminalTab openTerminal({
    String? directory,
    String? command,
    String? title,
  }) {
    final tab = TerminalTab(
      _nextTerminal++,
      directory: directory,
      command: command,
      title: title,
    )..addListener(notifyListeners);
    terminals.add(tab);
    activeTerminal = terminals.length - 1;
    final current = remote;
    if (current != null && status == SessionStatus.connected) {
      unawaited(tab.start(current));
    }
    update();
    return tab;
  }

  void closeTerminal(TerminalTab tab) {
    final current = terminal;
    terminals.remove(tab);
    activeTerminal = current == tab
        ? activeTerminal.clamp(0, terminals.isEmpty ? 0 : terminals.length - 1)
        : terminals.indexOf(current!);
    update();
    Timer(const Duration(milliseconds: 500), tab.dispose);
  }

  @override
  void dispose() {
    _disposed = true;
    _retry?.cancel();
    monitor?.dispose();
    tunnels.dispose();
    for (final tab in terminals) {
      tab.dispose();
    }
    for (final document in documents) {
      document.dispose();
    }
    remote?.close();
    super.dispose();
  }
}
