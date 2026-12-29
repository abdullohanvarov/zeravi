import '../data/connection.dart';
import '../state/app_model.dart';
import 'kit.dart';
import 'logo.dart';

class HomeView extends StatefulWidget {
  const HomeView({
    super.key,
    required this.model,
    required this.onAdd,
    required this.onImport,
    required this.onMenu,
  });
  final AppModel model;
  final VoidCallback onAdd, onImport;
  final void Function(ServerConnection connection, Offset position) onMenu;
  @override
  State<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<HomeView> {
  String query = '';

  @override
  Widget build(BuildContext context) {
    final all = widget.model.connections;
    if (all.isEmpty) return _welcome();
    final needle = query.toLowerCase();
    final groups = <String, List<ServerConnection>>{};
    for (final connection in all) {
      if ('${connection.name} ${connection.host} ${connection.username} ${connection.group}'
          .toLowerCase()
          .contains(needle)) {
        (groups[connection.group] ??= []).add(connection);
      }
    }
    final names = groups.keys.toList()
      ..sort(
        (a, b) => a.isEmpty
            ? -1
            : b.isEmpty
            ? 1
            : a.toLowerCase().compareTo(b.toLowerCase()),
      );
    return ListView(
      children: [
        _banner(all.length),
        _column(
          names.isEmpty
              ? Padding(
                  padding: const EdgeInsets.only(top: 40),
                  child: EmptyState(
                    Icons.search_off,
                    'No server matches “$query”',
                    'Try part of the name, address or group.',
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final name in names) ...[
                      if (name.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(2, 4, 2, 9),
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                      _group(groups[name]!),
                      const SizedBox(height: 22),
                    ],
                  ],
                ),
        ),
      ],
    );
  }

  Widget _column(Widget child) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1040),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 24, 28, 12),
        child: child,
      ),
    ),
  );

  Widget _banner(int count) => Theme(
    data: frameTheme,
    child: Builder(
      builder: (context) {
        final z = context.z;
        return ColoredBox(
          color: z.surface,
          child: Stack(
            children: [
              Positioned.fill(
                child: TilePattern(color: z.muted.withValues(alpha: .22)),
              ),
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1040),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(28, 28, 28, 28),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          count == 1 ? '1 server' : '$count servers',
                          style: TextStyle(
                            fontFamily: displayFont,
                            fontSize: 28,
                            height: 1.2,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -.6,
                            color: z.text,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            SearchBox(
                              hint: 'Filter by name, address or group',
                              width: 300,
                              onChanged: (value) =>
                                  setState(() => query = value),
                            ),
                            FilledButton(
                              onPressed: widget.onAdd,
                              child: const Text('Add server'),
                            ),
                            OutlinedButton(
                              onPressed: widget.onImport,
                              style: OutlinedButton.styleFrom(
                                backgroundColor: z.surface,
                              ),
                              child: const Text('Import from SSH config'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );

  Widget _welcome() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          children: [
            const ZLogo(size: 84),
            const SizedBox(height: 22),
            Text(
              'Add your first server',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              'Save a server once, then open files, terminals, services and logs from one window. Hosts you already use can be imported from ~/.ssh/config.',
              textAlign: TextAlign.center,
              style: TextStyle(color: context.z.muted),
            ),
            const SizedBox(height: 20),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                FilledButton(
                  onPressed: widget.onAdd,
                  child: const Text('Add server'),
                ),
                OutlinedButton(
                  onPressed: widget.onImport,
                  child: const Text('Import from SSH config'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  Widget _group(List<ServerConnection> connections) {
    final z = context.z;
    return Material(
      color: z.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: BorderSide(color: z.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final (index, connection) in connections.indexed) ...[
            if (index > 0) const Divider(),
            _row(connection),
          ],
        ],
      ),
    );
  }

  Widget _row(ServerConnection connection) {
    final z = context.z;
    final model = widget.model;
    final session = model.sessions[connection.id];
    final busy = model.isConnecting(connection.id);
    final tint = connection.label == ServerLabel.none
        ? z.accent
        : z.label(connection.label);
    final letters = connection.name.characters.take(2).toString();
    final address = Text(
      connection.address,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontFamily: monoFont, fontSize: 12, color: z.muted),
    );
    final status = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (busy)
          const SizedBox(
            width: 10,
            height: 10,
            child: CircularProgressIndicator(strokeWidth: 1.6),
          )
        else if (session != null)
          StatusDot(z.good),
        if (busy || session != null) const SizedBox(width: 7),
        Flexible(
          child: Text(
            busy
                ? 'Connecting…'
                : session != null
                ? 'Open now'
                : lastUsedText(connection.lastUsed),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: session != null ? z.good : z.muted,
            ),
          ),
        ),
      ],
    );
    return InkWell(
      key: ValueKey('server-${connection.id}'),
      hoverColor: z.raised.withValues(alpha: .6),
      onTap: busy ? null : () => model.connect(connection),
      onSecondaryTapUp: (details) =>
          widget.onMenu(connection, details.globalPosition),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 11, 10, 11),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth > 620;
            return Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: tint.withValues(alpha: .15),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    letters,
                    style: TextStyle(
                      fontFamily: displayFont,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: tint,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  flex: 3,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              connection.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                          if (connection.favorite) ...[
                            const SizedBox(width: 6),
                            Icon(Icons.star, size: 14, color: z.warn),
                          ],
                        ],
                      ),
                      if (!wide) ...[const SizedBox(height: 2), address],
                    ],
                  ),
                ),
                if (wide) ...[
                  const SizedBox(width: 16),
                  Expanded(flex: 3, child: address),
                  const SizedBox(width: 16),
                  SizedBox(width: 130, child: status),
                ] else ...[
                  const SizedBox(width: 12),
                  Flexible(child: status),
                  const SizedBox(width: 8),
                ],
                Builder(
                  builder: (context) =>
                      Act(Icons.more_horiz, 'Server actions', () {
                        final box = context.findRenderObject()! as RenderBox;
                        widget.onMenu(
                          connection,
                          box.localToGlobal(box.size.bottomLeft(Offset.zero)),
                        );
                      }),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

String lastUsedText(int milliseconds) {
  if (milliseconds == 0) return 'Not opened yet';
  final ago = DateTime.now().difference(
    DateTime.fromMillisecondsSinceEpoch(milliseconds),
  );
  if (ago.inMinutes < 1) return 'Opened just now';
  if (ago.inHours < 1) return 'Opened ${ago.inMinutes} min ago';
  if (ago.inDays < 1) return 'Opened ${ago.inHours} h ago';
  return 'Opened ${ago.inDays} day${ago.inDays == 1 ? '' : 's'} ago';
}
