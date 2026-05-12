import 'timeline_segment.dart';

/// Событие взаимодействия с таймлайном
abstract class TimelineEvent {
  const TimelineEvent();
}

/// Клик по сегменту
class SegmentClickedEvent extends TimelineEvent {
  final TimelineSegment segment;
  final DateTime clickedTime;

  const SegmentClickedEvent({
    required this.segment,
    required this.clickedTime,
  });
}

/// Hover над сегментом
class SegmentHoveredEvent extends TimelineEvent {
  final TimelineSegment? segment; // null если убрали hover

  const SegmentHoveredEvent(this.segment);
}

/// Изменение зума
class ZoomChangedEvent extends TimelineEvent {
  final double oldZoom;
  final double newZoom;
  final DateTime? focalPoint; // Точка вокруг которой зумим

  const ZoomChangedEvent({
    required this.oldZoom,
    required this.newZoom,
    this.focalPoint,
  });
}

/// Скролл таймлайна
class TimelineScrolledEvent extends TimelineEvent {
  final DateTime visibleStart;
  final DateTime visibleEnd;

  const TimelineScrolledEvent({
    required this.visibleStart,
    required this.visibleEnd,
  });
}

/// Клик по таймлайну (не по сегменту)
class TimelineClickedEvent extends TimelineEvent {
  final DateTime timestamp;

  const TimelineClickedEvent(this.timestamp);
}

/// Изменение позиции курсора воспроизведения
class PlaybackPositionChangedEvent extends TimelineEvent {
  final DateTime position;

  const PlaybackPositionChangedEvent(this.position);
}

/// Drag мини-карты
class MiniMapDraggedEvent extends TimelineEvent {
  final DateTime newStart;
  final DateTime newEnd;

  const MiniMapDraggedEvent({
    required this.newStart,
    required this.newEnd,
  });
}
