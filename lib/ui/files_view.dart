import 'dart:async';

import 'package:dartssh2/dartssh2.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../data/connection.dart' show validateFileName;
import '../data/preferences.dart';
import '../services/file_transfer.dart';
import '../services/remote_session.dart';
import '../services/server_admin.dart';
import '../state/app_model.dart';
import '../state/server_session.dart';
import 'editor_pane.dart';
import 'kit.dart';
import 'native_drag.dart';
import 'session_view.dart' show Notify;

String permissionsText(SftpFileAttrs attrs) {
  final mode = attrs.mode?.value;
  if (mode == null) return '–';
  const letters = 'rwxrwxrwx';
  return [
    for (var i = 0; i < 9; i++) mode & (1 << (8 - i)) != 0 ? letters[i] : '-',
  ].join();
}

String modifiedText(SftpFileAttrs attrs) {
  final seconds = attrs.modifyTime;
  if (seconds == null) return '–';
  final t = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
}

class FilesView extends StatefulWidget {
  const FilesView({
    super.key,
    required this.model,
    required this.session,
    required this.nativeDrag,
    required this.onMessage,
    required this.onTerminal,
    required this.onCode,
  });
  final AppModel model;
  final ServerSession session;
  final bool nativeDrag;
  final Notify onMessage;
  final ValueChanged<String> onTerminal;
  final Future<void> Function(String path, {bool directory}) onCode;
  @override
  State<FilesView> createState() => FilesViewState();
}

class FilesViewState extends State<FilesView> {
  final pathField = TextEditingController();
  final pathFocus = FocusNode();
  final filterField = TextEditingController();
  final filterFocus = FocusNode();
  final listFocus = FocusNode();
  final folderKeys = <String, GlobalKey>{};
  bool editingPath = false, dropping = false, working = false, covered = true;
  String? dropFolder, anchor, lastTap;
  DateTime lastTapTime = DateTime(0);
  EditorDocument? lastDocument;
  ({List<String> paths, bool move})? clip;

  ServerSession get session => widget.session;
  AppModel get model => widget.model;
  Preferences get prefs => model.prefs;
  List<SftpName> get visible => prefs.visible(session.entries, session.filter);
  bool get ready => session.connected && session.path.isNotEmpty && !working;
  Set<String> get marks => model.store.bookmarks(session.connection.id).toSet();

  List<SftpName> get selected => session.entries
      .where((e) => session.selection.contains(session.full(e.filename)))
      .toList();

  @override
  void initState() {
    super.initState();
    pathFocus.addListener(() {
      if (!pathFocus.hasFocus && editingPath) {
        setState(() => editingPath = false);
      }
    });
  }

  @override
  void dispose() {
    for (final node in [pathFocus, filterFocus, listFocus]) {
      node.dispose();
    }
    pathField.dispose();
    filterField.dispose();
    super.dispose();
  }

  // Operations ----------------------------------------------------------
  Future<void> run(Future<void> Function(RemoteSession remote) action) async {
    final remote = session.remote;
    if (remote == null || working) return;
    setState(() => working = true);
    try {
      await action(remote);
    } catch (error) {
      widget.onMessage(
        error is SftpStatusError ? error.message : friendlyError(error),
        error: true,
      );
    } finally {
      if (mounted) setState(() => working = false);
      if (session.connected) await session.refresh();
    }
  }

  Future<void> open(SftpName entry) async {
    final path = session.full(entry.filename);
    if (entry.attr.isDirectory) return session.openDirectory(path);
    final remote = session.remote;
    if (remote == null) return;
    try {
      if (entry.attr.isSymbolicLink &&
          (await remote.sftp.stat(path)).isDirectory) {
        return await session.openDirectory(path);
      }
      await session.openFile(path);
    } catch (error) {
      widget.onMessage(
        error is FormatException
            ? '${entry.filename} is not a UTF-8 text file.'
            : error is SftpStatusError
            ? 'Could not open ${entry.filename}: ${error.message}'
            : '$error',
        error: true,
      );
    }
  }

  Future<void> create({required bool folder}) async {
    final name = await promptDialog(
      context,
      folder ? 'New folder' : 'New file',
      label: 'Name',
      action: 'Create',
      validator: _freeName,
    );
    if (name == null) return;
    final target = session.full(name);
    await run((remote) async {
      folder
          ? await remote.sftp.mkdir(target)
          : await remote.createFile(target);
    });
    if (!folder && session.connected) {
      await session.openFile(target).catchError((Object _) {});
    }
  }

  String? _freeName(String? value) =>
      validateFileName(value) ??
      (session.entries.any((entry) => entry.filename == value)
          ? 'That name is already used here'
          : null);

  bool _openInEditor(Iterable<String> paths) {
    final blocked = session.documents.where(
      (doc) => paths.any(
        (path) => doc.path == path || doc.path.startsWith('$path/'),
      ),
    );
    if (blocked.isEmpty) return false;
    widget.onMessage(
      'Close ${blocked.first.name} in the editor first.',
      error: true,
    );
    return true;
  }

  Future<void> rename(SftpName entry) async {
    final source = session.full(entry.filename);
    if (_openInEditor([source])) return;
    final name = await promptDialog(
      context,
      'Rename ${entry.filename}',
      label: 'Name',
      action: 'Rename',
      initial: entry.filename,
      validator: (value) => value == entry.filename ? null : _freeName(value),
    );
    if (name == null || name == entry.filename) return;
    await run((remote) => remote.rename(source, session.full(name)));
  }

  Future<void> delete(List<SftpName> items) async {
    if (items.isEmpty) return;
    final paths = [for (final e in items) session.full(e.filename)];
    if (_openInEditor(paths)) return;
    final folders = items.where((e) => e.attr.isDirectory).length;
    if (!await confirmDialog(
      context,
      items.length == 1
          ? 'Delete ${items.first.filename}?'
          : 'Delete ${items.length} items?',
      '${folders > 0 ? 'Folders are deleted with everything inside. ' : ''}'
      'The server has no trash, so this cannot be undone.',
      action: 'Delete permanently',
      danger: true,
    )) {
      return;
    }
    await run((remote) => remote.deletePaths(paths));
  }

  void copyItems({required bool move}) {
    if (session.selection.isEmpty) return;
    setState(() => clip = (paths: session.selection.toList(), move: move));
    widget.onMessage(
      '${clip!.paths.length} item${clip!.paths.length == 1 ? '' : 's'} ready to ${move ? 'move' : 'copy'}. Paste in another folder.',
    );
  }

  Future<void> paste() async {
    final items = clip;
    if (items == null) return;
    if (items.move && _openInEditor(items.paths)) return;
    final target = session.path;
    await run((remote) async {
      await remote.paste(items.paths, target, move: items.move);
      if (items.move) clip = null;
    });
  }

  Future<void> uploadFiles() async {
    final target = session.path;
    final files = await openFiles();
    if (files.isEmpty) return;
    await model.transfer(session, TransferDirection.upload, [
      for (final file in files) file.path,
    ], target);
  }

  Future<void> uploadFolder() async {
    final target = session.path;
    final folder = await getDirectoryPath(confirmButtonText: 'Upload folder');
    if (folder == null) return;
    await model.transfer(session, TransferDirection.upload, [folder], target);
  }

  Future<void> download(List<SftpName> items) async {
    final sources = [for (final e in items) session.full(e.filename)];
    final target = await getDirectoryPath(confirmButtonText: 'Download here');
    if (target == null) return;
    if (await model.transfer(
      session,
      TransferDirection.download,
      sources,
      target,
    )) {
      widget.onMessage('Downloaded to $target');
    }
  }

  Future<void> compress(List<SftpName> items) async {
    final name = await promptDialog(
      context,
      'Compress ${items.length == 1 ? items.first.filename : '${items.length} items'}',
      label: 'Archive name',
      action: 'Compress',
      initial:
          '${items.length == 1 ? items.first.filename : p.posix.basename(session.path)}.tar.gz',
      validator: _freeName,
    );
    if (name == null) return;
    await run((_) async {
      await session.admin.compress(session.path, [
        for (final e in items) e.filename,
      ], name);
      widget.onMessage('Created $name');
    });
  }

  Future<void> extract(SftpName entry) => run((_) async {
    final folder = await session.admin.extract(session.path, entry.filename);
    widget.onMessage('Extracted into $folder');
  });

  Future<void> permissions(SftpName entry) async {
    final current = ((entry.attr.mode?.value ?? 0) & 0xfff)
        .toRadixString(8)
        .padLeft(3, '0');
    final mode = await promptDialog(
      context,
      'Permissions of ${entry.filename}',
      label: 'Mode',
      action: 'Apply',
      initial: current,
      mono: true,
      helper: 'For example 644 for files, 755 for folders and scripts.',
      validator: (v) => RegExp(r'^[0-7]{3,4}$').hasMatch(v ?? '')
          ? null
          : 'Use three or four digits from 0 to 7',
    );
    if (mode == null || mode == current) return;
    final path = session.full(entry.filename);
    await run((_) => session.admin.chmod(path, mode));
  }

  Future<void> properties(SftpName entry) => showDialog<void>(
    context: context,
    builder: (_) => _Properties(session, entry),
  );

  Future<void> searchServer() async {
    if (!session.connected) return;
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _ServerSearch(session.admin, session.path),
    );
    if (result == null || !mounted) return;
    await session.openDirectory(p.posix.dirname(result));
    session.update(() => session.selection.add(result));
    final entry = session.entries
        .where((e) => session.full(e.filename) == result)
        .firstOrNull;
    if (entry != null && entry.attr.isFile) await open(entry);
  }

  void toggleBookmark() {
    model.store.setBookmark(
      session.connection.id,
      session.path,
      !marks.contains(session.path),
    );
    setState(() {});
  }

  // Selection -----------------------------------------------------------
  void tap(SftpName entry) {
    listFocus.requestFocus();
    final path = session.full(entry.filename);
    final keys = HardwareKeyboard.instance;
    final now = DateTime.now();
    final twice =
        lastTap == path &&
        now.difference(lastTapTime) < const Duration(milliseconds: 400);
    lastTap = path;
    lastTapTime = now;
    if (twice && !keys.isControlPressed && !keys.isShiftPressed) {
      lastTap = null;
      open(entry);
      return;
    }
    session.update(() {
      if (keys.isControlPressed) {
        if (!session.selection.remove(path)) session.selection.add(path);
        anchor = path;
      } else if (keys.isShiftPressed && anchor != null) {
        final paths = [for (final e in visible) session.full(e.filename)];
        final a = paths.indexOf(anchor!), b = paths.indexOf(path);
        session.selection.clear();
        if (a >= 0) {
          session.selection.addAll(
            paths.sublist(a < b ? a : b, (a < b ? b : a) + 1),
          );
        }
      } else {
        session.selection
          ..clear()
          ..add(path);
        anchor = path;
      }
    });
  }

  void moveSelection(int offset) {
    final items = visible;
    if (items.isEmpty) return;
    final index = items.indexWhere((e) => session.full(e.filename) == anchor);
    final next = (index + offset).clamp(0, items.length - 1);
    anchor = session.full(items[next].filename);
    session.update(
      () => session.selection
        ..clear()
        ..add(anchor!),
    );
  }

  Future<void> menu(Offset position, [SftpName? entry]) async {
    if (entry != null &&
        !session.selection.contains(session.full(entry.filename))) {
      session.update(
        () => session.selection
          ..clear()
          ..add(session.full(entry.filename)),
      );
    }
    final items = entry == null ? <SftpName>[] : selected;
    final one = items.length == 1 ? items.first : null;
    final path = one == null ? session.path : session.full(one.filename);
    final folder = one == null || one.attr.isDirectory;
    final action = await menuAt<String>(context, position, [
      if (items.isEmpty) ...[
        menuItem('file', Icons.note_add_outlined, 'New file', enabled: ready),
        menuItem(
          'folder',
          Icons.create_new_folder_outlined,
          'New folder',
          enabled: ready,
        ),
        const PopupMenuDivider(),
      ],
      if (one != null) menuItem('open', Icons.open_in_new, 'Open'),
      if (one != null && ServerAdmin.isArchive(one.filename))
        menuItem('extract', Icons.unarchive_outlined, 'Extract here'),
      if (items.length < 2) ...[
        menuItem(
          'terminal',
          Icons.terminal,
          folder ? 'Open in terminal' : 'Open folder in terminal',
        ),
        menuItem('code', Icons.code, 'Open in VS Code'),
        const PopupMenuDivider(),
      ],
      if (items.isNotEmpty) ...[
        menuItem('cut', Icons.content_cut, 'Cut', shortcut: 'Ctrl+X'),
        menuItem('copy', Icons.copy, 'Copy', shortcut: 'Ctrl+C'),
      ],
      menuItem(
        'paste',
        Icons.paste,
        'Paste',
        shortcut: 'Ctrl+V',
        enabled: clip != null && ready,
      ),
      if (items.isNotEmpty) ...[
        menuItem('download', Icons.download, 'Download'),
        menuItem('compress', Icons.archive_outlined, 'Compress'),
      ],
      menuItem('path', Icons.link, 'Copy path'),
      if (one != null) ...[
        const PopupMenuDivider(),
        menuItem(
          'rename',
          Icons.edit_outlined,
          'Rename',
          shortcut: 'F2',
          enabled: ready,
        ),
        menuItem(
          'mode',
          Icons.lock_outline,
          'Permissions',
          enabled: ready && !one.attr.isSymbolicLink,
        ),
        menuItem('info', Icons.info_outline, 'Properties'),
      ],
      if (items.isNotEmpty) ...[
        const PopupMenuDivider(),
        menuItem(
          'delete',
          Icons.delete_outline,
          'Delete',
          shortcut: 'Del',
          enabled: ready,
          color: context.z.bad,
        ),
      ],
    ]);
    if (!mounted) return;
    switch (action) {
      case 'file':
        await create(folder: false);
      case 'folder':
        await create(folder: true);
      case 'open':
        await open(one!);
      case 'extract':
        await extract(one!);
      case 'terminal':
        widget.onTerminal(folder ? path : p.posix.dirname(path));
      case 'code':
        await widget.onCode(path, directory: folder);
      case 'cut':
        copyItems(move: true);
      case 'copy':
        copyItems(move: false);
      case 'paste':
        await paste();
      case 'download':
        await download(items);
      case 'compress':
        await compress(items);
      case 'path':
        await Clipboard.setData(
          ClipboardData(
            text: items.length > 1 ? session.selection.join('\n') : path,
          ),
        );
        widget.onMessage('Path copied.');
      case 'rename':
        await rename(one!);
      case 'mode':
        await permissions(one!);
      case 'info':
        await properties(one!);
      case 'delete':
        await delete(items);
    }
  }

  void editPath() {
    pathField.text = session.path;
    pathField.selection = TextSelection(
      baseOffset: 0,
      extentOffset: session.path.length,
    );
    setState(() => editingPath = true);
    pathFocus.requestFocus();
  }

  String? folderAt(Offset global) {
    for (final entry in folderKeys.entries) {
      final box = entry.value.currentContext?.findRenderObject();
      if (box is RenderBox &&
          box.attached &&
          box.size.contains(box.globalToLocal(global))) {
        return entry.key;
      }
    }
    return null;
  }

  // Layout --------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    if (session.activeDocument != lastDocument) {
      lastDocument = session.activeDocument;
      covered = true;
    }
    if (filterField.text != session.filter) filterField.text = session.filter;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyL, control: true): editPath,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            filterFocus.requestFocus,
        const SingleActivator(LogicalKeyboardKey.keyH, control: true): () =>
            model.setPrefs((prefs) => prefs.showHidden = !prefs.showHidden),
        const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): () =>
            session.go(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true): () =>
            session.go(1),
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final editing = session.activeDocument != null;
          final wide = constraints.maxWidth >= 620;
          if (!editing) return browser();
          final editor = EditorPane(
            model: model,
            session: session,
            onMessage: widget.onMessage,
            onBack: wide ? null : () => setState(() => covered = false),
          );
          if (!wide) {
            return covered
                ? editor
                : Column(
                    children: [
                      Expanded(child: browser()),
                      const Divider(),
                      TextButton(
                        onPressed: () => setState(() => covered = true),
                        child: Text('Back to ${session.activeDocument!.name}'),
                      ),
                    ],
                  );
          }
          final highest = constraints.maxWidth - 340;
          final width = prefs.explorerWidth.clamp(240.0, highest);
          return Row(
            children: [
              SizedBox(width: width, child: browser()),
              Splitter(
                label: 'Resize file list',
                onDelta: (delta) => setState(
                  () => prefs.explorerWidth = (width + delta).clamp(
                    240.0,
                    highest,
                  ),
                ),
                onEnd: () => prefs.save(model.store),
                onReset: () =>
                    model.setPrefs((prefs) => prefs.explorerWidth = 340),
              ),
              Expanded(child: editor),
            ],
          );
        },
      ),
    );
  }

  Widget browser() {
    final z = context.z;
    return DropTarget(
      key: const ValueKey('remote-drop-zone'),
      enable:
          ready &&
          session.section == Section.files &&
          model.activeId == session.connection.id &&
          (ModalRoute.of(context)?.isCurrent ?? true),
      onDragEntered: (d) => setState(() {
        dropping = true;
        dropFolder = folderAt(d.globalPosition);
      }),
      onDragUpdated: (d) =>
          setState(() => dropFolder = folderAt(d.globalPosition)),
      onDragExited: (_) => setState(() => dropping = false),
      onDragDone: (d) {
        setState(() => dropping = false);
        final target = folderAt(d.globalPosition) ?? session.path;
        unawaited(
          model.transfer(session, TransferDirection.upload, [
            for (final file in d.files) file.path,
          ], target),
        );
      },
      child: Stack(
        children: [
          LayoutBuilder(
            builder: (context, constraints) => Column(
              children: [
                _toolbar(constraints.maxWidth),
                _pathBar(),
                const Divider(),
                SizedBox(
                  height: 2,
                  child: session.loading || working
                      ? const LinearProgressIndicator(minHeight: 2)
                      : null,
                ),
                Expanded(child: _listing(constraints.maxWidth)),
                _footer(),
              ],
            ),
          ),
          if (dropping)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: z.accent.withValues(alpha: .1),
                    border: Border.all(color: z.accent, width: 2),
                  ),
                  child: Panel(
                    child: Text(
                      'Drop to upload into ${p.posix.basename(dropFolder ?? session.path)}',
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _toolbar(double width) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 7, 8, 0),
    child: Row(
      children: [
        Act(
          Icons.arrow_back,
          'Back (Alt+Left)',
          session.canGo(-1) ? () => session.go(-1) : null,
        ),
        Act(
          Icons.arrow_forward,
          'Forward (Alt+Right)',
          session.canGo(1) ? () => session.go(1) : null,
        ),
        Act(
          Icons.arrow_upward,
          'Parent folder',
          session.path.isEmpty || session.path == '/'
              ? null
              : () => session.openDirectory(p.posix.dirname(session.path)),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: SearchBox(
            width: null,
            hint: width < 420 ? 'Filter' : 'Filter this folder',
            controller: filterField,
            focusNode: filterFocus,
            onChanged: (value) => session.update(() => session.filter = value),
          ),
        ),
        const SizedBox(width: 6),
        if (width >= 420)
          Act(
            Icons.travel_explore,
            'Search the server from here',
            ready ? searchServer : null,
          ),
        PopupMenuButton<String>(
          tooltip: 'New or upload',
          enabled: ready,
          iconSize: 18,
          iconColor: context.z.muted,
          padding: EdgeInsets.zero,
          icon: const Icon(Icons.add),
          onSelected: (value) => switch (value) {
            'file' => create(folder: false),
            'folder' => create(folder: true),
            'upload' => uploadFiles(),
            _ => uploadFolder(),
          },
          itemBuilder: (_) => [
            menuItem('file', Icons.note_add_outlined, 'New file'),
            menuItem('folder', Icons.create_new_folder_outlined, 'New folder'),
            const PopupMenuDivider(),
            menuItem('upload', Icons.upload_file, 'Upload files'),
            menuItem(
              'uploadFolder',
              Icons.drive_folder_upload,
              'Upload folder',
            ),
          ],
        ),
        PopupMenuButton<String>(
          tooltip: 'View options',
          iconSize: 18,
          iconColor: context.z.muted,
          padding: EdgeInsets.zero,
          icon: const Icon(Icons.tune),
          onSelected: (value) => model.setPrefs((prefs) {
            switch (value) {
              case 'grid':
                prefs.gridView = !prefs.gridView;
              case 'hidden':
                prefs.showHidden = !prefs.showHidden;
              case 'folders':
                prefs.foldersFirst = !prefs.foldersFirst;
              case 'compact':
                prefs.compact = !prefs.compact;
              case 'descending':
                prefs.descending = !prefs.descending;
              default:
                prefs.sort = FileSort.values.byName(value);
            }
          }),
          itemBuilder: (_) => [
            _check('grid', 'Grid view', prefs.gridView),
            _check('hidden', 'Show dot files', prefs.showHidden),
            _check('folders', 'Folders first', prefs.foldersFirst),
            _check('compact', 'Compact', prefs.compact),
            const PopupMenuDivider(),
            for (final sort in FileSort.values)
              _check(sort.name, 'Sort by ${sort.name}', prefs.sort == sort),
            _check('descending', 'Reverse order', prefs.descending),
          ],
        ),
      ],
    ),
  );

  PopupMenuItem<String> _check(String value, String text, bool on) =>
      PopupMenuItem(
        value: value,
        height: 34,
        child: Row(
          children: [
            Icon(
              Icons.check,
              size: 16,
              color: on ? context.z.accent : Colors.transparent,
            ),
            const SizedBox(width: 10),
            Text(text),
          ],
        ),
      );

  Widget _pathBar() {
    final z = context.z;
    final parts = session.path.split('/').where((s) => s.isNotEmpty).toList();
    final saved = marks;
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Act(
            Icons.home_outlined,
            'Home folder',
            session.home == null
                ? null
                : () => session.openDirectory(session.home!),
          ),
          Expanded(
            child: editingPath
                ? SizedBox(
                    height: 30,
                    child: TextField(
                      controller: pathField,
                      focusNode: pathFocus,
                      style: const TextStyle(
                        fontFamily: monoFont,
                        fontSize: 12,
                      ),
                      decoration: const InputDecoration(
                        contentPadding: EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onSubmitted: (value) {
                        setState(() => editingPath = false);
                        session.openDirectory(value.trim());
                      },
                    ),
                  )
                : GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: editPath,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        // Keep the current folder in sight on deep paths.
                        reverse: true,
                        child: Row(
                          children: [
                            _crumb('/', '/', parts.isEmpty),
                            for (final (i, part) in parts.indexed) ...[
                              if (i > 0)
                                Text('/', style: TextStyle(color: z.muted)),
                              _crumb(
                                part,
                                '/${parts.take(i + 1).join('/')}',
                                i == parts.length - 1,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Bookmarks',
            iconSize: 18,
            padding: EdgeInsets.zero,
            icon: Icon(
              saved.contains(session.path)
                  ? Icons.bookmark
                  : Icons.bookmark_outline,
              color: saved.contains(session.path) ? z.accent : z.muted,
            ),
            onSelected: (value) =>
                value.isEmpty ? toggleBookmark() : session.openDirectory(value),
            itemBuilder: (_) => [
              menuItem(
                '',
                saved.contains(session.path)
                    ? Icons.bookmark_remove_outlined
                    : Icons.bookmark_add_outlined,
                saved.contains(session.path)
                    ? 'Remove this bookmark'
                    : 'Bookmark this folder',
              ),
              if (saved.isNotEmpty) const PopupMenuDivider(),
              for (final path in saved)
                menuItem(path, Icons.folder_outlined, path),
            ],
          ),
          Act(
            Icons.terminal,
            'Open this folder in a terminal',
            ready ? () => widget.onTerminal(session.path) : null,
          ),
          Act(
            Icons.refresh,
            'Refresh (F5)',
            session.connected ? session.refresh : null,
          ),
        ],
      ),
    );
  }

  Widget _crumb(String text, String path, bool last) => TextButton(
    onPressed: last ? editPath : () => session.openDirectory(path),
    style: TextButton.styleFrom(
      foregroundColor: last ? context.z.text : context.z.muted,
      minimumSize: const Size(0, 28),
      padding: const EdgeInsets.symmetric(horizontal: 5),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    child: Text(text),
  );

  Widget _listing(double width) {
    final items = visible;
    if (session.fileError != null) {
      return EmptyState(
        Icons.error_outline,
        'This folder could not be opened',
        session.fileError!,
        action: OutlinedButton(
          onPressed: session.connected ? session.refresh : null,
          child: Text(
            session.path.isEmpty ? 'Try again' : 'Back to ${session.path}',
          ),
        ),
      );
    }
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            moveSelection(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            moveSelection(-1),
        const SingleActivator(LogicalKeyboardKey.enter): () {
          if (selected.length == 1) open(selected.first);
        },
        const SingleActivator(LogicalKeyboardKey.backspace): () {
          if (session.path != '/') {
            session.openDirectory(p.posix.dirname(session.path));
          }
        },
        const SingleActivator(LogicalKeyboardKey.delete): () =>
            delete(selected),
        const SingleActivator(LogicalKeyboardKey.f2): () {
          if (selected.length == 1) rename(selected.first);
        },
        const SingleActivator(LogicalKeyboardKey.keyA, control: true): () =>
            session.update(
              () => session.selection.addAll([
                for (final e in visible) session.full(e.filename),
              ]),
            ),
        const SingleActivator(LogicalKeyboardKey.keyC, control: true): () =>
            copyItems(move: false),
        const SingleActivator(LogicalKeyboardKey.keyX, control: true): () =>
            copyItems(move: true),
        const SingleActivator(LogicalKeyboardKey.keyV, control: true): paste,
      },
      child: Focus(
        focusNode: listFocus,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            listFocus.requestFocus();
            session.update(session.selection.clear);
          },
          onSecondaryTapUp: (d) => menu(d.globalPosition),
          child: items.isEmpty
              ? session.loading
                    ? const SizedBox.expand()
                    : EmptyState(
                        Icons.folder_open,
                        session.entries.isEmpty
                            ? 'This folder is empty'
                            : session.filter.isNotEmpty
                            ? 'Nothing matches “${session.filter}”'
                            : 'Only dot files here',
                        session.entries.isEmpty
                            ? 'Drop files here to upload them.'
                            : session.filter.isNotEmpty
                            ? 'Clear the filter to see everything.'
                            : 'Press Ctrl+H to show them.',
                      )
              : prefs.gridView
              ? GridView.builder(
                  key: const ValueKey('remote-grid'),
                  padding: const EdgeInsets.all(12),
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: prefs.compact ? 116 : 148,
                    mainAxisExtent: prefs.compact ? 92 : 118,
                    mainAxisSpacing: 6,
                    crossAxisSpacing: 6,
                  ),
                  itemCount: items.length,
                  itemBuilder: (_, i) => _entry(items[i], width),
                )
              : ListView.builder(
                  key: const ValueKey('remote-list'),
                  itemExtent: prefs.compact ? 30 : 38,
                  itemCount: items.length,
                  itemBuilder: (_, i) => _entry(items[i], width),
                ),
        ),
      ),
    );
  }

  (IconData, Color) _icon(SftpName entry) {
    final z = context.z;
    if (entry.attr.isDirectory) return (Icons.folder, z.accent);
    if (entry.attr.isSymbolicLink) return (Icons.link, z.muted);
    final name = entry.filename.toLowerCase();
    if (ServerAdmin.isArchive(name)) {
      return (Icons.folder_zip_outlined, z.warn);
    }
    if (RegExp(r'\.(png|jpe?g|gif|webp|svg|ico|mp4|webm|mp3)$')
        .hasMatch(name)) {
      return (Icons.image_outlined, z.muted);
    }
    if (languageFor(name) != null) {
      return (Icons.code, z.muted);
    }
    return (Icons.description_outlined, z.muted);
  }

  Widget _entry(SftpName entry, double width) {
    final z = context.z;
    final path = session.full(entry.filename);
    final (icon, color) = _icon(entry);
    final chosen = session.selection.contains(path);
    final cut = clip?.move == true && clip!.paths.contains(path);
    final meta = TextStyle(
      fontSize: 12,
      color: z.muted,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    Widget tile = prefs.gridView
        ? Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            decoration: BoxDecoration(
              color: chosen ? z.accent.withValues(alpha: .15) : null,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: prefs.compact ? 28 : 38, color: color),
                const SizedBox(height: 6),
                Text(
                  entry.filename,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, height: 1.25),
                ),
              ],
            ),
          )
        : HoverRow(
            height: prefs.compact ? 30 : 38,
            selected: chosen,
            child: Row(
              children: [
                Icon(icon, size: 17, color: color),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(entry.filename, overflow: TextOverflow.ellipsis),
                ),
                if (width >= 330)
                  SizedBox(
                    width: 76,
                    child: Text(
                      entry.attr.isDirectory ? '' : humanBytes(entry.attr.size),
                      textAlign: TextAlign.right,
                      style: meta,
                    ),
                  ),
                if (width >= 520)
                  SizedBox(
                    width: 140,
                    child: Text(
                      modifiedText(entry.attr),
                      textAlign: TextAlign.right,
                      style: meta,
                    ),
                  ),
                if (width >= 680)
                  SizedBox(
                    width: 100,
                    child: Text(
                      permissionsText(entry.attr),
                      textAlign: TextAlign.right,
                      style: meta.copyWith(fontFamily: monoFont),
                    ),
                  ),
              ],
            ),
          );
    if (cut) tile = Opacity(opacity: .45, child: tile);
    tile = GestureDetector(
      key: ValueKey('remote-entry-$path'),
      behavior: HitTestBehavior.opaque,
      onTap: () => tap(entry),
      onSecondaryTapUp: (d) => menu(d.globalPosition, entry),
      child: tile,
    );
    tile = NativeExportDrag(
      enabled: widget.nativeDrag && !entry.attr.isSymbolicLink,
      canStart: () => session.connected,
      name: entry.filename,
      prepare: () => model.export(session, path),
      child: tile,
    );
    if (entry.attr.isDirectory) {
      tile = KeyedSubtree(
        key: folderKeys.putIfAbsent(path, GlobalKey.new),
        child: tile,
      );
    }
    return tile;
  }

  Widget _footer() {
    final items = selected;
    final bytes = items.fold<int>(
      0,
      (sum, e) => sum + (e.attr.isDirectory ? 0 : e.attr.size ?? 0),
    );
    final small = Theme.of(context).textTheme.bodySmall;
    return Container(
      height: 34,
      padding: const EdgeInsets.only(left: 16, right: 6),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.z.line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              items.isEmpty
                  ? '${visible.length} item${visible.length == 1 ? '' : 's'}'
                        '${visible.length < session.entries.length ? ', ${session.entries.length - visible.length} hidden' : ''}'
                  : '${items.length} selected${bytes > 0 ? ', ${humanBytes(bytes)}' : ''}',
              overflow: TextOverflow.ellipsis,
              style: small,
            ),
          ),
          if (items.isNotEmpty) ...[
            Act(Icons.download, 'Download', () => download(items)),
            Act(
              Icons.delete_outline,
              'Delete (Del)',
              ready ? () => delete(items) : null,
            ),
          ] else if (clip != null)
            TextButton(
              onPressed: ready ? paste : null,
              child: Text(
                '${clip!.move ? 'Move' : 'Copy'} ${clip!.paths.length} here',
              ),
            ),
        ],
      ),
    );
  }
}

class _Properties extends StatefulWidget {
  const _Properties(this.session, this.entry);
  final ServerSession session;
  final SftpName entry;
  @override
  State<_Properties> createState() => _PropertiesState();
}

class _PropertiesState extends State<_Properties> {
  String? size, owner;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final remote = widget.session.remote;
    if (remote == null) return;
    final path = shellQuote(widget.session.full(widget.entry.filename));
    try {
      final who = await remote.run("stat -c '%U:%G' -- $path");
      if (mounted && who.ok) setState(() => owner = who.stdout.trim());
      if (widget.entry.attr.isDirectory) {
        final used = await remote.run(
          'du -sb -- $path 2>/dev/null | cut -f1',
          timeout: const Duration(seconds: 60),
        );
        final bytes = int.tryParse(used.stdout.trim());
        if (mounted) setState(() => size = humanBytes(bytes));
      }
    } catch (_) {
      if (mounted) setState(() => size = '–');
    }
  }

  @override
  Widget build(BuildContext context) {
    final attrs = widget.entry.attr;
    final rows = {
      'Path': widget.session.full(widget.entry.filename),
      'Kind': attrs.isDirectory
          ? 'Folder'
          : attrs.isSymbolicLink
          ? 'Symbolic link'
          : 'File',
      'Size': attrs.isDirectory
          ? size ?? 'Calculating…'
          : '${humanBytes(attrs.size)} (${attrs.size ?? 0} bytes)',
      'Modified': modifiedText(attrs),
      'Permissions':
          '${permissionsText(attrs)}  ${((attrs.mode?.value ?? 0) & 0xfff).toRadixString(8).padLeft(3, '0')}',
      'Owner': owner ?? '${attrs.userID ?? '–'}:${attrs.groupID ?? '–'}',
    };
    return AlertDialog(
      title: Text(widget.entry.filename),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final row in rows.entries)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 110,
                      child: Text(
                        row.key,
                        style: TextStyle(color: context.z.muted),
                      ),
                    ),
                    Expanded(child: SelectableText(row.value)),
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

class _ServerSearch extends StatefulWidget {
  const _ServerSearch(this.admin, this.directory);
  final ServerAdmin admin;
  final String directory;
  @override
  State<_ServerSearch> createState() => _ServerSearchState();
}

class _ServerSearchState extends State<_ServerSearch> {
  final field = TextEditingController();
  bool contents = false, busy = false;
  List<String>? results;
  String? error;

  @override
  void dispose() {
    field.dispose();
    super.dispose();
  }

  Future<void> search() async {
    if (field.text.trim().isEmpty || busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final found = await widget.admin.search(
        widget.directory,
        field.text.trim(),
        contents: contents,
      );
      if (mounted) setState(() => results = found);
    } on TimeoutException {
      if (mounted) {
        setState(
          () => error = 'The search took longer than a minute. Start from a deeper folder.',
        );
      }
    } catch (failure) {
      if (mounted) setState(() => error = friendlyError(failure));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Search in ${widget.directory}'),
    content: SizedBox(
      width: 600,
      height: 420,
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: field,
                  autofocus: true,
                  onSubmitted: (_) => search(),
                  decoration: InputDecoration(
                    hintText: contents ? 'Text inside files' : 'Part of a name',
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: false, label: Text('Names')),
                  ButtonSegment(value: true, label: Text('Contents')),
                ],
                selected: {contents},
                onSelectionChanged: (value) =>
                    setState(() => contents = value.first),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 2,
            child: busy ? const LinearProgressIndicator(minHeight: 2) : null,
          ),
          Expanded(
            child: error != null
                ? EmptyState(Icons.error_outline, 'Search stopped', error!)
                : results == null
                ? const EmptyState(
                    Icons.travel_explore,
                    'Search this folder and everything below it',
                    'Press Enter to start.',
                  )
                : results!.isEmpty
                ? const EmptyState(
                    Icons.search_off,
                    'Nothing found',
                    'Folders you cannot read are skipped.',
                  )
                : ListView.builder(
                    itemExtent: 32,
                    itemCount: results!.length,
                    itemBuilder: (context, i) => HoverRow(
                      height: 32,
                      onTap: () => Navigator.pop(context, results![i]),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          results![i],
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: monoFont,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
          if (results != null && results!.length >= 300)
            Text(
              'Showing the first 300 results.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
      FilledButton(
        onPressed: busy ? null : search,
        child: const Text('Search'),
      ),
    ],
  );
}
