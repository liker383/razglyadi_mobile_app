import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../logging/app_talker.dart';
import '../constants/auth_storage.dart';
import '../models/app_config.dart';
import 'api_service.dart';

class AppState extends ChangeNotifier {
  ApiService? _apiService;
  bool _isInitializing = true;
  bool _isLoggedIn = false;
  String? _pendingLocation;
  AppConfig? _appConfig;
  Future<AppConfig?>? _appConfigLoadFuture;
  bool _forceUpdateDialogShown = false;

  AppState() {
    _initialize();
  }

  ApiService? get apiService => _apiService;
  bool get isInitializing => _isInitializing;
  bool get isLoggedIn => _isLoggedIn;
  String? get pendingLocation => _pendingLocation;
  AppConfig? get appConfig => _appConfig;

  Future<void> _initialize() async {
    try {
      _apiService = await ApiService.create();

      final prefs = await SharedPreferences.getInstance();
      final rememberMe = prefs.getBool(AuthStorageKeys.rememberMeKey) ?? true;
      if (!rememberMe) {
        await _apiService!.clearSavedCookies();
      }

      _isLoggedIn = await _apiService!.checkSession();

      // Загружаем конфигурацию приложения (не блокируем инициализацию при ошибке)
      _loadAppConfig();
    } catch (e, st) {
      _isLoggedIn = false;
      appHandle(e, stackTrace: st, message: 'AppState init error');
    } finally {
      _isInitializing = false;
      notifyListeners();
    }
  }

  Future<void> setMasterServer(String baseUrl) async {
    final normalized = ApiService.normalizeBaseUrlInput(baseUrl);
    final prefs = await SharedPreferences.getInstance();
    final current = prefs.getString(AuthStorageKeys.masterServerKey);
    if (current == normalized && _apiService?.baseUrl == normalized) {
      return;
    }

    await prefs.setString(AuthStorageKeys.masterServerKey, normalized);
    await _apiService?.clearSavedCookies();
    ApiService.resetInstance();
    _apiService = await ApiService.create(
      overrideBaseUrl: normalized,
      forceRecreate: true,
    );
    _isLoggedIn = false;
    notifyListeners();
  }

  Future<bool> login(String username, String password) async {
    final apiService = _apiService;
    if (apiService == null) return false;
    final success = await apiService.login(username, password);
    if (success) {
      _isLoggedIn = true;
      _forceUpdateDialogShown = false;
      notifyListeners();
      // Обновляем конфиг после авторизации
      _loadAppConfig();
    }
    return success;
  }

  Future<void> logout() async {
    try {
      await _apiService?.logout();
    } catch (e, st) {
      appHandle(e, stackTrace: st, message: 'Logout error');
    } finally {
      _isLoggedIn = false;
      notifyListeners();
    }
  }

  void setPendingLocation(String? location) {
    if (location == null || location.isEmpty) return;
    _pendingLocation = location;
  }

  String? consumePendingLocation() {
    final location = _pendingLocation;
    _pendingLocation = null;
    return location;
  }

  Future<AppConfig?> _loadAppConfig() {
    final apiService = _apiService;
    if (apiService == null) {
      return Future.value(_appConfig);
    }

    final future = () async {
      try {
        final config = await apiService.getAppConfig();
        _appConfig = config;
        notifyListeners();
        return config;
      } catch (e) {
        appLog('Failed to load app config: $e');
        return _appConfig;
      }
    }();

    _appConfigLoadFuture = future;
    future.whenComplete(() {
      if (identical(_appConfigLoadFuture, future)) {
        _appConfigLoadFuture = null;
      }
    });
    return future;
  }

  Future<void> checkForceUpdate(BuildContext context) async {
    if (_forceUpdateDialogShown) return;

    final config =
        _appConfig ?? await (_appConfigLoadFuture ?? _loadAppConfig());
    if (config == null || !context.mounted || kIsWeb) return;

    final platformInfo = switch (defaultTargetPlatform) {
      TargetPlatform.android => config.version?.android,
      TargetPlatform.iOS => config.version?.ios,
      _ => null, // ignore: no_default_cases
    };

    if (platformInfo == null ||
        !platformInfo.forceUpdate ||
        (platformInfo.minimumVersion ?? '').trim().isEmpty) {
      return;
    }

    final packageInfo = await PackageInfo.fromPlatform();
    if (!context.mounted) return;

    final minimumVersion = platformInfo.minimumVersion!.trim();
    final currentVersion = packageInfo.version.trim();
    if (_compareVersions(currentVersion, minimumVersion) >= 0) {
      return;
    }

    final storeLink = switch (defaultTargetPlatform) {
      TargetPlatform.android => config.linkByCode('android_store'),
      TargetPlatform.iOS => config.linkByCode('ios_store'),
      _ => null, // ignore: no_default_cases
    };
    final storeUri = storeLink != null && storeLink.isNotEmpty
        ? Uri.tryParse(storeLink)
        : null;

    _forceUpdateDialogShown = true;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text('Требуется обновление'),
          content: Text(
            'Для продолжения работы обновите приложение до версии $minimumVersion или выше.',
          ),
          actions: [
            TextButton(
              onPressed: () async {
                if (storeUri == null) return;
                await launchUrl(storeUri, mode: LaunchMode.externalApplication);
              },
              child: const Text('Обновить'),
            ),
          ],
        ),
      ),
    );
  }

  int _compareVersions(String current, String minimum) {
    final currentParts = _parseVersionParts(current);
    final minimumParts = _parseVersionParts(minimum);
    final maxLength = currentParts.length > minimumParts.length
        ? currentParts.length
        : minimumParts.length;

    for (var i = 0; i < maxLength; i++) {
      final currentPart = i < currentParts.length ? currentParts[i] : 0;
      final minimumPart = i < minimumParts.length ? minimumParts[i] : 0;
      if (currentPart != minimumPart) {
        return currentPart.compareTo(minimumPart);
      }
    }

    return 0;
  }

  List<int> _parseVersionParts(String version) {
    return version
        .split(RegExp(r'[^0-9]+'))
        .where((part) => part.isNotEmpty)
        .map((part) => int.tryParse(part) ?? 0)
        .toList(growable: false);
  }
}
