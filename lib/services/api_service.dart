import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:talker_dio_logger/talker_dio_logger.dart';
import '../constants/auth_storage.dart';
import '../logging/app_talker.dart';
import '../models/recorder.dart';
import '../models/recording.dart';
import '../models/motion_event.dart';
import '../models/detection.dart';
import '../models/analytics_request.dart';
import '../models/public_map.dart';
import '../models/timeline_event_short.dart';
import '../models/app_config.dart';

class StreamUrlException implements Exception {
  final int statusCode;
  final String message;

  const StreamUrlException(this.statusCode, this.message);

  @override
  String toString() => message;
}

class PublicMapNotFoundException implements Exception {
  final String mapId;
  const PublicMapNotFoundException(this.mapId);

  @override
  String toString() => 'Публичная карта не найдена';
}

class SessionExpiredException implements Exception {
  const SessionExpiredException();

  @override
  String toString() => 'Session expired';
}

class StreamUrlResult {
  final String url;
  final String token;

  const StreamUrlResult({required this.url, required this.token});
}

class ArchiveUrlResult {
  final String url;
  final String token;
  final DateTime chunkStart;
  final DateTime chunkEnd;
  final DateTime? nextStart;

  const ArchiveUrlResult({
    required this.url,
    required this.token,
    required this.chunkStart,
    required this.chunkEnd,
    required this.nextStart,
  });
}

class ApiService {
  static const String _defaultBaseUrl = 'https://razglyadi.polyakov38.ru';
  final String baseUrl;

  static Future<String> resolveBaseUrl({String? overrideBaseUrl}) async {
    // На вебе берём origin из адресной строки браузера — работает на любом домене
    if (kIsWeb) {
      // ignore: undefined_identifier, uri_does_not_exist
      final origin = Uri.base.origin;
      // В локальной разработке origin = localhost — используем dart-define или дефолт
      if (origin.isNotEmpty && !origin.contains('localhost')) {
        return _normalizeBaseUrl(origin);
      }
    }

    if (overrideBaseUrl != null && overrideBaseUrl.trim().isNotEmpty) {
      return _normalizeBaseUrl(overrideBaseUrl);
    }

    final prefs = await SharedPreferences.getInstance();
    final savedBaseUrl = prefs.getString(AuthStorageKeys.masterServerKey);
    if (savedBaseUrl != null && savedBaseUrl.trim().isNotEmpty) {
      return _normalizeBaseUrl(savedBaseUrl);
    }

    // На мобилке/десктопе/localhost — dart-define или дефолт
    return _normalizeBaseUrl(
      const String.fromEnvironment(
        'API_BASE_URL',
        defaultValue: _defaultBaseUrl,
      ),
    );
  }

  final Dio _dio;
  late final CookieJar _cookieJar;

  ApiService._internal(this.baseUrl) : _dio = Dio() {
    _dio.options.baseUrl = baseUrl;
    _dio.options.connectTimeout = const Duration(seconds: 30);
    _dio.options.receiveTimeout = const Duration(seconds: 30);
    // На вебе отключаем автоматическое следование за редиректами
    if (kIsWeb) {
      _dio.options.followRedirects = false;
      _dio.options.validateStatus = (status) {
        // Считаем успешными коды 200-399 (включая редиректы)
        return status != null && status < 400;
      };
      // Включаем credentials глобально
      _dio.options.extra['withCredentials'] = true;
    }

    _dio.interceptors.add(
      TalkerDioLogger(
        talker: talker,
        settings: TalkerDioLoggerSettings(
          printRequestHeaders: false,
          printResponseHeaders: false,
          printErrorHeaders: false,
          printRequestData: false,
          printResponseData: false,
          printErrorData: true,
          printResponseMessage: false,
          printErrorMessage: true,
          printResponseTime: true,
          hiddenHeaders: {'cookie', 'set-cookie', 'authorization'},
          requestFilter: (_) => false,
          responseFilter: (_) => false,
        ),
      ),
    );

    appLog('ApiService baseUrl: $baseUrl');
  }

  static String _normalizeBaseUrl(String url) {
    final normalized = url.trim();
    if (normalized.endsWith('/')) {
      return normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }

  static String normalizeBaseUrlInput(String url) {
    final normalized = _normalizeBaseUrl(url);
    if (normalized.startsWith('http://') || normalized.startsWith('https://')) {
      return normalized;
    }
    return 'https://$normalized';
  }

  static String _normalizeMediaEndpointUrl(String url) {
    final trimmed = url.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return trimmed;

    final path = uri.path;
    final shouldAppendTrailingSlash =
        !path.endsWith('/') &&
        RegExp(r'^/api/master/(screenshot|motionevent)/[^/]+$').hasMatch(path);

    if (!shouldAppendTrailingSlash) {
      return trimmed;
    }

    return uri.replace(path: '$path/').toString();
  }

  String buildAuthorizedMediaUrl(String url, String token) {
    final uri = Uri.parse(url);
    final query = Map<String, String>.from(uri.queryParameters);
    query['token'] = token;
    return uri.replace(queryParameters: query).toString();
  }

  // Singleton pattern для одного экземпляра
  static ApiService? _instance;
  static Future<ApiService> create({
    String? overrideBaseUrl,
    bool forceRecreate = false,
  }) async {
    final resolvedBaseUrl = await resolveBaseUrl(
      overrideBaseUrl: overrideBaseUrl,
    );
    if (!forceRecreate &&
        _instance != null &&
        _instance!.baseUrl == resolvedBaseUrl) {
      return _instance!;
    }

    final instance = ApiService._internal(resolvedBaseUrl);
    await instance._initCookieJar();
    _instance = instance;
    return instance;
  }

  static void resetInstance() {
    _instance = null;
  }

  Future<void> _initCookieJar() async {
    if (kIsWeb) {
      // Для веба не используем CookieManager - браузер сам управляет cookies
      // Создаём пустой CookieJar чтобы не было null
      _cookieJar = CookieJar();
    } else {
      // Для мобильных платформ используем персистентное хранилище
      final appDocDir = await getApplicationDocumentsDirectory();
      final cookiePath = '${appDocDir.path}/.cookies/';
      _cookieJar = PersistCookieJar(
        ignoreExpires: true, // Не удалять cookie по истечению срока
        storage: FileStorage(cookiePath),
      );
      // Добавляем CookieManager только для мобильных платформ
      _dio.interceptors.add(CookieManager(_cookieJar));
    }
  }

  // Проверка существующей сессии
  Future<bool> checkSession() async {
    try {
      // Пробуем получить данные с авторизацией
      final response = await _dio.get(
        '/api/cameras/manager',
        options: Options(
          validateStatus: (status) =>
              status! < 500, // Принимаем любой ответ кроме 5xx
          followRedirects: false, // Не следовать редиректам
        ),
      );

      // Проверяем что получили JSON (а не HTML redirect на логин)
      if (response.statusCode == 200 && response.data is Map) {
        return true;
      }

      return false;
    } catch (e) {
      _logDioError('Session check failed', e);
      return false;
    }
  }

  // Авторизация
  Future<bool> login(String username, String password) async {
    try {
      final formData = FormData.fromMap({
        'username': username,
        'password': password,
      });

      final response = await _dio.post(
        '/login',
        data: formData,
        options: Options(
          followRedirects: false,
          validateStatus: (status) => status! < 400,
        ),
      );

      // 303 (See Other) или 200 - успешная авторизация
      if (kIsWeb) {
        // На вебе просто проверяем код ответа - браузер сам управляет cookies
        return response.statusCode == 200 ||
            response.statusCode == 303 ||
            response.statusCode == 302;
      } else {
        // На мобильных проверяем что получили cookie сессии
        final cookies = await _cookieJar.loadForRequest(Uri.parse(baseUrl));
        final isSuccess =
            (response.statusCode == 200 ||
                response.statusCode == 303 ||
                response.statusCode == 302) &&
            cookies.isNotEmpty;
        return isSuccess;
      }
    } catch (e) {
      _logDioError('Login error', e);
      return false;
    }
  }

  void _logDioError(String prefix, Object e) {
    if (e is DioException) {
      final uri = e.requestOptions.uri;
      final status = e.response?.statusCode;
      final method = e.requestOptions.method;
      final hint = kIsWeb && e.type == DioExceptionType.connectionError
          ? ' [Web hint: usually CORS, DNS, SSL certificate, or network reachability]'
          : '';
      appLogError(
        '$prefix: type=${e.type}, method=$method, uri=$uri, status=$status, message=${e.message}$hint',
        exception: e,
        stackTrace: e.stackTrace,
      );
      return;
    }
    appLogError('$prefix: $e', exception: e);
  }

  // Выход
  Future<void> logout() async {
    try {
      await _dio.post('/logout');
      await _cookieJar.deleteAll();
      // Сбрасываем singleton чтобы при следующем входе создался новый экземпляр
      _instance = null;
    } catch (e, st) {
      appHandle(e, stackTrace: st, message: 'Logout error');
    }
  }

  // Очистить сохранённые cookies (для случая когда "Запомнить меня" выключено)
  Future<void> clearSavedCookies() async {
    try {
      await _cookieJar.deleteAll();
    } catch (e, st) {
      appHandle(e, stackTrace: st, message: 'Clear cookies error');
    }
  }

  // Получить список камер и рекордеров
  Future<Map<String, Recorder>> getRecorders() async {
    try {
      final response = await _dio.get(
        '/api/cameras/manager',
        options: Options(validateStatus: (status) => status! < 500),
      );
      // Если получили HTML вместо JSON - сессия истекла
      if (response.data is! Map) {
        throw const SessionExpiredException();
      }

      final data = response.data as Map<String, dynamic>;
      final recorders = data['recorders'] as Map<String, dynamic>;
      return recorders.map(
        (key, value) =>
            MapEntry(key, Recorder.fromJson(value as Map<String, dynamic>)),
      );
    } catch (e, st) {
      appHandle(e, stackTrace: st, message: 'Get recorders error');
      rethrow;
    }
  }

  // Получить записи для камеры
  Future<RecordingsResponse> getRecordings(
    int cameraId, {
    CancelToken? cancelToken,
    int? start,
    int? end,
  }) async {
    try {
      final response = await _dio.get(
        '/api/cameras/recordings/$cameraId',
        cancelToken: cancelToken,
        queryParameters: {
          if (start != null) 'start': start,
          if (end != null) 'end': end,
        },
      );
      return RecordingsResponse.fromJson(response.data as Map<String, dynamic>);
    } catch (e) {
      if (e is DioException && e.type == DioExceptionType.cancel) {
        rethrow; // Тихо пробрасываем отмену
      }
      appLog('Get recordings error: $e');
      rethrow;
    }
  }

  // Получить события движения для камеры
  Future<MotionEventsResponse> getMotionEvents(
    int cameraId, {
    CancelToken? cancelToken,
    int? start,
    int? end,
  }) async {
    try {
      final response = await _dio.get(
        '/api/cameras/motion_events/$cameraId',
        cancelToken: cancelToken,
        queryParameters: {
          if (start != null) 'start': start,
          if (end != null) 'end': end,
        },
      );
      return MotionEventsResponse.fromJson(
        response.data as Map<String, dynamic>,
      );
    } catch (e) {
      if (e is DioException && e.type == DioExceptionType.cancel) {
        rethrow;
      }
      appLog('Get motion events error: $e');
      rethrow;
    }
  }

  // Получить объединённые события таймлайна (recordings + motion + detections)
  Future<TimelineEventsResponse> getTimelineEvents(
    int cameraId, {
    CancelToken? cancelToken,
    DateTime? start,
    DateTime? end,
  }) async {
    try {
      final response = await _dio.get(
        '/api/cameras/timeline_events/$cameraId',
        cancelToken: cancelToken,
        queryParameters: {
          if (start != null) 'start': start.toUtc().toIso8601String(),
          if (end != null) 'end': end.toUtc().toIso8601String(),
        },
      );
      return TimelineEventsResponse.fromJson(
        response.data as Map<String, dynamic>,
      );
    } catch (e) {
      if (e is DioException && e.type == DioExceptionType.cancel) {
        rethrow;
      }
      appLog('Get timeline events error: $e');
      rethrow;
    }
  }

  // Получить конфигурацию приложения
  Future<AppConfig> getAppConfig() async {
    try {
      final response = await _dio.get('/api/cameras/app_config/');
      return AppConfig.fromJson(response.data as Map<String, dynamic>);
    } catch (e) {
      if (e is DioException && e.type == DioExceptionType.cancel) {
        rethrow;
      }
      appLog('Get app config error: $e');
      rethrow;
    }
  }

  Dio _createBareDio() {
    return Dio(
      BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(seconds: 30),
        validateStatus: (status) => status != null && status < 500,
        extra: const {'withCredentials': false},
      ),
    );
  }

  StreamUrlResult _parseStreamUrlResult(Object? data, String path) {
    if (data is! Map<String, dynamic>) {
      throw Exception('Некорректный ответ сервера для $path');
    }

    final streamUrl = data['stream_url'];
    final token = data['token'];
    if (streamUrl is! String || streamUrl.trim().isEmpty) {
      throw Exception('Пустой stream_url в ответе сервера для $path');
    }
    if (token is! String || token.isEmpty) {
      throw Exception('Некорректный token в ответе сервера для $path');
    }

    return StreamUrlResult(
      url: _normalizeMediaEndpointUrl(streamUrl),
      token: token,
    );
  }

  Future<StreamUrlResult> _resolveWhepStreamUrl(
    StreamUrlResult meta, {
    required String path,
  }) async {
    final uri = Uri.tryParse(meta.url);
    final shouldResolve =
        uri != null &&
        !meta.url.toLowerCase().contains('/whep') &&
        meta.url.toLowerCase().contains('/api/streamer/');
    if (!shouldResolve) {
      return meta;
    }

    final response = await _createBareDio().get<dynamic>(
      meta.url,
      options: Options(
        headers: {'Authorization': 'Bearer ${meta.token}'},
        validateStatus: (status) => status != null && status < 500,
      ),
    );

    final data = response.data;
    if (response.statusCode == 200 && data is Map) {
      final resolvedUrl =
          (data['whep_url'] as String?) ??
          (data['stream_url'] as String?) ??
          (data['url'] as String?);
      if (resolvedUrl != null && resolvedUrl.trim().isNotEmpty) {
        return StreamUrlResult(url: resolvedUrl, token: meta.token);
      }
    }

    appLog(
      'WHEP resolve fallback: keep original URL for $path, status=${response.statusCode}, url=${meta.url}',
    );
    return meta;
  }

  DateTime _parseDateTimeField(
    Map<String, dynamic> data,
    String key,
    String path,
  ) {
    final raw = data[key];
    if (raw is! String || raw.isEmpty) {
      throw Exception('Некорректное поле $key в ответе сервера для $path');
    }
    return DateTime.parse(raw);
  }

  // ==================== PLAYER API (/api/master) ====================

  Future<StreamUrlResult> _getStreamUrlOrThrow(
    String path, {
    required String noAccessMessage,
    required String notFoundMessage,
  }) async {
    final response = await _dio.get(
      path,
      options: Options(
        validateStatus: (status) => status != null && status < 500,
      ),
    );

    if (response.statusCode == 200) {
      return _parseStreamUrlResult(response.data, path);
    }

    if (response.statusCode == 403) {
      throw StreamUrlException(403, noAccessMessage);
    }

    if (response.statusCode == 404) {
      throw StreamUrlException(404, notFoundMessage);
    }

    throw Exception('Ошибка получения URL потока: ${response.statusCode}');
  }

  // Получить URL для онлайн трансляции (WHEP)
  Future<StreamUrlResult> getWebRTCUrl(int cameraId) async {
    try {
      final response = await _dio.get(
        '/api/master/get_webrtc_whep_url/$cameraId',
      );
      final path = '/api/master/get_webrtc_whep_url/$cameraId';
      final meta = _parseStreamUrlResult(response.data, path);
      return _resolveWhepStreamUrl(meta, path: path);
    } catch (e) {
      appLog('Get WebRTC URL error: $e');
      rethrow;
    }
  }

  Future<StreamUrlResult> getMediamtxSecondaryUrl(int cameraId) async {
    final path = '/api/master/get_mediamtx_secondary_url/$cameraId';
    final meta = await _getStreamUrlOrThrow(
      path,
      noAccessMessage: 'Нет доступа к вторичному потоку камеры',
      notFoundMessage: 'Вторичный поток не настроен. Настройте его в админке.',
    );
    return _resolveWhepStreamUrl(meta, path: path);
  }

  Future<StreamUrlResult> getPublicSecondaryUrl(int cameraId) async {
    final path = '/api/master/get_public_secondary_url/$cameraId';
    final meta = await _getStreamUrlOrThrow(
      path,
      noAccessMessage: 'Камера недоступна для публичного вторичного потока',
      notFoundMessage: 'У публичной камеры не настроен вторичный поток',
    );
    return _resolveWhepStreamUrl(meta, path: path);
  }

  Future<StreamUrlResult> getPublicMainUrl(int cameraId) async {
    final path = '/api/master/get_public_main_url/$cameraId';
    final meta = await _getStreamUrlOrThrow(
      path,
      noAccessMessage: 'Камера недоступна для публичного основного потока',
      notFoundMessage: 'У публичной камеры не настроен основной поток',
    );
    return _resolveWhepStreamUrl(meta, path: path);
  }

  Future<List<Recorder>> getPublicManagerCameras({String? groupId}) async {
    try {
      final queryParams = groupId != null ? {'group_id': groupId} : null;
      final response = await _dio.get(
        '/api/cameras/public_manager',
        queryParameters: queryParams,
        options: Options(
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      final data = response.data;

      if (response.statusCode != 200) {
        throw Exception(
          'public_manager returned status ${response.statusCode}',
        );
      }

      final recorderItems = <Map<String, dynamic>>[];
      if (data is Map<String, dynamic> && data['recorders'] is Map) {
        final rawRecorders = data['recorders'] as Map;
        for (final value in rawRecorders.values) {
          if (value is Map) {
            recorderItems.add(Map<String, dynamic>.from(value));
          }
        }
      } else if (data is Map<String, dynamic> && data['cameras'] is List) {
        final cameras = data['cameras'] as List;
        for (final camera in cameras) {
          if (camera is Map) {
            recorderItems.add({
              'camera': Map<String, dynamic>.from(camera),
              'status': null,
              'status_onvif': null,
            });
          }
        }
      } else if (data is List) {
        for (final item in data) {
          if (item is Map) {
            final map = Map<String, dynamic>.from(item);
            if (map['camera'] is Map) {
              recorderItems.add(map);
            } else {
              recorderItems.add({
                'camera': map,
                'status': null,
                'status_onvif': null,
              });
            }
          }
        }
      } else if (data is Map<String, dynamic> && data['data'] is List) {
        for (final item in data['data'] as List) {
          if (item is Map) {
            final map = Map<String, dynamic>.from(item);
            if (map['camera'] is Map) {
              recorderItems.add(map);
            } else {
              recorderItems.add({
                'camera': map,
                'status': null,
                'status_onvif': null,
              });
            }
          }
        }
      } else {
        return [];
      }

      final result = <Recorder>[];
      for (final item in recorderItems) {
        try {
          result.add(Recorder.fromJson(item));
        } catch (_) {}
      }
      return result;
    } catch (e) {
      _logDioError('getPublicManagerCameras error', e);
      rethrow;
    }
  }

  /// Получить публичную карту по UUID
  Future<PublicMap> getPublicMap(String mapId) async {
    try {
      final response = await _dio.get(
        '/api/cameras/public_map/$mapId',
        options: Options(
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      if (response.statusCode == 404) {
        throw PublicMapNotFoundException(mapId);
      }
      if (response.statusCode != 200) {
        throw Exception('public_map returned status ${response.statusCode}');
      }
      final data = response.data;
      talker.debug('getPublicMap raw response: $data');
      if (data is Map<String, dynamic>) {
        return PublicMap.fromJson(mapId, data);
      }
      throw Exception('Unexpected response format for public_map/$mapId');
    } catch (e) {
      _logDioError('getPublicMap error', e);
      rethrow;
    }
  }

  // Получить URL для архива (WHEP)
  Future<String> getArchiveUrl(
    int cameraId,
    int startTs, {
    int readrate = 1,
  }) async {
    try {
      final response = await _dio.get(
        '/api/player/mediamtx_archive/$cameraId',
        // Отправляем параметр 'speed', как ожидает бэкенд
        queryParameters: {'start': startTs, 'speed': readrate},
      );
      final data = response.data as Map<String, dynamic>;
      return data['url'] as String;
    } catch (e) {
      appLog('Get archive URL error: $e');
      rethrow;
    }
  }

  // Получить URL для HTTP MP4 live потока
  String getHttpLiveUrl(int cameraId) {
    return '$baseUrl/api/player/get_mp4_live/$cameraId/';
  }

  // Получить URL для HTTP MP4 архива
  Future<ArchiveUrlResult> getHttpArchiveUrl(
    int cameraId,
    int startTs, {
    double? speed,
  }) async {
    final path = '/api/master/get_mp4_range/$cameraId/';
    final response = await _dio.get(
      path,
      queryParameters: {
        'start': startTs,
        if (speed != null && speed != 1.0) 'speed': speed,
      },
      options: Options(
        validateStatus: (status) => status != null && status < 500,
      ),
    );

    if (response.statusCode != 200) {
      throw Exception(
        'Ошибка получения архивного потока: ${response.statusCode}',
      );
    }

    final data = response.data;
    if (data is! Map<String, dynamic>) {
      throw Exception('Некорректный ответ сервера для $path');
    }

    final streamResult = _parseStreamUrlResult(data, path);
    final nextStartRaw = data['next_start'];
    return ArchiveUrlResult(
      url: streamResult.url,
      token: streamResult.token,
      chunkStart: _parseDateTimeField(data, 'chunk_start', path),
      chunkEnd: _parseDateTimeField(data, 'chunk_end', path),
      nextStart: nextStartRaw == null
          ? null
          : DateTime.parse(nextStartRaw as String),
    );
  }

  // Получить URL для HTTP MPEG-TS live потока
  String getHttpMpegtsLiveUrl(int cameraId) {
    return '$baseUrl/api/player/get_mpegts_live/$cameraId/';
  }

  // Получить URL для HTTP MPEG-TS архива
  String getHttpMpegtsArchiveUrl(int cameraId, int startTs, {double? speed}) {
    var url = '$baseUrl/api/player/get_mpegts_range/$cameraId/?start=$startTs';
    if (speed != null && speed != 1.0) {
      url += '&speed=$speed';
    }
    return url;
  }

  // Получить cookies для HTTP запросов (для media_kit)
  Future<String> getCookieHeader() async {
    final cookies = await _cookieJar.loadForRequest(Uri.parse(baseUrl));
    return cookies.map((c) => '${c.name}=${c.value}').join('; ');
  }

  Future<List<int>> fetchAuthorizedBytes(
    String url,
    String token, {
    String? cookieHeader,
  }) async {
    final headers = <String, String>{
      if (!kIsWeb) 'Authorization': 'Bearer $token',
      if (cookieHeader != null && cookieHeader.isNotEmpty)
        'Cookie': cookieHeader,
    };
    var requestUrl = kIsWeb ? buildAuthorizedMediaUrl(url, token) : url;
    late Response<List<int>> response;

    for (var redirectCount = 0; redirectCount < 4; redirectCount++) {
      appLog(
        'fetchAuthorizedBytes start url=$requestUrl auth=${!kIsWeb && token.isNotEmpty ? 'yes' : 'no'} tokenQuery=${kIsWeb && token.isNotEmpty ? 'yes' : 'no'} cookie=${cookieHeader?.isNotEmpty == true ? 'yes' : 'no'} redirect=$redirectCount',
      );

      try {
        response = await _createBareDio().get<List<int>>(
          requestUrl,
          options: Options(
            headers: headers,
            responseType: ResponseType.bytes,
            followRedirects: false,
            validateStatus: (status) => status != null && status < 500,
          ),
        );
      } catch (e) {
        appLog('fetchAuthorizedBytes error url=$requestUrl error=$e');
        rethrow;
      }

      final location = response.headers.value('location');
      // appLog(
      //   'fetchAuthorizedBytes done url=$requestUrl status=${response.statusCode} location=$location contentType=${response.headers.value('content-type')} contentLength=${response.headers.value('content-length')} bytes=${response.data?.length ?? 0}',
      // );

      final status = response.statusCode ?? 0;
      final isRedirect = status >= 300 && status < 400;
      if (!isRedirect || location == null || location.isEmpty) {
        break;
      }

      final resolvedLocation = Uri.parse(
        requestUrl,
      ).resolve(location).toString();
      requestUrl = kIsWeb
          ? buildAuthorizedMediaUrl(resolvedLocation, token)
          : resolvedLocation;
    }

    if (response.statusCode != 200 && response.statusCode != 206) {
      throw Exception(
        'Ошибка загрузки авторизованных данных: ${response.statusCode}',
      );
    }

    return response.data ?? const <int>[];
  }

  // Получить метаданные скриншота камеры
  Future<StreamUrlResult> getCameraScreenshotUrl(
    int cameraId, {
    int? timestamp,
  }) async {
    final timelineScreenshot = timestamp != null;
    final path = timelineScreenshot
        ? '/api/master/get_timeline_screenshot/$cameraId/'
        : '/api/master/screenshot/$cameraId';
    final response = await _dio.get(
      path,
      queryParameters: {
        if (timestamp != null)
          'start': DateTime.fromMillisecondsSinceEpoch(
            timestamp * 1000,
            isUtc: true,
          ).toIso8601String(),
      },
      options: Options(
        validateStatus: (status) => status != null && status < 500,
      ),
    );
    if (response.statusCode != 200) {
      throw Exception(
        'Ошибка получения метаданных ${timelineScreenshot ? 'архивного ' : ''}скриншота камеры: ${response.statusCode}',
      );
    }
    return _parseStreamUrlResult(response.data, path);
  }

  // Проверить доступность скриншота камеры
  Future<bool> isCameraScreenshotAvailable(int cameraId) async {
    try {
      final response = await _dio.head(
        '/api/master/screenshot/$cameraId',
        options: Options(validateStatus: (status) => status! < 500),
      );
      return response.statusCode == 200;
    } catch (e) {
      return false;
    }
  }

  // Отладка: проверить что возвращает сервер для скриншота
  Future<void> debugCameraScreenshot(int cameraId) async {
    try {
      final meta = await getCameraScreenshotUrl(cameraId);
      final bytes = await fetchAuthorizedBytes(meta.url, meta.token);

      final preview = bytes
          .take(16)
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join(' ');
      appLog(
        'Camera $cameraId screenshot debug: bytes=${bytes.length}, first16=[$preview]',
      );
    } catch (e) {
      _logDioError('Camera $cameraId screenshot debug error', e);
    }
  }

  // Загрузить изображение скриншота камеры (с авторизацией)
  Future<List<int>> fetchCameraScreenshotBytes(
    int cameraId, {
    int? timestamp,
  }) async {
    final meta = await getCameraScreenshotUrl(cameraId, timestamp: timestamp);
    return fetchAuthorizedBytes(meta.url, meta.token);
  }

  // Загрузить изображение скриншота события (с авторизацией)
  Future<List<int>> fetchMotionEventScreenshotBytes(int eventId) async {
    final meta = await getMotionEventScreenshotUrl(eventId);
    return fetchAuthorizedBytes(meta.url, meta.token);
  }

  // Получить метаданные скриншота события движения
  Future<StreamUrlResult> getMotionEventScreenshotUrl(int eventId) async {
    final path = '/api/master/motionevent/$eventId';
    final response = await _dio.get(
      path,
      options: Options(
        validateStatus: (status) => status != null && status < 500,
      ),
    );
    if (response.statusCode != 200) {
      throw Exception(
        'Ошибка получения метаданных скриншота события: ${response.statusCode}',
      );
    }
    return _parseStreamUrlResult(response.data, path);
  }

  // Проверить доступность скриншота события
  Future<bool> isMotionEventScreenshotAvailable(int eventId) async {
    try {
      final response = await _dio.head(
        '/api/master/motionevent/$eventId',
        options: Options(validateStatus: (status) => status! < 500),
      );
      return response.statusCode == 200;
    } catch (e) {
      return false;
    }
  }

  /// Получить URL для скачивания архива видео
  /// [cameraId] - ID камеры
  /// [start] - начало периода (Unix timestamp в секундах)
  /// [end] - конец периода (Unix timestamp в секундах)
  /// Возвращает прямую ссылку на видео файл для скачивания
  String getArchiveDownloadUrl(int cameraId, int start, int end) {
    return '$baseUrl/razglyadi/api/cameras/get_archive_video/$cameraId/?start=$start&end=$end';
  }

  /// Скачать архив видео
  /// [cameraId] - ID камеры
  /// [start] - начало периода (Unix timestamp в секундах)
  /// [end] - конец периода (Unix timestamp в секундах)
  /// [saveDirectory] - директория куда сохранить файл
  /// [fileName] - имя файла для сохранения
  /// [onReceiveProgress] - callback для отслеживания прогресса загрузки
  /// Возвращает полный путь к сохранённому файлу
  Future<String> downloadArchiveVideo({
    required int cameraId,
    required int start,
    required int end,
    required String saveDirectory,
    required String fileName,
    ProgressCallback? onReceiveProgress,
  }) async {
    try {
      final url = '/razglyadi/api/cameras/get_archive_video/$cameraId/';
      final queryParams = {'start': start, 'end': end};

      final savePath = '$saveDirectory/$fileName';

      // Скачиваем файл
      await _dio.download(
        url,
        savePath,
        queryParameters: queryParams,
        onReceiveProgress: onReceiveProgress,
        options: Options(
          receiveTimeout: const Duration(
            minutes: 30,
          ), // Увеличенный таймаут для больших файлов
        ),
      );

      return savePath;
    } catch (e) {
      throw Exception('Ошибка скачивания архива: $e');
    }
  }

  // ==================== DETECTIONS API (/api/detections) ====================

  /// Создать запрос на аналитику
  /// POST /api/detections/analytics/{camera_id}
  Future<bool> createAnalyticsRequest({
    required int cameraId,
    required DateTime start,
    required DateTime end,
  }) async {
    try {
      final startTs = start.toUtc().millisecondsSinceEpoch ~/ 1000;
      final endTs = end.toUtc().millisecondsSinceEpoch ~/ 1000;
      await _dio.post(
        '/api/detections/analytics/$cameraId',
        queryParameters: {'start': startTs, 'end': endTs},
      );
      return true;
    } catch (e) {
      appLog('Create analytics request error: $e');
      return false;
    }
  }

  /// Получить все запросы аналитики аккаунта
  /// GET /api/detections/get_analytics_requests
  Future<AnalyticsRequestsResponse> getAnalyticsRequests() async {
    try {
      final response = await _dio.get('/api/detections/get_analytics_requests');
      return AnalyticsRequestsResponse.fromJson(
        response.data as Map<String, dynamic>,
      );
    } catch (e) {
      appLog('Get analytics requests error: $e');
      rethrow;
    }
  }

  /// Получить детекции для камеры (для таймлайна)
  /// GET /api/detections/detections/{camera_id}
  Future<DetectionsResponse> getDetections(
    int cameraId, {
    CancelToken? cancelToken,
    int? start,
    int? end,
  }) async {
    try {
      final response = await _dio.get(
        '/api/detections/detections/$cameraId',
        cancelToken: cancelToken,
        queryParameters: {
          if (start != null) 'start': start,
          if (end != null) 'end': end,
        },
      );
      return DetectionsResponse.fromJson(response.data as Map<String, dynamic>);
    } catch (e) {
      if (e is DioException && e.type == DioExceptionType.cancel) {
        rethrow;
      }
      appLog('Get detections error: $e');
      rethrow;
    }
  }

  /// Загрузить скриншот детекции
  /// GET /api/detections/detection_pic/{detection_id}
  Future<List<int>> fetchDetectionScreenshotBytes(int detectionId) async {
    final response = await _dio.get<List<int>>(
      '/api/detections/detection_pic/$detectionId',
      options: Options(
        responseType: ResponseType.bytes,
        validateStatus: (status) => status! < 500,
      ),
    );

    if (response.statusCode != 200) {
      // Молча возвращаем пустой список если картинка недоступна
    }

    return response.data ?? [];
  }

  /// Получить URL скриншота детекции
  String getDetectionScreenshotUrl(int detectionId) {
    return '$baseUrl/api/detections/detection_pic/$detectionId';
  }

  // ==================== GROUPS API (/api/cameras) ====================

  /// Получить все группы пользователя
  /// GET /api/cameras/groups
  Future<List<Map<String, dynamic>>> getGroups() async {
    try {
      final response = await _dio.get('/api/cameras/groups');
      final data = response.data;
      // API возвращает {"groups": [...]}
      if (data is Map && data['groups'] is List) {
        return (data['groups'] as List).cast<Map<String, dynamic>>();
      }
      // Fallback на случай если API вернёт список напрямую
      if (data is List) {
        return data.cast<Map<String, dynamic>>();
      }
      return [];
    } catch (e) {
      appLog('Get groups error: $e');
      rethrow;
    }
  }

  /// Создать новую группу
  /// POST /api/cameras/add_group
  Future<Map<String, dynamic>?> addGroup({
    required String name,
    required String colorHex,
    int? cameraId,
  }) async {
    try {
      final queryParams = <String, dynamic>{
        'name': name,
        'color': colorHex,
        'camera_id': cameraId ?? 0, // 0 если камера не указана
      };
      final response = await _dio.post(
        '/api/cameras/add_group',
        queryParameters: queryParams,
      );
      return response.data as Map<String, dynamic>?;
    } catch (e) {
      appLogError('Add group error: $e', exception: e);
      if (e is DioException) {
        appLogError(
          'Add group response data: ${e.response?.data}',
          exception: e,
        );
      }
      rethrow;
    }
  }

  /// Удалить группу
  /// POST /api/cameras/delete_group
  Future<bool> deleteGroup(int groupId) async {
    try {
      await _dio.post(
        '/api/cameras/delete_group',
        queryParameters: {'group_id': groupId},
      );
      return true;
    } catch (e) {
      appLog('Delete group error: $e');
      return false;
    }
  }

  /// Обновить группу
  /// POST /api/cameras/update_group
  Future<bool> updateGroup({
    required int groupId,
    String? name,
    String? colorHex,
  }) async {
    try {
      final queryParams = <String, dynamic>{'group_id': groupId};
      if (name != null) queryParams['name'] = name;
      if (colorHex != null) queryParams['color'] = colorHex;
      await _dio.post(
        '/api/cameras/update_group',
        queryParameters: queryParams,
      );
      return true;
    } catch (e) {
      appLog('Update group error: $e');
      return false;
    }
  }

  /// Добавить камеру в группу
  /// POST /api/cameras/add_camera_to_group
  Future<bool> addCameraToGroup(int groupId, int cameraId) async {
    try {
      await _dio.post(
        '/api/cameras/add_camera_to_group',
        queryParameters: {'group_id': groupId, 'camera_id': cameraId},
      );
      return true;
    } catch (e) {
      appLog('Add camera to group error: $e');
      return false;
    }
  }

  /// Перезагрузить камеру
  /// POST /api/cameras/reboot_camera/{camera_id}
  Future<Map<String, dynamic>> rebootCamera(int cameraId) async {
    try {
      final response = await _dio.post('/api/cameras/reboot_camera/$cameraId');
      return response.data as Map<String, dynamic>;
    } catch (e) {
      throw Exception('Ошибка перезагрузки камеры: $e');
    }
  }

  /// Управление PTZ камерой
  /// Некоторые инсталляции принимают POST, другие GET, поэтому при 405
  /// автоматически пробуем альтернативный метод.
  Future<void> moveCamera({
    required int cameraId,
    String? direction,
    String? zoom,
  }) async {
    const directions = {'up', 'down', 'left', 'right'};
    const zooms = {'in', 'out'};

    if (direction == null && zoom == null) {
      throw ArgumentError('direction или zoom должен быть указан');
    }
    if (direction != null && !directions.contains(direction)) {
      throw ArgumentError.value(
        direction,
        'direction',
        'Недопустимое значение',
      );
    }
    if (zoom != null && !zooms.contains(zoom)) {
      throw ArgumentError.value(zoom, 'zoom', 'Недопустимое значение');
    }

    try {
      await _sendCameraControlRequest(
        path: '/api/cameras/move/$cameraId/',
        queryParameters: {
          if (direction != null) 'direction': direction,
          if (zoom != null) 'zoom': zoom,
        },
        preferredMethod: 'POST',
      );
    } catch (e) {
      throw Exception('Ошибка PTZ управления камерой: $e');
    }
  }

  Future<void> continuousMoveCamera({
    required int cameraId,
    String? direction,
    String? zoom,
  }) async {
    const directions = {'up', 'down', 'left', 'right'};
    const zooms = {'in', 'out'};

    if (direction == null && zoom == null) {
      throw ArgumentError('direction или zoom должен быть указан');
    }
    if (direction != null && !directions.contains(direction)) {
      throw ArgumentError.value(
        direction,
        'direction',
        'Недопустимое значение',
      );
    }
    if (zoom != null && !zooms.contains(zoom)) {
      throw ArgumentError.value(zoom, 'zoom', 'Недопустимое значение');
    }

    try {
      await _sendCameraControlRequest(
        path: '/api/cameras/continuous_move/$cameraId/',
        queryParameters: {
          if (direction != null) 'direction': direction,
          if (zoom != null) 'zoom': zoom,
        },
        preferredMethod: 'GET',
      );
    } catch (e) {
      throw Exception('Ошибка continuous PTZ управления камерой: $e');
    }
  }

  Future<bool> stopMoveCamera({required int cameraId}) async {
    final paths = <String>[
      '/api/cameras/stop_move/$cameraId/',
      '/api/cameras/stop_move/$cameraId',
    ];

    Exception? lastError;
    for (final path in paths) {
      try {
        await _sendCameraControlRequest(
          path: path,
          preferredMethod: 'GET',
          retryOnStatuses: const {404, 405, 500},
        );
        return true;
      } catch (e) {
        lastError = e is Exception ? e : Exception(e.toString());
      }
    }

    appLog('PTZ stop failed for camera=$cameraId error=$lastError');
    return false;
  }

  Future<void> _sendCameraControlRequest({
    required String path,
    Map<String, dynamic>? queryParameters,
    required String preferredMethod,
    Set<int> retryOnStatuses = const {405},
  }) async {
    Future<Response<dynamic>> send(String method) {
      return _dio.request(
        path,
        queryParameters: queryParameters,
        options: Options(
          method: method,
          validateStatus: (status) => status != null && status < 600,
        ),
      );
    }

    final fallbackMethod = preferredMethod == 'GET' ? 'POST' : 'GET';
    var response = await send(preferredMethod);
    if (response.statusCode != null &&
        retryOnStatuses.contains(response.statusCode)) {
      response = await send(fallbackMethod);
    }

    if (response.statusCode != 200 && response.statusCode != 204) {
      throw Exception('Сервер вернул ${response.statusCode}');
    }
  }

  /// Удалить камеру из группы
  /// POST /api/cameras/delete_camera_from_group
  Future<bool> deleteCameraFromGroup({
    required int groupId,
    required int cameraId,
  }) async {
    try {
      await _dio.post(
        '/api/cameras/delete_camera_from_group',
        queryParameters: {'group_id': groupId, 'camera_id': cameraId},
      );
      return true;
    } catch (e) {
      appLog('Delete camera from group error: $e');
      return false;
    }
  }
}
