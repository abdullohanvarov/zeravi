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
import 'logo.dart';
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
            Icons.data_object,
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
      Command(Icons.data_object, 'Manage snippets', openSnippets),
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
      return CallbackShortcuts(
        bindings: shortcuts,
        child: Focus(
          autofocus: true,
          child: Scaffold(
            body: Column(
              children: [
                _topBar(),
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
                // The server list needs no status, unless something is copying.
                ListenableBuilder(
                  listenable: model.transfers,
                  builder: (context, _) =>
                      model.active == null && model.transfers.current == null
                      ? const SizedBox()
                      : _StatusBar(
                          model: model,
                          onTransfers: () =>
                              setState(() => showTransfers = !showTransfers),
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
          ),
        ),
    ],
  );

  /// Open servers are tabs here; every saved server is listed on the first one.
  Widget _topBar() {
    final page = context.z;
    final wide = MediaQuery.sizeOf(context).width >= 980;
    return Theme(
      data: frameTheme,
      child: Container(
        height: 46,
        color: ZColors.frame.surface,
        padding: const EdgeInsets.only(left: 8, right: 8),
        child: Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _TopTab(
                      // The page below this tab starts with the lapis banner.
                      page: ZColors.frame,
                      selected: model.active == null,
                      tooltip: 'All servers',
                      leading: const ZLogo(size: 26),
                      title: 'Servers',
                      onTap: () => model.show(null),
                    ),
                    for (final session in model.sessions.values)
                      _TopTab(
                        key: ValueKey('tab-${session.connection.id}'),
                        page: page,
                        selected: session.connection.id == model.activeId,
                        tooltip: session.connection.address,
                        leading: _SessionDot(session),
                        title: session.connection.name,
                        stripe: session.connection.label == ServerLabel.none
                            ? null
                            : (session.connection.id == model.activeId
                                      ? page
                                      : ZColors.frame)
                                  .label(session.connection.label),
                        onTap: () => model.show(session.connection.id),
                        onMenu: (position) =>
                            serverMenu(session.connection, position),
                        onClose: () => disconnect(session),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            if (wide)
              Builder(
                builder: (context) => OutlinedButton(
                  onPressed: openPalette,
                  style: OutlinedButton.styleFrom(
                    fixedSize: const Size(216, 30),
                    minimumSize: const Size(0, 30),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    foregroundColor: context.z.muted,
                    backgroundColor: context.z.canvas,
                    side: BorderSide.none,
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
              )
            else
              Act(Icons.search, 'Go to anything (Ctrl+K)', openPalette),
            const SizedBox(width: 6),
            Act(Icons.data_object, 'Snippets', openSnippets),
            Act(
              Icons.swap_vert,
              'Transfers',
              () => setState(() => showTransfers = !showTransfers),
              selected: showTransfers,
            ),
            Act(Icons.contrast, 'Toggle light / dark theme', toggleTheme),
            Act(Icons.settings_outlined, 'Settings (Ctrl+,)', openSettings),
          ],
        ),
      ),
    );
  }
}

class _SessionDot extends StatelessWidget {
  const _SessionDot(this.session);
  final ServerSession session;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) => StatusDot(switch (session.status) {
      SessionStatus.connected => context.z.good,
      SessionStatus.reconnecting || SessionStatus.connecting => context.z.warn,
      SessionStatus.disconnected => context.z.bad,
    }),
  );
}

/// A tab on the lapis bar. The selected one takes the colours of the [page]
/// below, so the two read as one sheet.
class _TopTab extends StatefulWidget {
  const _TopTab({
    super.key,
    required this.page,
    required this.selected,
    required this.tooltip,
    required this.leading,
    required this.title,
    required this.onTap,
    this.stripe,
    this.onMenu,
    this.onClose,
  });
  final ZColors page;
  final bool selected;
  final String tooltip, title;
  final Widget leading;
  final Color? stripe;
  final VoidCallback onTap;
  final ValueChanged<Offset>? onMenu;
  final VoidCallback? onClose;
  @override
  State<_TopTab> createState() => _TopTabState();
}

class _TopTabState extends State<_TopTab> {
  bool hover = false;
  @override
  Widget build(BuildContext context) {
    final page = widget.page;
    final text = widget.selected ? page.text : ZColors.frame.text;
    final tab = Container(
      height: 40,
      constraints: const BoxConstraints(maxWidth: 220),
      padding: EdgeInsets.only(
        left: widget.onClose == null ? 8 : 12,
        right: widget.onClose == null ? 14 : 4,
      ),
      decoration: BoxDecoration(
        color: widget.selected
            ? page == ZColors.frame
                  ? page.raised
                  : page.surface
            : hover
            ? ZColors.frame.raised
            : null,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          widget.leading,
          const SizedBox(width: 9),
          Flexible(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.3,
                    fontWeight: FontWeight.w500,
                    color: text,
                  ),
                ),
                if (widget.stripe != null)
                  Container(
                    height: 2,
                    width: 22,
                    margin: const EdgeInsets.only(top: 2),
                    color: widget.stripe,
                  ),
              ],
            ),
          ),
          if (widget.onClose != null) ...[
            const SizedBox(width: 4),
            Transform.scale(
              scale: .82,
              child: Act(
                Icons.close,
                'Disconnect ${widget.title}',
                widget.onClose,
                color: widget.selected ? page.muted : ZColors.frame.muted,
              ),
            ),
          ],
        ],
      ),
    );
    return MouseRegion(
      onEnter: (_) => setState(() => hover = true),
      onExit: (_) => setState(() => hover = false),
      child: Tooltip(
        message: widget.tooltip,
        child: Semantics(
          button: true,
          selected: widget.selected,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            onSecondaryTapUp: widget.onMenu == null
                ? null
                : (details) => widget.onMenu!(details.globalPosition),
            child: Padding(
              padding: const EdgeInsets.only(top: 6, right: 2),
              child: widget.selected
                  // Status and close icons sit on the page colour here.
                  ? Theme(
                      data: Theme.of(context).copyWith(extensions: [page]),
                      child: tab,
                    )
                  : tab,
            ),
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
          if (session != null && session.connection.group.isNotEmpty) ...[
            Text(
              session.connection.group,
              style: style.copyWith(
                fontWeight: FontWeight.w600,
                color: z.label(session.connection.label),
              ),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Text(
              session?.connection.address ?? '',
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
          if (session?.monitor case final monitor?
              when session!.connected && session.section != Section.overview)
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
