import '../models/timeline_range.dart';
import '../models/timeline_segment.dart';
import 'lod_calculator.dart';

/// Движок кластеризации сегментов
class ClusteringEngine {
  final LODConfig config;

  const ClusteringEngine({this.config = const LODConfig()});

  /// Применить кластеризацию к списку сегментов
  List<TimelineSegment> clusterSegments({
    required List<TimelineSegment> segments,
    required SegmentType segmentType,
    required LODLevel lodLevel,
    required double pixelsPerSecond,
  }) {
    if (segments.isEmpty) return [];

    // На высоких LOD не кластеризуем
    if (lodLevel.index >= LODLevel.high.index) {
      return segments;
    }

    // Сортируем по времени начала
    final sorted = List<TimelineSegment>.from(segments)
      ..sort((a, b) => a.range.start.compareTo(b.range.start));

    // НЕ фильтруем мелкие сегменты - вместо этого кластеризуем их!
    // На очень низких LOD кластеризуем ВСЕ сегменты агрессивно
    final clustered = _groupNearbySegments(
      sorted,
      segmentType,
      lodLevel,
      pixelsPerSecond,
    );

    return clustered;
  }

  /// Фильтровать сегменты меньше минимальной ширины
  List<TimelineSegment> _filterSmallSegments(
    List<TimelineSegment> segments,
    double pixelsPerSecond,
  ) {
    return segments.where((segment) {
      final widthPx = segment.getPixelWidth(pixelsPerSecond);
      return widthPx >= config.minSegmentWidth;
    }).toList();
  }

  /// Группировать близкие сегменты в кластеры
  List<TimelineSegment> _groupNearbySegments(
    List<TimelineSegment> segments,
    SegmentType segmentType,
    LODLevel lodLevel,
    double pixelsPerSecond,
  ) {
    if (segments.isEmpty) return [];

    final result = <TimelineSegment>[];
    final gapThreshold = _getGapThreshold(lodLevel, segmentType);

    List<TimelineSegment> currentCluster = [segments.first];

    for (int i = 1; i < segments.length; i++) {
      final current = segments[i];
      final previous = segments[i - 1];

      // Вычисляем разрыв между сегментами
      final gapSeconds = current.range.start
          .difference(previous.range.end)
          .inSeconds
          .toDouble();

      // Если разрыв меньше порога - добавляем в текущий кластер
      if (gapSeconds <= gapThreshold) {
        currentCluster.add(current);
      } else {
        // Иначе - сохраняем текущий кластер и начинаем новый
        result.add(_createClusterOrSegment(currentCluster, segmentType));
        currentCluster = [current];
      }
    }

    // Добавляем последний кластер
    if (currentCluster.isNotEmpty) {
      result.add(_createClusterOrSegment(currentCluster, segmentType));
    }

    return result;
  }

  /// Создать кластер или вернуть одиночный сегмент
  TimelineSegment _createClusterOrSegment(
    List<TimelineSegment> segments,
    SegmentType segmentType,
  ) {
    if (segments.length == 1) {
      return segments.first;
    }

    return TimelineSegment.cluster(segments: segments, type: segmentType);
  }

  /// Получить порог разрыва для группировки в зависимости от LOD
  double _getGapThreshold(LODLevel lodLevel, SegmentType segmentType) {
    final detectionBoost = segmentType == SegmentType.detection ? 0.1 : 1.0;
    switch (lodLevel) {
      case LODLevel.veryLow:
        return 14400.0 *
            detectionBoost; // 4 часа - агрессивная кластеризация для обзора
      case LODLevel.low:
        return 7200.0 * detectionBoost; // 2 часа
      case LODLevel.medium:
        return 3600.0 * detectionBoost; // 1 час
      case LODLevel.high:
        return 900.0 * detectionBoost; // 15 минут
      case LODLevel.veryHigh:
        return 0.0; // Не группируем - полная детализация
    }
  }

  /// Интеллектуальная кластеризация с адаптивными порогами
  List<TimelineSegment> smartCluster({
    required List<TimelineSegment> segments,
    required SegmentType segmentType,
    required TimelineRange viewport,
    required double pixelsPerSecond,
    required LODLevel lodLevel,
  }) {
    if (segments.isEmpty) return [];

    // Только видимые сегменты
    final visible = segments.where((seg) => seg.isVisibleIn(viewport)).toList();

    if (visible.isEmpty) return [];

    // Применяем кластеризацию
    return clusterSegments(
      segments: visible,
      segmentType: segmentType,
      lodLevel: lodLevel,
      pixelsPerSecond: pixelsPerSecond,
    );
  }

  /// Декластеризация - развернуть кластер обратно
  List<TimelineSegment> decluster(TimelineSegment clusteredSegment) {
    if (!clusteredSegment.isClustered) {
      return [clusteredSegment];
    }

    return clusteredSegment.originalSegments ?? [clusteredSegment];
  }

  /// Проверка - нужна ли кластеризация для данного viewport
  bool shouldClusterForViewport({
    required TimelineRange viewport,
    required double viewportWidthPx,
    required int segmentCount,
  }) {
    // Если сегментов мало - не кластеризуем
    if (segmentCount < 100) return false;

    // Вычисляем плотность сегментов на пиксель
    final pixelsPerSecond = viewportWidthPx / viewport.durationSeconds;

    // При низком зуме обязательно кластеризуем
    if (pixelsPerSecond < 2.0) return true;

    // При большом количестве сегментов кластеризуем даже на среднем зуме
    if (segmentCount > 500 && pixelsPerSecond < 10.0) return true;

    return false;
  }

  /// Стабильная кластеризация - минимизирует "прыжки" при зуме
  List<TimelineSegment> stableCluster({
    required List<TimelineSegment> segments,
    required SegmentType segmentType,
    required double oldPixelsPerSecond,
    required double newPixelsPerSecond,
    List<TimelineSegment>? previousClusters,
  }) {
    // Если зум изменился незначительно - используем предыдущие кластеры
    final zoomRatio = newPixelsPerSecond / oldPixelsPerSecond;
    if (zoomRatio > 0.9 && zoomRatio < 1.1 && previousClusters != null) {
      return previousClusters;
    }

    // Иначе - пересчитываем кластеры
    final lodCalculator = LODCalculator(config: config);
    final lodLevel = lodCalculator.calculateLOD(newPixelsPerSecond);

    return clusterSegments(
      segments: segments,
      segmentType: segmentType,
      lodLevel: lodLevel,
      pixelsPerSecond: newPixelsPerSecond,
    );
  }

  /// Оценка количества сегментов после кластеризации
  int estimateClusteredCount({
    required int originalCount,
    required LODLevel lodLevel,
    required double pixelsPerSecond,
  }) {
    if (lodLevel.index >= LODLevel.high.index) {
      return originalCount;
    }

    // Эвристическая оценка
    switch (lodLevel) {
      case LODLevel.veryLow:
        return (originalCount * 0.1).ceil(); // ~10% остаются
      case LODLevel.low:
        return (originalCount * 0.3).ceil(); // ~30%
      case LODLevel.medium:
        return (originalCount * 0.6).ceil(); // ~60%
      default:
        return originalCount;
    }
  }

  /// Адаптивная кластеризация с учётом производительности
  List<TimelineSegment> adaptiveCluster({
    required List<TimelineSegment> segments,
    required SegmentType segmentType,
    required double pixelsPerSecond,
    required int targetSegmentCount,
  }) {
    if (segments.length <= targetSegmentCount) {
      return segments;
    }

    final lodCalculator = LODCalculator(config: config);
    var lodLevel = lodCalculator.calculateLOD(pixelsPerSecond);

    // Итеративно понижаем LOD пока не достигнем целевого количества
    var clustered = clusterSegments(
      segments: segments,
      segmentType: segmentType,
      lodLevel: lodLevel,
      pixelsPerSecond: pixelsPerSecond,
    );

    // Если всё ещё слишком много - принудительно группируем агрессивнее
    while (clustered.length > targetSegmentCount && lodLevel.index > 0) {
      lodLevel = LODLevel.values[lodLevel.index - 1];
      clustered = clusterSegments(
        segments: segments,
        segmentType: segmentType,
        lodLevel: lodLevel,
        pixelsPerSecond: pixelsPerSecond,
      );
    }

    return clustered;
  }
}
