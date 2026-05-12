import 'package:flutter/material.dart';

/// Тип события на таймлайне — определяется по class_id с бэка
enum TimelineEventType {
  recording,    // class_id = 0
  motion,       // class_id = 1
  detection,    // class_id >= 2 (AI-детекции)
  unknown,
}

/// Унифицированная модель события таймлайна — единый ответ от
/// /api/cameras/timeline_events/{camera_id}
class TimelineEventShort {
  final int id;
  final String className;
  final int classId;
  final double conf;
  final int cameraId;
  final int dateStart;  // unix timestamp
  final int cutStart;
  final int cutEnd;
  final int dateEnd;    // unix timestamp
  final int duration;
  final String? colorHex;
  final List<int>? colorRgb;
  final List<int>? colorBgr;

  const TimelineEventShort({
    required this.id,
    required this.className,
    required this.classId,
    required this.conf,
    required this.cameraId,
    required this.dateStart,
    this.cutStart = 0,
    this.cutEnd = 0,
    required this.dateEnd,
    required this.duration,
    this.colorHex,
    this.colorRgb,
    this.colorBgr,
  });

  factory TimelineEventShort.fromJson(Map<String, dynamic> json) {
    List<int>? parseIntList(dynamic value) {
      if (value == null) return null;
      if (value is List) return value.map((e) => (e as num).toInt()).toList();
      return null;
    }

    // date_start/date_end могут приходить как unix int или ISO-строка
    int parseTs(dynamic value) {
      if (value is int) return value;
      if (value is String) {
        return DateTime.parse(value).millisecondsSinceEpoch ~/ 1000;
      }
      throw FormatException('Unexpected timestamp format: $value');
    }

    return TimelineEventShort(
      id: json['id'] as int,
      className: json['class_name'] as String,
      classId: json['class_id'] as int,
      conf: (json['conf'] as num).toDouble(),
      cameraId: json['camera_id'] as int,
      dateStart: parseTs(json['date_start']),
      cutStart: json['cut_start'] as int? ?? 0,
      cutEnd: json['cut_end'] as int? ?? 0,
      dateEnd: parseTs(json['date_end']),
      duration: json['duration'] as int,
      colorHex: json['color_hex'] as String?,
      colorRgb: parseIntList(json['color_rgb']),
      colorBgr: parseIntList(json['color_bgr']),
    );
  }

  TimelineEventType get eventType {
    switch (classId) {
      case 0:
        return TimelineEventType.recording;
      case 1:
        return TimelineEventType.motion;
      default:
        return classId >= 2
            ? TimelineEventType.detection
            : TimelineEventType.unknown;
    }
  }

  DateTime get startTime =>
      DateTime.fromMillisecondsSinceEpoch(dateStart * 1000);
  DateTime get endTime => DateTime.fromMillisecondsSinceEpoch(dateEnd * 1000);

  /// Парсит colorHex в Flutter Color. Возвращает null если цвет не задан.
  Color? get color {
    final hex = colorHex;
    if (hex == null || !hex.startsWith('#')) return null;
    try {
      final cleaned = hex.replaceFirst('#', '');
      return Color(int.parse('FF$cleaned', radix: 16));
    } catch (_) {
      return null;
    }
  }
}

/// Ответ от /api/cameras/timeline_events/{camera_id}
class TimelineEventsResponse {
  final int start;
  final int end;
  final List<TimelineEventShort> recordings;
  final List<TimelineEventShort> motionEvents;
  final List<TimelineEventShort> detectionEvents;

  const TimelineEventsResponse({
    required this.start,
    required this.end,
    required this.recordings,
    required this.motionEvents,
    required this.detectionEvents,
  });

  factory TimelineEventsResponse.fromJson(Map<String, dynamic> json) {
    List<TimelineEventShort> parseList(dynamic list) {
      if (list == null) return [];
      return (list as List)
          .map((e) => TimelineEventShort.fromJson(e as Map<String, dynamic>))
          .toList();
    }

    return TimelineEventsResponse(
      start: json['start'] as int,
      end: json['end'] as int,
      recordings: parseList(json['recordings']),
      motionEvents: parseList(json['motion_events']),
      detectionEvents: parseList(json['detection_events']),
    );
  }

  /// Все события плоским списком
  List<TimelineEventShort> get all => [
        ...recordings,
        ...motionEvents,
        ...detectionEvents,
      ];
}
