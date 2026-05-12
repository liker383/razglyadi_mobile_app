class MotionEvent {
  final int? id; // ID события для получения скриншота
  final int start;
  final int end;
  final String? colorHex;

  MotionEvent({this.id, required this.start, required this.end, this.colorHex});

  factory MotionEvent.fromJson(Map<String, dynamic> json) {
    return MotionEvent(
      id: json['id'] as int?,
      start: json['start'] as int,
      end: json['end'] as int,
      colorHex: json['color_hex'] as String?,
    );
  }

  DateTime get startTime => DateTime.fromMillisecondsSinceEpoch(start * 1000);
  DateTime get endTime => DateTime.fromMillisecondsSinceEpoch(end * 1000);
}

class MotionEventsResponse {
  final List<MotionEvent> motionEvents;

  MotionEventsResponse({required this.motionEvents});

  factory MotionEventsResponse.fromJson(Map<String, dynamic> json) {
    return MotionEventsResponse(
      motionEvents: (json['motion_events'] as List)
          .map((e) => MotionEvent.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}
