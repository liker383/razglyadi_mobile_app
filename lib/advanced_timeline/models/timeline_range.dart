/// Временной диапазон с миллисекундной точностью
class TimelineRange {
  final DateTime start;
  final DateTime end;

  const TimelineRange({
    required this.start,
    required this.end,
  });

  /// Длительность диапазона
  Duration get duration => end.difference(start);

  /// Длительность в миллисекундах
  int get durationMs => duration.inMilliseconds;

  /// Длительность в секундах
  double get durationSeconds => durationMs / 1000.0;

  /// Проверка пересечения с другим диапазоном
  bool intersects(TimelineRange other) {
    return start.isBefore(other.end) && end.isAfter(other.start);
  }

  /// Проверка содержания временной точки
  bool contains(DateTime time) {
    return time.isAfter(start) && time.isBefore(end);
  }

  /// Объединение с другим диапазоном
  TimelineRange merge(TimelineRange other) {
    return TimelineRange(
      start: start.isBefore(other.start) ? start : other.start,
      end: end.isAfter(other.end) ? end : other.end,
    );
  }

  /// Пересечение с другим диапазоном
  TimelineRange? intersection(TimelineRange other) {
    if (!intersects(other)) return null;

    return TimelineRange(
      start: start.isAfter(other.start) ? start : other.start,
      end: end.isBefore(other.end) ? end : other.end,
    );
  }

  /// Unix timestamp начала (секунды)
  int get startTimestamp => start.millisecondsSinceEpoch ~/ 1000;

  /// Unix timestamp конца (секунды)
  int get endTimestamp => end.millisecondsSinceEpoch ~/ 1000;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TimelineRange &&
          runtimeType == other.runtimeType &&
          start == other.start &&
          end == other.end;

  @override
  int get hashCode => start.hashCode ^ end.hashCode;

  @override
  String toString() => 'TimelineRange($start - $end)';

  TimelineRange copyWith({
    DateTime? start,
    DateTime? end,
  }) {
    return TimelineRange(
      start: start ?? this.start,
      end: end ?? this.end,
    );
  }
}
