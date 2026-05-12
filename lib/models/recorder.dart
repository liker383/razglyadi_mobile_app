import 'camera.dart';
import 'status.dart';

class Recorder {
  final Camera camera;
  final RecorderStatus? status;
  final OnvifStatus? statusOnvif;

  Recorder({required this.camera, this.status, this.statusOnvif});

  factory Recorder.fromJson(Map<String, dynamic> json) {
    return Recorder(
      camera: Camera.fromJson(json['camera'] as Map<String, dynamic>),
      status: json['status'] != null
          ? RecorderStatus.fromJson(json['status'] as Map<String, dynamic>)
          : null,
      statusOnvif: json['status_onvif'] != null
          ? OnvifStatus.fromJson(json['status_onvif'] as Map<String, dynamic>)
          : null,
    );
  }

  String get displayName {
    final recEmoji = status?.emoji ?? '❔';
    final onvifEmoji = statusOnvif?.emoji ?? '❔';
    return '${camera.name} [$recEmoji rec / $onvifEmoji onvif]';
  }

  String get tooltip {
    return '''Камера: ${camera.name}
IP: ${camera.ip}

Статус записи: ${status?.status ?? '-'}
Сообщение: ${status?.message ?? '-'}
Обновлено: ${status?.lastUpdate ?? '-'}
Ошибок: ${status?.errorCount ?? '-'}

ONVIF статус: ${statusOnvif?.status ?? '-'}
Сообщение: ${statusOnvif?.message ?? '-'}
Обновлено: ${statusOnvif?.lastUpdate ?? '-'}
Ошибок: ${statusOnvif?.errorCount ?? '-'}''';
  }
}
