import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import '../services/app_state.dart';
import '../screens/login_screen.dart';
import '../screens/home_screen.dart';
import '../screens/camera_screen.dart';
import '../screens/camera_screen_loader.dart';
import '../screens/events_and_detections_screen.dart';
import '../screens/analytics_requests_screen.dart';
import '../screens/downloads_screen.dart';
import '../screens/local_video_player_screen.dart';
import '../screens/public_map_screen.dart';
import '../widgets/loading_indicator.dart';
import '../models/recorder.dart';
import '../models/detection.dart';

class CameraRouteArgs {
  final Recorder recorder;
  final List<Recorder> allRecorders;
  final int? initialTimestamp;
  final List<Detection>? initialDetections;
  final List<int>? selectedCameraIds;
  final double? eventsPanelWidth;
  final bool? isMosaicMode;

  const CameraRouteArgs({
    required this.recorder,
    required this.allRecorders,
    this.initialTimestamp,
    this.initialDetections,
    this.selectedCameraIds,
    this.eventsPanelWidth,
    this.isMosaicMode,
  });
}

class LocalVideoRouteArgs {
  final String videoPath;
  final String videoName;

  const LocalVideoRouteArgs({required this.videoPath, required this.videoName});
}

GoRouter createRouter(AppState appState, Talker talker) {
  return GoRouter(
    initialLocation: '/splash',
    refreshListenable: appState,
    observers: [TalkerRouteObserver(talker)],
    redirect: (context, state) {
      // Нормализация deep link с кастомной схемой razglyadi://app/...
      if (state.uri.scheme == 'razglyadi') {
        final path = '/${state.uri.pathSegments.join('/')}';
        return path.isNotEmpty ? path : '/splash';
      }

      final isSplash = state.matchedLocation == '/splash';
      final isLogin = state.matchedLocation == '/login';
      final isPublicMap = state.matchedLocation.startsWith('/public-map');
      final pendingLocation = appState.pendingLocation;
      final isPendingPublicMap =
          pendingLocation?.startsWith('/public-map') ?? false;

      if (appState.isInitializing) {
        if (!isSplash) {
          appState.setPendingLocation(state.uri.toString());
        }
        return isSplash ? null : '/splash';
      }

      if (!appState.isLoggedIn) {
        if (isPublicMap) return null;
        // Если pending — публичная карта, переходим туда без авторизации
        if (isSplash && isPendingPublicMap) {
          return appState.consumePendingLocation();
        }
        if (isLogin) return null;
        if (!isSplash) {
          appState.setPendingLocation(state.uri.toString());
        }
        return '/login';
      }

      if (isLogin || isSplash) {
        return appState.consumePendingLocation() ?? '/home';
      }

      return null;
    },
    routes: [
      GoRoute(
            path: '/splash',
            builder: (context, state) => const Scaffold(
              backgroundColor: Color(0xFF1a1a1a),
              body: LoadingIndicator.splash(),
            ),
          ),
          GoRoute(
            path: '/login',
            builder: (context, state) => const LoginScreen(),
          ),
          GoRoute(
            path: '/home',
            builder: (context, state) {
              final apiService = appState.apiService!;
              final autoOpen = state.uri.queryParameters['autoOpen'] == '1';
              return SelectionArea(
                child: HomeScreen(
                  apiService: apiService,
                  autoOpenFirstCamera: autoOpen,
                ),
              );
            },
          ),
          GoRoute(
            path: '/camera/:cameraId',
            pageBuilder: (context, state) {
              final apiService = appState.apiService!;
              final cameraId = int.tryParse(
                state.pathParameters['cameraId'] ?? '',
              );
              if (cameraId == null) {
                return const NoTransitionPage(
                  child: Scaffold(
                    backgroundColor: Color(0xFF1a1a1a),
                    body: Center(
                      child: Text(
                        'Некорректный ID камеры',
                        style: TextStyle(color: Colors.white70),
                      ),
                    ),
                  ),
                );
              }

              final tsParam =
                  state.uri.queryParameters['t'] ??
                  state.uri.queryParameters['ts'];
              final initialTimestamp = tsParam != null
                  ? int.tryParse(tsParam)
                  : null;
              final panelWidth = double.tryParse(
                state.uri.queryParameters['panel'] ?? '',
              );
              final isMosaicMode =
                  state.uri.queryParameters['view'] == 'mosaic';
              final selectedCameraIdsFromQuery = state
                  .uri
                  .queryParameters['selected']
                  ?.split(',')
                  .map((value) => int.tryParse(value.trim()))
                  .whereType<int>()
                  .toList(growable: false);

              final extra = state.extra;
              if (extra is CameraRouteArgs &&
                  extra.recorder.camera.id == cameraId) {
                return NoTransitionPage(
                  child: CameraScreen(
                    apiService: apiService,
                    recorder: extra.recorder,
                    allRecorders: extra.allRecorders,
                    initialTimestamp:
                        initialTimestamp ?? extra.initialTimestamp,
                    initialSelectedCameraIds:
                        selectedCameraIdsFromQuery?.isNotEmpty == true
                        ? selectedCameraIdsFromQuery
                        : extra.selectedCameraIds,
                    initialEventsPanelWidth:
                        panelWidth ?? extra.eventsPanelWidth,
                    initialIsMosaicMode:
                        extra.isMosaicMode ?? isMosaicMode,
                  ),
                );
              }

              return NoTransitionPage(
                child: CameraScreenLoader(
                  apiService: apiService,
                  cameraId: cameraId,
                  initialTimestamp: initialTimestamp,
                  initialSelectedCameraIds: selectedCameraIdsFromQuery,
                  initialEventsPanelWidth: panelWidth,
                  initialIsMosaicMode: isMosaicMode,
                ),
              );
            },
            routes: [
              GoRoute(
                path: 'events',
                builder: (context, state) {
                  final apiService = appState.apiService!;
                  final cameraId = int.tryParse(
                    state.pathParameters['cameraId'] ?? '',
                  );
                  if (cameraId == null) {
                    return const Scaffold(
                      backgroundColor: Color(0xFF1a1a1a),
                      body: Center(
                        child: Text(
                          'Некорректный ID камеры',
                          style: TextStyle(color: Colors.white70),
                        ),
                      ),
                    );
                  }

                  final tabParam = state.uri.queryParameters['tab'];
                  final initialTab = tabParam != null
                      ? int.tryParse(tabParam)
                      : null;

                  final extra = state.extra;
                  if (extra is CameraRouteArgs &&
                      extra.recorder.camera.id == cameraId) {
                    return EventsAndDetectionsScreen(
                      apiService: apiService,
                      recorder: extra.recorder,
                      initialTab: initialTab ?? 0,
                      initialDetections: extra.initialDetections,
                    );
                  }

                  return CameraEventsLoader(
                    apiService: apiService,
                    cameraId: cameraId,
                    initialTab: initialTab ?? 0,
                  );
                },
              ),
            ],
          ),
          GoRoute(
            path: '/analytics',
            builder: (context, state) => SelectionArea(
              child: AnalyticsRequestsScreen(apiService: appState.apiService!),
            ),
          ),
          GoRoute(
            path: '/downloads',
            builder: (context, state) =>
                const SelectionArea(child: DownloadsScreen()),
          ),
          GoRoute(
            path: '/local-video',
            builder: (context, state) {
              final args = state.extra;
              if (args is! LocalVideoRouteArgs) {
                return const Scaffold(
                  backgroundColor: Colors.black,
                  body: Center(
                    child: Text(
                      'Видео не найдено',
                      style: TextStyle(color: Colors.white70),
                    ),
                  ),
                );
              }
              return LocalVideoPlayerScreen(
                videoPath: args.videoPath,
                videoName: args.videoName,
              );
            },
          ),
          GoRoute(
            path: '/api/cameras/public_map/:mapId',
            redirect: (context, state) =>
                '/public-map/${state.pathParameters['mapId']}',
          ),
          GoRoute(
            path: '/public-map',
            builder: (context, state) => const PublicMapScreen(),
          ),
          GoRoute(
            path: '/public-map/:mapId',
            builder: (context, state) =>
                PublicMapScreen(mapId: state.pathParameters['mapId']),
          ),
      ],
  );
}
