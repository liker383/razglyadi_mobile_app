import 'package:flutter/material.dart';
import 'timeline_range.dart';

/// Тип сегмента на таймлайне
enum SegmentType {
  recording, // Запись видео
  motion, // Событие движения
  detection, // Детекция объектов
  bookmark, // Закладка
  alert, // Тревога
}

/// Сегмент на таймлайне (запись, событие и т.д.)
class TimelineSegment {
  final String id;
  final TimelineRange range;
  final SegmentType type;
  final Map<String, dynamic> metadata;

  // Для clustering - может быть объединён из нескольких
  final bool isClustered;
  final int? clusterSize; // Количество объединённых сегментов
  final List<TimelineSegment>? originalSegments;

  const TimelineSegment({
    required this.id,
    required this.range,
    required this.type,
    this.metadata = const {},
    this.isClustered = false,
    this.clusterSize,
    this.originalSegments,
  });

  /// Создание из Recording модели
  factory TimelineSegment.fromRecording({
    required int start,
    required int end,
    String? path,
    bool analyzed = false,
    String? color,
  }) {
    return TimelineSegment(
      id: 'rec_${start}_$end',
      range: TimelineRange(
        start: DateTime.fromMillisecondsSinceEpoch(start * 1000),
        end: DateTime.fromMillisecondsSinceEpoch(end * 1000),
      ),
      type: SegmentType.recording,
      metadata: {
        'path': path,
        'analyzed': analyzed,
        if (color != null) 'color': color,
      },
    );
  }

  /// Создание из MotionEvent модели
  factory TimelineSegment.fromMotionEvent({
    required int start,
    required int end,
    int? eventId,
    String? color,
  }) {
    return TimelineSegment(
      id: 'motion_${start}_$end',
      range: TimelineRange(
        start: DateTime.fromMillisecondsSinceEpoch(start * 1000),
        end: DateTime.fromMillisecondsSinceEpoch(end * 1000),
      ),
      type: SegmentType.motion,
      metadata: {
        if (eventId != null) 'eventId': eventId,
        if (color != null) 'color': color,
      },
    );
  }

  /// Создание из Detection модели.
  factory TimelineSegment.fromDetection({
    required int id,
    required int timestamp,
    int? endTimestamp,
    String? detectionType,
    String? color,
    double? confidence,
  }) {
    final startTime = DateTime.fromMillisecondsSinceEpoch(timestamp * 1000);
    final resolvedEndTimestamp =
        endTimestamp != null && endTimestamp > timestamp
        ? endTimestamp
        : timestamp + 1;
    final endTime = DateTime.fromMillisecondsSinceEpoch(
      resolvedEndTimestamp * 1000,
    );

    return TimelineSegment(
      id: 'detection_${id}_$timestamp',
      range: TimelineRange(start: startTime, end: endTime),
      type: SegmentType.detection,
      metadata: {
        'detectionId': id,
        'detectionType': detectionType,
        'color': color,
        'confidence': confidence,
      },
    );
  }

  /// Объединение сегментов в кластер
  factory TimelineSegment.cluster({
    required List<TimelineSegment> segments,
    required SegmentType type,
  }) {
    if (segments.isEmpty) {
      throw ArgumentError('Cannot create cluster from empty list');
    }

    segments.sort((a, b) => a.range.start.compareTo(b.range.start));

    final mergedRange = TimelineRange(
      start: segments.first.range.start,
      end: segments.last.range.end,
    );

    // Наследуем цвет и тип детекции от первого (самого раннего) сегмента
    final firstSegment = segments.first;

    return TimelineSegment(
      id: 'cluster_${segments.map((s) => s.id).join('_')}',
      range: mergedRange,
      type: type,
      isClustered: true,
      clusterSize: segments.length,
      originalSegments: segments,
      metadata: {
        'clusterCount': segments.length,
        'firstId': firstSegment.id,
        'lastId': segments.last.id,
        // Копируем цвет и тип детекции от первого сегмента
        'color': firstSegment.metadata['color'],
        'detectionType': firstSegment.metadata['detectionType'],
      },
    );
  }

  /// Цвет сегмента в зависимости от типа
  Color getColor({bool lowDetail = false}) {
    final opacity = lowDetail ? 1.0 : 0.75;

    switch (type) {
      case SegmentType.recording:
        final recColorStr = metadata['color'] as String?;
        if (recColorStr != null && recColorStr.startsWith('#')) {
          try {
            final hex = recColorStr.replaceFirst('#', '');
            return Color(
              int.parse('FF$hex', radix: 16),
            ).withValues(alpha: opacity);
          } catch (_) {}
        }
        return Color(0xFF0F4C81).withOpacity(opacity);
      case SegmentType.motion:
        final motColorStr = metadata['color'] as String?;
        if (motColorStr != null && motColorStr.startsWith('#')) {
          try {
            final hex = motColorStr.replaceFirst('#', '');
            return Color(
              int.parse('FF$hex', radix: 16),
            ).withValues(alpha: opacity);
          } catch (_) {}
        }
        return Color(0xFF88B04B).withOpacity(opacity);
      case SegmentType.detection:
        // Используем цвет из metadata если есть
        final colorStr = metadata['color'] as String?;
        if (colorStr != null && colorStr.startsWith('#')) {
          try {
            final hex = colorStr.replaceFirst('#', '');
            return Color(
              int.parse('FF$hex', radix: 16),
            ).withValues(alpha: opacity);
          } catch (_) {}
        }
        // Цвет по типу детекции
        final detType = metadata['detectionType'] as String?;
        return _getDetectionColorByType(detType).withValues(alpha: opacity);
      case SegmentType.bookmark:
        return Color(0xFFE91E63).withOpacity(opacity);
      case SegmentType.alert:
        return Color(0xFFF44336).withOpacity(opacity);
    }
  }

  /// Цвет детекции по типу класса
  static Color _getDetectionColorByType(String? className) {
    switch (className?.toLowerCase()) {
      case 'person':
        return Color(0xFF2196F3); // blue
      case 'car':
        return Color(0xFFFF9800); // orange
      case 'truck':
      case 'bus':
        return Color(0xFFFF5722); // deep orange
      case 'motorcycle':
      case 'bicycle':
        return Color(0xFFFFC107); // amber
      case 'dog':
      case 'cat':
      case 'bird':
      case 'animal':
        return Color(0xFF4CAF50); // green
      default:
        return Color(0xFF9C27B0); // purple
    }
  }

  /// Градиент для сегмента
  LinearGradient? getGradient({bool lowDetail = false}) {
    if (lowDetail) return null; // При low detail нет градиента

    switch (type) {
      case SegmentType.recording:
        return LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0F4C81), Color(0xFF0A3861)],
        );
      case SegmentType.motion:
        return LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF88B04B), Color(0xFF6B8C3A)],
        );
      case SegmentType.detection:
        // Используем цвет из metadata
        final baseColor = getColor(lowDetail: true);
        final darkerColor = Color.from(
          alpha: baseColor.a,
          red: baseColor.r * 0.8,
          green: baseColor.g * 0.8,
          blue: baseColor.b * 0.8,
        );
        return LinearGradient(colors: [baseColor, darkerColor]);
      case SegmentType.bookmark:
        return LinearGradient(colors: [Color(0xFFE91E63), Color(0xFFC2185B)]);
      case SegmentType.alert:
        return LinearGradient(colors: [Color(0xFFF44336), Color(0xFFD32F2F)]);
    }
  }

  /// Ширина в пикселях при данном масштабе
  double getPixelWidth(double pixelsPerSecond) {
    return range.durationSeconds * pixelsPerSecond;
  }

  /// Проверка видимости в viewport
  bool isVisibleIn(TimelineRange viewport) {
    return range.intersects(viewport);
  }

  TimelineSegment copyWith({
    String? id,
    TimelineRange? range,
    SegmentType? type,
    Map<String, dynamic>? metadata,
    bool? isClustered,
    int? clusterSize,
    List<TimelineSegment>? originalSegments,
  }) {
    return TimelineSegment(
      id: id ?? this.id,
      range: range ?? this.range,
      type: type ?? this.type,
      metadata: metadata ?? this.metadata,
      isClustered: isClustered ?? this.isClustered,
      clusterSize: clusterSize ?? this.clusterSize,
      originalSegments: originalSegments ?? this.originalSegments,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TimelineSegment &&
          runtimeType == other.runtimeType &&
          id == other.id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() =>
      'TimelineSegment($type, ${range.start} - ${range.end}, clustered: $isClustered)';
}
