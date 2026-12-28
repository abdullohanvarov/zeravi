import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'connection.dart';

const applicationId = 'com.example.zeravi';

class AppStore {
  AppStore(this.database) {
    database.execute(
      'CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
    );
    database.execute('''CREATE TABLE IF NOT EXISTS connections (
      id TEXT PRIMARY KEY, name TEXT NOT NULL, host TEXT NOT NULL,
      username TEXT NOT NULL, port INTEGER NOT NULL, auth_method TEXT NOT NULL,
      key_path TEXT NOT NULL, vscode_alias TEXT NOT NULL)''');
    database.execute('''CREATE TABLE IF NOT EXISTS trusted_hosts (
      host TEXT NOT NULL, port INTEGER NOT NULL, key_type TEXT NOT NULL,
      fingerprint TEXT NOT NULL, PRIMARY KEY(host, port))''');
    // Columns added after 0.2. Existing profiles keep all their values.
    final columns = database
        .select('PRAGMA table_info(connections)')
        .map((row) => row['name'])
        .toSet();
    for (final column in {
      'grp': "TEXT NOT NULL DEFAULT ''",
      'label': "TEXT NOT NULL DEFAULT 'none'",
      'favorite': 'INTEGER NOT NULL DEFAULT 0',
      'jump_id': "TEXT NOT NULL DEFAULT ''",
      'last_used': 'INTEGER NOT NULL DEFAULT 0',
    }.entries) {
      if (!columns.contains(column.key)) {
        database.execute(
          'ALTER TABLE connections ADD COLUMN ${column.key} ${column.value}',
        );
      }
    }
    database.execute('''CREATE TABLE IF NOT EXISTS snippets (
      id TEXT PRIMARY KEY, title TEXT NOT NULL, command TEXT NOT NULL,
      connection_id TEXT NOT NULL)''');
    database.execute('''CREATE TABLE IF NOT EXISTS tunnels (
      id TEXT PRIMARY KEY, connection_id TEXT NOT NULL, name TEXT NOT NULL,
      local_port INTEGER NOT NULL, remote_host TEXT NOT NULL,
      remote_port INTEGER NOT NULL, auto_start INTEGER NOT NULL)''');
    database.execute('''CREATE TABLE IF NOT EXISTS bookmarks (
      connection_id TEXT NOT NULL, path TEXT NOT NULL,
      PRIMARY KEY(connection_id, path))''');
  }

  final Database database;

  /// `$XDG_DATA_HOME/com.example.zeravi`, the location used by every release.
  static Directory directory() {
    final env = Platform.environment;
    final data = env['XDG_DATA_HOME'];
    return Directory(
      p.join(
        data != null && p.isAbsolute(data)
            ? data
            : p.join(expandHome('~'), '.local', 'share'),
        applicationId,
      ),
    );
  }

  static AppStore open() {
    final folder = directory()..createSync(recursive: true);
    return AppStore(sqlite3.open(p.join(folder.path, 'zeravi.sqlite')));
  }

  List<ServerConnection> connections() => database
      .select(
        'SELECT * FROM connections ORDER BY favorite DESC, name COLLATE NOCASE',
      )
      .map(ServerConnection.fromMap)
      .toList();

  void save(ServerConnection connection) {
    final map = connection.toMap();
    database.execute(
      'INSERT OR REPLACE INTO connections (${map.keys.join(', ')}) '
      'VALUES (${List.filled(map.length, '?').join(', ')})',
      map.values.toList(),
    );
  }

  void delete(String id) {
    database.execute('DELETE FROM connections WHERE id = ?', [id]);
    for (final table in ['snippets', 'tunnels', 'bookmarks']) {
      database.execute('DELETE FROM $table WHERE connection_id = ?', [id]);
    }
    database.execute("UPDATE connections SET jump_id = '' WHERE jump_id = ?", [
      id,
    ]);
  }

  String? trustedKey(String host, int port) {
    final rows = database.select(
      'SELECT key_type, fingerprint FROM trusted_hosts WHERE host = ? AND port = ?',
      [host.toLowerCase(), port],
    );
    return rows.isEmpty
        ? null
        : '${rows.first['key_type']} ${rows.first['fingerprint']}';
  }

  void trust(String host, int port, String type, String fingerprint) =>
      database.execute(
        'INSERT INTO trusted_hosts (host, port, key_type, fingerprint) VALUES (?, ?, ?, ?)',
        [host.toLowerCase(), port, type, fingerprint],
      );

  void forgetHost(String host, int port) => database.execute(
    'DELETE FROM trusted_hosts WHERE host = ? AND port = ?',
    [host.toLowerCase(), port],
  );

  /// Snippets for every server plus those specific to [connectionId].
  List<Snippet> snippets([String connectionId = '']) => database
      .select(
        "SELECT * FROM snippets WHERE connection_id IN ('', ?) ORDER BY title COLLATE NOCASE",
        [connectionId],
      )
      .map(
        (row) => Snippet(
          id: row['id'] as String,
          title: row['title'] as String,
          command: row['command'] as String,
          connectionId: row['connection_id'] as String,
        ),
      )
      .toList();

  void saveSnippet(Snippet s) => database.execute(
    'INSERT OR REPLACE INTO snippets (id, title, command, connection_id) VALUES (?, ?, ?, ?)',
    [s.id, s.title, s.command, s.connectionId],
  );

  void deleteSnippet(String id) =>
      database.execute('DELETE FROM snippets WHERE id = ?', [id]);

  List<TunnelConfig> tunnels(String connectionId) => database
      .select(
        'SELECT * FROM tunnels WHERE connection_id = ? ORDER BY local_port',
        [connectionId],
      )
      .map(
        (row) => TunnelConfig(
          id: row['id'] as String,
          connectionId: row['connection_id'] as String,
          name: row['name'] as String,
          localPort: row['local_port'] as int,
          remoteHost: row['remote_host'] as String,
          remotePort: row['remote_port'] as int,
          autoStart: row['auto_start'] == 1,
        ),
      )
      .toList();

  void saveTunnel(TunnelConfig t) => database.execute(
    'INSERT OR REPLACE INTO tunnels (id, connection_id, name, local_port, remote_host, remote_port, auto_start) VALUES (?, ?, ?, ?, ?, ?, ?)',
    [
      t.id,
      t.connectionId,
      t.name,
      t.localPort,
      t.remoteHost,
      t.remotePort,
      t.autoStart ? 1 : 0,
    ],
  );

  void deleteTunnel(String id) =>
      database.execute('DELETE FROM tunnels WHERE id = ?', [id]);

  List<String> bookmarks(String connectionId) => database
      .select(
        'SELECT path FROM bookmarks WHERE connection_id = ? ORDER BY path',
        [connectionId],
      )
      .map((row) => row['path'] as String)
      .toList();

  void setBookmark(
    String connectionId,
    String path,
    bool saved,
  ) => database.execute(
    saved
        ? 'INSERT OR IGNORE INTO bookmarks (connection_id, path) VALUES (?, ?)'
        : 'DELETE FROM bookmarks WHERE connection_id = ? AND path = ?',
    [connectionId, path],
  );

  String? setting(String key) {
    final result = database.select('SELECT value FROM settings WHERE key = ?', [
      key,
    ]);
    return result.isEmpty ? null : result.first['value'] as String;
  }

  void setSetting(String key, String value) => database.execute(
    'INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)',
    [key, value],
  );

  void close() => database.close();
}

String expandHome(String path) {
  if (path == '~' || path.startsWith('~/')) {
    final home = Platform.environment['HOME'];
    if (home == null) throw StateError('Home directory is unavailable');
    return path == '~' ? home : p.join(home, path.substring(2));
  }
  return path;
}
