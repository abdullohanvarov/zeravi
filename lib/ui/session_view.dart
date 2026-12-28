import 'dart:async';

import 'package:flutter/services.dart';

import '../data/connection.dart';
import '../services/vscode_launcher.dart';
import '../state/app_model.dart';
import '../state/server_session.dart';
import 'admin_views.dart';
import 'command_palette.dart';
import 'files_view.dart';
import 'kit.dart';
import 'network_view.dart';
import 'overview.dart';
import 'terminal_dock.dart';

const sectionInfo = {
  Section.overview: (Icons.monitor_heart_outlined, 'Overview'),
  Section.files: (Icons.folder_outlined, 'Files'),
  Section.processes: (Icons.memory, 'Processes'),
  Section.services: (Icons.settings_suggest_outlined, 'Services'),
  Section.containers: (Icons.view_in_ar_outlined, 'Containers'),
  Section.network: (Icons.lan_outlined, 'Network'),
};

typedef Notify = void Function(String text, {bool error});

class SessionView extends StatefulWidget {
  const SessionView({
    super.key,
    required this.model,
    required this.session,
    required this.nativeDrag,
    required this.onPalette,
    required this.onDisconnect,
    required this.onMessage,
    required this.onSnippets,
  });
  final AppModel model;
  final ServerSession session;
  final bool nativeDrag;
  final VoidCallback onPalette, onDisconnect, onSnippets;
  final Notify onMessage;
  @override
  State<SessionView> createState() => SessionViewState();
}

class SessionViewState extends State<SessionView> {
  final files = GlobalKey<FilesViewState>();
  final dock = GlobalKey<TerminalDockState>();
  final visited = <Section>{};
  bool maximized = false;

  ServerSession get session => widget.session;
  AppModel get model => widget.model;

  void show(Section section) => session.update(() {
    session.section = section;
    maximized = false;
  });

  void toggleTerminal() {
    maximized = false;
    model.setPrefs((prefs) => prefs.showTerminal = !prefs.showTerminal);
    if (model.prefs.showTerminal) {
      if (session.terminal == null) session.openTerminal();
      session.terminal?.focus.requestFocus();
    }
  }

  void newTerminal({String? directory, String? command, String? title}) {
    if (!model.prefs.showTerminal) {
      model.setPrefs((prefs) => prefs.showTerminal = true);
    }
    final tab = session.openTerminal(
      directory: directory,
      command: command,
      title: title,
    );
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => tab.focus.requestFocus(),
    );
  }

  void runSnippet(Snippet snippet) {
    if (!model.prefs.showTerminal) {
      model.setPrefs((prefs) => prefs.showTerminal = true);
    }
    final tab = session.terminal;
    tab != null && tab.alive
        ? tab.insert(snippet.command, execute: true)
        : newTerminal(command: snippet.command, title: snippet.title);
  }

  Future<void> openInCode(String path, {bool directory = true}) async {
    if (session.connection.jumpId.isNotEmpty &&
        session.connection.vscodeAlias.isEmpty) {
      widget.onMessage(
        'This server uses a jump host. Set its VS Code SSH alias first.',
        error: true,
      );
      return;
    }
    try {
      await openConnectionInVSCode(
        session.connection,
        path,
        directory: directory,
      );
    } catch (error) {
      widget.onMessage('$error', error: true);
    }
  }

  List<Command> commands() => [
    for (final (index, entry) in sectionInfo.entries.indexed)
      Command(
        entry.value.$1,
        'Show ${entry.value.$2.toLowerCase()}',
        () => show(entry.key),
        shortcut: 'Ctrl+${index + 1}',
      ),
    Command(
      Icons.terminal,
      'New terminal here',
      () => newTerminal(directory: session.path.isEmpty ? null : session.path),
      shortcut: 'Ctrl+Shift+T',
    ),
    Command(
      Icons.terminal,
      model.prefs.showTerminal ? 'Hide terminal' : 'Show terminal',
      toggleTerminal,
      shortcut: 'Ctrl+`',
    ),
    Command(Icons.travel_explore, 'Search files on server', () {
      show(Section.files);
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => files.currentState?.searchServer(),
      );
    }),
    for (final path in model.store.bookmarks(session.connection.id))
      Command(Icons.bookmark_outline, 'Open folder $path', () {
        show(Section.files);
        session.openDirectory(path);
      }),
    Command(
      Icons.code,
      'Open current folder in VS Code',
      () => openInCode(session.path),
    ),
    Command(
      Icons.power_off_outlined,
      'Disconnect ${session.connection.name}',
      widget.onDisconnect,
    ),
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      visited.add(session.section);
      return CallbackShortcuts(
        bindings: {
          for (final (index, section) in Section.values.indexed)
            SingleActivator(
              LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + index),
              control: true,
            ): () =>
                show(section),
          const SingleActivator(LogicalKeyboardKey.backquote, control: true):
              toggleTerminal,
          const SingleActivator(
            LogicalKeyboardKey.keyT,
            control: true,
            shift: true,
          ): () =>
              newTerminal(directory: session.path),
          const SingleActivator(LogicalKeyboardKey.f5): () {
            if (session.section == Section.files) session.refresh();
            if (session.section == Section.overview) session.monitor?.refresh();
          },
        },
        child: Column(
          children: [
            _header(),
            const Divider(),
            if (!session.connected) _offline(),
            Expanded(child: _workspace()),
          ],
        ),
      );
    },
  );

  Widget _header() {
    final z = context.z;
    final prefs = model.prefs;
    return Container(
      height: 48,
      color: z.surface,
      padding: const EdgeInsets.only(left: 8, right: 8),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final entry in sectionInfo.entries)
                    _SectionTab(
                      icon: entry.value.$1,
                      text: entry.value.$2,
                      selected: session.section == entry.key && !maximized,
                      onTap: () => show(entry.key),
                    ),
                ],
              ),
            ),
          ),
          if (session.connection.label != ServerLabel.none)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Pill(
                session.connection.group.isEmpty
                    ? session.connection.name
                    : session.connection.group,
                z.label(session.connection.label),
              ),
            ),
          Act(Icons.bolt, 'Snippets', widget.onSnippets),
          Act(
            Icons.code,
            'Open folder in VS Code',
            session.connected ? () => openInCode(session.path) : null,
          ),
          Act(
            prefs.terminalBottom
                ? Icons.horizontal_split_outlined
                : Icons.vertical_split_outlined,
            prefs.terminalBottom
                ? 'Dock terminal on the right'
                : 'Dock terminal at the bottom',
            () => model.setPrefs(
              (prefs) => prefs.terminalBottom = !prefs.terminalBottom,
            ),
          ),
          Act(
            Icons.terminal,
            prefs.showTerminal
                ? 'Hide terminal (Ctrl+`)'
                : 'Show terminal (Ctrl+`)',
            toggleTerminal,
            selected: prefs.showTerminal,
          ),
          Act(Icons.power_settings_new, 'Disconnect', widget.onDisconnect),
        ],
      ),
    );
  }

  Widget _offline() {
    final z = context.z;
    final retrying = session.status == SessionStatus.reconnecting;
    return Container(
      color: (retrying ? z.warn : z.bad).withValues(alpha: .12),
      padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
      child: Row(
        children: [
          Icon(
            retrying ? Icons.sync : Icons.cloud_off_outlined,
            size: 17,
            color: retrying ? z.warn : z.bad,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              retrying
                  ? 'Connection lost. Reconnecting, attempt ${session.attempt} of 6. Your open files and terminal output are kept.'
                  : 'Disconnected. ${session.error ?? ''}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          TextButton(
            onPressed: session.reconnectNow,
            child: const Text('Reconnect now'),
          ),
        ],
      ),
    );
  }

  Widget _workspace() => LayoutBuilder(
    builder: (context, constraints) {
      final prefs = model.prefs;
      final bottom = prefs.terminalBottom;
      final extent = bottom ? constraints.maxHeight : constraints.maxWidth;
      final show = prefs.showTerminal;
      final lowest = (extent * .25).clamp(0.0, bottom ? 140.0 : 280.0);
      final highest = (extent - (bottom ? 160 : 360) - 7).clamp(lowest, extent);
      final size = (bottom ? prefs.terminalHeight : prefs.terminalWidth).clamp(
        lowest,
        highest,
      );
      final full = maximized && show;
      final dockSize = full ? extent : size;
      final mainSize = full
          ? 0.0
          : show
          ? extent - size - 7
          : extent;
      void resize(double value) =>
          bottom ? prefs.terminalHeight = value : prefs.terminalWidth = value;
      return Flex(
        direction: bottom ? Axis.vertical : Axis.horizontal,
        children: [
          SizedBox(
            width: bottom ? null : mainSize,
            height: bottom ? mainSize : null,
            child: Offstage(
              offstage: full,
              child: _fixed(bottom, full ? extent : mainSize, _sections()),
            ),
          ),
          if (show && !full)
            Splitter(
              label: 'Resize terminal',
              axis: bottom ? Axis.vertical : Axis.horizontal,
              onDelta: (delta) =>
                  setState(() => resize((size - delta).clamp(lowest, highest))),
              onEnd: () => prefs.save(model.store),
              onReset: () => model.setPrefs((_) => resize(bottom ? 300 : 520)),
            ),
          SizedBox(
            width: bottom ? null : (show ? dockSize : 0),
            height: bottom ? (show ? dockSize : 0) : null,
            child: Offstage(
              offstage: !show,
              child: _fixed(
                bottom,
                dockSize,
                TerminalDock(
                  key: dock,
                  session: session,
                  fontSize: prefs.terminalFont,
                  maximized: full,
                  onMaximize: () => setState(() => maximized = !maximized),
                  onHide: toggleTerminal,
                  onNew: () => newTerminal(directory: session.path),
                  onMessage: widget.onMessage,
                  shortcuts: {
                    const SingleActivator(
                      LogicalKeyboardKey.keyP,
                      control: true,
                      shift: true,
                    ): widget.onPalette,
                    const SingleActivator(
                      LogicalKeyboardKey.backquote,
                      control: true,
                    ): toggleTerminal,
                    const SingleActivator(
                      LogicalKeyboardKey.keyT,
                      control: true,
                      shift: true,
                    ): () =>
                        newTerminal(directory: session.path),
                  },
                ),
              ),
            ),
          ),
        ],
      );
    },
  );

  /// Lays [child] out at [size] even while its slot is collapsed. A hidden
  /// terminal must keep its columns, or its scrollback would be rewrapped.
  Widget _fixed(bool vertical, double size, Widget child) => OverflowBox(
    alignment: Alignment.topLeft,
    minWidth: vertical ? null : size,
    maxWidth: vertical ? null : size,
    minHeight: vertical ? size : null,
    maxHeight: vertical ? size : null,
    child: child,
  );

  /// Sections are built on first use, then kept alive.
  Widget _sections() => IndexedStack(
    index: session.section.index,
    sizing: StackFit.expand,
    children: [
      for (final section in Section.values)
        !visited.contains(section)
            ? const SizedBox()
            : switch (section) {
                Section.overview => OverviewView(session: session),
                Section.files => FilesView(
                  key: files,
                  model: model,
                  session: session,
                  nativeDrag: widget.nativeDrag,
                  onMessage: widget.onMessage,
                  onTerminal: (directory) => newTerminal(directory: directory),
                  onCode: openInCode,
                ),
                Section.processes => ProcessesView(
                  session: session,
                  onMessage: widget.onMessage,
                ),
                Section.services => ServicesView(
                  session: session,
                  onMessage: widget.onMessage,
                  onTerminal: (command, title) =>
                      newTerminal(command: command, title: title),
                ),
                Section.containers => ContainersView(
                  session: session,
                  onMessage: widget.onMessage,
                  onTerminal: (command, title) =>
                      newTerminal(command: command, title: title),
                ),
                Section.network => NetworkView(
                  model: model,
                  session: session,
                  onMessage: widget.onMessage,
                ),
              },
    ],
  );
}

class _SectionTab extends StatelessWidget {
  const _SectionTab({
    required this.icon,
    required this.text,
    required this.selected,
    required this.onTap,
  });
  final IconData icon;
  final String text;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 2),
    child: TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: selected ? context.z.text : context.z.muted,
        backgroundColor: selected ? context.z.raised : null,
        padding: const EdgeInsets.symmetric(horizontal: 11),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: selected ? context.z.accent : null),
          const SizedBox(width: 7),
          Text(text),
        ],
      ),
    ),
  );
}
