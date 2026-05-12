import 'dart:math' as math;
import '../models/timeline_range.dart';

/// Калькулятор видимого диапазона и масштабирования
class ViewportCalculator {
  /// Минимальный зум (пиксели на секунду)
  final double minPixelsPerSecond;

  /// Максимальный зум (пиксели на секунду)
  final double maxPixelsPerSecond;

  /// Начальный зум
  final double defaultPixelsPerSecond;

  const ViewportCalculator({
    this.minPixelsPerSecond = 0.001,    // ~0.001 px/sec = несколько дней на экран 400px
    this.maxPixelsPerSecond = 100.0,    // 100px на секунду (очень близко)
    this.defaultPixelsPerSecond = 5.0,  // 5px на секунду (по умолчанию)
  });

  /// Вычислить видимый диапазон времени
  TimelineRange calculateVisibleRange({
    required DateTime centerTime,
    required double viewportWidthPx,
    required double pixelsPerSecond,
  }) {
    final visibleDurationSeconds = viewportWidthPx / pixelsPerSecond;
    final halfDuration = Duration(
      milliseconds: (visibleDurationSeconds * 500).round(),
    );

    return TimelineRange(
      start: centerTime.subtract(halfDuration),
      end: centerTime.add(halfDuration),
    );
  }

  /// Вычислить новый центр при скролле
  DateTime calculateNewCenter({
    required DateTime currentCenter,
    required double scrollDeltaPx,
    required double pixelsPerSecond,
  }) {
    final scrollDeltaSeconds = scrollDeltaPx / pixelsPerSecond;
    final scrollDuration = Duration(
      milliseconds: (scrollDeltaSeconds * 1000).round(),
    );

    return currentCenter.add(scrollDuration);
  }

  /// Вычислить новый зум с ограничениями
  double calculateNewZoom({
    required double currentZoom,
    required double zoomDelta,
  }) {
    final newZoom = currentZoom * zoomDelta;
    return math.max(
      minPixelsPerSecond,
      math.min(maxPixelsPerSecond, newZoom),
    );
  }

  /// Зум с фокусной точкой (как в Google Maps)
  ({DateTime newCenter, double newZoom}) zoomWithFocalPoint({
    required DateTime currentCenter,
    required double currentZoom,
    required double zoomDelta,
    required double viewportWidthPx,
    required double focalPointPx, // Позиция мыши/касания на экране
  }) {
    final newZoom = calculateNewZoom(
      currentZoom: currentZoom,
      zoomDelta: zoomDelta,
    );

    // Вычисляем время в фокусной точке до зума
    final focalOffsetPx = focalPointPx - (viewportWidthPx / 2);
    final focalOffsetSeconds = focalOffsetPx / currentZoom;
    final focalTime = currentCenter.add(
      Duration(milliseconds: (focalOffsetSeconds * 1000).round()),
    );

    // Вычисляем новый центр чтобы фокусная точка осталась на месте
    final newFocalOffsetSeconds = focalOffsetPx / newZoom;
    final newCenter = focalTime.subtract(
      Duration(milliseconds: (newFocalOffsetSeconds * 1000).round()),
    );

    return (newCenter: newCenter, newZoom: newZoom);
  }

  /// Пинч-зум с двумя точками касания
  ({DateTime newCenter, double newZoom}) pinchZoom({
    required DateTime currentCenter,
    required double currentZoom,
    required double viewportWidthPx,
    required double oldDistance,
    required double newDistance,
    required double midpointPx,
  }) {
    final zoomDelta = newDistance / oldDistance;

    return zoomWithFocalPoint(
      currentCenter: currentCenter,
      currentZoom: currentZoom,
      zoomDelta: zoomDelta,
      viewportWidthPx: viewportWidthPx,
      focalPointPx: midpointPx,
    );
  }

  /// Конвертировать время в X координату
  double timeToX({
    required DateTime time,
    required DateTime centerTime,
    required double pixelsPerSecond,
    required double viewportWidthPx,
  }) {
    final offsetSeconds = time.difference(centerTime).inMilliseconds / 1000.0;
    final offsetPx = offsetSeconds * pixelsPerSecond;
    return (viewportWidthPx / 2) + offsetPx;
  }

  /// Конвертировать X координату во время
  DateTime xToTime({
    required double x,
    required DateTime centerTime,
    required double pixelsPerSecond,
    required double viewportWidthPx,
  }) {
    final offsetPx = x - (viewportWidthPx / 2);
    final offsetSeconds = offsetPx / pixelsPerSecond;
    return centerTime.add(
      Duration(milliseconds: (offsetSeconds * 1000).round()),
    );
  }

  /// Вычислить ширину сегмента в пикселях
  double calculateSegmentWidth({
    required Duration segmentDuration,
    required double pixelsPerSecond,
  }) {
    return segmentDuration.inMilliseconds / 1000.0 * pixelsPerSecond;
  }

  /// Вычислить позицию сегмента относительно viewport
  ({double x, double width}) calculateSegmentPosition({
    required DateTime segmentStart,
    required DateTime segmentEnd,
    required DateTime viewportCenter,
    required double pixelsPerSecond,
    required double viewportWidthPx,
  }) {
    final startX = timeToX(
      time: segmentStart,
      centerTime: viewportCenter,
      pixelsPerSecond: pixelsPerSecond,
      viewportWidthPx: viewportWidthPx,
    );

    final endX = timeToX(
      time: segmentEnd,
      centerTime: viewportCenter,
      pixelsPerSecond: pixelsPerSecond,
      viewportWidthPx: viewportWidthPx,
    );

    return (x: startX, width: endX - startX);
  }

  /// Проверка - виден ли сегмент во viewport
  bool isSegmentVisible({
    required DateTime segmentStart,
    required DateTime segmentEnd,
    required DateTime viewportCenter,
    required double pixelsPerSecond,
    required double viewportWidthPx,
  }) {
    final visibleRange = calculateVisibleRange(
      centerTime: viewportCenter,
      viewportWidthPx: viewportWidthPx,
      pixelsPerSecond: pixelsPerSecond,
    );

    final segmentRange = TimelineRange(
      start: segmentStart,
      end: segmentEnd,
    );

    return segmentRange.intersects(visibleRange);
  }

  /// Вычислить диапазон для предзагрузки (за пределами видимого)
  TimelineRange calculatePreloadRange({
    required TimelineRange visibleRange,
    double preloadFactor = 2.0, // Загружаем в 2 раза больше
  }) {
    final visibleDuration = visibleRange.duration;
    final extraDuration = Duration(
      milliseconds: (visibleDuration.inMilliseconds * (preloadFactor - 1) / 2)
          .round(),
    );

    return TimelineRange(
      start: visibleRange.start.subtract(extraDuration),
      end: visibleRange.end.add(extraDuration),
    );
  }

  /// Анимация плавного перехода к временной точке
  List<DateTime> calculateSmoothScrollPath({
    required DateTime from,
    required DateTime to,
    int steps = 30,
  }) {
    final totalMs = to.difference(from).inMilliseconds;
    final stepMs = totalMs / steps;

    return List.generate(steps + 1, (i) {
      // Easing функция (ease-out)
      final t = i / steps;
      final eased = 1 - math.pow(1 - t, 3);
      final ms = (eased * totalMs).round();

      return from.add(Duration(milliseconds: ms));
    });
  }

  /// Вычислить оптимальный зум для отображения диапазона
  double calculateOptimalZoom({
    required TimelineRange range,
    required double viewportWidthPx,
    double padding = 0.9, // 10% отступ по краям
  }) {
    final rangeSeconds = range.durationSeconds;
    final availableWidth = viewportWidthPx * padding;

    return availableWidth / rangeSeconds;
  }

  /// Snap к ближайшему сегменту
  DateTime snapToNearestSegment({
    required DateTime targetTime,
    required List<DateTime> segmentStarts,
    double snapThresholdSeconds = 5.0,
  }) {
    if (segmentStarts.isEmpty) return targetTime;

    DateTime? nearest;
    double minDistance = double.infinity;

    for (final segmentStart in segmentStarts) {
      final distance =
          (targetTime.difference(segmentStart).inMilliseconds / 1000.0).abs();

      if (distance < minDistance) {
        minDistance = distance;
        nearest = segmentStart;
      }
    }

    // Если ближайший сегмент в пределах порога - снапим к нему
    if (nearest != null && minDistance <= snapThresholdSeconds) {
      return nearest;
    }

    return targetTime;
  }

  /// Вычислить velocity для инерционного скролла
  double calculateScrollVelocity({
    required double distancePx,
    required Duration duration,
  }) {
    if (duration.inMilliseconds == 0) return 0;
    return distancePx / (duration.inMilliseconds / 1000.0);
  }

  /// Вычислить остановочную позицию с учётом инерции
  double calculateInertiaDistance({
    required double velocityPxPerSec,
    double friction = 0.95, // Коэффициент трения
  }) {
    // Простая физическая модель с экспоненциальным затуханием
    return velocityPxPerSec * (1 - friction) / friction;
  }
}
