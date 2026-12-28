import 'package:re_editor/re_editor.dart';
import 'package:re_highlight/languages/bash.dart';
import 'package:re_highlight/languages/cpp.dart';
import 'package:re_highlight/languages/csharp.dart';
import 'package:re_highlight/languages/css.dart';
import 'package:re_highlight/languages/dart.dart';
import 'package:re_highlight/languages/diff.dart';
import 'package:re_highlight/languages/dockerfile.dart';
import 'package:re_highlight/languages/go.dart';
import 'package:re_highlight/languages/ini.dart';
import 'package:re_highlight/languages/java.dart';
import 'package:re_highlight/languages/javascript.dart';
import 'package:re_highlight/languages/json.dart';
import 'package:re_highlight/languages/kotlin.dart';
import 'package:re_highlight/languages/lua.dart';
import 'package:re_highlight/languages/makefile.dart';
import 'package:re_highlight/languages/markdown.dart';
import 'package:re_highlight/languages/nginx.dart';
import 'package:re_highlight/languages/php.dart';
import 'package:re_highlight/languages/python.dart';
import 'package:re_highlight/languages/ruby.dart';
import 'package:re_highlight/languages/rust.dart';
import 'package:re_highlight/languages/sql.dart';
import 'package:re_highlight/languages/typescript.dart';
import 'package:re_highlight/languages/xml.dart';
import 'package:re_highlight/languages/yaml.dart';
import 'package:re_highlight/re_highlight.dart' show Mode;

import '../data/connection.dart';
import '../state/app_model.dart';
import '../state/server_session.dart';
import 'kit.dart';
import 'session_view.dart' show Notify;

/// Language name and grammar for a file, by name, folder, then extension.
(String, Mode)? languageFor(String path) {
  final name = path.split('/').last.toLowerCase();
  if (name.startsWith('dockerfile') || name == 'containerfile') {
    return ('Dockerfile', langDockerfile);
  }
  if (name == 'makefile') return ('Makefile', langMakefile);
  if (path.contains('/nginx/') || name == 'nginx.conf') {
    return ('nginx', langNginx);
  }
  if (name.startsWith('.env') ||
      name.startsWith('.bash') ||
      name.startsWith('.zsh') ||
      name == '.profile') {
    return ('Shell', langBash);
  }
  return switch (name.split('.').last) {
    'sh' || 'bash' || 'zsh' => ('Shell', langBash),
    'py' => ('Python', langPython),
    'js' || 'jsx' || 'mjs' || 'cjs' => ('JavaScript', langJavascript),
    'ts' || 'tsx' => ('TypeScript', langTypescript),
    'json' => ('JSON', langJson),
    'yml' || 'yaml' => ('YAML', langYaml),
    'toml' ||
    'ini' ||
    'conf' ||
    'cfg' ||
    'service' ||
    'timer' ||
    'socket' => ('Config', langIni),
    'html' || 'xml' || 'svg' || 'vue' => ('HTML', langXml),
    'css' || 'scss' => ('CSS', langCss),
    'md' => ('Markdown', langMarkdown),
    'sql' => ('SQL', langSql),
    'go' => ('Go', langGo),
    'rs' => ('Rust', langRust),
    'php' => ('PHP', langPhp),
    'rb' => ('Ruby', langRuby),
    'java' => ('Java', langJava),
    'kt' || 'kts' => ('Kotlin', langKotlin),
    'dart' => ('Dart', langDart),
    'lua' => ('Lua', langLua),
    'c' || 'h' || 'cc' || 'cpp' || 'hpp' => ('C++', langCpp),
    'cs' => ('C#', langCsharp),
    'diff' || 'patch' => ('Diff', langDiff),
    _ => null,
  };
}

Map<String, TextStyle> _syntax(ZColors z) {
  final blue = TextStyle(color: z.label(ServerLabel.blue));
  final violet = TextStyle(color: z.label(ServerLabel.violet));
  final green = TextStyle(color: z.good);
  final amber = TextStyle(color: z.warn);
  final muted = TextStyle(color: z.muted, fontStyle: FontStyle.italic);
  return {
    'root': TextStyle(color: z.text),
    'comment': muted,
    'quote': muted,
    'keyword': violet,
    'selector-tag': violet,
    'section': violet,
    'built_in': blue,
    'title': blue,
    'attr': blue,
    'attribute': blue,
    'name': blue,
    'type': amber,
    'class': amber,
    'number': amber,
    'literal': amber,
    'meta': amber,
    'string': green,
    'regexp': green,
    'addition': green,
    'deletion': TextStyle(color: z.bad),
    'variable': TextStyle(color: z.bad),
    'template-variable': TextStyle(color: z.bad),
  };
}

class EditorPane extends StatelessWidget {
  const EditorPane({
    super.key,
    required this.model,
    required this.session,
    required this.onMessage,
    this.onBack,
  });
  final AppModel model;
  final ServerSession session;
  final Notify onMessage;

  /// Shown on narrow windows, where the editor covers the file list.
  final VoidCallback? onBack;

  Future<void> save(EditorDocument document) async {
    try {
      await session.saveDocument(document);
      onMessage('Saved ${document.name}');
      await session.refresh();
    } catch (error) {
      onMessage('$error', error: true);
    }
  }

  Future<void> close(BuildContext context, EditorDocument document) async {
    if (document.dirty &&
        !await confirmDialog(
          context,
          'Discard changes to ${document.name}?',
          'Your edits have not been saved to the server.',
          action: 'Discard changes',
          danger: true,
        )) {
      return;
    }
    session.closeDocument(document);
  }

  Future<void> reload(BuildContext context, EditorDocument document) async {
    if (document.dirty &&
        !await confirmDialog(
          context,
          'Reload ${document.name}?',
          'Your unsaved edits are replaced with the version on the server.',
          action: 'Reload',
          danger: true,
        )) {
      return;
    }
    try {
      final text = await session.remote!.readText(document.path);
      document.controller.text = text;
      document.markSaved(text);
    } catch (error) {
      onMessage('$error', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final document = session.activeDocument!;
    return Column(
      children: [
        Container(
          height: 38,
          color: z.surface,
          child: Row(
            children: [
              if (onBack != null)
                Act(Icons.arrow_back, 'Back to files', onBack),
              Expanded(
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final item in session.documents)
                      _tab(context, item, item == document),
                  ],
                ),
              ),
              Act(
                Icons.refresh,
                'Reload from server',
                session.connected ? () => reload(context, document) : null,
              ),
              Act(
                Icons.save_outlined,
                'Save (Ctrl+S)',
                document.dirty && !document.saving && session.connected
                    ? () => save(document)
                    : null,
              ),
              const SizedBox(width: 4),
            ],
          ),
        ),
        const Divider(),
        Expanded(
          child: IndexedStack(
            index: session.documents.indexOf(document),
            sizing: StackFit.expand,
            children: [
              for (final item in session.documents)
                KeyedSubtree(
                  key: ValueKey(item),
                  child: _editor(context, item),
                ),
            ],
          ),
        ),
        const Divider(),
        Container(
          height: 26,
          color: z.surface,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  document.path,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: z.muted),
                ),
              ),
              ListenableBuilder(
                listenable: document.controller,
                builder: (context, _) {
                  final at = document.controller.selection;
                  return Text(
                    'Line ${at.extentIndex + 1}, column ${at.extentOffset + 1}'
                    '    ${languageFor(document.path)?.$1 ?? 'Plain text'}'
                    '    ${document.original.contains('\r\n') ? 'CRLF' : 'LF'}',
                    style: TextStyle(fontSize: 12, color: z.muted),
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tab(BuildContext context, EditorDocument item, bool active) {
    final z = context.z;
    return GestureDetector(
      onTap: () => session.update(() => session.activeDocument = item),
      onTertiaryTapUp: (_) => close(context, item),
      child: Tooltip(
        message: item.path,
        child: Container(
          padding: const EdgeInsets.only(left: 12, right: 2),
          decoration: BoxDecoration(
            color: active ? z.canvas : null,
            border: Border(right: BorderSide(color: z.line)),
          ),
          child: Row(
            children: [
              Text(
                item.name,
                style: TextStyle(color: active ? z.text : z.muted),
              ),
              if (item.dirty) ...[
                const SizedBox(width: 7),
                Semantics(
                  label: 'Unsaved changes',
                  child: StatusDot(z.warn, size: 7),
                ),
              ],
              Transform.scale(
                scale: .82,
                child: Act(
                  Icons.close,
                  'Close ${item.name}',
                  () => close(context, item),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _editor(BuildContext context, EditorDocument item) {
    final z = context.z;
    final language = languageFor(item.path);
    return CodeEditor(
      controller: item.controller,
      findController: item.find,
      readOnly: item.saving,
      wordWrap: model.prefs.wordWrap,
      autofocus: true,
      padding: const EdgeInsets.fromLTRB(8, 10, 12, 10),
      shortcutOverrideActions: {
        CodeShortcutSaveIntent: CallbackAction<CodeShortcutSaveIntent>(
          onInvoke: (_) => save(item),
        ),
      },
      style: CodeEditorStyle(
        fontFamily: monoFont,
        fontSize: model.prefs.editorFont,
        fontHeight: 1.55,
        textColor: z.text,
        backgroundColor: z.canvas,
        cursorColor: z.accent,
        selectionColor: z.accent.withValues(alpha: .26),
        cursorLineColor: z.raised.withValues(alpha: .5),
        highlightColor: z.warn.withValues(alpha: .4),
        codeTheme: language == null
            ? null
            : CodeHighlightTheme(
                languages: {
                  // The highlighter only finds lower-case names.
                  language.$1.toLowerCase(): CodeHighlightThemeMode(
                    mode: language.$2,
                  ),
                },
                theme: _syntax(z),
              ),
      ),
      indicatorBuilder: (context, editing, chunk, notifier) => Row(
        children: [
          DefaultCodeLineNumber(
            controller: editing,
            notifier: notifier,
            textStyle: TextStyle(
              fontFamily: monoFont,
              fontSize: model.prefs.editorFont - 1,
              color: z.muted.withValues(alpha: .7),
            ),
            focusedTextStyle: TextStyle(
              fontFamily: monoFont,
              fontSize: model.prefs.editorFont - 1,
              color: z.text,
            ),
          ),
          DefaultCodeChunkIndicator(
            width: 18,
            controller: chunk,
            notifier: notifier,
          ),
        ],
      ),
      findBuilder: (context, find, readOnly) => _FindBar(find, readOnly),
    );
  }
}

class _FindBar extends StatelessWidget implements PreferredSizeWidget {
  const _FindBar(this.find, this.readOnly);
  final CodeFindController find;
  final bool readOnly;

  @override
  Size get preferredSize => Size.fromHeight(
    find.value == null
        ? 0
        : find.value!.replaceMode
        ? 84
        : 44,
  );

  @override
  Widget build(BuildContext context) {
    final value = find.value;
    if (value == null) return const SizedBox();
    final result = value.result;
    Widget field(
      String hint,
      TextEditingController controller,
      FocusNode focus,
      VoidCallback submit,
    ) => Expanded(
      child: SizedBox(
        height: 32,
        child: TextField(
          controller: controller,
          focusNode: focus,
          onSubmitted: (_) {
            submit();
            focus.requestFocus();
          },
          style: const TextStyle(fontSize: 13),
          decoration: InputDecoration(
            hintText: hint,
            contentPadding: const EdgeInsets.symmetric(horizontal: 10),
          ),
        ),
      ),
    );
    return Container(
      color: context.z.surface,
      padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
      child: Column(
        children: [
          Row(
            children: [
              field(
                'Find',
                find.findInputController,
                find.findInputFocusNode,
                find.nextMatch,
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 78,
                child: Text(
                  result == null || result.matches.isEmpty
                      ? 'No matches'
                      : '${result.index + 1} of ${result.matches.length}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              Act(
                Icons.text_fields,
                'Match case',
                find.toggleCaseSensitive,
                selected: value.option.caseSensitive,
              ),
              Act(
                Icons.emergency,
                'Regular expression',
                find.toggleRegex,
                selected: value.option.regex,
              ),
              Act(
                Icons.keyboard_arrow_up,
                'Previous match',
                find.previousMatch,
              ),
              Act(Icons.keyboard_arrow_down, 'Next match', find.nextMatch),
              Act(
                Icons.find_replace,
                'Replace',
                readOnly ? null : find.toggleMode,
                selected: value.replaceMode,
              ),
              Act(Icons.close, 'Close (Esc)', find.close),
            ],
          ),
          if (value.replaceMode) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                field(
                  'Replace with',
                  find.replaceInputController,
                  find.replaceInputFocusNode,
                  find.replaceMatch,
                ),
                const SizedBox(width: 6),
                TextButton(
                  onPressed: find.replaceMatch,
                  child: const Text('Replace'),
                ),
                TextButton(
                  onPressed: find.replaceAllMatches,
                  child: const Text('Replace all'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
