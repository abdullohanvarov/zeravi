import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:zeravi/data/app_store.dart';
import 'package:zeravi/data/connection.dart';
import 'package:zeravi/data/preferences.dart';
import 'package:zeravi/data/ssh_config.dart';
import 'package:zeravi/services/remote_session.dart';
import 'package:zeravi/services/server_admin.dart';
import 'package:zeravi/state/terminal_tab.dart';
import 'package:zeravi/ui/command_palette.dart';
import 'package:zeravi/ui/editor_pane.dart';
import 'package:zeravi/ui/kit.dart';

void main() {
  test('a 0.2 database is upgraded in place without losing anything', () {
    final db = sqlite3.openInMemory();
    db.execute('''CREATE TABLE connections (
      id TEXT PRIMARY KEY, name TEXT NOT NULL, host TEXT NOT NULL,
      username TEXT NOT NULL, port INTEGER NOT NULL, auth_method TEXT NOT NULL,
      key_path TEXT NOT NULL, vscode_alias TEXT NOT NULL)''');
    db.execute(
      'CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
    );
    db.execute(
      "INSERT INTO connections VALUES ('9', 'Old', '192.0.2.1', 'ubuntu', 2200, 'privateKey', '/k', 'alias')",
    );
    db.execute(
      '''INSERT INTO settings VALUES ('file_view', '{"sort":"size","gridView":true,"terminalWidth":759.7,"pollSeconds":2}')''',
    );
    AppStore(db); // First start migrates; the second must be a no-op.
    final store = AppStore(db);
    addTearDown(store.close);
    final old = store.connections().single;
    expect(
      (old.name, old.port, old.keyPath, old.vscodeAlias),
      ('Old', 2200, '/k', 'alias'),
    );
    expect(
      (old.label, old.favorite, old.jumpId),
      (ServerLabel.none, false, ''),
    );
    final prefs = Preferences.load(store);
    expect(
      (prefs.sort, prefs.gridView, prefs.pollSeconds),
      (FileSort.size, true, 2),
    );
    expect(prefs.terminalWidth, 759.7);
  });

  test('removing a server removes what belongs to it and unlinks jumps', () {
    final store = AppStore(sqlite3.openInMemory());
    addTearDown(store.close);
    ServerConnection make(String id, [String jump = '']) => ServerConnection(
      id: id,
      name: id,
      host: 'h',
      username: 'u',
      jumpId: jump,
    );
    store.save(make('a'));
    store.save(make('b', 'a'));
    store.setBookmark('a', '/srv', true);
    store.saveSnippet(const Snippet(id: '1', title: 'All', command: 'ls'));
    store.saveSnippet(
      const Snippet(id: '2', title: 'A', command: 'ls', connectionId: 'a'),
    );
    expect(store.snippets('a'), hasLength(2));
    expect(store.snippets('b'), hasLength(1));
    store.delete('a');
    expect(store.bookmarks('a'), isEmpty);
    expect(store.snippets('a'), hasLength(1));
    expect(store.connections().single.jumpId, '');
  });

  test('SSH config import keeps concrete hosts only', () {
    final hosts = parseSshConfig('''
Include other
Host *
  User everyone
Host web prod-web
  HostName 192.0.2.4
  User deploy
  Port 2222
  IdentityFile ~/.ssh/id_ed25519
Host db-*
  HostName 192.0.2.5
Host zeravi-123
  HostName 192.0.2.6
Match host x
  User nobody
Host plain
''', defaultUser: 'me');
    expect(hosts.map((h) => h.name), ['web', 'prod-web', 'plain']);
    expect(hosts.first.address, 'deploy@192.0.2.4:2222');
    expect(hosts.first.keyPath, '~/.ssh/id_ed25519');
    expect(hosts.last.address, 'me@plain');
    expect(hosts.last.authMethod, AuthMethod.password);
  });

  test('systemd, docker and socket output is parsed', () {
    final units = ServerAdmin.parseUnits('''
nginx.service loaded active running A web server
● bad.service loaded failed failed Broken thing
user@1000.service loaded active running User Manager for UID 1000
garbage line
''');
    expect(units.map((u) => u.name), [
      'nginx.service',
      'bad.service',
      'user@1000.service',
    ]);
    expect((units[0].running, units[1].failed), (true, true));
    final containers = ServerAdmin.parseContainers(
      '{"ID":"abc","Names":"web","Image":"nginx","State":"running","Status":"Up 2 days","Ports":""}\nwarning: x\n',
    );
    expect((containers.single.name, containers.single.running), ('web', true));
    final ports = ServerAdmin.parsePorts('''
tcp LISTEN 0 511 *:443 *:* users:(("caddy",pid=1,fd=3))
tcp LISTEN 0 4096 [::1]:6379 [::]:*
tcp LISTEN 0 128 0.0.0.0:22 0.0.0.0:* users:(("sshd",pid=5,fd=3))
''');
    expect(ports.map((p) => p.port), [22, 443, 6379]);
    expect(ports.map((p) => p.public), [true, true, false]);
    expect(ports.first.process, 'sshd');
  });

  test('shell words are always quoted literally', () {
    expect(shellQuote("a'b; rm -rf /"), "'a'\"'\"'b; rm -rf /'");
    expect(terminalDirectoryCommand('/srv/my app'), "cd -- '/srv/my app'\r");
    expect(() => terminalDirectoryCommand('relative'), throwsArgumentError);
    expect(() => shellQuote('a\u0000b'), throwsArgumentError);
  });

  test('the command palette matches all words and ranks titles first', () {
    final commands = [
      Command(Icons.add, 'Show files', () {}, detail: 'restart'),
      Command(Icons.add, 'Run: Restart app', () {}),
      Command(Icons.add, 'Restart shell', () {}),
    ];
    expect(filterCommands(commands, 'restart').map((c) => c.title), [
      'Restart shell',
      'Run: Restart app',
      'Show files',
    ]);
    expect(
      filterCommands(commands, 'app run').single.title,
      'Run: Restart app',
    );
    expect(filterCommands(commands, 'zzz'), isEmpty);
  });

  test('languages are detected from names, folders and extensions', () {
    expect(languageFor('/app/Dockerfile')?.$1, 'Dockerfile');
    expect(languageFor('/etc/nginx/sites-enabled/shop')?.$1, 'nginx');
    expect(languageFor('/srv/.env.production')?.$1, 'Shell');
    expect(languageFor('/a/docker-compose.yml')?.$1, 'YAML');
    expect(languageFor('/a/README'), isNull);
  });
}
