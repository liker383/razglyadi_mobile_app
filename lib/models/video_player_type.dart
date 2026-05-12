/// Тип видеоплеера для воспроизведения
enum VideoPlayerType {
  /// WebRTC через WHEP протокол
  webrtc,

  /// HTTP MP4 поток
  http,
}

extension VideoPlayerTypeExtension on VideoPlayerType {
  String get name {
    switch (this) {
      case VideoPlayerType.webrtc:
        return 'WebRTC';
      case VideoPlayerType.http:
        return 'HTTP MP4';
    }
  }

  String get key {
    switch (this) {
      case VideoPlayerType.webrtc:
        return 'webrtc';
      case VideoPlayerType.http:
        return 'http';
    }
  }

  static VideoPlayerType fromKey(String key) {
    switch (key) {
      case 'webrtc':
        return VideoPlayerType.webrtc;
      case 'http':
        return VideoPlayerType.http;
      case 'http_mpegts':
        return VideoPlayerType.http; // backward compatibility
      default:
        return VideoPlayerType.webrtc; // По умолчанию WebRTC
    }
  }
}
