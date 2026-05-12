import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/video_player_type.dart';

/// Движок HTTP-плеера (media_kit vs flutter video_player)
enum HttpPlayerEngine { mediaKit, videoPlayer }

/// Тип picker'а для выбора даты/времени
enum DateTimePickerStyle {
  classic, // Раздельные кнопки для даты и времени (flutter_datetime_picker_plus)
  modern, // Одна кнопка для даты+времени (board_datetime_picker)
}

/// Сервис для работы с настройками приложения
class SettingsService {
  static const String _videoPlayerTypeKey = 'video_player_type';
  static const String _dateTimePickerStyleKey = 'datetime_picker_style';
  static const String _cameraOrderKey = 'camera_order_v1';
  static const String _mapBaseLayerKey = 'map_base_layer_v1';
  static const String _gridColumnsKey = 'grid_columns_v1';
  static const String _useNewTimelineKey = 'use_new_timeline_v1';
  static const String _devModeKey = 'dev_mode_v1';
  static const String _httpPlayerEngineKey = 'http_player_engine_v3';

  static HttpPlayerEngine _defaultHttpPlayerEngine() {
    if (kIsWeb) return HttpPlayerEngine.mediaKit;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return HttpPlayerEngine.videoPlayer;
      case TargetPlatform.iOS:
        return HttpPlayerEngine.mediaKit;
      case TargetPlatform.macOS:
      case TargetPlatform.windows:
      case TargetPlatform.linux:
      case TargetPlatform.fuchsia:
        return HttpPlayerEngine.mediaKit;
    }
  }

  /// Получить текущий тип видеоплеера
  static Future<VideoPlayerType> getVideoPlayerType() async {
    final prefs = await SharedPreferences.getInstance();
    final key = prefs.getString(_videoPlayerTypeKey);
    if (key == null) {
      return VideoPlayerType.webrtc; // По умолчанию WebRTC
    }
    return VideoPlayerTypeExtension.fromKey(key);
  }

  /// Сохранить тип видеоплеера
  static Future<void> setVideoPlayerType(VideoPlayerType type) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_videoPlayerTypeKey, type.key);
  }

  /// Переключить тип видеоплеера на следующий (циклически)
  static Future<VideoPlayerType> toggleVideoPlayerType() async {
    final currentType = await getVideoPlayerType();
    final VideoPlayerType newType;
    switch (currentType) {
      case VideoPlayerType.webrtc:
        newType = VideoPlayerType.http;
        break;
      case VideoPlayerType.http:
        newType = VideoPlayerType.webrtc;
        break;
    }
    await setVideoPlayerType(newType);
    return newType;
  }

  /// Получить стиль picker'а для даты/времени
  static Future<DateTimePickerStyle> getDateTimePickerStyle() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString(_dateTimePickerStyleKey);
    if (value == 'modern') {
      return DateTimePickerStyle.modern;
    }
    return DateTimePickerStyle.classic; // По умолчанию classic
  }

  /// Сохранить стиль picker'а для даты/времени
  static Future<void> setDateTimePickerStyle(DateTimePickerStyle style) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _dateTimePickerStyleKey,
      style == DateTimePickerStyle.modern ? 'modern' : 'classic',
    );
  }

  /// Переключить стиль picker'а
  static Future<DateTimePickerStyle> toggleDateTimePickerStyle() async {
    final current = await getDateTimePickerStyle();
    final newStyle = current == DateTimePickerStyle.classic
        ? DateTimePickerStyle.modern
        : DateTimePickerStyle.classic;
    await setDateTimePickerStyle(newStyle);
    return newStyle;
  }

  /// Получить сохранённый пользовательский порядок камер.
  static Future<List<int>> getCameraOrder() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_cameraOrderKey) ?? const [];
    return raw.map(int.tryParse).whereType<int>().toList(growable: false);
  }

  /// Сохранить пользовательский порядок камер.
  static Future<void> setCameraOrder(List<int> order) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _cameraOrderKey,
      order.map((id) => id.toString()).toList(growable: false),
    );
  }

  /// Получить сохраненную подложку карты.
  static Future<String?> getMapBaseLayer() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_mapBaseLayerKey);
  }

  /// Сохранить выбранную подложку карты.
  static Future<void> setMapBaseLayer(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_mapBaseLayerKey, value);
  }

  /// Режим разработчика: включает ручной выбор типа плеера.
  static Future<bool> getDevMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_devModeKey) ?? false;
  }

  static Future<void> setDevMode(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_devModeKey, value);
  }

  /// Движок HTTP-плеера для мобильных платформ.
  static Future<HttpPlayerEngine> getHttpPlayerEngine() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString(_httpPlayerEngineKey);
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      return HttpPlayerEngine.mediaKit;
    }
    if (value == 'video_player') {
      return HttpPlayerEngine.videoPlayer;
    }
    if (value == 'media_kit') {
      return HttpPlayerEngine.mediaKit;
    }
    return _defaultHttpPlayerEngine();
  }

  static Future<void> setHttpPlayerEngine(HttpPlayerEngine engine) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _httpPlayerEngineKey,
      engine == HttpPlayerEngine.videoPlayer ? 'video_player' : 'media_kit',
    );
  }

  /// Получить количество колонок сетки на главном экране (2..5, по умолчанию авто = 0).
  static Future<int> getGridColumns() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_gridColumnsKey) ?? 0;
  }

  /// Сохранить количество колонок сетки.
  static Future<void> setGridColumns(int value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_gridColumnsKey, value);
  }

  /// Использовать новый таймлайн (unified timeline_events endpoint).
  /// По умолчанию выключен — работает старый код с 3 отдельными запросами.
  static Future<bool> getUseNewTimeline() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_useNewTimelineKey) ?? false;
  }

  static Future<void> setUseNewTimeline(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_useNewTimelineKey, value);
  }
}
