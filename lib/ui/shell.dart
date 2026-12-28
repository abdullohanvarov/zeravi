import 'dart:async';

import 'package:flutter/services.dart';

import '../data/connection.dart';
import '../services/file_transfer.dart';
import '../state/app_model.dart';
import '../state/server_session.dart';
import 'command_palette.dart';
import 'connection_dialog.dart';
import 'home.dart';
import 'kit.dart';
import 'session_view.dart';
import 'settings_dialog.dart';
import 'snippets.dart';
import 'transfers_panel.dart';

class Shell extends StatefulWidget {
  const Shell({super.key, required this.model, required this.nativeDrag});
  final AppModel model;
  final bool nativeDrag;
  @override
  State<Shell> createState() => ShellState();
}

class ShellState extends State<Shell> implements AppPrompts {
  AppModel get model => widget.model;
  final sessionKeys = <String, GlobalKey<SessionViewState>>{};
  bool showTransfers = false;

  @override
  void initState() {
    super.initState();
    model.prompts = this;
  }

  SessionViewState? get view => sessionKeys[model.activeId]?.currentState;

  // Prompts -------------------------------------------------------------
  @override
  Future<SecretAnswer?> secret(
    ServerConnection connection, {
    String? problem,
  }) => showDialog<SecretAnswer>(
    context: context,
    barrierDismissible: false,
    builder: (_) => SecretDialog(connection: connection, problem: problem),
  );

  @override
  Future<bool> trustHost(
    ServerConnection connection,
    String type,
    String fingerprint,
  ) async =>
      await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => TrustDialog(
          connection: connection,
          type: type,
          fingerprint: fingerprint,
        ),
      ) ??
      false;

  @override
  Future<bool> confirmOverwrite(
    TransferPlan plan,
    String destination,
  ) => confirmDialog(
    context,
    'Some items already exist',
    '${plan.overwrites} file${plan.overwrites == 1 ? '' : 's'} will be replaced and '
        '${plan.merges} folder${plan.merges == 1 ? '' : 's'} merged in $destination. '
        'Everything else there stays as it is.',
    action: 'Replace and merge',
  );

  @override
  void message(String text, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          showCloseIcon: true,
          duration: Duration(seconds: error ? 9 : 3),
          content: Row(
            children: [
              Icon(
                error ? Icons.error_outline : Icons.check_circle_outline,
                size: 18,
                color: error ? context.z.bad : context.z.good,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(text, maxLines: 6, overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
        ),
      );
  }

  // Actions -------------------------------------------------------------
  Future<bool> confirmExit() async {
    final reasons = [
      if (model.hasUnsaved) 'unsaved files',
      if (model.transfers.activeCount > 0) 'running transfers',
    ];
    if (reasons.isEmpty || !mounted) return true;
    return confirmDialog(
      context,
      'Quit Zeravi?',
      'You still have ${reasons.join(' and ')}. Quitting now loses them.',
      action: 'Quit anyway',
      danger: true,
    );
  }

  Future<void> editConnection([ServerConnection? connection]) async {
    final result = await showDialog<ServerConnection>(
      context: context,
      builder: (_) => ConnectionDialog(
        connection: connection,
        others: model.connections,
        groups: {
          for (final item in model.connections)
            if (item.group.isNotEmpty) item.group,
        },
      ),
    );
    if (result != null) model.saveConnection(result);
  }

  Future<void> importConnections() async {
    final count = await showImportDialog(context, model);
    if (count != null && count > 0) {
      message('Added $count server${count == 1 ? '' : 's'}.');
    }
  }

  Future<void> removeConnection(ServerConnection connection) async {
    if (await confirmDialog(
      context,
      'Remove ${connection.name}?',
      'This removes the saved profile, its bookmarks, tunnels and stored password from Zeravi. The server and your SSH keys are not touched.',
      action: 'Remove',
      danger: true,
    )) {
      await model.removeConnection(connection);
    }
  }

  Future<void> disconnect(ServerSession session) async {
    final id = session.connection.id;
    if (session.hasUnsaved &&
        !await confirmDialog(
          context,
          'Discard unsaved changes?',
          'Files open from ${session.connection.name} have changes that are not saved.',
          action: 'Discard and disconnect',
          danger: true,
        )) {
      return;
    }
    model.disconnect(id);
    sessionKeys.remove(id);
  }

  Future<void> serverMenu(ServerConnection connection, Offset position) async {
    final session = model.sessions[connection.id];
    final action = await menuAt<String>(context, position, [
      if (session == null)
        menuItem('open', Icons.power_outlined, 'Connect')
      else
        menuItem('close', Icons.power_off_outlined, 'Disconnect'),
      menuItem('edit', Icons.edit_outlined, 'Edit'),
      menuItem('copy', Icons.copy, 'Duplicate'),
      menuItem(
        'star',
        connection.favorite ? Icons.star : Icons.star_border,
        connection.favorite ? 'Remove from favourites' : 'Add to favourites',
      ),
      menuItem('ssh', Icons.terminal, 'Copy SSH command'),
      menuItem('forget', Icons.key_off_outlined, 'Forget host key'),
      const PopupMenuDivider(),
      menuItem('remove', Icons.delete_outline, 'Remove', color: context.z.bad),
    ]);
    if (!mounted) return;
    switch (action) {
      case 'open':
        await model.connect(connection);
      case 'close':
        await disconnect(session!);
      case 'edit':
        await editConnection(connection);
      case 'copy':
        model.saveConnection(
          connection.copyWith(
            id: newId(),
            name: '${connection.name} copy',
            lastUsed: 0,
          ),
        );
      case 'star':
        model.saveConnection(
          connection.copyWith(favorite: !connection.favorite),
        );
      case 'ssh':
        await Clipboard.setData(
          ClipboardData(
            text:
                'ssh ${connection.port == 22 ? '' : '-p ${connection.port} '}${connection.username}@${connection.host}',
          ),
        );
        message('SSH command copied.');
      case 'forget':
        if (await confirmDialog(
          context,
          'Forget the host key for ${connection.host}?',
          'Do this only if you know the server was reinstalled or its key was rotated. You will be asked to verify the new key next time.',
          action: 'Forget key',
          danger: true,
        )) {
          model.store.forgetHost(connection.host, connection.port);
          message('Host key forgotten.');
        }
      case 'remove':
        await removeConnection(connection);
    }
  }

  Future<void> openPalette() async {
    final session = model.active;
    final current = view;
    final prefs = model.prefs;
    final commands = [
      if (session != null && current != null) ...current.commands(),
      for (final connection in model.connections)
        if (connection.id != model.activeId)
          Command(
            Icons.dns_outlined,
            '${model.sessions.containsKey(connection.id) ? 'Switch to' : 'Connect to'} ${connection.name}',
            () => model.connect(connection),
            detail: connection.address,
          ),
      if (session != null)
        for (final snippet in model.store.snippets(session.connection.id))
          Command(
            Icons.bolt,
            'Run: ${snippet.title}',
            () => current?.runSnippet(snippet),
            detail: snippet.command.replaceAll('\n', ' ⏎ '),
          ),
      Command(Icons.add, 'Add server', editConnection),
      Command(
        Icons.file_download_outlined,
        'Import from ~/.ssh/config',
        importConnections,
      ),
      Command(Icons.home_outlined, 'All servers', () => model.show(null)),
      Command(Icons.bolt, 'Manage snippets', openSnippets),
      Command(
        Icons.swap_vert,
        'Show transfers',
        () => setState(() => showTransfers = true),
      ),
      Command(
        Icons.contrast,
        'Switch to ${prefs.theme == ThemeMode.dark ? 'light' : 'dark'} theme',
        toggleTheme,
      ),
      Command(
        Icons.settings_outlined,
        'Settings',
        openSettings,
        shortcut: 'Ctrl+,',
      ),
    ];
    await showCommandPalette(context, commands);
  }

  void toggleTheme() => model.setPrefs(
    (prefs) => prefs.theme = Theme.of(context).brightness == Brightness.dark
        ? ThemeMode.light
        : ThemeMode.dark,
  );
  void openSettings() => showSettings(context, model);
  void openSnippets() => showSnippets(
    context,
    model,
    model.active?.connection,
    onRun: view?.runSnippet,
  );

  Map<ShortcutActivator, VoidCallback> get shortcuts => {
    const SingleActivator(LogicalKeyboardKey.keyK, control: true): openPalette,
    const SingleActivator(LogicalKeyboardKey.keyP, control: true, shift: true):
        openPalette,
    const SingleActivator(LogicalKeyboardKey.comma, control: true):
        openSettings,
    const SingleActivator(LogicalKeyboardKey.keyB, control: true): () => model
        .setPrefs((prefs) => prefs.sidebarCollapsed = !prefs.sidebarCollapsed),
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final z = context.z;
      final collapsed =
          model.prefs.sidebarCollapsed ||
          MediaQuery.sizeOf(context).width < 820;
      return CallbackShortcuts(
        bindings: shortcuts,
        child: Focus(
          autofocus: true,
          child: Scaffold(
            body: Row(
              children: [
                SizedBox(
                  width: collapsed ? 56 : 236,
                  child: Material(
                    color: z.surface,
                    child: collapsed ? _rail() : _sidebar(),
                  ),
                ),
                VerticalDivider(width: 1, color: z.line),
                Expanded(
                  child: Column(
                    children: [
                      Expanded(
                        child: Stack(
                          children: [
                            Positioned.fill(child: _content()),
                            if (showTransfers)
                              Positioned(
                                right: 12,
                                bottom: 12,
                                child: TransfersPanel(
                                  queue: model.transfers,
                                  onClose: () =>
                                      setState(() => showTransfers = false),
                                ),
                              ),
                          ],
                        ),
                      ),
                      _StatusBar(
                        model: model,
                        onTransfers: () =>
                            setState(() => showTransfers = !showTransfers),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  /// Every open session stays mounted so its scroll and focus state survive.
  Widget _content() => IndexedStack(
    index: model.active == null
        ? 0
        : model.sessions.keys.toList().indexOf(model.activeId!) + 1,
    sizing: StackFit.expand,
    children: [
      HomeView(
        key: const ValueKey('home'),
        model: model,
        onAdd: editConnection,
        onImport: importConnections,
        onMenu: serverMenu,
      ),
      for (final entry in model.sessions.entries)
        TickerMode(
          key: ValueKey(entry.value),
          enabled: entry.key == model.activeId,
          child: SessionView(
            key: sessionKeys.putIfAbsent(entry.key, GlobalKey.new),
            model: model,
            session: entry.value,
            nativeDrag: widget.nativeDrag,
            onPalette: openPalette,
            onDisconnect: () => disconnect(entry.value),
            onMessage: message,
            onSnippets: openSnippets,
          ),
        ),
    ],
  );

  Color _statusColor(ServerConnection connection) {
    final z = context.z;
    return switch (model.sessions[connection.id]?.status) {
      SessionStatus.connected => z.good,
      SessionStatus.reconnecting || SessionStatus.connecting => z.warn,
      SessionStatus.disconnected => z.bad,
      null => z.muted,
    };
  }

  Widget _status(ServerConnection connection) =>
      model.isConnecting(connection.id)
      ? const SizedBox(
          width: 10,
          height: 10,
          child: CircularProgressIndicator(strokeWidth: 1.6),
        )
      : StatusDot(
          _statusColor(connection),
          hollow: !model.sessions.containsKey(connection.id),
        );

  Widget _logo() => Container(
    width: 26,
    height: 26,
    decoration: BoxDecoration(
      color: context.z.accent,
      borderRadius: BorderRadius.circular(7),
    ),
    child: Icon(Icons.bolt_rounded, size: 18, color: context.z.onAccent),
  );

  Widget _sidebar() {
    final z = context.z;
    final groups = <String, List<ServerConnection>>{};
    for (final connection in model.connections) {
      (groups[connection.group] ??= []).add(connection);
    }
    final names = groups.keys.toList()
      ..sort(
        (a, b) => a.isEmpty
            ? -1
            : b.isEmpty
            ? 1
            : a.toLowerCase().compareTo(b.toLowerCase()),
      );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 48,
          child: Padding(
            padding: const EdgeInsets.only(left: 14, right: 8),
            child: Row(
              children: [
                _logo(),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Zeravi',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ),
                Act(
                  Icons.view_sidebar_outlined,
                  'Collapse sidebar (Ctrl+B)',
                  () =>
                      model.setPrefs((prefs) => prefs.sidebarCollapsed = true),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
          child: OutlinedButton(
            onPressed: openPalette,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 32),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              foregroundColor: z.muted,
              backgroundColor: z.canvas,
            ),
            child: const Row(
              children: [
                Icon(Icons.search, size: 16),
                SizedBox(width: 8),
                Expanded(child: Text('Go to anything', maxLines: 1)),
                Text('Ctrl+K', style: TextStyle(fontSize: 12)),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: _SideRow(
            selected: model.active == null,
            onTap: () => model.show(null),
            leading: Icon(Icons.dns_outlined, size: 16, color: z.muted),
            title: 'All servers',
            trailing: Act(Icons.add, 'Add server', editConnection),
          ),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            children: [
              for (final name in names) ...[
                if (name.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 12, 8, 5),
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: z.muted,
                      ),
                    ),
                  ),
                for (final connection in groups[name]!)
                  _SideRow(
                    key: ValueKey('server-${connection.id}'),
                    selected: connection.id == model.activeId,
                    onTap: () => model.connect(connection),
                    onMenu: (position) => serverMenu(connection, position),
                    leading: SizedBox(
                      width: 16,
                      child: Center(child: _status(connection)),
                    ),
                    title: connection.name,
                    subtitle: connection.host,
                    trailing: connection.label == ServerLabel.none
                        ? null
                        : Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Icon(
                              Icons.sell,
                              size: 13,
                              color: z.label(connection.label),
                            ),
                          ),
                  ),
              ],
            ],
          ),
        ),
        const Divider(),
        Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              Act(Icons.settings_outlined, 'Settings (Ctrl+,)', openSettings),
              Act(Icons.bolt, 'Snippets', openSnippets),
              Act(
                Icons.swap_vert,
                'Transfers',
                () => setState(() => showTransfers = !showTransfers),
                selected: showTransfers,
              ),
              const Spacer(),
              Act(Icons.contrast, 'Toggle light / dark theme', toggleTheme),
            ],
          ),
        ),
      ],
    );
  }

  Widget _rail() => Column(
    children: [
      SizedBox(height: 48, child: Center(child: _logo())),
      Act(
        Icons.view_sidebar_outlined,
        'Expand sidebar (Ctrl+B)',
        () => model.setPrefs((prefs) => prefs.sidebarCollapsed = false),
      ),
      Act(Icons.search, 'Go to anything (Ctrl+K)', openPalette),
      Act(
        Icons.dns_outlined,
        'All servers',
        () => model.show(null),
        selected: model.active == null,
      ),
      Act(Icons.add, 'Add server', editConnection),
      const SizedBox(height: 8),
      const Divider(indent: 12, endIndent: 12),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 9),
          children: [
            for (final connection in model.connections)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Tooltip(
                  message: '${connection.name}\n${connection.address}',
                  child: GestureDetector(
                    onTap: () => model.connect(connection),
                    onSecondaryTapUp: (details) =>
                        serverMenu(connection, details.globalPosition),
                    child: Container(
                      height: 38,
                      decoration: BoxDecoration(
                        color: connection.id == model.activeId
                            ? context.z.accent.withValues(alpha: .16)
                            : context.z.raised,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Stack(
                        children: [
                          Center(
                            child: Text(
                              connection.name.characters.take(2).toString(),
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Positioned(
                            right: 4,
                            top: 4,
                            child: _status(connection),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      Act(Icons.settings_outlined, 'Settings (Ctrl+,)', openSettings),
      const SizedBox(height: 8),
    ],
  );
}

class _SideRow extends StatefulWidget {
  const _SideRow({
    super.key,
    required this.selected,
    required this.onTap,
    required this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onMenu,
  });
  final bool selected;
  final VoidCallback onTap;
  final ValueChanged<Offset>? onMenu;
  final Widget leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  @override
  State<_SideRow> createState() => _SideRowState();
}

class _SideRowState extends State<_SideRow> {
  bool hover = false;
  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return MouseRegion(
      onEnter: (_) => setState(() => hover = true),
      onExit: (_) => setState(() => hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onSecondaryTapUp: widget.onMenu == null
            ? null
            : (details) => widget.onMenu!(details.globalPosition),
        child: Container(
          height: widget.subtitle == null ? 34 : 44,
          padding: const EdgeInsets.only(left: 8, right: 2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            color: widget.selected
                ? z.accent.withValues(alpha: .13)
                : hover
                ? z.raised
                : null,
          ),
          child: Row(
            children: [
              widget.leading,
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.3,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (widget.subtitle != null)
                      Text(
                        widget.subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.3,
                          color: z.muted,
                        ),
                      ),
                  ],
                ),
              ),
              if (hover && widget.onMenu != null)
                Builder(
                  builder: (context) =>
                      Act(Icons.more_horiz, 'Server actions', () {
                        final box = context.findRenderObject()! as RenderBox;
                        widget.onMenu!(
                          box.localToGlobal(box.size.bottomLeft(Offset.zero)),
                        );
                      }),
                )
              else
                ?widget.trailing,
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar({required this.model, required this.onTransfers});
  final AppModel model;
  final VoidCallback onTransfers;
  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final session = model.active;
    final style = TextStyle(fontSize: 12, color: z.muted);
    return Container(
      height: 27,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: z.surface,
        border: Border(top: BorderSide(color: z.line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              session == null
                  ? '${model.connections.length} saved server${model.connections.length == 1 ? '' : 's'}'
                  : session.connection.address,
              style: style,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          ListenableBuilder(
            listenable: model.transfers,
            builder: (context, _) {
              final job = model.transfers.current;
              if (job == null) return const SizedBox();
              return InkWell(
                onTap: onTransfers,
                child: Row(
                  children: [
                    Text(
                      '${job.label}${job.fraction == null ? '' : '  ${(job.fraction! * 100).round()}%'}',
                      style: style,
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 90,
                      child: LinearProgressIndicator(
                        value: job.fraction,
                        minHeight: 4,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(width: 16),
                  ],
                ),
              );
            },
          ),
          if (session?.monitor case final monitor? when session!.connected)
            ListenableBuilder(
              listenable: monitor,
              builder: (context, _) {
                final data = monitor.snapshot;
                final cpu = data?.cpuPercent;
                final used = data?.memoryUsed, total = data?.memoryTotal;
                return Text(
                  [
                    if (cpu != null) 'CPU ${cpu.round()}%',
                    if (used != null && total != null && total > 0)
                      'Memory ${(used / total * 100).round()}%',
                  ].join('    '),
                  style: style.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                );
              },
            ),
          if (session != null)
            ListenableBuilder(
              listenable: session.tunnels,
              builder: (context, _) => session.tunnels.activeCount == 0
                  ? const SizedBox()
                  : Padding(
                      padding: const EdgeInsets.only(left: 16),
                      child: Text(
                        '${session.tunnels.activeCount} tunnel${session.tunnels.activeCount == 1 ? '' : 's'} open',
                        style: style,
                      ),
                    ),
            ),
        ],
      ),
    );
  }
}
