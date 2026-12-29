import '../data/connection.dart';
import '../state/app_model.dart';
import 'kit.dart';

Future<void> showSnippets(
  BuildContext context,
  AppModel model,
  ServerConnection? server, {
  void Function(Snippet snippet)? onRun,
}) => showDialog<void>(
  context: context,
  builder: (_) => _Snippets(model, server, onRun),
);

class _Snippets extends StatefulWidget {
  const _Snippets(this.model, this.server, this.onRun);
  final AppModel model;
  final ServerConnection? server;
  final void Function(Snippet snippet)? onRun;
  @override
  State<_Snippets> createState() => _SnippetsState();
}

class _SnippetsState extends State<_Snippets> {
  late List<Snippet> items = load();
  List<Snippet> load() => widget.model.store.snippets(widget.server?.id ?? '');

  Future<void> edit([Snippet? snippet]) async {
    final result = await showDialog<Snippet>(
      context: context,
      builder: (_) => _SnippetEditor(snippet, widget.server),
    );
    if (result == null) return;
    widget.model.store.saveSnippet(result);
    setState(() => items = load());
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Snippets'),
    content: SizedBox(
      width: 560,
      height: 400,
      child: items.isEmpty
          ? EmptyState(
              Icons.data_object,
              'Save the commands you repeat',
              'Deploys, restarts and log tails run from here or from Ctrl+K.',
              action: OutlinedButton(
                onPressed: edit,
                child: const Text('New snippet'),
              ),
            )
          : ListView.separated(
              itemCount: items.length,
              separatorBuilder: (_, _) => const Divider(),
              itemBuilder: (context, i) {
                final item = items[i];
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    item.title,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                if (item.connectionId.isNotEmpty) ...[
                                  const SizedBox(width: 8),
                                  Pill('This server', context.z.muted),
                                ],
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              item.command,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: monoFont,
                                fontSize: 12,
                                color: context.z.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (widget.onRun != null)
                        Act(Icons.play_arrow, 'Run in terminal', () {
                          Navigator.pop(context);
                          widget.onRun!(item);
                        }),
                      Act(Icons.edit_outlined, 'Edit', () => edit(item)),
                      Act(Icons.delete_outline, 'Delete', () async {
                        if (!await confirmDialog(
                          context,
                          'Delete “${item.title}”?',
                          'The saved command is removed from Zeravi.',
                          action: 'Delete',
                          danger: true,
                        )) {
                          return;
                        }
                        widget.model.store.deleteSnippet(item.id);
                        if (mounted) setState(() => items = load());
                      }),
                    ],
                  ),
                );
              },
            ),
    ),
    actions: [
      if (items.isNotEmpty)
        TextButton(onPressed: edit, child: const Text('New snippet')),
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Done'),
      ),
    ],
  );
}

class _SnippetEditor extends StatefulWidget {
  const _SnippetEditor(this.snippet, this.server);
  final Snippet? snippet;
  final ServerConnection? server;
  @override
  State<_SnippetEditor> createState() => _SnippetEditorState();
}

class _SnippetEditorState extends State<_SnippetEditor> {
  final form = GlobalKey<FormState>();
  late final title = TextEditingController(text: widget.snippet?.title);
  late final command = TextEditingController(text: widget.snippet?.command);
  late bool local = widget.snippet?.connectionId.isNotEmpty ?? false;

  @override
  void dispose() {
    title.dispose();
    command.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.snippet == null ? 'New snippet' : 'Edit snippet'),
    content: SizedBox(
      width: 460,
      child: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 6),
            TextFormField(
              controller: title,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Name'),
              validator: (v) =>
                  v == null || v.trim().isEmpty ? 'Name this snippet' : null,
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: command,
              minLines: 3,
              maxLines: 8,
              style: const TextStyle(fontFamily: monoFont, fontSize: 13),
              decoration: const InputDecoration(
                labelText: 'Command',
                alignLabelWithHint: true,
                helperText:
                    'Stored as plain text, so leave passwords and tokens out.',
              ),
              validator: (v) =>
                  v == null || v.trim().isEmpty ? 'Enter a command' : null,
            ),
            if (widget.server != null)
              CheckboxListTile(
                value: local,
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text('Only for ${widget.server!.name}'),
                onChanged: (value) => setState(() => local = value ?? false),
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
            Snippet(
              id: widget.snippet?.id ?? newId(),
              title: title.text.trim(),
              command: command.text.trim(),
              connectionId: local
                  ? widget.server?.id ?? widget.snippet!.connectionId
                  : '',
            ),
          );
        },
        child: const Text('Save snippet'),
      ),
    ],
  );
}
