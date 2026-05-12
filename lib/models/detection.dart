/// Модель детекции объекта (результат аналитики)
class Detection {
  final int? id;
  final int cameraId;
  final int? recordingId;
  final int? detectionRequestId;
  final int? dateStartTs; // Unix timestamp времени детекции
  final int? dateEndTs; // Unix timestamp окончания детекции
  final int? duration; // Длительность детекции в секундах
  final String? className; // Тип объекта: 'person', 'car', 'truck' и т.д.
  final int? classId;
  final double? confidence; // Уверенность детекции 0.0-1.0
  final int? x1, y1, x2, y2; // Bounding box
  final Map<String, dynamic>? camera;
  final Map<String, dynamic>?
  recording; // Содержит i_frame_number, color_hex и др.
  final Map<String, dynamic>? detectionRequest; // Запрос аналитики
  final String? colorHexDirect; // Цвет напрямую из API (color_hex)

  Detection({
    this.id,
    required this.cameraId,
    this.recordingId,
    this.detectionRequestId,
    this.dateStartTs,
    this.dateEndTs,
    this.duration,
    this.className,
    this.classId,
    this.confidence,
    this.x1,
    this.y1,
    this.x2,
    this.y2,
    this.camera,
    this.recording,
    this.detectionRequest,
    this.colorHexDirect,
  });

  factory Detection.fromJson(Map<String, dynamic> json) {
    int? parseTs(dynamic value) {
      if (value == null) return null;
      if (value is int) return value;
      if (value is num) return value.toInt();
      if (value is String && value.isNotEmpty) {
        final asInt = int.tryParse(value);
        if (asInt != null) return asInt;
        return DateTime.parse(value).millisecondsSinceEpoch ~/ 1000;
      }
      return null;
    }

    return Detection(
      id: json['id'] as int?,
      cameraId: json['camera_id'] as int? ?? 0,
      recordingId: json['recording_id'] as int?,
      detectionRequestId: json['detection_request_id'] as int?,
      dateStartTs: parseTs(json['date_start']),
      dateEndTs: parseTs(json['date_end']),
      duration: (json['duration'] as num?)?.toInt(),
      className: json['class_name'] as String?,
      classId: json['class_id'] as int?,
      confidence: (json['conf'] as num?)?.toDouble(),
      x1: json['x1'] as int?,
      y1: json['y1'] as int?,
      x2: json['x2'] as int?,
      y2: json['y2'] as int?,
      camera: json['camera'] as Map<String, dynamic>?,
      recording: json['recording'] as Map<String, dynamic>?,
      detectionRequest: json['detection_requests'] as Map<String, dynamic>?,
      colorHexDirect: json['color_hex'] as String?,
    );
  }

  /// Время детекции
  DateTime? get time => dateStartTs != null
      ? DateTime.fromMillisecondsSinceEpoch(dateStartTs! * 1000)
      : null;

  /// Timestamp в секундах для перехода на таймлайн
  int get timestamp => dateStartTs ?? 0;

  /// Timestamp конца детекции в секундах.
  int? get endTimestamp {
    final start = dateStartTs;
    final end = dateEndTs;
    if (start == null) return end;
    if (end != null && end > start) return end;
    final durationSeconds = duration;
    if (durationSeconds != null && durationSeconds > 0) {
      return start + durationSeconds;
    }
    return null;
  }

  /// Номер кадра для получения скриншота (из recording)
  int? get iFrameNumber => recording?['i_frame_number'] as int?;

  /// Цвет для отображения на таймлайне (приоритет: напрямую из API, затем из recording)
  String? get colorHex => colorHexDirect ?? recording?['color_hex'] as String?;

  /// Тип объекта (алиас для совместимости)
  String? get type => className;

  /// Название камеры
  String? get cameraName => camera?['name'] as String?;
}

/// Ответ со списком детекций
class DetectionsResponse {
  final List<Detection> detections;

  DetectionsResponse({required this.detections});

  factory DetectionsResponse.fromJson(Map<String, dynamic> json) {
    final list = json['detections'] as List?;
    return DetectionsResponse(
      detections:
          list
              ?.map((e) => Detection.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
    );
  }
}
