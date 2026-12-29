import 'dart:ui' show AppExitResponse;

import 'data/app_store.dart';
import 'data/preferences.dart';
import 'state/app_model.dart';
import 'ui/kit.dart';
import 'ui/shell.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    runApp(ZeraviApp(model: AppModel(AppStore.open())));
  } catch (error) {
    runApp(_StorageError('$error'));
  }
}

class ZeraviApp extends StatefulWidget {
  const ZeraviApp({super.key, required this.model, this.nativeDrag = true});
  final AppModel model;
  final bool nativeDrag;
  @override
  State<ZeraviApp> createState() => _ZeraviAppState();
}

class _ZeraviAppState extends State<ZeraviApp> {
  final shell = GlobalKey<ShellState>();
  late final lifecycle = AppLifecycleListener(
    onExitRequested: () async => await shell.currentState?.confirmExit() ?? true
        ? AppExitResponse.exit
        : AppExitResponse.cancel,
  );

  @override
  void initState() {
    super.initState();
    lifecycle;
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.model,
    builder: (context, child) => MaterialApp(
      title: 'Zeravi',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light, widget.model.prefs.accent),
      darkTheme: buildTheme(Brightness.dark, widget.model.prefs.accent),
      themeMode: widget.model.prefs.theme,
      themeAnimationDuration: Duration.zero,
      home: child,
    ),
    child: Shell(
      key: shell,
      model: widget.model,
      nativeDrag: widget.nativeDrag,
    ),
  );
}

class _StorageError extends StatelessWidget {
  const _StorageError(this.error);
  final String error;
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: buildTheme(Brightness.dark, Accent.glaze),
    home: Scaffold(
      body: EmptyState(
        Icons.storage_rounded,
        'Zeravi could not open its local storage',
        'Check the permissions of ${AppStore.directory().path}, then start Zeravi again.\n\n$error',
      ),
    ),
  );
}
