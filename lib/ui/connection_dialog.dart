import 'package:file_selector/file_selector.dart';

import '../data/connection.dart';
import '../data/ssh_config.dart';
import '../state/app_model.dart';
import 'kit.dart';

class ConnectionDialog extends StatefulWidget {
  const ConnectionDialog({
    super.key,
    this.connection,
    this.others = const [],
    this.groups = const {},
  });
  final ServerConnection? connection;
  final List<ServerConnection> others;
  final Set<String> groups;
  @override
  State<ConnectionDialog> createState() => _ConnectionDialogState();
}

class _ConnectionDialogState extends State<ConnectionDialog> {
  final form = GlobalKey<FormState>();
  late final saved = widget.connection;
  late final name = TextEditingController(text: saved?.name ?? '');
  late final host = TextEditingController(text: saved?.host ?? '');
  late final user = TextEditingController(text: saved?.username ?? 'root');
  late final port = TextEditingController(text: '${saved?.port ?? 22}');
  late final keyPath = TextEditingController(text: saved?.keyPath ?? '');
  late final alias = TextEditingController(text: saved?.vscodeAlias ?? '');
  late final group = TextEditingController(text: saved?.group ?? '');
  late AuthMethod method = saved?.authMethod ?? AuthMethod.privateKey;
  late ServerLabel label = saved?.label ?? ServerLabel.none;
  late String jump = widget.others.any((item) => item.id == saved?.jumpId)
      ? saved!.jumpId
      : '';

  @override
  void dispose() {
    for (final c in [name, host, user, port, keyPath, alias, group]) {
      c.dispose();
    }
    super.dispose();
  }

  void save() {
    if (!form.currentState!.validate()) return;
    Navigator.pop(
      context,
      ServerConnection(
        id: saved?.id ?? newId(),
        name: name.text.trim(),
        host: host.text.trim(),
        username: user.text.trim(),
        port: int.parse(port.text),
        authMethod: method,
        keyPath: keyPath.text.trim(),
        vscodeAlias: alias.text.trim(),
        group: group.text.trim(),
        label: label,
        jumpId: jump,
        favorite: saved?.favorite ?? false,
        lastUsed: saved?.lastUsed ?? 0,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    const gap = SizedBox(height: 14);
    final jumps = widget.others.where((item) => item.id != saved?.id).toList();
    return AlertDialog(
      title: Text(saved == null ? 'Add server' : 'Edit ${saved!.name}'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 6),
                TextFormField(
                  controller: name,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Name'),
                  validator: (v) => v == null || v.trim().isEmpty
                      ? 'Give this server a name'
                      : null,
                ),
                gap,
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: host,
                        decoration: const InputDecoration(
                          labelText: 'Hostname or IP',
                        ),
                        validator: validateHost,
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 88,
                      child: TextFormField(
                        controller: port,
                        decoration: const InputDecoration(labelText: 'Port'),
                        validator: validatePort,
                      ),
                    ),
                  ],
                ),
                gap,
                TextFormField(
                  controller: user,
                  decoration: const InputDecoration(labelText: 'Username'),
                  validator: (v) =>
                      v == null ||
                          v.trim().isEmpty ||
                          v.trim().contains(RegExp(r'\s'))
                      ? 'Enter your server username'
                      : null,
                ),
                gap,
                SegmentedButton<AuthMethod>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: AuthMethod.privateKey,
                      label: Text('SSH key'),
                    ),
                    ButtonSegment(
                      value: AuthMethod.password,
                      label: Text('Password'),
                    ),
                  ],
                  selected: {method},
                  onSelectionChanged: (values) =>
                      setState(() => method = values.first),
                ),
                gap,
                if (method == AuthMethod.privateKey)
                  TextFormField(
                    controller: keyPath,
                    decoration: InputDecoration(
                      labelText: 'Private key file',
                      hintText: '~/.ssh/id_ed25519',
                      suffixIcon: Act(
                        Icons.folder_open,
                        'Choose key file',
                        () async {
                          final file = await openFile();
                          if (file != null && mounted) keyPath.text = file.path;
                        },
                      ),
                    ),
                    validator: (v) => v == null || v.trim().isEmpty
                        ? 'Choose an existing private key'
                        : null,
                  )
                else
                  Text(
                    'You will be asked for the password when you connect, and can store it in your system keyring then.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: group,
                        decoration: const InputDecoration(
                          labelText: 'Group (optional)',
                          hintText: 'Production',
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    for (final value in ServerLabel.values)
                      Tooltip(
                        message: value == ServerLabel.none
                            ? 'No label'
                            : '${value.name[0].toUpperCase()}${value.name.substring(1)} label',
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => setState(() => label = value),
                          child: Container(
                            width: 26,
                            height: 26,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                width: 1.5,
                                color: label == value
                                    ? z.text
                                    : Colors.transparent,
                              ),
                            ),
                            child: StatusDot(
                              z.label(value),
                              size: 14,
                              hollow: value == ServerLabel.none,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                if (jumps.isNotEmpty) ...[
                  gap,
                  DropdownButtonFormField<String>(
                    initialValue: jump,
                    isExpanded: true,
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 13,
                      color: z.text,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Connect through',
                    ),
                    items: [
                      const DropdownMenuItem(
                        value: '',
                        child: Text('Directly'),
                      ),
                      for (final item in jumps)
                        DropdownMenuItem(
                          value: item.id,
                          child: Text(item.name),
                        ),
                    ],
                    onChanged: (value) => jump = value ?? '',
                  ),
                ],
                gap,
                TextFormField(
                  controller: alias,
                  decoration: const InputDecoration(
                    labelText: 'VS Code SSH host alias (optional)',
                    helperText: 'A Host name from ~/.ssh/config. Not a password: this is stored as plain text.',
                  ),
                  validator: (v) =>
                      v != null &&
                          v.trim().isNotEmpty &&
                          !RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]*$')
                              .hasMatch(v.trim())
                      ? 'Use letters, numbers, dots, underscores or hyphens'
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: save, child: const Text('Save server')),
      ],
    );
  }
}

class SecretDialog extends StatefulWidget {
  const SecretDialog({super.key, required this.connection, this.problem});
  final ServerConnection connection;
  final String? problem;
  @override
  State<SecretDialog> createState() => _SecretDialogState();
}

class _SecretDialogState extends State<SecretDialog> {
  final controller = TextEditingController();
  bool remember = false, visible = false;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void submit() =>
      Navigator.pop(context, SecretAnswer(controller.text, remember: remember));

  @override
  Widget build(BuildContext context) {
    final key = widget.connection.authMethod == AuthMethod.privateKey;
    return AlertDialog(
      title: Text(
        key
            ? 'Unlock the key for ${widget.connection.name}'
            : 'Password for ${widget.connection.name}',
      ),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.connection.address,
              style: TextStyle(
                fontFamily: monoFont,
                fontSize: 12,
                color: context.z.muted,
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: controller,
              autofocus: true,
              obscureText: !visible,
              enableSuggestions: false,
              autocorrect: false,
              onSubmitted: (_) => submit(),
              decoration: InputDecoration(
                labelText: key ? 'Key passphrase' : 'Password',
                errorText: widget.problem,
                suffixIcon: Act(
                  visible
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  visible ? 'Hide' : 'Show',
                  () => setState(() => visible = !visible),
                ),
              ),
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              value: remember,
              onChanged: (value) => setState(() => remember = value ?? false),
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text(
                'Remember in the system keyring',
                style: TextStyle(fontSize: 13),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: submit, child: const Text('Connect')),
      ],
    );
  }
}

class TrustDialog extends StatelessWidget {
  const TrustDialog({
    super.key,
    required this.connection,
    required this.type,
    required this.fingerprint,
  });
  final ServerConnection connection;
  final String type, fingerprint;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Is this the right server?'),
    content: SizedBox(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'This is the first connection to ${connection.host}:${connection.port}. Compare its fingerprint with your provider’s console before you trust it.',
          ),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: context.z.canvas,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: context.z.line),
            ),
            child: SelectableText(
              '$type\n$fingerprint',
              style: const TextStyle(fontFamily: monoFont, fontSize: 12),
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, true),
        child: const Text('Trust and connect'),
      ),
    ],
  );
}

/// Returns how many servers were added, or null when cancelled.
Future<int?> showImportDialog(BuildContext context, AppModel model) async {
  List<ServerConnection> found;
  try {
    found = await readSshConfig();
  } catch (error) {
    model.prompts.message('Could not read ~/.ssh/config. $error', error: true);
    return null;
  }
  final known = {
    for (final c in model.connections) '${c.username}@${c.host}:${c.port}',
  };
  found = found
      .where((c) => !known.contains('${c.username}@${c.host}:${c.port}'))
      .toList();
  if (!context.mounted) return null;
  if (found.isEmpty) {
    model.prompts.message('No new hosts were found in ~/.ssh/config.');
    return null;
  }
  final chosen = {for (final item in found) item.id};
  return showDialog<int>(
    context: context,
    builder: (_) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: const Text('Import from ~/.ssh/config'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              children: [
                for (final item in found)
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: chosen.contains(item.id),
                    title: Text(item.name),
                    subtitle: Text(
                      item.address,
                      style: const TextStyle(
                        fontFamily: monoFont,
                        fontSize: 12,
                      ),
                    ),
                    onChanged: (value) => setState(
                      () => value == true
                          ? chosen.add(item.id)
                          : chosen.remove(item.id),
                    ),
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
            onPressed: chosen.isEmpty
                ? null
                : () {
                    final base = int.parse(newId());
                    final items = found
                        .where((item) => chosen.contains(item.id))
                        .toList();
                    for (var i = 0; i < items.length; i++) {
                      model.saveConnection(
                        items[i].copyWith(id: '${base + i}'),
                      );
                    }
                    Navigator.pop(context, items.length);
                  },
            child: Text(
              'Import ${chosen.length} server${chosen.length == 1 ? '' : 's'}',
            ),
          ),
        ],
      ),
    ),
  );
}
