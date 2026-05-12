import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:async';
import 'dart:io' if (dart.library.html) 'pip_service_stub.dart';
import '../logging/app_talker.dart';

class PipService {
  static const MethodChannel _channel = MethodChannel('razglyadi/pip');
  static final StreamController<bool> _pipModeController =
      StreamController<bool>.broadcast();

  /// Stream для отслеживания изменений режима PiP
  static Stream<bool> get pipModeStream => _pipModeController.stream;

  /// Инициализация слушателя событий PiP
  static void initialize() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onPipModeChanged') {
        final isInPipMode = call.arguments as bool;
        _pipModeController.add(isInPipMode);
      }
    });
  }

  /// Включить режим Picture-in-Picture
  ///
  /// На Android: полная поддержка PiP (Android 8.0+)
  /// На iOS: WebRTC не поддерживает нативный PiP из-за ограничений AVPlayer
  /// На Web: PiP не поддерживается
  static Future<bool> enterPipMode() async {
    if (kIsWeb) {
      appLog('PiP is not supported on Web');
      return false;
    }

    if (Platform.isIOS) {
      appLog(
        'PiP with WebRTC is not supported on iOS due to AVPlayer limitations',
      );
      return false;
    }

    if (!Platform.isAndroid) {
      appLog('PiP is only supported on Android');
      return false;
    }

    try {
      final result = await _channel.invokeMethod('enterPipMode');
      return result == true;
    } catch (e) {
      appLog('Error entering PiP mode: $e');
      return false;
    }
  }

  /// Проверить доступен ли PiP на устройстве
  static Future<bool> isPipAvailable() async {
    if (kIsWeb) {
      return false;
    }

    if (Platform.isIOS) {
      // iOS технически поддерживает PiP, но не с WebRTC
      return false;
    }

    if (!Platform.isAndroid) {
      return false;
    }

    try {
      final result = await _channel.invokeMethod('isPipAvailable');
      return result == true;
    } catch (e) {
      appLog('Error checking PiP availability: $e');
      return false;
    }
  }

  /// Принудительно направить аудио в громкоговоритель (Android only).
  /// Обходит MODE_IN_COMMUNICATION выставляемый flutter_webrtc.
  static Future<void> setSpeakerOn() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      appLog('🔊 [AUDIO] setSpeakerOn calling native...');
      await _channel.invokeMethod('setSpeakerOn');
      appLog('🔊 [AUDIO] setSpeakerOn done');
    } catch (e) {
      appLog('🔊 [AUDIO] setSpeakerOn error: $e');
    }
  }

  /// Получить платформо-специфичное сообщение о недоступности
  static String getUnavailableMessage() {
    if (kIsWeb) {
      return 'Picture-in-Picture не поддерживается в браузере';
    } else if (Platform.isIOS) {
      return 'Picture-in-Picture с WebRTC не поддерживается на iOS';
    } else if (Platform.isAndroid) {
      return 'Picture-in-Picture недоступен на этом устройстве (требуется Android 8.0+)';
    } else {
      return 'Picture-in-Picture доступен только на Android';
    }
  }
}
