import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../app_state.dart';
import '../../router/deep_link_parser.dart';
import 'notification_payload.dart';
import 'notification_router.dart';

@pragma('vm:entry-point')
void notificationTapBackground(NotificationResponse response) {}

class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  GoRouter? _router;
  AppState? _appState;
  bool _isInitialized = false;
  String? _pendingPayload;
  bool _permissionsRequested = false;

  static const _permissionRequestKey = 'notifications_permission_requested';

  bool get isInitialized => _isInitialized;

  Future<void> initialize({
    required GoRouter router,
    required AppState appState,
  }) async {
    _router = router;
    _appState = appState;
    if (_isInitialized) return;

    if (kIsWeb) {
      _isInitialized = true;
      return;
    }

    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosInit = DarwinInitializationSettings();
    const macosInit = DarwinInitializationSettings();
    const initSettings = InitializationSettings(
      android: androidInit,
      iOS: iosInit,
      macOS: macosInit,
    );

    await _plugin.initialize(
      initSettings,
      onDidReceiveNotificationResponse: _handleResponse,
      onDidReceiveBackgroundNotificationResponse: notificationTapBackground,
    );

    _isInitialized = true;
  }

  Future<void> requestPermissionsIfNeeded() async {
    if (kIsWeb) return;
    await _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.requestNotificationsPermission();
    await _plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >()
        ?.requestPermissions(alert: true, badge: true, sound: true);
    await _plugin
        .resolvePlatformSpecificImplementation<
          MacOSFlutterLocalNotificationsPlugin
        >()
        ?.requestPermissions(alert: true, badge: true, sound: true);
  }

  Future<void> ensurePermissionsRequested() async {
    if (kIsWeb) return;
    if (_permissionsRequested) return;
    _permissionsRequested = true;
    final prefs = await SharedPreferences.getInstance();
    final alreadyRequested = prefs.getBool(_permissionRequestKey) ?? false;
    if (alreadyRequested) return;
    await requestPermissionsIfNeeded();
    await prefs.setBool(_permissionRequestKey, true);
  }

  Future<void> showLocalNotification({
    required String title,
    required String body,
    String? deepLink,
    int? id,
  }) async {
    final payload = NotificationPayload(deepLink: deepLink).toRaw();
    const androidDetails = AndroidNotificationDetails(
      'local_default',
      'Local Notifications',
      channelDescription: 'Local notifications channel',
      importance: Importance.max,
      priority: Priority.high,
    );
    const iosDetails = DarwinNotificationDetails();
    const macosDetails = DarwinNotificationDetails();
    const details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: macosDetails,
    );
    final notificationId = id ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await _plugin.show(notificationId, title, body, details, payload: payload);
  }

  Future<void> showDownloadCompletedNotification({
    required String fileName,
    String? deepLink,
  }) async {
    await showLocalNotification(
      title: 'Download completed',
      body: 'File: $fileName',
      deepLink: deepLink,
    );
  }

  void _handleResponse(NotificationResponse response) {
    final payload = NotificationPayload.fromRaw(response.payload ?? '');
    _routeFromPayload(payload);
  }

  void _routeFromPayload(NotificationPayload payload) {
    final deepLink = payload.deepLink;
    if (deepLink == null || deepLink.trim().isEmpty) return;

    final route = DeepLinkParser.normalizeToRoute(deepLink);
    if (route == null || route.trim().isEmpty) return;

    final appState = _appState;
    if (appState == null) return;

    if (!appState.isLoggedIn) {
      appState.setPendingLocation(route);
      return;
    }

    if (appState.isInitializing) {
      _pendingPayload = deepLink;
      return;
    }

    NotificationRouter.handlePayload(
      _router,
      NotificationPayload(deepLink: route),
    );
  }

  void handlePendingIfNeeded() {
    final pending = _pendingPayload;
    if (pending == null || pending.trim().isEmpty) return;
    _pendingPayload = null;
    NotificationRouter.handlePayload(
      _router,
      NotificationPayload(deepLink: pending),
    );
  }
}
