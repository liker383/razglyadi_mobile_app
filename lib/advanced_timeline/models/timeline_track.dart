import 'timeline_segment.dart';

/// Дорожка (ряд) на таймлайне
class TimelineTrack {
  final String id;
  final String label;
  final SegmentType segmentType;
  final List<TimelineSegment> segments;

  // UI настройки
  final double height;
  final bool isVisible;
  final bool isExpanded;
  final int order; // Порядок отображения

  const TimelineTrack({
    required this.id,
    required this.label,
    required this.segmentType,
    required this.segments,
    this.height = 40.0,
    this.isVisible = true,
    this.isExpanded = true,
    this.order = 0,
  });

  /// Создание дорожки для записей
  factory TimelineTrack.recordings({
    required List<TimelineSegment> segments,
    bool isVisible = true,
  }) {
    return TimelineTrack(
      id: 'track_recordings',
      //label: 'Recordings',
      label: '',
      segmentType: SegmentType.recording,
      segments: segments,
      height: 25.0,
      isVisible: isVisible,
      order: 0,
    );
  }

  /// Создание дорожки для событий движения
  factory TimelineTrack.motion({
    required List<TimelineSegment> segments,
    bool isVisible = true,
  }) {
    return TimelineTrack(
      id: 'track_motion',
      //label: 'Motion Events',
      label: '',
      segmentType: SegmentType.motion,
      segments: segments,
      height: 30.0,
      isVisible: isVisible,
      order: 1,
    );
  }

  /// Создание дорожки для детекций
  factory TimelineTrack.detections({
    required List<TimelineSegment> segments,
    bool isVisible = true,
  }) {
    return TimelineTrack(
      id: 'track_detections',
      label: 'Detections',
      segmentType: SegmentType.detection,
      segments: segments,
      height: 30.0,
      isVisible: isVisible,
      order: 2,
    );
  }

  /// Создание дорожки для закладок
  factory TimelineTrack.bookmarks({
    required List<TimelineSegment> segments,
    bool isVisible = true,
  }) {
    return TimelineTrack(
      id: 'track_bookmarks',
      label: 'Bookmarks',
      segmentType: SegmentType.bookmark,
      segments: segments,
      height: 25.0,
      isVisible: isVisible,
      order: 3,
    );
  }

  TimelineTrack copyWith({
    String? id,
    String? label,
    SegmentType? segmentType,
    List<TimelineSegment>? segments,
    double? height,
    bool? isVisible,
    bool? isExpanded,
    int? order,
  }) {
    return TimelineTrack(
      id: id ?? this.id,
      label: label ?? this.label,
      segmentType: segmentType ?? this.segmentType,
      segments: segments ?? this.segments,
      height: height ?? this.height,
      isVisible: isVisible ?? this.isVisible,
      isExpanded: isExpanded ?? this.isExpanded,
      order: order ?? this.order,
    );
  }

  @override
  String toString() => 'TimelineTrack($label, ${segments.length} segments)';
}
