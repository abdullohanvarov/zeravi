import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';

import '../ui/kit.dart' show ThemeMode;

import 'package:path/path.dart' as p;

import 'app_store.dart';

enum FileSort { name, size, modified, type }

enum Accent { glaze, blue, gold, violet }

class Preferences {
  Preferences();

  FileSort sort = FileSort.name;
  bool descending = false,
      showHidden = false,
      foldersFirst = true,
      compact = true,
      gridView = false,
      showTerminal = true,
      terminalBottom = false,
      sidebarCollapsed = false,
      wordWrap = false,
      autoReconnect = true;
  double terminalWidth = 520,
      terminalHeight = 300,
      explorerWidth = 340,
      terminalFont = 13,
      editorFont = 13;
  int pollSeconds = 5;
  ThemeMode theme = ThemeMode.dark;
  Accent accent = Accent.glaze;

  factory Preferences.load(AppStore store) {
    final result = Preferences();
    result.theme =
        ThemeMode.values.asNameMap()[store.setting('theme')] ?? ThemeMode.dark;
    Map<String, dynamic> map;
    try {
      map = jsonDecode(
        store.setting('file_view') ?? '{}',
      ) as Map<String, dynamic>;
    } catch (_) {
      return result; // Unreadable preferences fall back to defaults.
    }
    bool flag(String key, bool fallback) =>
        map[key] is bool ? map[key] as bool : fallback;
    double number(String key, double fallback, double low, double high) {
      final value = map[key];
      return value is num && value.isFinite
          ? value.toDouble().clamp(low, high)
          : fallback;
    }

    return result
      ..sort = FileSort.values.asNameMap()[map['sort']] ?? FileSort.name
      ..accent = Accent.values.asNameMap()[map['accent']] ?? Accent.glaze
      ..descending = flag('descending', false)
      ..showHidden = flag('showHidden', false)
      ..foldersFirst = flag('foldersFirst', true)
      ..compact = flag('compact', true)
      ..gridView = flag('gridView', false)
      ..showTerminal = flag('showTerminal', true)
      ..terminalBottom = flag('terminalBottom', false)
      ..sidebarCollapsed = flag('connectionsCollapsed', false)
      ..wordWrap = flag('wordWrap', false)
      ..autoReconnect = flag('autoReconnect', true)
      ..terminalWidth = number('terminalWidth', 520, 280, 1600)
      ..terminalHeight = number('terminalHeight', 300, 140, 1000)
      ..explorerWidth = number('explorerWidth', 340, 240, 800)
      ..terminalFont = number('terminalFont', 13, 9, 24)
      ..editorFont = number('editorFont', 13, 9, 24)
      ..pollSeconds = [2, 5, 10, 30].contains(map['pollSeconds'])
          ? map['pollSeconds'] as int
          : 5;
  }

  void save(AppStore store) {
    store.setSetting('theme', theme.name);
    store.setSetting(
      'file_view',
      jsonEncode({
        'sort': sort.name,
        'accent': accent.name,
        'descending': descending,
        'showHidden': showHidden,
        'foldersFirst': foldersFirst,
        'compact': compact,
        'gridView': gridView,
        'showTerminal': showTerminal,
        'terminalBottom': terminalBottom,
        'connectionsCollapsed': sidebarCollapsed,
        'wordWrap': wordWrap,
        'autoReconnect': autoReconnect,
        'terminalWidth': terminalWidth,
        'terminalHeight': terminalHeight,
        'explorerWidth': explorerWidth,
        'terminalFont': terminalFont,
        'editorFont': editorFont,
        'pollSeconds': pollSeconds,
      }),
    );
  }

  List<SftpName> visible(List<SftpName> entries, String filter) {
    final needle = filter.toLowerCase();
    final result = entries
        .where(
          (e) =>
              (showHidden || !e.filename.startsWith('.')) &&
              e.filename.toLowerCase().contains(needle),
        )
        .toList();
    int byName(SftpName a, SftpName b) =>
        a.filename.toLowerCase().compareTo(b.filename.toLowerCase());
    result.sort((a, b) {
      if (foldersFirst && a.attr.isDirectory != b.attr.isDirectory) {
        return a.attr.isDirectory ? -1 : 1;
      }
      var order = switch (sort) {
        FileSort.name => byName(a, b),
        FileSort.size => (a.attr.size ?? 0).compareTo(b.attr.size ?? 0),
        FileSort.modified => (a.attr.modifyTime ?? 0).compareTo(
          b.attr.modifyTime ?? 0,
        ),
        FileSort.type => fileType(a).compareTo(fileType(b)),
      };
      if (order == 0) order = byName(a, b);
      return descending ? -order : order;
    });
    return result;
  }
}

String fileType(SftpName entry) => entry.attr.isDirectory
    ? 'folder'
    : p.posix.extension(entry.filename).toLowerCase();
