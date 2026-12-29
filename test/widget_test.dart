import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:re_highlight/re_highlight.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:zeravi/data/app_store.dart';
import 'package:zeravi/data/connection.dart';
import 'package:zeravi/main.dart';
import 'package:zeravi/state/app_model.dart';
import 'package:zeravi/ui/editor_pane.dart';
import 'package:zeravi/ui/kit.dart';

void main() {
  late AppStore store;
  late AppModel model;
  setUp(() {
    store = AppStore(sqlite3.openInMemory());
  });
  tearDown(() {
    model.dispose();
    store.close();
  });

  Future<void> launch(
    WidgetTester tester, [
    Size size = const Size(1440, 900),
  ]) async {
    model = AppModel(store);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ZeraviApp(model: model, nativeDrag: false));
    await tester.pumpAndSettle();
  }

  Future<void> chord(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  testWidgets('a server can be added, validated, edited and removed', (
    tester,
  ) async {
    await launch(tester);
    expect(find.text('Add your first server'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Add server'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save server'));
    await tester.pumpAndSettle();
    expect(find.text('Give this server a name'), findsOneWidget);
    Future<void> fill(String label, String text) =>
        tester.enterText(find.widgetWithText(TextFormField, label), text);
    await fill('Name', 'Dev machine');
    await fill('Hostname or IP', '192.0.2.7');
    await fill('Private key file', '~/.ssh/id_ed25519');
    await fill('Group (optional)', 'Lab');
    await tester.tap(find.byTooltip('Red label'));
    await tester.tap(find.text('Save server'));
    await tester.pumpAndSettle();
    final saved = store.connections().single;
    expect(
      (saved.name, saved.group, saved.label),
      ('Dev machine', 'Lab', ServerLabel.red),
    );
    expect(find.text('Dev machine'), findsOneWidget);
    await tester.tapAt(tester.getCenter(find.text('Dev machine')), buttons: 2);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(find.text('Remove Dev machine?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(store.connections(), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the palette opens by keyboard, filters and runs a command', (
    tester,
  ) async {
    await launch(tester);
    await chord(tester, LogicalKeyboardKey.keyK);
    await tester.enterText(find.byType(TextField).last, 'light theme');
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(model.prefs.theme, ThemeMode.light);
    expect(store.setting('theme'), 'light');
  });

  testWidgets('settings, snippets and narrow windows lay out cleanly', (
    tester,
  ) async {
    store.save(
      const ServerConnection(
        id: '1',
        name: 'A server with quite a long descriptive name',
        host: 'a-very-long-hostname.internal.example.com',
        username: 'deploy',
        group: 'Production Europe West',
      ),
    );
    for (final size in const [Size(700, 520), Size(1440, 900)]) {
      await launch(tester, size);
      expect(tester.takeException(), isNull);
      await chord(tester, LogicalKeyboardKey.comma);
      expect(find.text('Settings'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byTooltip('Snippets'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New snippet'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Disk');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Command'),
      'df -h',
    );
    await tester.tap(find.text('Save snippet'));
    await tester.pumpAndSettle();
    expect(store.snippets().single.command, 'df -h');
    expect(find.textContaining('bot', findRichText: true), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('every editor language is found by the highlighter', () {
    model = AppModel(store);
    for (final path in const [
      'a.yml', 'a.json', 'a.sh', 'a.py', 'a.js', 'a.ts', 'a.css', 'a.html', //
      'a.md', 'a.sql', 'a.go', 'a.rs', 'a.cpp', 'a.cs', 'a.ini', 'Dockerfile',
      'Makefile', 'nginx.conf',
    ]) {
      final (name, mode) = languageFor(path)!;
      final highlighter = Highlight()
        ..registerLanguages({name.toLowerCase(): mode});
      expect(
        highlighter.highlight(code: 'x = 1\n', language: name.toLowerCase()),
        isNotNull,
        reason: path,
      );
    }
  });
}
