/// Связь камеры с группой
class CameraGroupLink {
  final int groupId;

  CameraGroupLink({required this.groupId});

  factory CameraGroupLink.fromJson(Map<String, dynamic> json) {
    // Новый формат: полный объект группы с 'id'
    // Старый формат: ссылка с 'group_id'
    final id = json['id'] ?? json['group_id'];
    return CameraGroupLink(groupId: id as int);
  }
}

class Camera {
  final int id;
  final int? accountId;
  final String name;
  final String ip;
  final int? rtspPort;
  final int? managementPort;
  final int? onvifPort;
  final String? login;
  final String? password;
  final String? mainRtspPostfix;
  final String? subRtspPostfix;
  final String? mainVideoStream;
  final String? subVideoStream;
  final String? audioStream;
  final double? lat;
  final double? lon;
  final bool ptz;
  final bool isPublic;
  final List<CameraGroupLink> cameraGroups; // Группы, в которых состоит камера

  Camera({
    required this.id,
    this.accountId,
    required this.name,
    required this.ip,
    this.rtspPort,
    this.managementPort,
    this.onvifPort,
    this.login,
    this.password,
    this.mainRtspPostfix,
    this.subRtspPostfix,
    this.mainVideoStream,
    this.subVideoStream,
    this.audioStream,
    this.lat,
    this.lon,
    this.ptz = false,
    this.isPublic = false,
    this.cameraGroups = const [],
  });

  factory Camera.fromJson(Map<String, dynamic> json) {
    final groupsList = json['groups'] as List?;
    return Camera(
      id: json['id'] as int,
      accountId: json['account_id'] as int?,
      name: (json['name'] as String?)?.trim().isNotEmpty == true
          ? json['name'] as String
          : 'Камера ${json['id']}',
      ip: (json['ip'] as String?) ?? '',
      rtspPort: json['rtsp_port'] as int?,
      managementPort: json['management_port'] as int?,
      onvifPort: json['onvif_port'] as int?,
      login: json['login'] as String?,
      password: json['password'] as String?,
      mainRtspPostfix: json['main_rtsp_postfix'] as String?,
      subRtspPostfix: json['sub_rtsp_postfix'] as String?,
      mainVideoStream: json['main_video_stream'] as String?,
      subVideoStream: json['sub_video_stream'] as String?,
      audioStream: json['audio_stream'] as String?,
      lat: _asDouble(json['lat']),
      lon: _asDouble(json['lon']),
      ptz: json['ptz'] == true,
      isPublic: json['public'] == true,
      cameraGroups:
          groupsList
              ?.map((e) => CameraGroupLink.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
    );
  }

  /// ID групп, в которых состоит камера
  List<int> get groupIds => cameraGroups.map((g) => g.groupId).toList();

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'account_id': accountId,
      'name': name,
      'ip': ip,
      'rtsp_port': rtspPort,
      'management_port': managementPort,
      'onvif_port': onvifPort,
      'login': login,
      'password': password,
      'main_rtsp_postfix': mainRtspPostfix,
      'sub_rtsp_postfix': subRtspPostfix,
      'main_video_stream': mainVideoStream,
      'sub_video_stream': subVideoStream,
      'audio_stream': audioStream,
      'lat': lat,
      'lon': lon,
      'public': isPublic,
    };
  }

  static double? _asDouble(dynamic value) {
    if (value is double) return value;
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  // Полный RTSP URL для основного потока
  String? get mainRtspUrl {
    if ((login ?? '').isEmpty ||
        (password ?? '').isEmpty ||
        ip.isEmpty ||
        rtspPort == null ||
        (mainRtspPostfix ?? '').isEmpty) {
      return null;
    }
    return 'rtsp://$login:$password@$ip:$rtspPort$mainRtspPostfix';
  }

  // Полный RTSP URL для дополнительного потока (если есть)
  String? get subRtspUrl {
    if ((login ?? '').isEmpty ||
        (password ?? '').isEmpty ||
        ip.isEmpty ||
        rtspPort == null ||
        (subRtspPostfix ?? '').isEmpty) {
      return null;
    }
    return 'rtsp://$login:$password@$ip:$rtspPort$subRtspPostfix';
  }
}
