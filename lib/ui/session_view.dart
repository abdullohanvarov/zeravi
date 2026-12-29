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
  });
  final AppModel model;
  final ServerSession session;
  final bool nativeDrag;
  final VoidCallback onPalette, onDisconnect;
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
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _nav(
              model.prefs.sidebarCollapsed ||
                  MediaQuery.sizeOf(context).width < 900,
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: Column(
                children: [
                  if (!session.connected) _offline(),
                  Expanded(child: _workspace()),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  Widget _nav(bool narrow) {
    final z = context.z;
    final prefs = model.prefs;
    final dockTip = prefs.terminalBottom
        ? 'Dock terminal on the right'
        : 'Dock terminal at the bottom';
    void turnDock() =>
        model.setPrefs((prefs) => prefs.terminalBottom = !prefs.terminalBottom);
    final dockIcon = prefs.terminalBottom
        ? Icons.vertical_split_outlined
        : Icons.horizontal_split_outlined;
    final fold = Act(
      narrow ? Icons.chevron_right : Icons.chevron_left,
      narrow ? 'Expand sections (Ctrl+B)' : 'Collapse sections (Ctrl+B)',
      () => model.setPrefs(
        (prefs) => prefs.sidebarCollapsed = !prefs.sidebarCollapsed,
      ),
    );
    final leave = Act(
      Icons.power_settings_new,
      'Disconnect',
      widget.onDisconnect,
    );
    return Material(
      color: z.surface,
      child: SizedBox(
        width: narrow ? 50 : 184,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 10),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                children: [
                  for (final (index, entry) in sectionInfo.entries.indexed)
                    _NavRow(
                      icon: entry.value.$1,
                      text: entry.value.$2,
                      tooltip: narrow
                          ? '${entry.value.$2} (Ctrl+${index + 1})'
                          : 'Ctrl+${index + 1}',
                      narrow: narrow,
                      selected: session.section == entry.key && !maximized,
                      onTap: () => show(entry.key),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _NavRow(
                    icon: Icons.terminal,
                    text: prefs.showTerminal
                        ? 'Hide terminal'
                        : 'Show terminal',
                    tooltip: prefs.showTerminal
                        ? 'Hide terminal (Ctrl+`)'
                        : 'Show terminal (Ctrl+`)',
                    narrow: narrow,
                    onTap: toggleTerminal,
                  ),
                  _NavRow(
                    icon: Icons.code,
                    text: 'Open in VS Code',
                    tooltip: 'Open folder in VS Code',
                    narrow: narrow,
                    onTap: session.connected
                        ? () => openInCode(session.path)
                        : null,
                  ),
                  const SizedBox(height: 6),
                  if (narrow) ...[
                    Center(child: Act(dockIcon, dockTip, turnDock)),
                    Center(child: leave),
                    if (MediaQuery.sizeOf(context).width >= 900)
                      Center(child: fold),
                  ] else
                    Row(
                      children: [
                        fold,
                        Act(dockIcon, dockTip, turnDock),
                        const Spacer(),
                        leave,
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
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

class _NavRow extends StatelessWidget {
  const _NavRow({
    required this.icon,
    required this.text,
    required this.tooltip,
    required this.narrow,
    required this.onTap,
    this.selected = false,
  });
  final IconData icon;
  final String text, tooltip;
  final bool narrow, selected;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final mark = Icon(icon, size: 17, color: selected ? z.accent : null);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Tooltip(
        message: tooltip,
        child: TextButton(
          onPressed: onTap,
          style: TextButton.styleFrom(
            foregroundColor: selected ? z.text : z.muted,
            backgroundColor: selected ? z.accent.withValues(alpha: .15) : null,
            padding: EdgeInsets.symmetric(horizontal: narrow ? 0 : 9),
            minimumSize: const Size(0, 34),
          ),
          child: narrow
              ? mark
              : Row(
                  children: [
                    mark,
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
