import '../data/connection.dart';
import '../state/app_model.dart';
import 'kit.dart';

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
    if (all.isEmpty) {
      return EmptyState(
        Icons.dns_outlined,
        'Add your first server',
        'Save a server once, then open files, terminals, services and logs from one window. Hosts you already use can be imported from ~/.ssh/config.',
        action: Wrap(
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
      );
    }
    final needle = query.toLowerCase();
    final shown = all
        .where(
          (c) => '${c.name} ${c.host} ${c.username} ${c.group}'
              .toLowerCase()
              .contains(needle),
        )
        .toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(28, 24, 28, 28),
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 24,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Servers', style: Theme.of(context).textTheme.titleLarge),
            Wrap(
              spacing: 10,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SearchBox(
                  hint: 'Filter servers',
                  onChanged: (value) => setState(() => query = value),
                ),
                OutlinedButton(
                  onPressed: widget.onImport,
                  child: const Text('Import'),
                ),
                FilledButton(
                  onPressed: widget.onAdd,
                  child: const Text('Add server'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 22),
        if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 40),
            child: EmptyState(
              Icons.search_off,
              'No server matches “$query”',
              'Try part of the name, address or group.',
            ),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = (constraints.maxWidth / 300).floor().clamp(1, 5);
              final width =
                  (constraints.maxWidth - (columns - 1) * 12) / columns;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final connection in shown)
                    SizedBox(width: width, child: _card(connection)),
                ],
              );
            },
          ),
      ],
    );
  }

  Widget _card(ServerConnection connection) {
    final z = context.z;
    final model = widget.model;
    final session = model.sessions[connection.id];
    final busy = model.isConnecting(connection.id);
    return Material(
      color: z.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: z.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        hoverColor: z.raised.withValues(alpha: .6),
        onTap: busy ? null : () => model.connect(connection),
        onSecondaryTapUp: (details) =>
            widget.onMenu(connection, details.globalPosition),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (connection.favorite) ...[
                    Icon(Icons.star, size: 15, color: z.warn),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: Text(
                      connection.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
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
              ),
              const SizedBox(height: 2),
              Text(
                connection.address,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: monoFont,
                  fontSize: 12,
                  color: z.muted,
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      busy
                          ? 'Connecting…'
                          : session != null
                          ? 'Open now'
                          : lastUsedText(connection.lastUsed),
                      style: TextStyle(
                        fontSize: 12,
                        color: session != null ? z.good : z.muted,
                      ),
                    ),
                  ),
                  if (connection.group.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Pill(connection.group, z.label(connection.label)),
                    )
                  else if (connection.label != ServerLabel.none)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: StatusDot(z.label(connection.label)),
                    ),
                ],
              ),
            ],
          ),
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
