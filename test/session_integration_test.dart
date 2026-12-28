import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:zeravi/data/app_store.dart';
import 'package:zeravi/data/connection.dart';
import 'package:zeravi/services/credentials.dart';
import 'package:zeravi/services/file_transfer.dart';
import 'package:zeravi/services/remote_session.dart';
import 'package:zeravi/services/server_admin.dart';
import 'package:zeravi/state/app_model.dart';
import 'package:zeravi/state/server_session.dart';
import 'package:zeravi/state/transfers.dart';

const fixturePath = String.fromEnvironment('SSH_FIXTURE');

class MemoryCredentials extends Credentials {
  MemoryCredentials();
  final saved = <String, String>{};
  @override
  Future<String?> read(String id) async => saved[id];
  @override
  Future<bool> save(String id, String secret) async {
    saved[id] = secret;
    return true;
  }

  @override
  Future<bool> remove(String id) async => saved.remove(id) != null;
}

class Prompts implements AppPrompts {
  Prompts(this.answers);
  final List<SecretAnswer?> answers;
  final problems = <String?>[], messages = <String>[];
  int trusted = 0;
  bool overwrite = true;
  @override
  Future<SecretAnswer?> secret(ServerConnection c, {String? problem}) async {
    problems.add(problem);
    return answers.removeAt(0);
  }

  @override
  Future<bool> trustHost(ServerConnection c, String type, String print) async {
    trusted++;
    return true;
  }

  @override
  Future<bool> confirmOverwrite(TransferPlan plan, String to) async =>
      overwrite;
  @override
  void message(String text, {bool error = false}) => messages.add(text);
}

Future<void> until(bool Function() test, [String what = 'condition']) async {
  final limit = DateTime.now().add(const Duration(seconds: 12));
  while (!test()) {
    if (DateTime.now().isAfter(limit)) fail('Timed out waiting for $what');
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
}

void main() {
  final skip = fixturePath.isEmpty ? 'Needs tool/test_ssh_server.py' : false;
  late Map<String, dynamic> fixture;
  late Directory folder;
  late String base;
  const secret = 'zeravi-test-only';

  setUp(() async {
    if (fixturePath.isEmpty) return;
    fixture = jsonDecode(await File(fixturePath).readAsString());
    folder = await Directory('${fixture['root']}/srv').createTemp('session-');
    base = '/srv/${folder.path.split('/').last}';
  });
  tearDown(() async {
    if (fixturePath.isNotEmpty) await folder.delete(recursive: true);
  });

  ServerConnection profile(
    String id, {
    AuthMethod auth = AuthMethod.password,
    String key = '',
    String jump = '',
  }) => ServerConnection(
    id: id,
    name: id,
    host: '127.0.0.1',
    username: 'tester',
    port: fixture['port'] as int,
    authMethod: auth,
    keyPath: key,
    jumpId: jump,
  );

  (AppModel, Prompts, MemoryCredentials) build(List<SecretAnswer?> answers) {
    final store = AppStore(sqlite3.openInMemory());
    final credentials = MemoryCredentials();
    final model = AppModel(store, credentials: credentials);
    final prompts = Prompts(answers);
    model.prompts = prompts;
    addTearDown(() {
      model.dispose();
      store.close();
    });
    return (model, prompts, credentials);
  }

  Future<ServerSession> open(AppModel model, ServerConnection server) async {
    model.saveConnection(server);
    await model.connect(server);
    final session = model.sessions[server.id];
    expect(
      session,
      isNotNull,
      reason: '${(model.prompts as Prompts).messages}',
    );
    await until(() => session!.path.isNotEmpty, 'first listing');
    return session!;
  }

  test(
    'a wrong password is explained, then remembered in the keyring',
    () async {
      final (model, prompts, credentials) = build([
        const SecretAnswer('wrong'),
        const SecretAnswer(secret, remember: true),
      ]);
      final session = await open(model, profile('a'));
      expect(prompts.problems, [
        null,
        'The server did not accept that password.',
      ]);
      expect(credentials.saved, {'a': secret});
      expect(prompts.trusted, 1);
      expect(model.byId('a')!.lastUsed, greaterThan(0));
      model.disconnect('a');
      expect(model.sessions, isEmpty);
      // The saved password is used without asking again.
      await open(model, profile('a'));
      expect(prompts.problems, hasLength(2));
      expect(session.connection.id, 'a');
    },
    skip: skip,
  );

  test('cancelling the password prompt leaves no session or error', () async {
    final (model, prompts, _) = build([null]);
    model.saveConnection(profile('a'));
    await model.connect(profile('a'));
    expect(model.sessions, isEmpty);
    expect(prompts.messages, isEmpty);
    expect(model.isConnecting('a'), isFalse);
  }, skip: skip);

  test('plain keys never ask; locked keys ask and explain mistakes', () async {
    final (model, prompts, _) = build([
      const SecretAnswer('nope'),
      const SecretAnswer(secret),
    ]);
    await open(
      model,
      profile('k', auth: AuthMethod.privateKey, key: fixture['keyPath']),
    );
    expect(prompts.problems, isEmpty);
    await open(
      model,
      profile('l', auth: AuthMethod.privateKey, key: fixture['lockedKeyPath']),
    );
    expect(prompts.problems, [null, 'That passphrase is not correct.']);
    expect(model.sessions, hasLength(2));
  }, skip: skip);

  test('a server is reachable through a jump host', () async {
    final (model, prompts, _) = build([
      const SecretAnswer(secret),
      const SecretAnswer(secret),
    ]);
    model.saveConnection(profile('jump'));
    final session = await open(model, profile('inner', jump: 'jump'));
    expect(session.connected, isTrue);
    expect(prompts.problems, hasLength(2));
    expect((await session.remote!.run('echo through')).stdout, 'through\n');
  }, skip: skip);

  test('jump hosts that refer to each other are rejected', () async {
    final (model, prompts, _) = build([]);
    model.saveConnection(profile('a', jump: 'b'));
    model.saveConnection(profile('b', jump: 'a'));
    await model.connect(model.byId('a')!);
    expect(model.sessions, isEmpty);
    expect(prompts.messages.single, contains('loop'));
  }, skip: skip);

  test('files are copied, moved, archived and deleted safely', () async {
    final (model, _, _) = build([const SecretAnswer(secret)]);
    final session = await open(model, profile('a'));
    final remote = session.remote!, admin = session.admin;
    await Directory('${folder.path}/dir').create();
    await Directory('${folder.path}/to').create();
    await File("${folder.path}/dir/it's \$HOME.txt").writeAsString('one');
    await File('${folder.path}/keep.txt').writeAsString('keep');

    await remote.paste(["$base/dir"], '$base/to', move: false);
    expect(File("${folder.path}/to/dir/it's \$HOME.txt").existsSync(), isTrue);
    await expectLater(
      remote.paste(['$base/dir'], '$base/to', move: true),
      throwsA(isA<CommandFailed>()),
      reason: 'existing items are never replaced',
    );
    await expectLater(
      remote.paste(['$base/to'], '$base/to/dir', move: true),
      throwsA(isA<CommandFailed>()),
    );
    await remote.paste(['$base/keep.txt'], '$base/dir', move: true);
    expect(File('${folder.path}/keep.txt').existsSync(), isFalse);
    expect(File('${folder.path}/dir/keep.txt').existsSync(), isTrue);

    await admin.compress(base, ['dir'], 'dir.tar.gz');
    await expectLater(
      admin.extract(base, 'dir.tar.gz'),
      throwsA(isA<CommandFailed>()),
      reason: 'dir still exists',
    );
  }, skip: skip);

  test('extracting never merges into an existing folder', () async {
    final (model, _, _) = build([const SecretAnswer(secret)]);
    final session = await open(model, profile('a'));
    await Directory('${folder.path}/site').create();
    await File('${folder.path}/site/a.txt').writeAsString('a');
    await session.admin.compress(base, ['site'], 'backup.tar.gz');
    expect(await session.admin.extract(base, 'backup.tar.gz'), 'backup');
    expect(File('${folder.path}/backup/site/a.txt').existsSync(), isTrue);
    await expectLater(
      session.admin.extract(base, 'backup.tar.gz'),
      throwsA(isA<CommandFailed>()),
    );
  }, skip: skip);

  test('delete, rename, chmod, create and search', () async {
    final (model, _, _) = build([const SecretAnswer(secret)]);
    final session = await open(model, profile('a'));
    final remote = session.remote!;
    await remote.createFile('$base/-rf');
    await remote.createFile('$base/needle [1].conf');
    await File('${folder.path}/notes').writeAsString('find me here');
    expect(await session.admin.search(base, 'needle [1]', contents: false), [
      '$base/needle [1].conf',
    ]);
    expect(await session.admin.search(base, 'find me', contents: true), [
      '$base/notes',
    ]);
    await expectLater(remote.createFile('$base/notes'), throwsA(anything));
    expect(File('${folder.path}/notes').readAsStringSync(), 'find me here');
    await expectLater(
      remote.rename('$base/-rf', '$base/notes'),
      throwsA(isA<CommandFailed>()),
    );
    await remote.rename('$base/-rf', '$base/renamed');
    await session.admin.chmod('$base/renamed', '600');
    expect(File('${folder.path}/renamed').statSync().mode & 0x1ff, 0x180);
    await remote.deletePaths(['$base/renamed']);
    expect(File('${folder.path}/renamed').existsSync(), isFalse);
    for (final path in ['/', '/srv', 'srv/x', '/srv/../etc', '//', '/srv/.']) {
      await expectLater(
        remote.deletePaths([path]),
        throwsA(isA<CommandFailed>()),
        reason: path,
      );
    }
  }, skip: skip);

  test('services, containers, ports and logs', () async {
    final (model, _, _) = build([const SecretAnswer(secret)]);
    final admin = (await open(model, profile('a'))).admin;
    expect(
      (await admin.services()).map((u) => u.name),
      contains('ssh.service'),
    );
    expect(await admin.serviceLogs('caddy.service'), contains('14 jobs'));
    expect((await admin.containers())!.first.name, 'shop-web');
    expect(await admin.containerLogs('a' * 24), contains('listening'));
    expect((await admin.ports()).map((p) => p.port), [22, 443, 5432, 6379]);
    await admin.service(ServiceAction.restart, 'invoice-worker.service');
    for (final bad in ['x; reboot', '--all.service', 'a b.service']) {
      await expectLater(
        () => admin.service(ServiceAction.stop, bad),
        throwsA(isA<CommandFailed>()),
      );
    }
    await expectLater(() => admin.kill(1), throwsA(isA<CommandFailed>()));
  }, skip: skip);

  test('a tunnel carries traffic and closes cleanly', () async {
    final web = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => web.close(force: true));
    web.listen(
      (request) => request.response
        ..write('hello from behind the server')
        ..close(),
    );
    final spare = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = spare.port;
    await spare.close();
    final (model, _, _) = build([const SecretAnswer(secret)]);
    final session = await open(model, profile('a'));
    final config = TunnelConfig(
      id: 't',
      connectionId: 'a',
      name: 'web',
      localPort: port,
      remoteHost: '127.0.0.1',
      remotePort: web.port,
    );
    await session.tunnels.start(config, session.remote!);
    expect(session.tunnels.isActive('t'), isTrue);
    final client = HttpClient();
    final response = await (await client.getUrl(
      Uri.parse('http://127.0.0.1:$port/'),
    )).close();
    expect(
      await response.transform(utf8.decoder).join(),
      'hello from behind the server',
    );
    client.close(force: true);
    // A second listener on the same port reports a clear reason.
    final clash = TunnelConfig(
      id: 'u',
      connectionId: 'a',
      name: 'x',
      localPort: port,
      remoteHost: '127.0.0.1',
      remotePort: web.port,
    );
    await session.tunnels.start(clash, session.remote!);
    expect(session.tunnels.error('u'), contains('already in use'));
    await session.tunnels.stop('t');
    await expectLater(Socket.connect('127.0.0.1', port), throwsA(anything));
  }, skip: skip);

  test(
    'transfers queue, cancel without leftovers and report failures',
    () async {
      final (model, prompts, _) = build([const SecretAnswer(secret)]);
      final session = await open(model, profile('a'));
      final local = await Directory.systemTemp.createTemp('zeravi-local-');
      addTearDown(() => local.delete(recursive: true));
      final big = File('${local.path}/big.bin');
      final sink = big.openWrite();
      final chunk = List.filled(1024 * 1024, 7);
      for (var i = 0; i < 60; i++) {
        sink.add(chunk);
      }
      await sink.close();
      await File('${local.path}/small.txt').writeAsString('small');
      final first = model.transfer(session, TransferDirection.upload, [
        big.path,
      ], base);
      final second = model.transfer(session, TransferDirection.upload, [
        '${local.path}/small.txt',
      ], base);
      await until(() => (model.transfers.current?.bytes ?? 0) > 0, 'progress');
      model.transfers.cancel(model.transfers.current!);
      expect(await first, isFalse);
      expect(await second, isTrue);
      expect(model.transfers.jobs.last.state, TransferState.cancelled);
      await until(() => folder.listSync().length == 1, 'staging cleanup');
      expect(File('${folder.path}/small.txt').readAsStringSync(), 'small');
      expect(
        await model.transfer(session, TransferDirection.download, [
          '$base/missing',
        ], local.path),
        isFalse,
      );
      expect(prompts.messages.last, contains('failed'));
      prompts.overwrite = false;
      await File('${local.path}/small.txt').writeAsString('changed');
      expect(
        await model.transfer(session, TransferDirection.upload, [
          '${local.path}/small.txt',
        ], base),
        isFalse,
      );
      expect(File('${folder.path}/small.txt').readAsStringSync(), 'small');
    },
    skip: skip,
  );

  test('editor keeps line endings, detects conflicts and saves', () async {
    final (model, _, _) = build([const SecretAnswer(secret)]);
    final session = await open(model, profile('a'));
    final file = File('${folder.path}/win.ini')
      ..writeAsStringSync('a=1\r\nb=2\r\n');
    await session.openFile('$base/win.ini');
    final doc = session.activeDocument!;
    expect(doc.dirty, isFalse);
    doc.controller.text = 'a=1\r\nb=3\r\n';
    await until(() => doc.dirty, 'dirty flag');
    await session.saveDocument(doc);
    expect(file.readAsStringSync(), 'a=1\r\nb=3\r\n');
    expect(doc.dirty, isFalse);
    file.writeAsStringSync('someone else');
    doc.controller.text = 'mine';
    await until(() => doc.dirty, 'dirty flag');
    await expectLater(session.saveDocument(doc), throwsStateError);
    expect(file.readAsStringSync(), 'someone else');
    expect((doc.dirty, doc.saving), (true, false));
  }, skip: skip);

  test(
    'a dropped connection comes back with its terminals and files',
    () async {
      final (model, prompts, _) = build([const SecretAnswer(secret)]);
      final session = await open(model, profile('a'));
      await session.openDirectory(base);
      final tab = session.terminal!;
      await until(() => tab.alive, 'shell');
      tab.insert('echo mar""ker', execute: true);
      await until(() => tab.transcript.contains('\nmarker'), 'shell output');
      session.remote!.client.close();
      await until(() => session.status == SessionStatus.reconnecting, 'loss');
      await until(() => session.connected && tab.alive, 'reconnect');
      expect(session.path, base);
      expect(tab.transcript, contains('\nmarker'));
      expect(prompts.problems, hasLength(1), reason: 'must not ask again');
      await until(() => session.monitor!.snapshot != null, 'metrics resume');
      expect(session.monitor!.snapshot!.hostname, 'web-01');
      expect(session.monitor!.snapshot!.os, 'Ubuntu 24.04 LTS');
    },
    skip: skip,
  );
}
