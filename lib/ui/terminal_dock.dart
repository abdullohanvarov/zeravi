import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

import '../state/server_session.dart';
import '../state/terminal_tab.dart';
import 'kit.dart';
import 'session_view.dart' show Notify;

class TerminalDock extends StatefulWidget {
  const TerminalDock({
    super.key,
    required this.session,
    required this.fontSize,
    required this.maximized,
    required this.onMaximize,
    required this.onHide,
    required this.onNew,
    required this.onMessage,
    required this.shortcuts,
  });
  final ServerSession session;
  final double fontSize;
  final bool maximized;
  final VoidCallback onMaximize, onHide, onNew;
  final Notify onMessage;

  /// App shortcuts that must win over the shell while a terminal has focus.
  final Map<ShortcutActivator, VoidCallback> shortcuts;
  @override
  State<TerminalDock> createState() => TerminalDockState();
}

class TerminalDockState extends State<TerminalDock> {
  ServerSession get session => widget.session;

  Future<void> tabMenu(TerminalTab tab, Offset position) async {
    final action = await menuAt<String>(context, position, [
      menuItem('rename', Icons.edit_outlined, 'Rename tab'),
      menuItem('save', Icons.save_alt, 'Save output to file'),
      if (!tab.alive) menuItem('restart', Icons.refresh, 'Restart shell'),
      const PopupMenuDivider(),
      menuItem('others', Icons.tab_unselected, 'Close other tabs'),
      menuItem('close', Icons.close, 'Close tab'),
    ]);
    if (!mounted) return;
    switch (action) {
      case 'rename':
        final name = await promptDialog(
          context,
          'Rename tab',
          label: 'Name',
          action: 'Rename',
          initial: tab.title,
          validator: (v) =>
              v == null || v.trim().isEmpty ? 'Enter a name' : null,
        );
        if (name != null) tab.rename(name.trim());
      case 'save':
        final target = await getSaveLocation(suggestedName: 'terminal.txt');
        if (target == null) return;
        try {
          await File(target.path).writeAsString('${tab.transcript}\n');
          widget.onMessage('Output saved to ${target.path}');
        } catch (error) {
          widget.onMessage('Could not save the output. $error', error: true);
        }
      case 'restart':
        if (session.remote case final remote?) tab.start(remote);
      case 'others':
        for (final other in session.terminals.toList()) {
          if (other != tab) session.closeTerminal(other);
        }
      case 'close':
        session.closeTerminal(tab);
    }
  }

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return ColoredBox(
      color: z.canvas,
      child: Column(
        children: [
          Container(
            height: 38,
            color: z.surface,
            child: Row(
              children: [
                Expanded(
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final (index, tab) in session.terminals.indexed)
                        _tab(tab, index),
                      Center(
                        child: Act(
                          Icons.add,
                          'New terminal (Ctrl+Shift+T)',
                          session.connected ? widget.onNew : null,
                        ),
                      ),
                    ],
                  ),
                ),
                Act(
                  widget.maximized
                      ? Icons.close_fullscreen
                      : Icons.open_in_full,
                  widget.maximized ? 'Restore size' : 'Maximize terminal',
                  widget.onMaximize,
                ),
                Act(Icons.close, 'Hide terminal (Ctrl+`)', widget.onHide),
                const SizedBox(width: 4),
              ],
            ),
          ),
          const Divider(),
          Expanded(
            child: session.terminals.isEmpty
                ? EmptyState(
                    Icons.terminal,
                    'No terminal open',
                    'Open a shell in the folder you are browsing.',
                    action: OutlinedButton(
                      onPressed: session.connected ? widget.onNew : null,
                      child: const Text('New terminal'),
                    ),
                  )
                : IndexedStack(
                    index: session.activeTerminal,
                    sizing: StackFit.expand,
                    children: [
                      for (final tab in session.terminals)
                        TerminalPane(
                          key: ValueKey(tab),
                          tab: tab,
                          fontSize: widget.fontSize,
                          shortcuts: widget.shortcuts,
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _tab(TerminalTab tab, int index) {
    final z = context.z;
    final active = index == session.activeTerminal;
    return GestureDetector(
      onTap: () {
        session.update(() => session.activeTerminal = index);
        tab.focus.requestFocus();
      },
      onTertiaryTapUp: (_) => session.closeTerminal(tab),
      onSecondaryTapUp: (details) => tabMenu(tab, details.globalPosition),
      child: Tooltip(
        message: tab.directory ?? 'Login folder',
        child: Container(
          padding: const EdgeInsets.only(left: 12, right: 2),
          decoration: BoxDecoration(
            color: active ? z.canvas : null,
            border: Border(right: BorderSide(color: z.line)),
          ),
          child: Row(
            children: [
              if (!tab.alive) ...[
                StatusDot(z.muted, hollow: true, size: 7),
                const SizedBox(width: 7),
              ],
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 150),
                child: Text(
                  tab.title,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: active ? z.text : z.muted),
                ),
              ),
              Transform.scale(
                scale: .82,
                child: Act(
                  Icons.close,
                  'Close ${tab.title}',
                  () => session.closeTerminal(tab),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class TerminalPane extends StatefulWidget {
  const TerminalPane({
    super.key,
    required this.tab,
    required this.fontSize,
    required this.shortcuts,
  });
  final TerminalTab tab;
  final double fontSize;
  final Map<ShortcutActivator, VoidCallback> shortcuts;
  @override
  State<TerminalPane> createState() => _TerminalPaneState();
}

class _TerminalPaneState extends State<TerminalPane> {
  final scroll = ScrollController();
  final query = TextEditingController();
  final queryFocus = FocusNode();
  final marks = <TerminalHighlight>[];
  List<(int, int)> hits = [];
  int current = 0;
  bool searching = false;
  Terminal get terminal => widget.tab.terminal;

  @override
  void dispose() {
    clearMarks();
    scroll.dispose();
    query.dispose();
    queryFocus.dispose();
    super.dispose();
  }

  void clearMarks() {
    for (final mark in marks) {
      mark.dispose();
    }
    marks.clear();
  }

  void openSearch() {
    setState(() => searching = true);
    queryFocus.requestFocus();
  }

  void closeSearch() {
    clearMarks();
    setState(() {
      searching = false;
      hits = [];
    });
    widget.tab.focus.requestFocus();
  }

  void find(String text) {
    hits = [];
    if (text.isNotEmpty) {
      final needle = text.toLowerCase();
      final lines = terminal.buffer.lines;
      for (var y = 0; y < lines.length && hits.length < 2000; y++) {
        final line = lines[y].getText().toLowerCase();
        for (
          var x = line.indexOf(needle);
          x >= 0;
          x = line.indexOf(needle, x + needle.length)
        ) {
          hits.add((x, y));
        }
      }
    }
    current = hits.isEmpty ? 0 : hits.length - 1;
    reveal();
  }

  void step(int offset) {
    if (hits.isEmpty) return;
    current = (current + offset) % hits.length;
    reveal();
  }

  void reveal() {
    clearMarks();
    final z = context.z;
    if (hits.isNotEmpty) {
      final from = (current - 100).clamp(0, hits.length);
      final to = (current + 100).clamp(0, hits.length);
      for (var i = from; i < to; i++) {
        final (x, y) = hits[i];
        if (y >= terminal.buffer.lines.length) continue;
        marks.add(
          widget.tab.controller.highlight(
            p1: terminal.buffer.createAnchor(x, y),
            p2: terminal.buffer.createAnchor(x + query.text.length, y),
            color: z.warn.withValues(alpha: i == current ? .65 : .28),
          ),
        );
      }
      if (scroll.hasClients) {
        final position = scroll.position;
        final height =
            (position.maxScrollExtent + position.viewportDimension) /
            terminal.buffer.lines.length;
        scroll.jumpTo(
          (hits[current].$2 * height - position.viewportDimension / 2).clamp(
            0,
            position.maxScrollExtent,
          ),
        );
      }
    }
    setState(() {});
  }

  Future<void> copy() async {
    final selection = widget.tab.controller.selection;
    if (selection == null) return;
    await Clipboard.setData(
      ClipboardData(text: terminal.buffer.getText(selection)),
    );
    widget.tab.controller.clearSelection();
  }

  Future<void> paste() async {
    final text = (await Clipboard.getData('text/plain'))?.text;
    if (text == null || text.isEmpty || !mounted) return;
    // Without bracketed paste each line would run as soon as it arrives.
    if (text.trimRight().contains('\n') &&
        !terminal.bracketedPasteMode &&
        !await confirmDialog(
          context,
          'Paste ${text.trimRight().split('\n').length} lines?',
          'The shell will run each line as it is pasted.',
          action: 'Paste',
        )) {
      return;
    }
    terminal.paste(text);
  }

  KeyEventResult onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final bindings = {
      ...widget.shortcuts,
      const SingleActivator(
        LogicalKeyboardKey.keyF,
        control: true,
        shift: true,
      ): openSearch,
      const SingleActivator(
        LogicalKeyboardKey.keyC,
        control: true,
        shift: true,
      ): copy,
      const SingleActivator(
        LogicalKeyboardKey.keyV,
        control: true,
        shift: true,
      ): paste,
    };
    for (final entry in bindings.entries) {
      if (entry.key.accepts(event, HardwareKeyboard.instance)) {
        entry.value();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      if (searching)
        Container(
          color: context.z.surface,
          padding: const EdgeInsets.fromLTRB(10, 5, 4, 5),
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): closeSearch,
            },
            child: Row(
              children: [
                Expanded(
                  child: SearchBox(
                    width: null,
                    hint: 'Find in output',
                    controller: query,
                    focusNode: queryFocus,
                    onChanged: find,
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  hits.isEmpty
                      ? 'No matches'
                      : '${current + 1} of ${hits.length}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                Act(Icons.keyboard_arrow_up, 'Previous', () => step(-1)),
                Act(Icons.keyboard_arrow_down, 'Next', () => step(1)),
                Act(Icons.close, 'Close search (Esc)', closeSearch),
              ],
            ),
          ),
        ),
      Expanded(
        child: TerminalView(
          terminal,
          controller: widget.tab.controller,
          focusNode: widget.tab.focus,
          scrollController: scroll,
          padding: const EdgeInsets.fromLTRB(12, 8, 6, 6),
          theme: context.z.terminal,
          textStyle: TerminalStyle(
            fontSize: widget.fontSize,
            height: 1.25,
            fontFamily: monoFont,
          ),
          shortcuts: const {},
          onKeyEvent: onKey,
          onSecondaryTapUp: (details, _) async {
            final selected = widget.tab.controller.selection != null;
            final action = await menuAt<String>(
              context,
              details.globalPosition,
              [
                menuItem(
                  'copy',
                  Icons.copy,
                  'Copy',
                  shortcut: 'Ctrl+Shift+C',
                  enabled: selected,
                ),
                menuItem(
                  'paste',
                  Icons.paste,
                  'Paste',
                  shortcut: 'Ctrl+Shift+V',
                  enabled: widget.tab.alive,
                ),
                menuItem(
                  'find',
                  Icons.search,
                  'Find',
                  shortcut: 'Ctrl+Shift+F',
                ),
              ],
            );
            if (action == 'copy') await copy();
            if (action == 'paste') await paste();
            if (action == 'find') openSearch();
          },
        ),
      ),
    ],
  );
}
