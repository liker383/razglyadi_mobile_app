class Recording {
  final int id;
  final int cameraId;
  final int start;
  final int end;
  final int? duration;
  final String? path;
  final bool analyzed;
  final String? colorHex;

  Recording({
    required this.id,
    required this.cameraId,
    required this.start,
    required this.end,
    this.duration,
    this.path,
    this.analyzed = false,
    this.colorHex,
  });

  factory Recording.fromJson(Map<String, dynamic> json) {
    return Recording(
      id: json['id'] as int? ?? 0,
      cameraId: json['camera_id'] as int? ?? 0,
      // Сервер возвращает date_start/date_end, но для совместимости проверяем оба варианта
      start: json['date_start'] as int? ?? json['start'] as int,
      end: json['date_end'] as int? ?? json['end'] as int,
      duration: json['duration'] as int?,
      path: json['path'] as String?,
      analyzed: json['analyzed'] as bool? ?? false,
      colorHex: json['color_hex'] as String?,
    );
  }

  DateTime get startTime => DateTime.fromMillisecondsSinceEpoch(start * 1000);
  DateTime get endTime => DateTime.fromMillisecondsSinceEpoch(end * 1000);

  /// Запись валидна если есть start и end, и end > start
  bool get isValid => start > 0 && end > start;
}

class RecordingsResponse {
  final List<Recording> recordings;

  RecordingsResponse({required this.recordings});

  factory RecordingsResponse.fromJson(Map<String, dynamic> json) {
    return RecordingsResponse(
      recordings: (json['recordings'] as List)
          .map((r) => Recording.fromJson(r as Map<String, dynamic>))
          .toList(),
    );
  }
}
