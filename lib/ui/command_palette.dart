import 'package:flutter/services.dart';

import 'kit.dart';

class Command {
  const Command(
    this.icon,
    this.title,
    this.run, {
    this.detail = '',
    this.shortcut,
  });
  final IconData icon;
  final String title, detail;
  final String? shortcut;
  final void Function() run;
}

/// Matches every typed word against the title and detail, best titles first.
List<Command> filterCommands(List<Command> commands, String query) {
  final words = query.toLowerCase().split(RegExp(r'\s+'))
    ..removeWhere((word) => word.isEmpty);
  if (words.isEmpty) return commands;
  final scored = <(int, int, Command)>[];
  for (var i = 0; i < commands.length; i++) {
    final title = commands[i].title.toLowerCase();
    final all = '$title ${commands[i].detail.toLowerCase()}';
    if (!words.every(all.contains)) continue;
    final score = title.startsWith(words.first)
        ? 0
        : title.contains(' ${words.first}')
        ? 1
        : words.every(title.contains)
        ? 2
        : 3;
    scored.add((score, i, commands[i]));
  }
  scored.sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
  return [for (final item in scored) item.$3];
}

Future<void> showCommandPalette(
  BuildContext context,
  List<Command> commands,
) async {
  final chosen = await showDialog<Command>(
    context: context,
    barrierColor: Colors.black45,
    builder: (_) => _Palette(commands),
  );
  chosen?.run();
}

class _Palette extends StatefulWidget {
  const _Palette(this.commands);
  final List<Command> commands;
  @override
  State<_Palette> createState() => _PaletteState();
}

class _PaletteState extends State<_Palette> {
  late List<Command> shown = widget.commands;
  final scroll = ScrollController();
  int index = 0;
  static const rowHeight = 40.0;

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  void move(int offset) {
    if (shown.isEmpty) return;
    setState(() => index = (index + offset) % shown.length);
    final top = index * rowHeight;
    if (top < scroll.offset) {
      scroll.jumpTo(top);
    } else if (top + rowHeight >
        scroll.offset + scroll.position.viewportDimension) {
      scroll.jumpTo(top + rowHeight - scroll.position.viewportDimension);
    }
  }

  void choose() {
    if (shown.isNotEmpty) Navigator.pop(context, shown[index]);
  }

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Dialog(
      alignment: const Alignment(0, -.55),
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 600,
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowDown): () => move(1),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () => move(-1),
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                autofocus: true,
                onChanged: (value) => setState(() {
                  shown = filterCommands(widget.commands, value);
                  index = 0;
                }),
                onSubmitted: (_) => choose(),
                style: const TextStyle(fontSize: 15),
                decoration: const InputDecoration(
                  hintText: 'Type a server, action or snippet',
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.all(18),
                ),
              ),
              const Divider(),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: rowHeight * 9),
                child: shown.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'Nothing matches.',
                          style: TextStyle(color: z.muted),
                        ),
                      )
                    : ListView.builder(
                        controller: scroll,
                        shrinkWrap: true,
                        itemExtent: rowHeight,
                        itemCount: shown.length,
                        itemBuilder: (context, i) {
                          final command = shown[i];
                          return HoverRow(
                            height: rowHeight,
                            selected: i == index,
                            onTap: () => Navigator.pop(context, command),
                            child: Row(
                              children: [
                                Icon(command.icon, size: 17, color: z.muted),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    command.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 260,
                                  ),
                                  child: Text(
                                    command.shortcut ?? command.detail,
                                    maxLines: 1,
                                    textAlign: TextAlign.right,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: z.muted,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
