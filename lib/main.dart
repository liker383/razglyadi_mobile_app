import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:go_router/go_router.dart';
import 'package:media_kit/media_kit.dart';
import 'package:provider/provider.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'logging/app_talker.dart';
import 'services/pip_service.dart';
import 'services/camera_groups_notifier.dart';
import 'services/app_state.dart';
import 'services/notifications/notification_service.dart';
import 'router/app_router.dart';

const bool kEnableVerboseDebugLogs = false;

void main() async {
  configureAppLogging(enableDebugLogs: kEnableVerboseDebugLogs);

  await runTalkerZonedGuarded(
    talker,
    () async {
      WidgetsFlutterBinding.ensureInitialized();

      // Инициализируем Media Kit
      MediaKit.ensureInitialized();

      PipService.initialize();

      // Настройка минимального размера окна для desktop платформ (не для веб)
      if (!kIsWeb) {
        // Раскомментируйте после установки window_manager пакета:
        // import 'package:window_manager/window_manager.dart';
        // await windowManager.ensureInitialized();
        // WindowOptions windowOptions = const WindowOptions(
        //   minimumSize: Size(320, 400),
        //   size: Size(1280, 720),
        //   center: true,
        //   backgroundColor: Color(0xFF1a1a1a),
        //   skipTaskbar: false,
        //   titleBarStyle: TitleBarStyle.normal,
        // );
        // windowManager.waitUntilReadyToShow(windowOptions, () async {
        //   await windowManager.show();
        //   await windowManager.focus();
        // });
      }

      talker.info('Starting Razglyadi app');

      runApp(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(
              create: (_) => CameraGroupsNotifier()..loadGroups(),
            ),
            ChangeNotifierProvider(create: (_) => AppState()),
          ],
          child: const RazglyadiApp(),
        ),
      );
    },
    (error, stackTrace) {
      talker.handle(error, stackTrace, 'Uncaught app exception');
    },
  );
}

class RazglyadiApp extends StatefulWidget {
  const RazglyadiApp({super.key});

  @override
  State<RazglyadiApp> createState() => _RazglyadiAppState();
}

class _RazglyadiAppState extends State<RazglyadiApp> {
  GoRouter? _router;
  bool _notificationsReady = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final appState = context.read<AppState>();
    _router ??= createRouter(appState, talker);
    if (!_notificationsReady && _router != null) {
      _notificationsReady = true;
      NotificationService.instance.initialize(
        router: _router!,
        appState: appState,
      );
      NotificationService.instance.ensurePermissionsRequested();
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Razglyadi',
      debugShowCheckedModeBanner: false,
      routerConfig: _router,
      builder: (context, child) {
        NotificationService.instance.handlePendingIfNeeded();
        return TalkerWrapper(
          talker: talker,
          options: const TalkerWrapperOptions(
            enableErrorAlerts: false,
            enableExceptionAlerts: false,
            errorTitle: 'Ошибка',
            exceptionTitle: 'Ошибка',
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
      locale: const Locale('ru', 'RU'),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('ru', 'RU'), Locale('en', 'US')],
      theme: ThemeData(
        brightness: Brightness.dark,
        primaryColor: const Color(0xFF1976d2),
        scaffoldBackgroundColor: const Color(0xFF1a1a1a),
        colorScheme: ColorScheme.dark(
          primary: const Color(0xFF1976d2),
          secondary: const Color(0xFF1565c0),
          surface: const Color(0xFF222222),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF111111),
          elevation: 0,
        ),
        cardTheme: CardThemeData(
          color: const Color(0xFF222222),
          elevation: 2,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF1976d2),
            foregroundColor: Colors.white,
          ),
        ),
      ),
    );
  }
}
