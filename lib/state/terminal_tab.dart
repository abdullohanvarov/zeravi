import 'dart:async';
import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show FocusNode;
import 'package:path/path.dart' as p;
import 'package:xterm/xterm.dart';

import '../services/remote_session.dart';

/// One shell. It lives outside the widget tree so output survives layout
/// changes, and it can attach to a fresh connection after a reconnect.
class TerminalTab extends ChangeNotifier {
  TerminalTab(this.id, {this.directory, this.command, String? title})
    : title =
          title ??
          (directory == null ? 'Shell $id' : p.posix.basename(directory));
  final int id;
  final String? directory;

  /// Typed into the first shell once it is ready.
  String? command;
  String title;
  final terminal = Terminal(maxLines: 20000);
  final controller = TerminalController();
  final focus = FocusNode();
  SSHSession? _shell;
  bool alive = false, _disposed = false;
  int _generation = 0;

  Future<void> start(RemoteSession remote) async {
    final generation = ++_generation;
    try {
      final shell = await remote.client.shell(
        pty: SSHPtyConfig(
          width: terminal.viewWidth,
          height: terminal.viewHeight,
        ),
      );
      if (_disposed || generation != _generation) {
        shell.close();
        return;
      }
      _shell = shell;
      alive = true;
      notifyListeners();
      for (final stream in [shell.stdout, shell.stderr]) {
        stream
            .cast<List<int>>()
            .transform(const Utf8Decoder(allowMalformed: true))
            .listen(terminal.write, onError: (Object _) {});
      }
      terminal.onOutput = (data) => _send(data);
      terminal.onResize = (w, h, pw, ph) {
        if (alive) shell.resizeTerminal(w, h, pw, ph);
      };
      shell.resizeTerminal(terminal.viewWidth, terminal.viewHeight);
      if (directory != null) _send(terminalDirectoryCommand(directory!));
      if (command != null) {
        _send('$command\r');
        command = null;
      }
      await shell.done;
    } catch (error) {
      if (!_disposed && generation == _generation) {
        terminal.write('\r\nUnable to open a shell: $error\r\n');
      }
    }
    if (_disposed || generation != _generation) return;
    alive = false;
    _shell = null;
    terminal.onOutput = null;
    terminal.onResize = null;
    terminal.write('\r\n\x1b[2m[Shell closed]\x1b[0m\r\n');
    notifyListeners();
  }

  void _send(String data) {
    final shell = _shell;
    if (shell == null || !alive) return;
    shell.stdin.add(Uint8List.fromList(utf8.encode(data)));
  }

  /// Inserts [text]; runs it immediately when [execute] is set.
  void insert(String text, {bool execute = false}) {
    terminal.paste(text);
    if (execute) _send('\r');
    focus.requestFocus();
  }

  void rename(String value) {
    title = value;
    notifyListeners();
  }

  /// Plain text of everything in the scrollback.
  String get transcript => terminal.buffer.getText().trimRight();

  @override
  void dispose() {
    _disposed = true;
    terminal.onOutput = null;
    terminal.onResize = null;
    _shell?.close();
    controller.dispose();
    focus.dispose();
    super.dispose();
  }
}

String terminalDirectoryCommand(String path) {
  if (!path.startsWith('/') || path.contains('\u0000')) {
    throw ArgumentError('An absolute folder path is required');
  }
  return 'cd -- ${shellQuote(path)}\r';
}
