class RecorderStatus {
  final String status;
  final String? message;
  final String? lastUpdate;
  final int? errorCount;

  RecorderStatus({
    required this.status,
    this.message,
    this.lastUpdate,
    this.errorCount,
  });

  factory RecorderStatus.fromJson(Map<String, dynamic> json) {
    return RecorderStatus(
      status: json['status'] as String? ?? 'unknown',
      message: json['message'] as String?,
      lastUpdate: json['last_update'] as String?,
      errorCount: json['error_count'] as int?,
    );
  }

  String get emoji {
    switch (status) {
      case 'recording':
        return '▶️';
      case 'starting':
        return '🟡';
      case 'stopped':
        return '⏹️';
      case 'error':
        return '⛔️';
      case 'retrying':
        return '🔁';
      case 'idle':
        return '⏸️';
      case 'not_found':
        return '❌';
      default:
        return '❔';
    }
  }
}

class OnvifStatus {
  final String status;
  final String? message;
  final String? lastUpdate;
  final int? errorCount;

  OnvifStatus({
    required this.status,
    this.message,
    this.lastUpdate,
    this.errorCount,
  });

  factory OnvifStatus.fromJson(Map<String, dynamic> json) {
    return OnvifStatus(
      status: json['status'] as String? ?? 'unknown',
      message: json['message'] as String?,
      lastUpdate: json['last_update'] as String?,
      errorCount: json['error_count'] as int?,
    );
  }

  String get emoji {
    switch (status) {
      case 'idle':
        return '⏸️';
      case 'initialized':
        return '🟡';
      case 'ok':
        return '▶️';
      case 'error':
        return '⛔️';
      default:
        return '❔';
    }
  }
}
