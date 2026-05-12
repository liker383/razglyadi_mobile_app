import 'dart:async';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:http/http.dart' as http;
import '../logging/app_talker.dart';

class WhepClient {
  static const bool _verbose = false;

  static void _logVerbose(String message) {
    if (_verbose) {
      appLog(message);
    }
  }

  RTCPeerConnection? _pc;
  MediaStream? _remoteStream;
  String? _whepSessionUrl;
  final List<RTCIceCandidate> _localCandidateQueue = [];
  bool _isSettingRemoteDescription = false;
  Map<String, String> _authHeaders = const {};
  int _connectSessionId = 0;

  final Function(MediaStream stream)? onTrack;
  final Function(String error)? onError;
  final Function(RTCIceConnectionState state)? onIceConnectionStateChanged;
  final Function(RTCPeerConnectionState state)? onConnectionStateChanged;

  WhepClient({
    this.onTrack,
    this.onError,
    this.onIceConnectionStateChanged,
    this.onConnectionStateChanged,
  });

  // Подключение к WHEP потоку
  Future<void> connect(
    String whepUrl, {
    Map<String, String>? headers,
    int maxRetries = 10,
    bool retryOnPathNotConfigured = true,
  }) async {
    try {
      await close(invalidateSession: false);
      final sessionId = ++_connectSessionId;

      _logVerbose('Connecting to WHEP: $whepUrl');
      _authHeaders = headers ?? const {};

      // Создаём PeerConnection с STUN серверами
      final configuration = {
        'iceServers': [
          {'urls': 'stun:stun.l.google.com:19302'},
          {'urls': 'stun:stun1.l.google.com:19302'},
        ],
        'sdpSemantics': 'unified-plan',
        'bundlePolicy': 'max-bundle',
        'iceCandidatePoolSize': 10,
      };

      _pc = await createPeerConnection(configuration);
      if (sessionId != _connectSessionId) return;

      // Добавляем трансиверы для приёма аудио и видео
      if (_pc == null) {
        throw Exception('PeerConnection not initialized');
      }

      await _pc!.addTransceiver(
        kind: RTCRtpMediaType.RTCRtpMediaTypeAudio,
        init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
      );
      if (sessionId != _connectSessionId) return;

      await _pc!.addTransceiver(
        kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
        init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
      );
      if (sessionId != _connectSessionId) return;

      // Обработка входящих треков
      _pc!.onTrack = (RTCTrackEvent event) {
        if (_pc == null || sessionId != _connectSessionId) return;
        _logVerbose('Got track: ${event.track.kind}');
        if (event.streams.isNotEmpty) {
          _remoteStream = event.streams[0];
          _logVerbose('Got remote stream');
          if (event.track.kind == 'video') {
            onTrack?.call(_remoteStream!);
          } else {
            _logVerbose('Ignoring non-video track for ready signal');
          }
        }
      };

      // Обработка ICE кандидатов
      final iceCompleter = Completer<void>();
      var hasFirstCandidate = false;

      _pc!.onIceCandidate = (RTCIceCandidate candidate) {
        if (_pc == null || sessionId != _connectSessionId) return;
        _logVerbose('Local ICE candidate: ${candidate.candidate}');
        final candidateStr = candidate.candidate;
        if (candidateStr == null || candidateStr.isEmpty) {
          // ICE gathering завершён
          _logVerbose('ICE gathering complete');
          if (!iceCompleter.isCompleted) {
            iceCompleter.complete();
          }
        } else {
          // Получили кандидата - сразу отправляем через Trickle ICE после установки соединения
          if (_whepSessionUrl != null) {
            _onLocalCandidate(candidate);
          }
          // Завершаем ожидание после первого кандидата для ускорения
          if (!hasFirstCandidate && !iceCompleter.isCompleted) {
            hasFirstCandidate = true;
            iceCompleter.complete();
          }
        }
      };

      _pc!.onIceGatheringState = (RTCIceGatheringState state) {
        if (_pc == null || sessionId != _connectSessionId) return;
        _logVerbose('ICE gathering state: $state');
        if (state == RTCIceGatheringState.RTCIceGatheringStateComplete) {
          if (!iceCompleter.isCompleted) {
            iceCompleter.complete();
          }
        }
      };

      _pc!.onIceConnectionState = (RTCIceConnectionState state) {
        if (_pc == null || sessionId != _connectSessionId) return;
        _logVerbose('ICE connection state: $state');
        onIceConnectionStateChanged?.call(state);
        if (state == RTCIceConnectionState.RTCIceConnectionStateFailed) {
          onError?.call('ICE connection failed');
        }
      };

      _pc!.onConnectionState = (RTCPeerConnectionState state) {
        if (_pc == null || sessionId != _connectSessionId) return;
        _logVerbose('Connection state: $state');
        onConnectionStateChanged?.call(state);
      };

      // Создаём offer
      if (_pc == null) {
        throw Exception('PeerConnection closed during setup');
      }

      final offer = await _pc!.createOffer({
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': true,
      });

      _logVerbose('Created offer, setting local description');
      if (_pc == null) {
        throw Exception(
          'PeerConnection closed before setting local description',
        );
      }
      await _pc!.setLocalDescription(offer);
      if (sessionId != _connectSessionId) return;

      // Ждём пока соберутся первые ICE кандидаты (максимум 300ms для ускорения)
      _logVerbose('Waiting for ICE candidates...');
      await iceCompleter.future.timeout(
        const Duration(milliseconds: 300),
        onTimeout: () {
          _logVerbose('ICE gathering timeout, proceeding anyway');
        },
      );
      if (sessionId != _connectSessionId) return;

      // Получаем финальный SDP с ICE кандидатами
      if (_pc == null) {
        throw Exception('PeerConnection closed during ICE gathering');
      }

      final localDescription = await _pc!.getLocalDescription();
      final finalSdp = localDescription?.sdp ?? offer.sdp ?? '';

      if (finalSdp.isEmpty) {
        throw Exception('Failed to get SDP offer');
      }

      _logVerbose('Sending offer to WHEP endpoint: $whepUrl');
      _logVerbose(
        'Offer has ${finalSdp.split('candidate:').length} ICE candidates',
      );

      // Отправляем offer на WHEP endpoint с retry для архива
      http.Response? response;
      int retryCount = 0;
      while (retryCount < maxRetries) {
        if (sessionId != _connectSessionId) return;
        response = await http.post(
          Uri.parse(whepUrl),
          headers: {'Content-Type': 'application/sdp', ..._authHeaders},
          body: finalSdp,
        );

        _logVerbose(
          'WHEP response status: ${response.statusCode} (attempt ${retryCount + 1}/$maxRetries)',
        );

        final responseBodyLower = response.body.toLowerCase();
        final isPathNotConfiguredError =
            responseBodyLower.contains('not configured') &&
            responseBodyLower.contains('path');
        final looksLikeJsonError =
            responseBodyLower.contains('"status"') &&
            responseBodyLower.contains('"error"');
        final isSdpAnswer =
            response.body.contains('v=') && response.body.contains('m=');

        if ((response.statusCode == 201 || response.statusCode == 200) &&
            isSdpAnswer &&
            !isPathNotConfiguredError &&
            !looksLikeJsonError) {
          break; // Успешное подключение
        } else if (retryOnPathNotConfigured &&
            (response.statusCode == 404 || isPathNotConfiguredError)) {
          // Стрим еще не готов (404 или path not configured), ждем и пробуем снова
          retryCount++;
          if (retryCount < maxRetries) {
            final waitTime = Duration(
              milliseconds: 500 * retryCount,
            ); // Экспоненциальная задержка
            appLog(
              'Stream not ready (path not configured), retrying in ${waitTime.inMilliseconds}ms...',
            );
            await Future.delayed(waitTime);
            if (sessionId != _connectSessionId) return;
          }
        } else {
          // Другая ошибка - не retry
          break;
        }
      }
      if (sessionId != _connectSessionId) return;

      _logVerbose('WHEP response headers: ${response?.headers}');

      if (response != null &&
          (response.statusCode == 201 || response.statusCode == 200)) {
        // Получаем session URL из Location header, достраиваем до абсолютного если relative
        final location = response.headers['location'];
        if (location != null) {
          final requestUri = Uri.parse(whepUrl);
          final locationUri = Uri.parse(location);
          _whepSessionUrl = locationUri.isAbsolute
              ? location
              : requestUri.origin + location;
        }
        _logVerbose('WHEP session URL: $_whepSessionUrl');

        // Устанавливаем remote description (answer от сервера)
        final answerSdp = response.body;
        _logVerbose('Got answer SDP (${answerSdp.length} bytes)');

        final answer = RTCSessionDescription(answerSdp, 'answer');

        if (_pc == null) {
          throw Exception(
            'PeerConnection closed before setting remote description',
          );
        }

        _isSettingRemoteDescription = true;
        await _pc!.setRemoteDescription(answer);
        if (sessionId != _connectSessionId) return;
        _isSettingRemoteDescription = false;

        _logVerbose('Set remote description successfully');

        // Отправляем накопленные ICE кандидаты через Trickle ICE
        if (_localCandidateQueue.isNotEmpty) {
          _logVerbose(
            'Sending ${_localCandidateQueue.length} queued ICE candidates',
          );
          await _sendLocalCandidates();
        }
      } else {
        final statusCode = response?.statusCode ?? 0;
        final body = response?.body ?? 'No response';
        throw Exception(
          'WHEP request failed after $retryCount retries: $statusCode - $body',
        );
      }
    } catch (e) {
      appLog('WHEP connect error: $e');
      onError?.call('Connection error: $e');
      await close();
    }
  }

  // Обработка локального ICE кандидата
  void _onLocalCandidate(RTCIceCandidate candidate) {
    if (_isSettingRemoteDescription || _pc == null) {
      _localCandidateQueue.add(candidate);
      return;
    }

    _sendLocalCandidates();
  }

  // Отправка ICE кандидатов на сервер
  Future<void> _sendLocalCandidates() async {
    if (_whepSessionUrl == null || _localCandidateQueue.isEmpty) {
      _logVerbose(
        'Skipping ICE candidates send: session=$_whepSessionUrl, queue=${_localCandidateQueue.length}',
      );
      return;
    }

    try {
      _logVerbose(
        'Sending ${_localCandidateQueue.length} ICE candidates to server',
      );

      // Формируем SDP фрагмент с ICE кандидатами
      final iceCandidatesSdp = _localCandidateQueue
          .map((c) => 'a=${c.candidate}\r\n')
          .join();

      if (iceCandidatesSdp.isNotEmpty) {
        _logVerbose('ICE candidates SDP:\n$iceCandidatesSdp');

        final response = await http.patch(
          Uri.parse(_whepSessionUrl!),
          headers: {
            'Content-Type': 'application/trickle-ice-sdpfrag',
            ..._authHeaders,
          },
          body: iceCandidatesSdp,
        );

        _logVerbose('ICE candidates PATCH response: ${response.statusCode}');

        _localCandidateQueue.clear();
      }
    } catch (e) {
      appLog('Error sending ICE candidates: $e');
    }
  }

  // Закрытие соединения
  Future<void> close({bool invalidateSession = true}) async {
    if (invalidateSession) {
      _connectSessionId++;
    }
    // Удаляем сессию на сервере
    if (_whepSessionUrl != null) {
      try {
        await http.delete(Uri.parse(_whepSessionUrl!), headers: _authHeaders);
      } catch (e) {
        appLog('Error deleting WHEP session: $e');
      }
      _whepSessionUrl = null;
    }

    // Закрываем PeerConnection
    if (_pc != null) {
      await _pc!.close();
      _pc = null;
    }

    _remoteStream = null;
    _localCandidateQueue.clear();
    _isSettingRemoteDescription = false;
  }

  MediaStream? get remoteStream => _remoteStream;
}
