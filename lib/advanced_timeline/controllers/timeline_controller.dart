import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../logging/app_talker.dart';
import '../models/timeline_range.dart';
import '../models/timeline_segment.dart';
import '../models/timeline_track.dart';
import '../models/timeline_event.dart';
import '../models/timeline_bookmark.dart';
import '../logic/lod_calculator.dart';
import '../logic/clustering_engine.dart';
import '../logic/viewport_calculator.dart';

/// Главный контроллер таймлайна
class TimelineController extends ChangeNotifier {
  // Данные
  final List<TimelineTrack> _tracks;

  // Состояние viewport
  DateTime _centerTime;
  double _pixelsPerSecond;
  double _viewportWidthPx;

  // Логика
  final LODCalculator _lodCalculator;
  final ClusteringEngine _clusteringEngine;
  final ViewportCalculator _viewportCalculator;

  // Текущий курсор воспроизведения
  DateTime? _playbackPosition;

  // Ожидающий курсор (когда кликнули, но воспроизведение ещё не началось)
  DateTime? _pendingPlaybackTime;

  // Состояние hover
  TimelineSegment? _hoveredSegment;

  // Smart Snap
  bool _snapEnabled = true;
  final double _snapThresholdPx = 10.0; // 10 пикселей для snap

  // Границы зума
  bool _zoomLimitsEnabled = true;
  final double _minZoom = 0.005; // ~2 недели на экране
  final double _maxZoom = 10.0; // ~40 секунд на экране

  // Закладки
  final List<TimelineBookmark> _bookmarks = [];

  // Потоки событий
  final _eventController = StreamController<TimelineEvent>.broadcast();

  // Кэш кластеризованных сегментов
  final Map<String, List<TimelineSegment>> _clusterCache = {};

  TimelineController({
    required List<TimelineTrack> tracks,
    DateTime? initialCenter,
    double initialZoom = 5.0,
    double viewportWidth = 800.0,
    LODConfig lodConfig = const LODConfig(),
  }) : _tracks = tracks,
       _centerTime = initialCenter ?? DateTime.now(),
       _pixelsPerSecond = initialZoom,
       _viewportWidthPx = viewportWidth,
       _lodCalculator = LODCalculator(config: lodConfig),
       _clusteringEngine = ClusteringEngine(config: lodConfig),
       _viewportCalculator = ViewportCalculator(
         defaultPixelsPerSecond: initialZoom,
       );

  // Геттеры
  List<TimelineTrack> get tracks => _tracks;
  DateTime get centerTime => _centerTime;
  double get pixelsPerSecond => _pixelsPerSecond;
  double get viewportWidthPx => _viewportWidthPx;
  DateTime? get playbackPosition => _playbackPosition;
  DateTime? get pendingPlaybackTime => _pendingPlaybackTime;
  TimelineSegment? get hoveredSegment => _hoveredSegment;
  Stream<TimelineEvent> get events => _eventController.stream;
  bool get snapEnabled => _snapEnabled;
  bool get zoomLimitsEnabled => _zoomLimitsEnabled;
  List<TimelineBookmark> get bookmarks => List.unmodifiable(_bookmarks);

  /// Текущий LOD уровень
  LODLevel get currentLOD => _lodCalculator.calculateLOD(_pixelsPerSecond);

  /// Видимый диапазон времени
  TimelineRange get visibleRange => _viewportCalculator.calculateVisibleRange(
    centerTime: _centerTime,
    viewportWidthPx: _viewportWidthPx,
    pixelsPerSecond: _pixelsPerSecond,
  );

  /// Диапазон для предзагрузки
  TimelineRange get preloadRange => _viewportCalculator.calculatePreloadRange(
    visibleRange: visibleRange,
    preloadFactor: 2.0,
  );

  /// Обновить размер viewport
  void updateViewportSize(double width) {
    _viewportWidthPx = width;
    _invalidateClusterCache();
    notifyListeners();
  }

  /// Скролл таймлайна
  void scroll(double deltaPx) {
    final newCenter = _viewportCalculator.calculateNewCenter(
      currentCenter: _centerTime,
      scrollDeltaPx: deltaPx,
      pixelsPerSecond: _pixelsPerSecond,
    );

    _centerTime = newCenter;
    _eventController.add(
      TimelineScrolledEvent(
        visibleStart: visibleRange.start,
        visibleEnd: visibleRange.end,
      ),
    );

    _invalidateClusterCache(); // Инвалидируем кэш при прокрутке
    notifyListeners();
  }

  /// Зум с фокусной точкой (мгновенный)
  void zoom(double zoomDelta, {double? focalPointPx}) {
    final oldZoom = _pixelsPerSecond;
    final focal = focalPointPx ?? (_viewportWidthPx / 2);

    final result = _viewportCalculator.zoomWithFocalPoint(
      currentCenter: _centerTime,
      currentZoom: _pixelsPerSecond,
      zoomDelta: zoomDelta,
      viewportWidthPx: _viewportWidthPx,
      focalPointPx: focal,
    );

    _centerTime = result.newCenter;

    // Применяем ограничения зума если они включены
    if (_zoomLimitsEnabled) {
      _pixelsPerSecond = result.newZoom.clamp(_minZoom, _maxZoom);
    } else {
      _pixelsPerSecond = result.newZoom;
    }

    _eventController.add(
      ZoomChangedEvent(
        oldZoom: oldZoom,
        newZoom: _pixelsPerSecond,
        focalPoint: xToTime(focal),
      ),
    );

    _invalidateClusterCache();
    notifyListeners();
  }

  /// Зум с плавной анимацией
  Future<void> animateZoom(
    double zoomDelta, {
    double? focalPointPx,
    Duration duration = const Duration(milliseconds: 200),
  }) async {
    final oldZoom = _pixelsPerSecond;
    final focal = focalPointPx ?? (_viewportWidthPx / 2);

    final result = _viewportCalculator.zoomWithFocalPoint(
      currentCenter: _centerTime,
      currentZoom: _pixelsPerSecond,
      zoomDelta: zoomDelta,
      viewportWidthPx: _viewportWidthPx,
      focalPointPx: focal,
    );

    // Применяем ограничения к целевому значению
    final targetZoom = _zoomLimitsEnabled
        ? result.newZoom.clamp(_minZoom, _maxZoom)
        : result.newZoom;
    final targetCenter = result.newCenter;

    // Анимация зума через интерполяцию
    const steps = 15;
    for (int i = 1; i <= steps; i++) {
      final t = i / steps;
      // Easing функция (ease-out)
      final eased = 1 - (1 - t) * (1 - t);

      _pixelsPerSecond = oldZoom + (targetZoom - oldZoom) * eased;
      _centerTime = DateTime.fromMillisecondsSinceEpoch(
        _centerTime.millisecondsSinceEpoch +
            ((targetCenter.millisecondsSinceEpoch -
                        _centerTime.millisecondsSinceEpoch) *
                    eased /
                    steps)
                .round(),
      );

      notifyListeners();
      await Future.delayed(
        Duration(milliseconds: duration.inMilliseconds ~/ steps),
      );
    }

    // Финальное значение (уже с ограничениями)
    _pixelsPerSecond = targetZoom;
    _centerTime = targetCenter;

    _eventController.add(
      ZoomChangedEvent(
        oldZoom: oldZoom,
        newZoom: _pixelsPerSecond,
        focalPoint: xToTime(focal),
      ),
    );

    _invalidateClusterCache();
    notifyListeners();
  }

  /// Пинч-зум
  void pinchZoom({
    required double oldDistance,
    required double newDistance,
    required double midpointPx,
  }) {
    final oldZoom = _pixelsPerSecond;

    final result = _viewportCalculator.pinchZoom(
      currentCenter: _centerTime,
      currentZoom: _pixelsPerSecond,
      viewportWidthPx: _viewportWidthPx,
      oldDistance: oldDistance,
      newDistance: newDistance,
      midpointPx: midpointPx,
    );

    _centerTime = result.newCenter;

    // Применяем ограничения зума если они включены
    if (_zoomLimitsEnabled) {
      _pixelsPerSecond = result.newZoom.clamp(_minZoom, _maxZoom);
    } else {
      _pixelsPerSecond = result.newZoom;
    }

    _eventController.add(
      ZoomChangedEvent(oldZoom: oldZoom, newZoom: _pixelsPerSecond),
    );

    _invalidateClusterCache();
    notifyListeners();
  }

  /// Перейти к определённому времени с анимацией
  Future<void> animateToTime(
    DateTime targetTime, {
    Duration duration = const Duration(milliseconds: 300),
  }) async {
    // Если duration = 0, перемещаемся мгновенно без анимации
    if (duration == Duration.zero) {
      _centerTime = targetTime;
      _invalidateClusterCache();
      notifyListeners();
      _eventController.add(
        TimelineScrolledEvent(
          visibleStart: visibleRange.start,
          visibleEnd: visibleRange.end,
        ),
      );
      return;
    }

    final steps = _viewportCalculator.calculateSmoothScrollPath(
      from: _centerTime,
      to: targetTime,
      steps: 30,
    );

    for (final step in steps) {
      _centerTime = step;
      notifyListeners();
      await Future.delayed(
        Duration(milliseconds: duration.inMilliseconds ~/ 30),
      );
    }

    _eventController.add(
      TimelineScrolledEvent(
        visibleStart: visibleRange.start,
        visibleEnd: visibleRange.end,
      ),
    );
  }

  /// Установить ожидающую позицию воспроизведения (когда кликнули, но загрузка ещё не началась)
  void setPendingPlaybackPosition(DateTime position) {
    _pendingPlaybackTime = position;
    notifyListeners();
  }

  /// Установить позицию воспроизведения
  void setPlaybackPosition(DateTime position) {
    _playbackPosition = position;
    _pendingPlaybackTime =
        null; // Сбрасываем pending когда началось реальное воспроизведение
    _eventController.add(PlaybackPositionChangedEvent(position));
    notifyListeners();
  }

  /// Сбросить ожидающую позицию воспроизведения (например, при ошибке)
  void clearPendingPlaybackPosition() {
    _pendingPlaybackTime = null;
    notifyListeners();
  }

  /// Включить/выключить snap
  void setSnapEnabled(bool enabled) {
    _snapEnabled = enabled;
    notifyListeners();
  }

  /// Включить/выключить границы зума
  void setZoomLimitsEnabled(bool enabled) {
    _zoomLimitsEnabled = enabled;
    notifyListeners();
  }

  /// Найти ближайшую точку snap
  DateTime? findNearestSnapPoint(double clickX) {
    if (!_snapEnabled) return null;

    final clickTime = xToTime(clickX);
    final thresholdSeconds = _snapThresholdPx / _pixelsPerSecond;

    DateTime? nearestPoint;
    double minDistance = double.infinity;

    // Ищем по всем видимым сегментам
    for (final track in _tracks) {
      if (!track.isVisible) continue;

      final segments = getVisibleSegments(track);
      for (final segment in segments) {
        // Проверяем начало сегмента
        final startDistance =
            (segment.range.start.difference(clickTime).inMilliseconds / 1000.0)
                .abs();
        if (startDistance < minDistance && startDistance <= thresholdSeconds) {
          minDistance = startDistance;
          nearestPoint = segment.range.start;
        }

        // Проверяем конец сегмента
        final endDistance =
            (segment.range.end.difference(clickTime).inMilliseconds / 1000.0)
                .abs();
        if (endDistance < minDistance && endDistance <= thresholdSeconds) {
          minDistance = endDistance;
          nearestPoint = segment.range.end;
        }
      }
    }

    return nearestPoint;
  }

  /// Клик по сегменту
  void onSegmentClick(TimelineSegment segment, double clickX) {
    final clickedTime = xToTime(clickX);

    _eventController.add(
      SegmentClickedEvent(segment: segment, clickedTime: clickedTime),
    );

    // Если сегмент кластеризованный - зумим на него
    if (segment.isClustered) {
      final optimalZoom = _viewportCalculator.calculateOptimalZoom(
        range: segment.range,
        viewportWidthPx: _viewportWidthPx,
      );

      _pixelsPerSecond = optimalZoom;
      _centerTime = DateTime.fromMillisecondsSinceEpoch(
        (segment.range.start.millisecondsSinceEpoch +
                segment.range.end.millisecondsSinceEpoch) ~/
            2,
      );

      _invalidateClusterCache();
    }

    notifyListeners();
  }

  /// Hover над сегментом
  void onSegmentHover(TimelineSegment? segment) {
    if (_hoveredSegment != segment) {
      _hoveredSegment = segment;
      _eventController.add(SegmentHoveredEvent(segment));
      notifyListeners();
    }
  }

  /// Клик по пустому месту на таймлайне
  void onTimelineClick(double clickX) {
    // Применяем snap если включен
    final snapPoint = findNearestSnapPoint(clickX);
    final clickedTime = snapPoint ?? xToTime(clickX);

    _eventController.add(TimelineClickedEvent(clickedTime));
  }

  /// Получить видимые сегменты для дорожки с применением LOD и кластеризации
  List<TimelineSegment> getVisibleSegments(TimelineTrack track) {
    final cacheKey = '${track.id}_$_pixelsPerSecond';

    // Проверяем кэш
    if (_clusterCache.containsKey(cacheKey)) {
      return _clusterCache[cacheKey]!
          .where((seg) => seg.isVisibleIn(visibleRange))
          .toList();
    }

    // Фильтруем видимые сегменты
    var segments = track.segments
        .where((seg) => seg.isVisibleIn(preloadRange))
        .toList();

    // Применяем кластеризацию если нужно
    final shouldCluster = _lodCalculator.shouldCluster(
      segmentType: track.segmentType,
      lodLevel: currentLOD,
    );

    if (shouldCluster) {
      segments = _clusteringEngine.smartCluster(
        segments: segments,
        segmentType: track.segmentType,
        viewport: visibleRange,
        pixelsPerSecond: _pixelsPerSecond,
        lodLevel: currentLOD,
      );
    }

    // Кэшируем результат
    _clusterCache[cacheKey] = segments;

    return segments.where((seg) => seg.isVisibleIn(visibleRange)).toList();
  }

  /// Конвертация координат: время -> X
  double timeToX(DateTime time) {
    return _viewportCalculator.timeToX(
      time: time,
      centerTime: _centerTime,
      pixelsPerSecond: _pixelsPerSecond,
      viewportWidthPx: _viewportWidthPx,
    );
  }

  /// Конвертация координат: X -> время
  DateTime xToTime(double x) {
    return _viewportCalculator.xToTime(
      x: x,
      centerTime: _centerTime,
      pixelsPerSecond: _pixelsPerSecond,
      viewportWidthPx: _viewportWidthPx,
    );
  }

  /// Получить позицию сегмента на экране
  ({double x, double width}) getSegmentPosition(TimelineSegment segment) {
    return _viewportCalculator.calculateSegmentPosition(
      segmentStart: segment.range.start,
      segmentEnd: segment.range.end,
      viewportCenter: _centerTime,
      pixelsPerSecond: _pixelsPerSecond,
      viewportWidthPx: _viewportWidthPx,
    );
  }

  /// Инвалидировать кэш кластеризации
  void _invalidateClusterCache() {
    _clusterCache.clear();
  }

  /// Обновить дорожки
  void updateTracks(List<TimelineTrack> newTracks) {
    _tracks.clear();
    _tracks.addAll(newTracks);
    _tracks.sort((a, b) => a.order.compareTo(b.order));
    // Сбрасываем hover/pending при смене данных (например, после фильтров)
    _hoveredSegment = null;
    _pendingPlaybackTime = null;
    _invalidateClusterCache();
    notifyListeners();
  }

  /// Добавить дорожку
  void addTrack(TimelineTrack track) {
    _tracks.add(track);
    _tracks.sort((a, b) => a.order.compareTo(b.order));
    _invalidateClusterCache();
    notifyListeners();
  }

  /// Удалить дорожку
  void removeTrack(String trackId) {
    _tracks.removeWhere((track) => track.id == trackId);
    _invalidateClusterCache();
    notifyListeners();
  }

  /// Обновить видимость дорожки
  void setTrackVisibility(String trackId, bool isVisible) {
    final index = _tracks.indexWhere((track) => track.id == trackId);
    if (index != -1) {
      _tracks[index] = _tracks[index].copyWith(isVisible: isVisible);
      notifyListeners();
    }
  }

  /// Fit to range - подогнать зум чтобы показать весь диапазон
  void fitToRange(TimelineRange range) {
    final optimalZoom = _viewportCalculator.calculateOptimalZoom(
      range: range,
      viewportWidthPx: _viewportWidthPx,
    );

    _pixelsPerSecond = optimalZoom;
    _centerTime = DateTime.fromMillisecondsSinceEpoch(
      (range.start.millisecondsSinceEpoch + range.end.millisecondsSinceEpoch) ~/
          2,
    );

    _invalidateClusterCache();
    notifyListeners();
  }

  /// Сброс к дефолтному зуму и центру
  void reset({DateTime? center, double? zoom}) {
    _centerTime =
        center ?? _playbackPosition ?? _pendingPlaybackTime ?? DateTime.now();
    _pixelsPerSecond = zoom ?? _viewportCalculator.defaultPixelsPerSecond;
    _hoveredSegment = null;
    _invalidateClusterCache();
    notifyListeners();
  }

  /// Добавить закладку
  void addBookmark(TimelineBookmark bookmark) {
    _bookmarks.add(bookmark);
    _bookmarks.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    _saveBookmarks();
    notifyListeners();
  }

  /// Удалить закладку
  void removeBookmark(String bookmarkId) {
    _bookmarks.removeWhere((b) => b.id == bookmarkId);
    _saveBookmarks();
    notifyListeners();
  }

  /// Обновить закладку
  void updateBookmark(TimelineBookmark bookmark) {
    final index = _bookmarks.indexWhere((b) => b.id == bookmark.id);
    if (index != -1) {
      _bookmarks[index] = bookmark;
      _bookmarks.sort((a, b) => a.timestamp.compareTo(b.timestamp));
      _saveBookmarks();
      notifyListeners();
    }
  }

  /// Загрузить закладки из SharedPreferences
  Future<void> loadBookmarks() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final bookmarksJson = prefs.getString('timeline_bookmarks');

      if (bookmarksJson != null) {
        final List<dynamic> decoded = jsonDecode(bookmarksJson);
        _bookmarks.clear();
        _bookmarks.addAll(
          decoded.map((json) => TimelineBookmark.fromJson(json)).toList(),
        );
        _bookmarks.sort((a, b) => a.timestamp.compareTo(b.timestamp));
        notifyListeners();
      }
    } catch (e) {
      appLog('Ошибка загрузки закладок: $e');
    }
  }

  /// Сохранить закладки в SharedPreferences
  Future<void> _saveBookmarks() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final bookmarksJson = jsonEncode(
        _bookmarks.map((b) => b.toJson()).toList(),
      );
      await prefs.setString('timeline_bookmarks', bookmarksJson);
    } catch (e) {
      appLog('Ошибка сохранения закладок: $e');
    }
  }

  /// Перейти к закладке
  Future<void> goToBookmark(TimelineBookmark bookmark) async {
    await animateToTime(bookmark.timestamp);
  }

  /// Получить видимые закладки
  List<TimelineBookmark> getVisibleBookmarks() {
    return _bookmarks
        .where(
          (bookmark) =>
              bookmark.timestamp.isAfter(visibleRange.start) &&
              bookmark.timestamp.isBefore(visibleRange.end),
        )
        .toList();
  }

  @override
  void dispose() {
    _eventController.close();
    super.dispose();
  }
}
