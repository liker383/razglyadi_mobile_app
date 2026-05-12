/// Модель запроса аналитики
class AnalyticsRequest {
  final int? id;
  final int cameraId;
  final int? accountId;
  final int? userId;
  final int? requestedDateStart; // Unix timestamp начала
  final int? requestedDateEnd; // Unix timestamp конца
  final int? createdAtTs; // Unix timestamp создания
  final int? analyzedDuration;
  final String? taskId;
  final String status; // task_status
  final Map<String, dynamic>? camera;
  final Map<String, dynamic>? user;

  AnalyticsRequest({
    this.id,
    required this.cameraId,
    this.accountId,
    this.userId,
    this.requestedDateStart,
    this.requestedDateEnd,
    this.createdAtTs,
    this.analyzedDuration,
    this.taskId,
    required this.status,
    this.camera,
    this.user,
  });

  factory AnalyticsRequest.fromJson(Map<String, dynamic> json) {
    return AnalyticsRequest(
      id: json['id'] as int?,
      cameraId: json['camera_id'] as int? ?? 0,
      accountId: json['account_id'] as int?,
      userId: json['user_id'] as int?,
      requestedDateStart: json['requested_date_start'] as int?,
      requestedDateEnd: json['requested_date_end'] as int?,
      createdAtTs: json['created_at'] as int?,
      analyzedDuration: json['analyzed_duration'] as int?,
      taskId: json['task_id'] as String?,
      status: json['task_status'] as String? ?? 'pending',
      camera: json['camera'] as Map<String, dynamic>?,
      user: json['user'] as Map<String, dynamic>?,
    );
  }

  String? get cameraName => camera?['name'] as String?;
  String? get userName =>
      user?['full_name'] as String? ?? user?['username'] as String?;
  Map<String, dynamic>? get account => user?['account'] as Map<String, dynamic>?;

  DateTime? get startTime => requestedDateStart != null
      ? DateTime.fromMillisecondsSinceEpoch(requestedDateStart! * 1000)
      : null;
  DateTime? get endTime => requestedDateEnd != null
      ? DateTime.fromMillisecondsSinceEpoch(requestedDateEnd! * 1000)
      : null;
  DateTime? get createdAt => createdAtTs != null
      ? DateTime.fromMillisecondsSinceEpoch(createdAtTs! * 1000)
      : null;

  bool get isPending => status == 'pending';
  bool get isProcessing => status == 'processing';
  bool get isCompleted => status == 'completed' || status == 'Анализ завершен';
  bool get isFailed => status == 'failed';
}

/// Ответ со списком запросов аналитики
class AnalyticsRequestsResponse {
  final List<AnalyticsRequest> requests;

  AnalyticsRequestsResponse({required this.requests});

  factory AnalyticsRequestsResponse.fromJson(Map<String, dynamic> json) {
    final requestsList = json['analytics_requests'] as List?;
    return AnalyticsRequestsResponse(
      requests: requestsList
          ?.map((e) => AnalyticsRequest.fromJson(e as Map<String, dynamic>))
          .toList() ?? [],
    );
  }
}
