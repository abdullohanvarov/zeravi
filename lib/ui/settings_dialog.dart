import '../data/preferences.dart';
import '../state/app_model.dart';
import 'kit.dart';

const shortcutHelp = {
  'Ctrl+K': 'Go to anything',
  'Ctrl+Shift+P': 'Go to anything, also from a terminal',
  'Ctrl+1 to Ctrl+6': 'Switch section',
  'Ctrl+`': 'Show or hide the terminal',
  'Ctrl+Shift+T': 'New terminal in the current folder',
  'Ctrl+Shift+F': 'Find in terminal output',
  'Ctrl+Shift+C / V': 'Copy or paste in the terminal',
  'Ctrl+S': 'Save the open file',
  'Ctrl+F': 'Find in file, or filter the folder',
  'Ctrl+L': 'Edit the folder path',
  'Ctrl+H': 'Show or hide dot files',
  'F2 / Delete': 'Rename or delete the selection',
  'Alt+Left / Right': 'Back or forward',
  'F5': 'Refresh',
  'Ctrl+B': 'Collapse the section list',
};

Future<void> showSettings(BuildContext context, AppModel model) =>
    showDialog<void>(
      context: context,
      builder: (_) => ListenableBuilder(
        listenable: model,
        builder: (context, _) => _Settings(model),
      ),
    );

class _Settings extends StatelessWidget {
  const _Settings(this.model);
  final AppModel model;

  @override
  Widget build(BuildContext context) {
    final prefs = model.prefs;
    final z = context.z;
    Widget row(String title, Widget control, [String? detail]) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title),
                if (detail != null)
                  Text(detail, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          const SizedBox(width: 20),
          control,
        ],
      ),
    );
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 4),
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    );
    Widget toggle(bool value, void Function(Preferences, bool) change) =>
        Switch(
          value: value,
          onChanged: (next) => model.setPrefs((prefs) => change(prefs, next)),
        );
    Widget size(double value, void Function(Preferences, double) change) => Row(
      children: [
        Act(
          Icons.remove,
          'Smaller',
          value <= 9
              ? null
              : () => model.setPrefs((prefs) => change(prefs, value - 1)),
        ),
        SizedBox(
          width: 30,
          child: Text('${value.round()}', textAlign: TextAlign.center),
        ),
        Act(
          Icons.add,
          'Larger',
          value >= 24
              ? null
              : () => model.setPrefs((prefs) => change(prefs, value + 1)),
        ),
      ],
    );
    return AlertDialog(
      title: const Text('Settings'),
      content: SizedBox(
        width: 520,
        height: 560,
        child: ListView(
          children: [
            heading('Appearance'),
            row(
              'Theme',
              SegmentedButton<ThemeMode>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
                  ButtonSegment(value: ThemeMode.light, label: Text('Light')),
                  ButtonSegment(value: ThemeMode.system, label: Text('System')),
                ],
                selected: {prefs.theme},
                onSelectionChanged: (value) =>
                    model.setPrefs((prefs) => prefs.theme = value.first),
              ),
            ),
            row(
              'Accent',
              Row(
                children: [
                  for (final accent in Accent.values)
                    Tooltip(
                      message:
                          '${accent.name[0].toUpperCase()}${accent.name.substring(1)}',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () =>
                            model.setPrefs((prefs) => prefs.accent = accent),
                        child: Container(
                          padding: const EdgeInsets.all(5),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              width: 1.5,
                              color: prefs.accent == accent
                                  ? z.text
                                  : Colors.transparent,
                            ),
                          ),
                          child: StatusDot(
                            ZColors.of(
                              Theme.of(context).brightness,
                              accent,
                            ).accent,
                            size: 16,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            heading('Terminal and editor'),
            row(
              'Terminal text size',
              size(prefs.terminalFont, (p, v) => p.terminalFont = v),
            ),
            row(
              'Editor text size',
              size(prefs.editorFont, (p, v) => p.editorFont = v),
            ),
            row(
              'Wrap long lines in the editor',
              toggle(prefs.wordWrap, (p, v) => p.wordWrap = v),
            ),
            row(
              'Dock the terminal at the bottom',
              toggle(prefs.terminalBottom, (p, v) => p.terminalBottom = v),
            ),
            heading('Connections'),
            row(
              'Reconnect automatically',
              toggle(prefs.autoReconnect, (p, v) => p.autoReconnect = v),
              'Retries for about a minute when a connection drops.',
            ),
            row(
              'Refresh server metrics',
              DropdownButton<int>(
                value: prefs.pollSeconds,
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 13,
                  color: z.text,
                ),
                items: [
                  for (final seconds in [2, 5, 10, 30])
                    DropdownMenuItem(
                      value: seconds,
                      child: Text('Every $seconds seconds'),
                    ),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  model.setPrefs((prefs) => prefs.pollSeconds = value);
                  for (final session in model.sessions.values) {
                    session.monitor?.configure(interval: value);
                  }
                },
              ),
            ),
            heading('Keyboard shortcuts'),
            for (final entry in shortcutHelp.entries)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    Expanded(child: Text(entry.value)),
                    Text(
                      entry.key,
                      style: TextStyle(fontSize: 12, color: z.muted),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    );
  }
}
