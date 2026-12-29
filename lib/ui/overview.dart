import '../services/server_monitor.dart';
import '../state/server_session.dart';
import 'kit.dart';

String uptimeText(double? seconds) {
  if (seconds == null) return '–';
  final d = Duration(seconds: seconds.floor());
  return d.inDays > 0
      ? '${d.inDays} d ${d.inHours % 24} h'
      : '${d.inHours} h ${d.inMinutes % 60} min';
}

class OverviewView extends StatelessWidget {
  const OverviewView({super.key, required this.session});
  final ServerSession session;

  @override
  Widget build(BuildContext context) {
    final monitor = session.monitor;
    if (monitor == null) return const SizedBox();
    return ListenableBuilder(
      listenable: monitor,
      builder: (context, _) => _body(context, monitor),
    );
  }

  Widget _body(BuildContext context, ServerMonitor monitor) {
    final data = monitor.snapshot;
    final z = context.z;
    final small = Theme.of(context).textTheme.bodySmall!;
    if (data == null) {
      return monitor.error == null
          ? const Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          : EmptyState(
              Icons.monitor_heart_outlined,
              'No metrics from this server',
              '${monitor.error}',
              action: OutlinedButton(
                onPressed: monitor.refresh,
                child: const Text('Try again'),
              ),
            );
    }
    final memory = data.memoryUsed != null && (data.memoryTotal ?? 0) > 0
        ? data.memoryUsed! / data.memoryTotal!
        : null;
    final swapUsed = data.swapTotal == null || data.swapFree == null
        ? null
        : data.swapTotal! - data.swapFree!;
    final cores = data.cores ?? 1;
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 28),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(
                    data.hostname,
                    maxLines: 1,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (data.os.isNotEmpty) data.os,
                      data.kernel,
                      'up ${uptimeText(data.uptime)}',
                    ].join(', '),
                    style: small,
                  ),
                ],
              ),
            ),
            Act(
              monitor.paused ? Icons.play_arrow : Icons.pause,
              monitor.paused ? 'Resume metrics' : 'Pause metrics',
              () => monitor.configure(pause: !monitor.paused),
            ),
            Act(
              Icons.refresh,
              'Refresh (F5)',
              session.connected ? monitor.refresh : null,
            ),
          ],
        ),
        if (monitor.error != null || monitor.paused)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              monitor.paused
                  ? 'Paused. Showing readings from ${TimeOfDay.fromDateTime(data.time).format(context)}.'
                  : 'Showing the last good reading. ${monitor.error}',
              style: small.copyWith(color: z.warn),
            ),
          ),
        const SizedBox(height: 18),
        _grid([
          _chart(
            context,
            'CPU',
            data.cpuPercent == null ? '–' : '${data.cpuPercent!.round()}%',
            '$cores core${cores == 1 ? '' : 's'}, load ${data.load.map((v) => v.toStringAsFixed(2)).join('  ')}',
            Sparkline(
              [monitor.cpuHistory],
              maximum: 100,
              colors: [z.load((data.cpuPercent ?? 0) / 100)],
            ),
          ),
          _chart(
            context,
            'Memory',
            memory == null ? '–' : '${(memory * 100).round()}%',
            '${humanBytes(data.memoryUsed)} of ${humanBytes(data.memoryTotal)}'
                '${(data.swapTotal ?? 0) == 0 ? ', no swap' : ', swap ${humanBytes(swapUsed)} of ${humanBytes(data.swapTotal)}'}',
            Sparkline(
              [monitor.memoryHistory],
              maximum: 100,
              colors: [z.load(memory ?? 0)],
            ),
          ),
          _chart(
            context,
            'Network',
            data.receiveRate == null
                ? '–'
                : '${humanBytes(data.receiveRate)}/s',
            'received on ${data.interface ?? 'no interface'}, ${humanBytes(data.sendRate)}/s sent',
            Sparkline(
              [monitor.receiveHistory, monitor.sendHistory],
              colors: [z.accent, z.muted],
            ),
          ),
        ]),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth > 820;
            final panels = [_disks(context, data), _processes(context, data)];
            return wide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: panels[0]),
                      const SizedBox(width: 14),
                      Expanded(child: panels[1]),
                    ],
                  )
                : Column(
                    children: [
                      panels[0],
                      const SizedBox(height: 14),
                      panels[1],
                    ],
                  );
          },
        ),
      ],
    );
  }

  /// The three readings share one panel, split by rules.
  Widget _grid(List<Widget> children) => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth > 560;
      final line = BorderSide(color: context.z.line);
      return Panel(
        padding: EdgeInsets.zero,
        child: Flex(
          direction: wide ? Axis.horizontal : Axis.vertical,
          children: [
            for (final (index, child) in children.indexed)
              Flexible(
                flex: wide ? 1 : 0,
                child: Container(
                  decoration: index == 0
                      ? null
                      : BoxDecoration(
                          border: wide ? Border(left: line) : Border(top: line),
                        ),
                  child: child,
                ),
              ),
          ],
        ),
      );
    },
  );

  Widget _chart(
    BuildContext context,
    String title,
    String value,
    String detail,
    Widget chart,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: const TextStyle(
                  fontFamily: displayFont,
                  fontSize: 26,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -.5,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Tooltip(
              message: detail,
              child: Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      SizedBox(height: 60, child: chart),
    ],
  );

  Widget _disks(BuildContext context, ServerSnapshot data) {
    // Snap and container layers are always full and only add noise.
    final disks = data.disks
        .where(
          (disk) =>
              !disk.mount.startsWith('/snap') &&
              !disk.mount.contains('/docker/') &&
              disk.filesystem != 'overlay' &&
              disk.filesystem != 'efivarfs',
        )
        .toList();
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Disks', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          if (disks.isEmpty)
            Text(
              'No disks reported.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          for (final disk in disks)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          disk.mount,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: monoFont,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      Text(
                        '${humanBytes(disk.available)} free of ${humanBytes(disk.total)}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                  const SizedBox(height: 7),
                  Meter(disk.fraction),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _processes(BuildContext context, ServerSnapshot data) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Busiest processes',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            TextButton(
              onPressed: () =>
                  session.update(() => session.section = Section.processes),
              child: const Text('Show all'),
            ),
          ],
        ),
        for (final process in data.processes.take(6))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                Expanded(
                  child: Text(process.command, overflow: TextOverflow.ellipsis),
                ),
                for (final text in [
                  '${process.cpu.toStringAsFixed(1)}% CPU',
                  '${process.memory.toStringAsFixed(1)}% mem',
                ])
                  SizedBox(
                    width: 88,
                    child: Text(
                      text,
                      textAlign: TextAlign.right,
                      style: Theme.of(context).textTheme.bodySmall!.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    ),
  );
}
