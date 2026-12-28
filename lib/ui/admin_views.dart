import 'package:flutter/services.dart';

import '../services/remote_session.dart' show friendlyError;
import '../services/server_admin.dart';
import '../services/server_monitor.dart';
import '../state/server_session.dart';
import 'kit.dart';
import 'session_view.dart' show Notify;

typedef RunInTerminal = void Function(String command, String title);

/// Loads a list over SSH and keeps the last result while refreshing.
abstract class RemoteListState<W extends StatefulWidget, T> extends State<W> {
  ServerSession get session;
  Notify get notify;
  Future<T> fetch(ServerAdmin admin);

  T? data;
  String? error;
  bool loading = false;
  final busy = <String>{};
  String query = '';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (loading || !session.connected) return;
    setState(() => loading = true);
    try {
      final next = await fetch(session.admin);
      if (mounted) {
        setState(() {
          data = next;
          error = null;
        });
      }
    } catch (failure) {
      if (mounted) setState(() => error = friendlyError(failure));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  /// Runs one change for [id], then reloads the list.
  Future<void> act(
    String id,
    String done,
    Future<void> Function(ServerAdmin admin) change,
  ) async {
    if (!session.connected || !busy.add(id)) return;
    setState(() {});
    try {
      await change(session.admin);
      notify(done);
    } catch (failure) {
      notify(friendlyError(failure), error: true);
    } finally {
      busy.remove(id);
      if (mounted) {
        setState(() {});
        await load();
      }
    }
  }

  Widget toolbar(String title, String count, {List<Widget> extra = const []}) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
        child: Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            Text(count, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(width: 6),
            SearchBox(
              hint: 'Filter',
              width: 190,
              onChanged: (value) => setState(() => query = value.toLowerCase()),
            ),
            ...extra,
            loading
                ? const SizedBox(
                    width: 30,
                    height: 30,
                    child: Padding(
                      padding: EdgeInsets.all(7),
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : Act(Icons.refresh, 'Refresh', load),
          ],
        ),
      );

  Widget failure() => EmptyState(
    Icons.error_outline,
    'This list could not be loaded',
    error ?? 'Not connected.',
    action: OutlinedButton(onPressed: load, child: const Text('Try again')),
  );
}

Widget _cell(
  String text,
  double width,
  BuildContext context, {
  bool right = false,
}) => SizedBox(
  width: width,
  child: Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    textAlign: right ? TextAlign.right : TextAlign.left,
    style: TextStyle(
      fontSize: 12,
      color: context.z.muted,
      fontFeatures: const [FontFeature.tabularFigures()],
    ),
  ),
);

Future<void> showLogs(
  BuildContext context,
  String title,
  Future<String> Function() read, {
  VoidCallback? onFollow,
}) => showDialog<void>(
  context: context,
  builder: (_) => _LogDialog(title, read, onFollow),
);

class _LogDialog extends StatefulWidget {
  const _LogDialog(this.title, this.read, this.onFollow);
  final String title;
  final Future<String> Function() read;
  final VoidCallback? onFollow;
  @override
  State<_LogDialog> createState() => _LogDialogState();
}

class _LogDialogState extends State<_LogDialog> {
  List<String>? lines;
  String? error;
  String query = '';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() => lines = error = null);
    try {
      final text = await widget.read();
      // Colour codes are noise outside a terminal.
      final clean = text.replaceAll(RegExp(r'\x1b\[[0-9;?]*[a-zA-Z]'), '');
      if (mounted) setState(() => lines = clean.trimRight().split('\n'));
    } catch (failure) {
      if (mounted) setState(() => error = friendlyError(failure));
    }
  }

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final shown = lines
        ?.where((line) => line.toLowerCase().contains(query))
        .toList();
    return Dialog(
      insetPadding: const EdgeInsets.all(40),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 1040,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 10, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  SearchBox(
                    hint: 'Filter lines',
                    onChanged: (value) =>
                        setState(() => query = value.toLowerCase()),
                  ),
                  const SizedBox(width: 8),
                  if (widget.onFollow != null)
                    TextButton(
                      onPressed: () {
                        Navigator.pop(context);
                        widget.onFollow!();
                      },
                      child: const Text('Follow in terminal'),
                    ),
                  Act(
                    Icons.copy,
                    'Copy shown lines',
                    shown == null
                        ? null
                        : () => Clipboard.setData(
                            ClipboardData(text: shown.join('\n')),
                          ),
                  ),
                  Act(Icons.refresh, 'Reload', load),
                  Act(Icons.close, 'Close', () => Navigator.pop(context)),
                ],
              ),
            ),
            const Divider(),
            Expanded(
              child: ColoredBox(
                color: z.canvas,
                child: error != null
                    ? EmptyState(
                        Icons.error_outline,
                        'Logs could not be read',
                        error!,
                      )
                    : shown == null
                    ? const Center(child: CircularProgressIndicator())
                    : SelectionArea(
                        child: Align(
                          alignment: Alignment.topLeft,
                          child: ListView.builder(
                            // Newest lines sit at the bottom, like a terminal.
                            reverse: true,
                            shrinkWrap: shown.length < 100,
                            padding: const EdgeInsets.all(14),
                            itemCount: shown.length,
                            itemBuilder: (_, i) {
                              final line = shown[shown.length - 1 - i];
                              final alarming = RegExp(
                                r'\b(error|fatal|failed|panic|exception)\b',
                                caseSensitive: false,
                              ).hasMatch(line);
                              return Text(
                                line,
                                style: TextStyle(
                                  fontFamily: monoFont,
                                  fontSize: 12,
                                  height: 1.5,
                                  color: alarming ? z.bad : z.text,
                                ),
                              );
                            },
                          ),
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// Processes ---------------------------------------------------------------

class ProcessesView extends StatefulWidget {
  const ProcessesView({
    super.key,
    required this.session,
    required this.onMessage,
  });
  final ServerSession session;
  final Notify onMessage;
  @override
  State<ProcessesView> createState() => _ProcessesViewState();
}

class _ProcessesViewState extends State<ProcessesView> {
  String query = '';
  bool byMemory = false;

  Future<void> stop(ProcessUsage process, {required bool force}) async {
    if (!await confirmDialog(
      context,
      '${force ? 'Force stop' : 'Stop'} ${process.command}?',
      force
          ? 'Process ${process.pid} ends immediately and cannot save its work.'
          : 'Process ${process.pid} is asked to finish and exit.',
      action: force ? 'Force stop' : 'Stop process',
      danger: true,
    )) {
      return;
    }
    if (!widget.session.connected) return;
    try {
      await widget.session.admin.kill(process.pid, force: force);
      widget.onMessage('Signal sent to ${process.command}.');
      await widget.session.monitor?.refresh();
    } catch (error) {
      widget.onMessage(friendlyError(error), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final monitor = widget.session.monitor;
    if (monitor == null) return const SizedBox();
    return ListenableBuilder(
      listenable: monitor,
      builder: (context, _) {
        final all = monitor.snapshot?.processes ?? const <ProcessUsage>[];
        final shown =
            all
                .where(
                  (p) => '${p.command} ${p.user} ${p.pid}'
                      .toLowerCase()
                      .contains(query),
                )
                .toList()
              ..sort(
                (a, b) => byMemory
                    ? b.memory.compareTo(a.memory)
                    : b.cpu.compareTo(a.cpu),
              );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
              child: Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Processes',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  SearchBox(
                    hint: 'Name, user or PID',
                    width: 190,
                    onChanged: (value) =>
                        setState(() => query = value.toLowerCase()),
                  ),
                  SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: false, label: Text('CPU')),
                      ButtonSegment(value: true, label: Text('Memory')),
                    ],
                    selected: {byMemory},
                    onSelectionChanged: (value) =>
                        setState(() => byMemory = value.first),
                  ),
                ],
              ),
            ),
            const Divider(),
            Expanded(
              child: shown.isEmpty
                  ? const EmptyState(
                      Icons.memory,
                      'No processes to show',
                      'Change the filter, or wait for the next reading.',
                    )
                  : LayoutBuilder(
                      builder: (context, constraints) => ListView.builder(
                        itemExtent: 36,
                        itemCount: shown.length,
                        itemBuilder: (context, i) {
                          final process = shown[i];
                          return HoverRow(
                            height: 36,
                            child: Row(
                              children: [
                                _cell('${process.pid}', 64, context),
                                Expanded(
                                  child: Text(
                                    process.command,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (constraints.maxWidth > 560)
                                  _cell(process.user, 90, context),
                                _cell(
                                  '${process.cpu.toStringAsFixed(1)}% CPU',
                                  82,
                                  context,
                                  right: true,
                                ),
                                _cell(
                                  '${process.memory.toStringAsFixed(1)}% mem',
                                  82,
                                  context,
                                  right: true,
                                ),
                                const SizedBox(width: 8),
                                Act(
                                  Icons.stop_circle_outlined,
                                  'Stop',
                                  () => stop(process, force: false),
                                ),
                                Act(
                                  Icons.dangerous_outlined,
                                  'Force stop',
                                  () => stop(process, force: true),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }
}

// Services ----------------------------------------------------------------

class ServicesView extends StatefulWidget {
  const ServicesView({
    super.key,
    required this.session,
    required this.onMessage,
    required this.onTerminal,
  });
  final ServerSession session;
  final Notify onMessage;
  final RunInTerminal onTerminal;
  @override
  State<ServicesView> createState() => _ServicesViewState();
}

class _ServicesViewState
    extends RemoteListState<ServicesView, List<ServiceUnit>> {
  String state = 'all';
  @override
  ServerSession get session => widget.session;
  @override
  Notify get notify => widget.onMessage;
  @override
  Future<List<ServiceUnit>> fetch(ServerAdmin admin) => admin.services();

  Future<void> change(ServiceUnit unit, ServiceAction action) async {
    final label = unit.name.replaceFirst('.service', '');
    final risky = {
      ServiceAction.stop,
      ServiceAction.restart,
      ServiceAction.disable,
    }.contains(action);
    final ssh = RegExp(
      r'^(ssh|sshd|network|networking|systemd-networkd|NetworkManager)$',
    ).hasMatch(label);
    if (risky &&
        !await confirmDialog(
          context,
          '${action.name[0].toUpperCase()}${action.name.substring(1)} $label?',
          ssh
              ? 'This service keeps your connection to the server alive. You may lock yourself out.'
              : action == ServiceAction.disable
              ? 'It will no longer start when the server boots.'
              : 'Anything using this service is interrupted.',
          action: '${action.name[0].toUpperCase()}${action.name.substring(1)}',
          danger: true,
        )) {
      return;
    }
    const past = {
      ServiceAction.start: 'started',
      ServiceAction.stop: 'stopped',
      ServiceAction.restart: 'restarted',
      ServiceAction.enable: 'enabled at boot',
      ServiceAction.disable: 'disabled at boot',
    };
    await act(
      unit.name,
      '$label ${past[action]}.',
      (admin) => admin.service(action, unit.name),
    );
  }

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final all = data ?? const <ServiceUnit>[];
    final shown = all
        .where(
          (unit) =>
              '${unit.name} ${unit.description}'.toLowerCase().contains(
                query,
              ) &&
              (state == 'all' ||
                  (state == 'running' && unit.running) ||
                  (state == 'failed' && unit.failed)),
        )
        .toList();
    final failed = all.where((unit) => unit.failed).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        toolbar(
          'Services',
          data == null
              ? ''
              : '${all.where((unit) => unit.running).length} running${failed > 0 ? ', $failed failed' : ''}',
          extra: [
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'all', label: Text('All')),
                ButtonSegment(value: 'running', label: Text('Running')),
                ButtonSegment(value: 'failed', label: Text('Failed')),
              ],
              selected: {state},
              onSelectionChanged: (value) =>
                  setState(() => state = value.first),
            ),
          ],
        ),
        const Divider(),
        Expanded(
          child: data == null
              ? (error == null ? const SizedBox() : failure())
              : shown.isEmpty
              ? EmptyState(
                  Icons.settings_suggest_outlined,
                  state == 'failed' && query.isEmpty
                      ? 'No failed services'
                      : 'No services match',
                  state == 'failed' && query.isEmpty
                      ? 'Everything systemd manages is healthy.'
                      : 'Change the filter to see more.',
                )
              : ListView.builder(
                  itemExtent: 46,
                  itemCount: shown.length,
                  itemBuilder: (context, i) => _row(shown[i], z),
                ),
        ),
      ],
    );
  }

  Widget _row(ServiceUnit unit, ZColors z) {
    final label = unit.name.replaceFirst('.service', '');
    final working = busy.contains(unit.name);
    return HoverRow(
      height: 46,
      child: Row(
        children: [
          StatusDot(
            unit.failed
                ? z.bad
                : unit.running
                ? z.good
                : z.muted,
            hollow: !unit.running && !unit.failed,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(
                  unit.description,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, height: 1.3, color: z.muted),
                ),
              ],
            ),
          ),
          _cell(unit.failed ? 'failed' : unit.sub, 74, context),
          if (working)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 22),
              child: SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else ...[
            unit.running
                ? Act(
                    Icons.stop,
                    'Stop $label',
                    () => change(unit, ServiceAction.stop),
                  )
                : Act(
                    Icons.play_arrow,
                    'Start $label',
                    () => change(unit, ServiceAction.start),
                  ),
            Act(
              Icons.restart_alt,
              'Restart $label',
              () => change(unit, ServiceAction.restart),
            ),
          ],
          Act(
            Icons.article_outlined,
            'Logs of $label',
            session.connected
                ? () => showLogs(
                    context,
                    '$label logs',
                    () => session.admin.serviceLogs(unit.name),
                    onFollow: () => widget.onTerminal(
                      session.admin.followServiceCommand(unit.name),
                      '$label logs',
                    ),
                  )
                : null,
          ),
          PopupMenuButton<String>(
            tooltip: 'More for $label',
            iconSize: 17,
            iconColor: z.muted,
            padding: EdgeInsets.zero,
            onSelected: (value) => value == 'status'
                ? widget.onTerminal('systemctl status ${unit.name}', label)
                : change(unit, ServiceAction.values.byName(value)),
            itemBuilder: (_) => [
              menuItem('enable', Icons.toggle_on_outlined, 'Start at boot'),
              menuItem(
                'disable',
                Icons.toggle_off_outlined,
                'Do not start at boot',
              ),
              menuItem('status', Icons.terminal, 'Show status in terminal'),
            ],
          ),
        ],
      ),
    );
  }
}

// Containers --------------------------------------------------------------

class ContainersView extends StatefulWidget {
  const ContainersView({
    super.key,
    required this.session,
    required this.onMessage,
    required this.onTerminal,
  });
  final ServerSession session;
  final Notify onMessage;
  final RunInTerminal onTerminal;
  @override
  State<ContainersView> createState() => _ContainersViewState();
}

class _ContainersViewState
    extends RemoteListState<ContainersView, List<ContainerInfo>?> {
  bool missing = false;
  @override
  ServerSession get session => widget.session;
  @override
  Notify get notify => widget.onMessage;
  @override
  Future<List<ContainerInfo>?> fetch(ServerAdmin admin) async {
    final result = await admin.containers();
    missing = result == null;
    return result;
  }

  Future<void> change(ContainerInfo item, ContainerAction action) async {
    if (action != ContainerAction.start &&
        !await confirmDialog(
          context,
          '${action == ContainerAction.stop ? 'Stop' : 'Restart'} ${item.name}?',
          'Anything using this container is interrupted.',
          action: action == ContainerAction.stop ? 'Stop' : 'Restart',
          danger: true,
        )) {
      return;
    }
    const past = {
      ContainerAction.start: 'started',
      ContainerAction.stop: 'stopped',
      ContainerAction.restart: 'restarted',
    };
    await act(
      item.id,
      '${item.name} ${past[action]}.',
      (admin) => admin.container(action, item.id),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = data ?? const <ContainerInfo>[];
    final shown = all
        .where((c) => '${c.name} ${c.image}'.toLowerCase().contains(query))
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        toolbar(
          'Containers',
          data == null
              ? ''
              : '${all.where((c) => c.running).length} of ${all.length} running',
        ),
        const Divider(),
        Expanded(
          child: missing
              ? const EmptyState(
                  Icons.view_in_ar_outlined,
                  'Docker is not installed here',
                  'Containers appear once Docker is available on this server.',
                )
              : data == null
              ? (error == null ? const SizedBox() : failure())
              : shown.isEmpty
              ? EmptyState(
                  Icons.view_in_ar_outlined,
                  all.isEmpty ? 'No containers yet' : 'No containers match',
                  all.isEmpty
                      ? 'Containers you create on this server show up here.'
                      : 'Change the filter to see more.',
                )
              : ListView.builder(
                  itemExtent: 48,
                  itemCount: shown.length,
                  itemBuilder: (context, i) => _row(shown[i]),
                ),
        ),
      ],
    );
  }

  Widget _row(ContainerInfo item) {
    final z = context.z;
    return HoverRow(
      height: 48,
      child: Row(
        children: [
          StatusDot(
            item.running
                ? z.good
                : item.state == 'restarting' || item.state == 'dead'
                ? z.bad
                : z.muted,
            hollow: item.state == 'exited' || item.state == 'created',
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(
                  item.ports.isEmpty
                      ? item.image
                      : '${item.image}, ${item.ports}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, height: 1.3, color: z.muted),
                ),
              ],
            ),
          ),
          _cell(item.status, 130, context),
          if (busy.contains(item.id))
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 22),
              child: SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else ...[
            item.running
                ? Act(
                    Icons.stop,
                    'Stop ${item.name}',
                    () => change(item, ContainerAction.stop),
                  )
                : Act(
                    Icons.play_arrow,
                    'Start ${item.name}',
                    () => change(item, ContainerAction.start),
                  ),
            Act(
              Icons.restart_alt,
              'Restart ${item.name}',
              () => change(item, ContainerAction.restart),
            ),
          ],
          Act(
            Icons.article_outlined,
            'Logs of ${item.name}',
            session.connected
                ? () => showLogs(
                    context,
                    '${item.name} logs',
                    () => session.admin.containerLogs(item.id),
                  )
                : null,
          ),
          Act(
            Icons.terminal,
            'Shell in ${item.name}',
            item.running && session.connected
                ? () => widget.onTerminal(
                    session.admin.containerShell(item.id),
                    item.name,
                  )
                : null,
          ),
        ],
      ),
    );
  }
}
