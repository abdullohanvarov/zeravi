// Drives the real interface against tool/test_ssh_server.py and writes
// screenshots to build/previews/.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:zeravi/data/app_store.dart';
import 'package:zeravi/data/connection.dart';
import 'package:zeravi/main.dart';
import 'package:zeravi/state/app_model.dart';
import 'package:zeravi/state/server_session.dart';
import 'package:zeravi/ui/kit.dart';

import '../test/session_integration_test.dart' show MemoryCredentials;

void main() {
  const fixturePath = String.fromEnvironment('SSH_FIXTURE');
  testWidgets(
    'walk through the workspace',
    (tester) async {
      await tester.runAsync(() async {
        for (final (family, files) in [
          (
            'Inter',
            ['Inter-Regular.otf', 'Inter-Medium.otf', 'Inter-SemiBold.otf'],
          ),
          ('Sora', ['Sora-SemiBold.otf']),
          ('JetBrains Mono', ['JetBrainsMono-Regular.ttf']),
        ]) {
          final loader = FontLoader(family);
          for (final file in files) {
            loader.addFont(rootBundle.load('assets/fonts/$file'));
          }
          await loader.load();
        }
        await (FontLoader(
          'MaterialIcons',
        )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();

        final fixture = jsonDecode(File(fixturePath).readAsStringSync());
        final shop = Directory('${fixture['root']}/srv/shop')
          ..createSync(recursive: true);
        void put(String name, String text) => File('${shop.path}/$name')
          ..createSync(recursive: true)
          ..writeAsStringSync(text);
        put('.env', 'NODE_ENV=production\n');
        put('docker-compose.yml', '''
services:
  web:
    image: node:22-alpine
    restart: unless-stopped
    ports:
      - "127.0.0.1:3000:3000"
    environment:
      DATABASE_URL: postgres://db:5432/shop
      WORKERS: 4
    depends_on: [db]

  # Data lives in a named volume so upgrades are safe.
  db:
    image: postgres:17
    volumes:
      - pgdata:/var/lib/postgresql/data

volumes:
  pgdata: {}
''');
        put('deploy.sh', '#!/bin/bash\nset -euo pipefail\n');
        put('package.json', '{"name": "shop", "version": "2.4.0"}\n');
        put('README.md', '# Shop\n');
        put('backup.tar.gz', 'x' * 48213);
        put('src/server.js', 'console.log(1)\n');
        put('public/index.html', '<html></html>\n');
        put('migrations/001.sql', 'select 1;\n');

        final store = AppStore(sqlite3.openInMemory());
        final credentials = MemoryCredentials()
          ..saved['web'] = 'zeravi-test-only';
        ServerConnection server(
          String id,
          String name,
          String host,
          String group,
          ServerLabel label, {
          bool favorite = false,
          int days = 0,
        }) => ServerConnection(
          id: id,
          name: name,
          host: host,
          username: id == 'web' ? 'tester' : 'deploy',
          port: id == 'web' ? fixture['port'] : 22,
          authMethod: AuthMethod.password,
          group: group,
          label: label,
          favorite: favorite,
          lastUsed: days == 0
              ? 0
              : DateTime.now()
                    .subtract(Duration(days: days))
                    .millisecondsSinceEpoch,
        );
        store
          ..save(
            server(
              'web',
              'Shop web',
              '127.0.0.1',
              'Production',
              ServerLabel.red,
              favorite: true,
              days: 1,
            ),
          )
          ..save(
            server(
              'db',
              'Shop database',
              '192.0.2.21',
              'Production',
              ServerLabel.red,
              days: 6,
            ),
          )
          ..save(
            server(
              'stage',
              'Staging',
              '192.0.2.40',
              'Staging',
              ServerLabel.amber,
              days: 2,
            ),
          )
          ..save(
            server('lab', 'Home lab', 'lab.example.net', '', ServerLabel.green),
          )
          ..trust(
            '127.0.0.1',
            fixture['port'],
            'ssh-ed25519',
            fixture['fingerprint'],
          )
          ..saveSnippet(
            const Snippet(
              id: '1',
              title: 'Deploy shop',
              command: 'cd /srv/shop && ./deploy.sh',
            ),
          )
          ..saveSnippet(
            const Snippet(id: '2', title: 'Disk usage', command: 'df -h'),
          )
          ..saveTunnel(
            const TunnelConfig(
              id: 't',
              connectionId: 'web',
              name: 'Shop database',
              localPort: 15432,
              remoteHost: '127.0.0.1',
              remotePort: 5432,
              autoStart: true,
            ),
          );
        final model = AppModel(store, credentials: credentials);
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1;
        final boundary = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: ZeraviApp(model: model, nativeDrag: false),
          ),
        );
        Future<void> tick([int times = 3]) async {
          for (var i = 0; i < times; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
            await tester.pump(const Duration(milliseconds: 100));
          }
        }

        Future<void> until(bool Function() test, String what) async {
          for (var i = 0; i < 100 && !test(); i++) {
            await tick(1);
          }
          expect(test(), isTrue, reason: what);
          await tick();
        }

        Future<void> shot(String name) async {
          await tick();
          final image =
              await (boundary.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          File('build/previews/$name.png')
            ..createSync(recursive: true)
            ..writeAsBytesSync(bytes!.buffer.asUint8List());
          image.dispose();
          expect(tester.takeException(), isNull, reason: name);
        }

        bool shown(String text) => find.text(text).evaluate().isNotEmpty;
        await tick();
        await shot('home');

        await tester.tap(find.text('Shop web').last);
        await until(() => model.active?.monitor?.snapshot != null, 'metrics');
        final session = model.active!;
        session.monitor!.configure(interval: 2);
        await until(() => session.terminal!.alive, 'shell');
        session.terminal!.insert('cd /srv/shop && ls -l', execute: true);
        for (var i = 0; i < 9; i++) {
          await session.monitor!.refresh();
          await tick(2);
        }
        await shot('overview');

        await session.openDirectory('/srv/shop');
        session.update(() => session.section = Section.files);
        await until(() => shown('deploy.sh'), 'files');
        model.setPrefs((prefs) => prefs.showTerminal = false);
        await tester.tap(find.text('README.md'));
        await shot('files');
        await tester.tap(find.text('docker-compose.yml'));
        await tester.tap(find.text('docker-compose.yml'));
        await until(() => session.activeDocument != null, 'editor');
        model.setPrefs((prefs) {
          prefs.showTerminal = true;
          prefs.terminalWidth = 420;
        });
        session.activeDocument!.controller.replaceSelection('# edited\n');
        await shot('editor');

        for (final (section, text) in [
          (Section.processes, 'Processes'),
          (Section.services, 'invoice-worker'),
          (Section.containers, 'shop-db'),
          (Section.network, 'Shop database'),
        ]) {
          session.update(() => session.section = section);
          await until(() => shown(text), section.name);
          await shot(section.name);
        }

        session.update(() => session.section = Section.services);
        await tick();
        await tester.tap(find.byTooltip('Logs of invoice-worker'));
        await until(
          () => find.textContaining('14 jobs').evaluate().isNotEmpty,
          'logs',
        );
        await shot('logs');
        await tester.tap(find.byTooltip('Close').last);
        await tick();

        await tester.tap(find.text('Go to anything'));
        await tick();
        expect(find.byType(Dialog), findsOneWidget);
        await shot('palette');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tick();

        model.setPrefs((prefs) => prefs.theme = ThemeMode.light);
        session.update(() => session.section = Section.files);
        await shot('light');
        tester.view.physicalSize = const Size(900, 620);
        for (final section in Section.values) {
          session.update(() => session.section = section);
          await tick();
          expect(
            tester.takeException(),
            isNull,
            reason: 'narrow ${section.name}',
          );
        }
        await shot('narrow');
        await tester.pumpWidget(const SizedBox());
        model.dispose();
        await Future<void>.delayed(const Duration(seconds: 1));
        store.close();
      });
    },
    skip: fixturePath.isEmpty,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
