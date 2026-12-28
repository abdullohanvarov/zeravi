import 'dart:io';

import '../data/connection.dart';
import '../services/server_admin.dart';
import '../state/app_model.dart';
import '../state/server_session.dart';
import 'admin_views.dart';
import 'kit.dart';
import 'session_view.dart' show Notify;

class NetworkView extends StatefulWidget {
  const NetworkView({
    super.key,
    required this.model,
    required this.session,
    required this.onMessage,
  });
  final AppModel model;
  final ServerSession session;
  final Notify onMessage;
  @override
  State<NetworkView> createState() => _NetworkViewState();
}

class _NetworkViewState
    extends RemoteListState<NetworkView, List<ListeningPort>> {
  @override
  ServerSession get session => widget.session;
  @override
  Notify get notify => widget.onMessage;
  @override
  Future<List<ListeningPort>> fetch(ServerAdmin admin) => admin.ports();

  late List<TunnelConfig> tunnels = read();
  List<TunnelConfig> read() =>
      widget.model.store.tunnels(session.connection.id);

  Future<void> edit({TunnelConfig? config, int? remotePort}) async {
    final result = await showDialog<TunnelConfig>(
      context: context,
      builder: (_) => _TunnelDialog(session.connection.id, config, remotePort),
    );
    if (result == null) return;
    if (config != null) await session.tunnels.stop(config.id);
    widget.model.store.saveTunnel(result);
    if (mounted) setState(() => tunnels = read());
    if (config == null) await toggle(result);
  }

  Future<void> toggle(TunnelConfig config) async {
    if (session.tunnels.isActive(config.id)) {
      await session.tunnels.stop(config.id);
      return;
    }
    if (session.remote case final remote?) {
      await session.tunnels.start(config, remote);
    }
  }

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final small = Theme.of(context).textTheme.bodySmall!;
    final shown = (data ?? const <ListeningPort>[])
        .where(
          (port) => '${port.port} ${port.process} ${port.address}'
              .toLowerCase()
              .contains(query),
        )
        .toList();
    return ListView(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 16, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Tunnels',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              OutlinedButton(onPressed: edit, child: const Text('New tunnel')),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Text(
            'Use a private port on the server, such as a database, as if it ran on this computer.',
            style: small,
          ),
        ),
        const Divider(),
        ListenableBuilder(
          listenable: session.tunnels,
          builder: (context, _) => Column(
            children: [
              if (tunnels.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    'No tunnels yet. Create one, or choose Forward next to a port below.',
                    style: small,
                  ),
                ),
              for (final config in tunnels) _tunnel(config, z, small),
            ],
          ),
        ),
        const Divider(),
        toolbar('Listening ports', data == null ? '' : '${data!.length}'),
        const Divider(),
        if (data == null && error != null)
          Padding(
            padding: const EdgeInsets.all(20),
            child: SizedBox(height: 180, child: failure()),
          ),
        for (final port in shown)
          HoverRow(
            child: Row(
              children: [
                SizedBox(
                  width: 70,
                  child: Text(
                    '${port.port}',
                    style: const TextStyle(fontFamily: monoFont),
                  ),
                ),
                SizedBox(width: 50, child: Text(port.protocol, style: small)),
                Expanded(
                  child: Text(
                    port.process.isEmpty ? 'Unknown process' : port.process,
                    overflow: TextOverflow.ellipsis,
                    style: port.process.isEmpty ? small : null,
                  ),
                ),
                Tooltip(
                  message: port.public
                      ? 'Reachable from other machines, bound to ${port.address}'
                      : 'Reachable on the server only, bound to ${port.address}',
                  child: Text(port.public ? 'Public' : 'Local', style: small),
                ),
                const SizedBox(width: 10),
                TextButton(
                  onPressed: port.protocol.startsWith('tcp')
                      ? () => edit(remotePort: port.port)
                      : null,
                  child: const Text('Forward'),
                ),
              ],
            ),
          ),
        const SizedBox(height: 20),
      ],
    );
  }

  Widget _tunnel(TunnelConfig config, ZColors z, TextStyle small) {
    final active = session.tunnels.isActive(config.id);
    final error = session.tunnels.error(config.id);
    final web = {
      80,
      443,
      3000,
      5000,
      5173,
      8000,
      8080,
      8443,
      9000,
    }.contains(config.remotePort);
    final count = session.tunnels.connections(config.id);
    return HoverRow(
      height: 50,
      child: Row(
        children: [
          Switch(
            value: active,
            onChanged: session.connected ? (_) => toggle(config) : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(config.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(
                  error ??
                      'localhost:${config.localPort} to ${config.remoteHost}:${config.remotePort}'
                          '${active ? ', $count connection${count == 1 ? '' : 's'}' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: small.copyWith(color: error == null ? null : z.bad),
                ),
              ],
            ),
          ),
          if (active && web)
            Act(
              Icons.open_in_browser,
              'Open in browser',
              () => Process.run('xdg-open', [
                'http${{443, 8443}.contains(config.remotePort) ? 's' : ''}://localhost:${config.localPort}',
              ]),
            ),
          Act(Icons.edit_outlined, 'Edit tunnel', () => edit(config: config)),
          Act(Icons.delete_outline, 'Delete tunnel', () async {
            if (!await confirmDialog(
              context,
              'Delete ${config.name}?',
              'Programs using localhost:${config.localPort} lose their connection.',
              action: 'Delete',
              danger: true,
            )) {
              return;
            }
            await session.tunnels.stop(config.id);
            widget.model.store.deleteTunnel(config.id);
            if (mounted) setState(() => tunnels = read());
          }),
        ],
      ),
    );
  }
}

class _TunnelDialog extends StatefulWidget {
  const _TunnelDialog(this.connectionId, this.config, this.remotePort);
  final String connectionId;
  final TunnelConfig? config;
  final int? remotePort;
  @override
  State<_TunnelDialog> createState() => _TunnelDialogState();
}

class _TunnelDialogState extends State<_TunnelDialog> {
  final form = GlobalKey<FormState>();
  late final config = widget.config;
  late final int? _port = config?.remotePort ?? widget.remotePort;
  late final name = TextEditingController(
    text: config?.name ?? (_port == null ? '' : _known[_port] ?? 'Port $_port'),
  );
  late final local = TextEditingController(
    text:
        '${config?.localPort ?? (_port == null
                ? ''
                : _port < 1024
                ? _port + 8000
                : _port)}',
  );
  late final host = TextEditingController(
    text: config?.remoteHost ?? '127.0.0.1',
  );
  late final remote = TextEditingController(text: '${_port ?? ''}');
  late bool auto = config?.autoStart ?? false;

  static const _known = {
    80: 'Web server',
    443: 'Web server (TLS)',
    3306: 'MySQL',
    5432: 'PostgreSQL',
    6379: 'Redis',
    27017: 'MongoDB',
  };

  @override
  void dispose() {
    for (final c in [name, local, host, remote]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(config == null ? 'New tunnel' : 'Edit tunnel'),
    content: SizedBox(
      width: 420,
      child: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 6),
            TextFormField(
              controller: name,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Name'),
              validator: (v) =>
                  v == null || v.trim().isEmpty ? 'Name this tunnel' : null,
            ),
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextFormField(
                    controller: host,
                    decoration: const InputDecoration(
                      labelText: 'Host, as seen by the server',
                    ),
                    validator: validateHost,
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 110,
                  child: TextFormField(
                    controller: remote,
                    decoration: const InputDecoration(labelText: 'Server port'),
                    validator: validatePort,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: local,
              decoration: const InputDecoration(
                labelText: 'Port on this computer',
                helperText: 'Only programs on this computer can reach it.',
              ),
              validator: validatePort,
            ),
            CheckboxListTile(
              value: auto,
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Open whenever I connect'),
              onChanged: (value) => setState(() => auto = value ?? false),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (!form.currentState!.validate()) return;
          Navigator.pop(
            context,
            TunnelConfig(
              id: config?.id ?? newId(),
              connectionId: widget.connectionId,
              name: name.text.trim(),
              localPort: int.parse(local.text),
              remoteHost: host.text.trim(),
              remotePort: int.parse(remote.text),
              autoStart: auto,
            ),
          );
        },
        child: Text(config == null ? 'Create and open' : 'Save tunnel'),
      ),
    ],
  );
}
