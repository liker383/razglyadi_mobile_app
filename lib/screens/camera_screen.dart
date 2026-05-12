import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:smart_datetime_input/smart_datetime_input.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:video_player/video_player.dart' as vp;
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:audio_session/audio_session.dart';
import '../errors/app_error.dart';
import '../errors/app_error_ui.dart';
import '../logging/app_talker.dart';
import '../services/api_service.dart';
import '../services/camera_groups_service.dart';
import '../services/camera_groups_notifier.dart';
import 'package:provider/provider.dart';
import '../services/whep_client.dart';
import '../services/pip_service.dart';
import '../services/settings_service.dart';
import '../models/recorder.dart';
import '../models/recording.dart';
import '../models/motion_event.dart';
import '../models/detection.dart';
import '../models/video_player_type.dart';
import '../models/camera_group.dart';
import '../models/timeline_event_short.dart';
import '../router/app_router.dart';
import '../advanced_timeline/widgets/advanced_timeline_widget.dart';
import '../advanced_timeline/models/timeline_track.dart';
import '../advanced_timeline/models/timeline_segment.dart';
import '../utils/responsive_helper.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/download_archive_dialog.dart';
import '../widgets/authenticated_image.dart';
import '../widgets/camera_search_launcher.dart';
import '../widgets/camera_mosaic_view.dart';
import 'package:intl/intl.dart';
import 'package:fullscreen_image_viewer/fullscreen_image_viewer.dart';
import '../widgets/app_app_bar.dart';

class _PanelMotionEvent {
  final MotionEvent event;
  final int cameraId;
  final String cameraName;

  const _PanelMotionEvent({
    required this.event,
    required this.cameraId,
    required this.cameraName,
  });
}

class _CameraDataCacheEntry {
  final List<Recording>? recordings;
  final DateTime? recordingsFetchedAt;
  final List<MotionEvent>? motionEvents;
  final DateTime? motionEventsFetchedAt;
  final List<Detection>? detections;
  final DateTime? detectionsFetchedAt;

  const _CameraDataCacheEntry({
    this.recordings,
    this.recordingsFetchedAt,
    this.motionEvents,
    this.motionEventsFetchedAt,
    this.detections,
    this.detectionsFetchedAt,
  });

  bool recordingsFresh(Duration ttl) =>
      recordings != null &&
      recordingsFetchedAt != null &&
      DateTime.now().difference(recordingsFetchedAt!) <= ttl;

  bool motionEventsFresh(Duration ttl) =>
      motionEvents != null &&
      motionEventsFetchedAt != null &&
      DateTime.now().difference(motionEventsFetchedAt!) <= ttl;

  bool detectionsFresh(Duration ttl) =>
      detections != null &&
      detectionsFetchedAt != null &&
      DateTime.now().difference(detectionsFetchedAt!) <= ttl;

  bool timelineFresh(Duration ttl) =>
      recordingsFresh(ttl) && motionEventsFresh(ttl) && detectionsFresh(ttl);

  bool panelFresh(Duration ttl) =>
      motionEventsFresh(ttl) && detectionsFresh(ttl);

  _CameraDataCacheEntry copyWith({
    List<Recording>? recordings,
    DateTime? recordingsFetchedAt,
    List<MotionEvent>? motionEvents,
    DateTime? motionEventsFetchedAt,
    List<Detection>? detections,
    DateTime? detectionsFetchedAt,
  }) {
    return _CameraDataCacheEntry(
      recordings: recordings ?? this.recordings,
      recordingsFetchedAt: recordingsFetchedAt ?? this.recordingsFetchedAt,
      motionEvents: motionEvents ?? this.motionEvents,
      motionEventsFetchedAt:
          motionEventsFetchedAt ?? this.motionEventsFetchedAt,
      detections: detections ?? this.detections,
      detectionsFetchedAt: detectionsFetchedAt ?? this.detectionsFetchedAt,
    );
  }
}

class _MosaicPreviewSession {
  final RTCVideoRenderer renderer;
  WhepClient? client;
  Player? httpPlayer;
  VideoController? httpVideoController;
  ArchiveUrlResult? archiveChunk;
  bool archiveChunkTransitionInProgress = false;
  bool isPlaying = false;
  bool isStarting = false;
  String? error;
  int requestId = 0;

  _MosaicPreviewSession({required this.renderer});
}

enum _PanelDatePreset {
  all,
  last1h,
  last3h,
  last6h,
  last12h,
  last24h,
  last3d,
  last5d,
  last7d,
  custom,
}

enum _PanelDatePresetAnchor { now, cursor }

enum _PanelDatePresetDirection { backward, forward }

class CameraScreen extends StatefulWidget {
  final ApiService apiService;
  final Recorder recorder;
  final int? initialTimestamp;
  final List<Recorder> allRecorders;
  final List<int>? initialSelectedCameraIds;
  final double? initialEventsPanelWidth;
  final bool initialIsMosaicMode;

  const CameraScreen({
    super.key,
    required this.apiService,
    required this.recorder,
    this.initialTimestamp,
    required this.allRecorders,
    this.initialSelectedCameraIds,
    this.initialEventsPanelWidth,
    this.initialIsMosaicMode = false,
  });

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver {
  static const Duration _fullScreenControlsHideDelay = Duration(seconds: 3);
  static const Duration _cameraDataCacheTtl = Duration(seconds: 45);
  static final Map<int, _CameraDataCacheEntry> _timelineDataCache = {};

  // Флаг для предотвращения операций после dispose
  bool _isDisposed = false;
  bool _initialScrollDone =
      false; // Флаг: первоначальный скролл к initialTimestamp выполнен

  // WebRTC плеер
  final RTCVideoRenderer _videoRenderer = RTCVideoRenderer();
  String? _webrtcStreamId;
  WhepClient? _whepClient;

  // HTTP MP4 плеер (Media Kit)
  Player? _httpPlayer;
  VideoController? _httpVideoController;

  // HTTP MP4 плеер (video_player — альтернативный движок)
  vp.VideoPlayerController? _vpController;

  HttpPlayerEngine _httpEngine = HttpPlayerEngine.mediaKit;

  // Текущий тип плеера (используется только в dev mode)
  VideoPlayerType _playerType = VideoPlayerType.webrtc;
  bool _devMode = false;

  /// Продовый режим: онлайн всегда WHEP, архив всегда MP4.
  /// Dev mode: берёт _playerType из настроек (старое поведение).
  VideoPlayerType _effectivePlayerType({required bool isLive}) {
    if (!_devMode) {
      return isLive ? VideoPlayerType.webrtc : VideoPlayerType.http;
    }
    return _playerType;
  }

  bool _isLoading = false;
  bool _isLive = false;
  bool _isConnecting = false; // Защита от параллельных подключений
  String? _error;

  List<Recording> _recordings = [];
  List<MotionEvent> _motionEvents = [];
  List<Detection> _detections = [];
  // Унифицированные события таймлайна с цветами с бэка
  List<TimelineEventShort> _timelineRecordings = [];
  List<TimelineEventShort> _timelineMotionEvents = [];
  List<_PanelMotionEvent> _panelMotionEvents = [];
  List<Detection> _panelDetections = [];
  bool _isMotionPanelRefreshing = false;
  bool _isDetectionPanelRefreshing = false;
  bool get _isPanelRefreshing =>
      _isMotionPanelRefreshing || _isDetectionPanelRefreshing;
  final ScrollController _detectionTableHeaderScroll = ScrollController();
  final ScrollController _detectionTableLeftScroll = ScrollController();
  final ScrollController _detectionTableRightScroll = ScrollController();
  final ScrollController _mosaicScrollController = ScrollController();
  List<Recorder> _allRecorders = []; // Локальная копия списка рекордеров
  List<int> _selectedCameraIds = [];
  int _focusedCameraId = 0;
  final Map<int, _MosaicPreviewSession> _mosaicPreviewSessions = {};
  bool _isMosaicMode = false;
  int _mosaicGeneration = 0;
  int _mosaicGridColumns = 0;
  static const int _maxSelectedCameras = 8;

  int _playbackSpeed = 1;
  int? _currentArchiveTimestamp;
  ArchiveUrlResult? _currentArchiveChunk;
  bool _archiveChunkTransitionInProgress = false;

  // Новые переменные для управления плеером
  bool _isMuted = false;
  bool _isFullScreen = false;
  bool _showFullScreenControls = true;
  bool _isInPipMode = false;
  bool _isPaused = false;
  bool _isArchivePlaybackReady = false;
  bool _archiveHttpFallbackInProgress = false;
  bool _archivePlaybackRecoveryInProgress = false;
  bool _isSendingPtzCommand = false;

  static const Duration _ptzHoldThreshold = Duration(milliseconds: 220);
  static const Duration _stepPreviewDebounceDuration = Duration(
    milliseconds: 220,
  );
  Timer? _ptzHoldTimer;
  String? _pressedPtzButtonId;
  String? _activeContinuousPtzButtonId;
  int _archiveSessionId = 0;
  int _liveAutoRetryCount = 0;
  int _archiveAutoRetryCount = 0;
  Timer? _reconnectTimer;
  Timer? _liveReconnectWatchdog;
  bool _appInBackground = false;
  Uint8List? _pausedFrameBytes;
  Uint8List? _stepPreviewFrameBytes;
  int? _stepPreviewTimestamp;
  bool _isStepPreviewLoading = false;
  bool _stepPreviewTransportStopped = false;
  int _stepPreviewRequestId = 0;
  Timer? _stepPreviewDebounceTimer;
  bool _showEventsPanel = true; // Панель событий справа (десктоп)
  bool _showMinimap = false; // Показывать миникарту таймлайна
  bool _isTimelineCollapsed = false; // Свернуть/развернуть таймлайн
  int _eventsPanelTab = 0; // 0 = События, 1 = Детекции
  String? _detectionTypeFilter; // Фильтр по типу детекции (null = все)
  bool _motionSortNewestFirst = true;
  bool _detectionsSortNewestFirst = true; // Сортировка: true = новые сначала
  double _detectionMinConfidence = 0.65; // Минимальная уверенность (0.0 - 1.0)
  DateTimeRange? _panelDateRange;
  _PanelDatePreset _panelDatePreset = _PanelDatePreset.all;
  _PanelDatePresetAnchor _panelDatePresetAnchor = _PanelDatePresetAnchor.now;
  _PanelDatePresetDirection _panelDatePresetDirection =
      _PanelDatePresetDirection.backward;
  bool _isFiltersExpanded = true;
  bool _eventsPanelGridView = false;
  double _eventsPanelPreferredWidth = 420;
  bool _isEditingDetectionArea = false;
  final List<Offset> _detectionAreaPolygon = [];
  double _detectionAreaOverlapThreshold = 0.9;
  static const int _maxRenderedDetections = 10000;
  final _confidenceController = TextEditingController(text: '65');
  final FocusNode _screenFocusNode = FocusNode(debugLabel: 'camera-screen');
  final FocusNode _fullScreenFocusNode = FocusNode(
    debugLabel: 'camera-fullscreen',
  );

  StreamSubscription<bool>? _pipModeSubscription;
  Timer? _playbackTimer;
  Timer? _fullScreenControlsTimer;

  /// Позиция курсора на таймлайне. Обновляется каждую секунду таймером без
  /// вызова setState на всём экране — только ValueListenableBuilder в таймлайне
  /// перестраивается, мозаичные плитки не затрагиваются.
  final _playbackCursorNotifier = ValueNotifier<DateTime?>(null);
  Timer?
  _timelineRefreshTimer; // Таймер для периодического обновления таймлайна
  CancelToken? _timelineCancelToken; // Токен для отмены запросов таймлайна

  // Key для доступа к контроллеру advanced timeline
  final GlobalKey<State<StatefulWidget>> _timelineKey = GlobalKey();
  final GlobalKey _videoFrameKey = GlobalKey();

  Recorder get _activeRecorder => _allRecorders.firstWhere(
    (r) => r.camera.id == _focusedCameraId,
    orElse: () => widget.recorder,
  );

  // Методы управления wakelock
  Future<void> _enableWakelock() async {
    try {
      await WakelockPlus.enable();
      appLog('🔒 Wakelock enabled - screen will stay on during video playback');
    } catch (e) {
      appLog('⚠️ Failed to enable wakelock: $e');
    }
  }

  Future<void> _disableWakelock() async {
    try {
      await WakelockPlus.disable();
      appLog('🔓 Wakelock disabled - screen can turn off normally');
    } catch (e) {
      appLog('⚠️ Failed to disable wakelock: $e');
    }
  }

  // Методы управления аудио режимом
  Future<void> _configureAudioForMedia() async {
    try {
      final session = await AudioSession.instance;
      // Конфигурируем сессию для медиа воспроизведения
      await session.configure(
        AudioSessionConfiguration(
          avAudioSessionCategory: AVAudioSessionCategory.playback,
          avAudioSessionCategoryOptions:
              AVAudioSessionCategoryOptions.defaultToSpeaker,
          avAudioSessionMode: AVAudioSessionMode.defaultMode,
          androidAudioAttributes: const AndroidAudioAttributes(
            contentType: AndroidAudioContentType.music,
            flags: AndroidAudioFlags.none,
            usage: AndroidAudioUsage.media,
          ),
          androidAudioFocusGainType: AndroidAudioFocusGainType.gain,
          androidWillPauseWhenDucked: true,
        ),
      );
      appLog('🔊 Audio session configured for media playback');
    } catch (e) {
      appLog('⚠️ Failed to configure audio session: $e');
      // Fallback to WebRTC helper
      try {
        await Helper.setSpeakerphoneOn(true);
        appLog('🔊 Fallback: WebRTC speakerphone enabled');
      } catch (fallbackError) {
        appLog('⚠️ Fallback also failed: $fallbackError');
      }
    }
  }

  Future<void> _resetAudioMode() async {
    try {
      final session = await AudioSession.instance;
      // Возвращаем стандартную конфигурацию для звонков/коммуникаций
      await session.configure(
        AudioSessionConfiguration(
          avAudioSessionCategory: AVAudioSessionCategory.playAndRecord,
          avAudioSessionCategoryOptions:
              AVAudioSessionCategoryOptions.defaultToSpeaker,
          avAudioSessionMode: AVAudioSessionMode.voiceChat,
          androidAudioAttributes: const AndroidAudioAttributes(
            contentType: AndroidAudioContentType.speech,
            flags: AndroidAudioFlags.none,
            usage: AndroidAudioUsage.voiceCommunication,
          ),
          androidAudioFocusGainType: AndroidAudioFocusGainType.gain,
          androidWillPauseWhenDucked: false,
        ),
      );
      appLog('🔊 Audio session reset to communication mode');
    } catch (e) {
      appLog('⚠️ Failed to reset audio session: $e');
    }
  }

  Future<void> _configureWebRtcAudioForMedia() async {
    if (kIsWeb) return;
    try {
      // WebRTC на Android может сам ставить IN_COMMUNICATION и уводить звук
      // в разговорный динамик, поэтому явно задаем медиа-конфиг.
      await Helper.setAndroidAudioConfiguration(
        AndroidAudioConfiguration.media,
      );
      await Helper.setSpeakerphoneOn(true);
      appLog('🔊 WebRTC audio configured for media + speakerphone');
    } catch (e) {
      appLog('⚠️ Failed to configure WebRTC audio: $e');
    }
  }

  Future<void> _ensureWebRtcSpeakerRoute() async {
    if (kIsWeb) return;
    // AudioSwitchManager внутри flutter_webrtc вызывает activate() асинхронно
    // после установки соединения и может переключить маршрут обратно в earpiece.
    // Вызываем дважды: сразу и с задержкой — чтобы перекрыть activate().
    for (final delay in [300, 800]) {
      await Future.delayed(Duration(milliseconds: delay));
      if (_isDisposed || !mounted) return;

      // через AudioSwitchManager — selectDevice(Speakerphone)
      if (defaultTargetPlatform == TargetPlatform.android) {
        try {
          await Helper.setSpeakerphoneOn(true);
          appLog(
            '🔊 [AUDIO] setSpeakerphoneOn(true) via AudioSwitchManager (delay=${delay}ms)',
          );
        } catch (e) {
          appLog('🔊 [AUDIO] setSpeakerphoneOn error: $e');
        }
      }

      // нативный вызов — AudioManager.isSpeakerphoneOn = true
      await PipService.setSpeakerOn();
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // Включаем wakelock чтобы экран не гас при просмотре камер
    _enableWakelock();

    // Инициализируем список рекордеров и сортируем по ID
    _allRecorders = List.from(widget.allRecorders)
      ..sort((a, b) => a.camera.id.compareTo(b.camera.id));
    _focusedCameraId = widget.recorder.camera.id;
    _selectedCameraIds = _normalizeSelectedCameraIds(
      widget.initialSelectedCameraIds,
    );
    _isMosaicMode = widget.initialIsMosaicMode;
    if (widget.initialEventsPanelWidth != null) {
      _eventsPanelPreferredWidth = widget.initialEventsPanelWidth!;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_screenFocusNode.hasFocus) {
        _screenFocusNode.requestFocus();
      }
    });

    // Загружаем сохраненный тип плеера и потом инициализируем рендерер
    _loadPlayerTypeAndInit();

    // Слушаем изменения режима PiP
    _pipModeSubscription = PipService.pipModeStream.listen((isInPipMode) {
      if (mounted) {
        setState(() {
          _isInPipMode = isInPipMode;
        });
      }
    });

    // Таймер для обновления текущего времени воспроизведения
    _playbackTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;

      if (_isLive && !_isPaused) {
        // Для онлайна — обновляем только notifier курсора таймлайна.
        // setState не вызываем: мозаичные плитки не должны перестраиваться.
        _playbackCursorNotifier.value = DateTime.now();
      } else if (_currentArchiveTimestamp != null &&
          !_isPaused &&
          _isArchivePlaybackReady) {
        // Для архива - увеличиваем timestamp с учетом скорости воспроизведения
        _currentArchiveTimestamp = _currentArchiveTimestamp! + _playbackSpeed;
        _playbackCursorNotifier.value = DateTime.fromMillisecondsSinceEpoch(
          _currentArchiveTimestamp! * 1000,
        );
        _checkAndMoveToNextRecording();
        if (_isMosaicMode) {
          _checkAndMoveToNextMosaicArchiveChunks();
        } else {
          _checkAndMoveToNextArchiveChunk();
        }
      }
    });

    // Таймер для периодического обновления таймлайна (каждые 30 секунд)
    _timelineRefreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) {
        appLog('🔄 Обновление таймлайна...');
        _loadTimeline(forceRefresh: true);
      }
    });
  }

  @override
  void didUpdateWidget(covariant CameraScreen oldWidget) {
    super.didUpdateWidget(oldWidget);

    final cameraChanged =
        oldWidget.recorder.camera.id != widget.recorder.camera.id;
    final timestampChanged =
        oldWidget.initialTimestamp != widget.initialTimestamp;
    final selectionChanged =
        oldWidget.initialSelectedCameraIds != widget.initialSelectedCameraIds;
    final widthChanged =
        oldWidget.initialEventsPanelWidth != widget.initialEventsPanelWidth;
    final mosaicModeChanged =
        oldWidget.initialIsMosaicMode != widget.initialIsMosaicMode;
    final recordersChanged = oldWidget.allRecorders != widget.allRecorders;

    if (!cameraChanged &&
        !timestampChanged &&
        !selectionChanged &&
        !widthChanged &&
        !mosaicModeChanged &&
        !recordersChanged) {
      return;
    }

    _allRecorders = List.from(widget.allRecorders)
      ..sort((a, b) => a.camera.id.compareTo(b.camera.id));

    if (widthChanged && widget.initialEventsPanelWidth != null) {
      _eventsPanelPreferredWidth = widget.initialEventsPanelWidth!;
    }

    if (mosaicModeChanged) {
      _isMosaicMode = widget.initialIsMosaicMode;
    }

    if (selectionChanged || cameraChanged || recordersChanged) {
      _selectedCameraIds = _normalizeSelectedCameraIds(
        widget.initialSelectedCameraIds,
      );
    }

    if (cameraChanged) {
      _focusedCameraId = widget.recorder.camera.id;
    }

    if (cameraChanged || timestampChanged) {
      _timelineCancelToken?.cancel('Widget camera updated');
      _cancelReconnectTimer();
      _cancelLiveReconnectWatchdog();
      _initialScrollDone = false;
      _archiveChunkTransitionInProgress = false;
      _currentArchiveChunk = null;
      _isArchivePlaybackReady = false;
      _pausedFrameBytes = null;
      _isPaused = false;

      final cachedEntry = _getTimelineCacheEntry(widget.recorder.camera.id);
      if (cachedEntry != null) {
        _recordings = cachedEntry.recordings ?? const <Recording>[];
        _motionEvents = cachedEntry.motionEvents ?? const <MotionEvent>[];
        _detections = cachedEntry.detections ?? const <Detection>[];
      } else {
        _recordings = const <Recording>[];
        _motionEvents = const <MotionEvent>[];
        _detections = const <Detection>[];
      }

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _isDisposed) return;
        _loadTimeline();
        _loadEventsPanelData();
        if (_isMosaicMode) {
          unawaited(_syncMosaicPlayback());
        } else if (widget.initialTimestamp != null) {
          unawaited(_playArchive(widget.initialTimestamp!));
        } else {
          unawaited(_startLiveVideo());
        }
      });
      return;
    }

    if (selectionChanged || recordersChanged || mosaicModeChanged) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _isDisposed) return;
        _loadTimeline();
        _loadEventsPanelData();
        unawaited(_syncMosaicPlayback());
      });
    }
  }

  List<int> _normalizeSelectedCameraIds(
    List<int>? cameraIds, {
    int? currentCameraId,
  }) {
    final knownIds = _allRecorders
        .map((recorder) => recorder.camera.id)
        .toSet();
    final normalized = <int>[];
    final anchorCameraId = currentCameraId ?? widget.recorder.camera.id;

    void addId(int cameraId) {
      if (!knownIds.contains(cameraId) ||
          normalized.contains(cameraId) ||
          normalized.length >= _maxSelectedCameras) {
        return;
      }
      normalized.add(cameraId);
    }

    for (final cameraId in cameraIds ?? const <int>[]) {
      addId(cameraId);
    }
    addId(anchorCameraId);

    if (normalized.isEmpty) {
      normalized.add(anchorCameraId);
    }

    return normalized;
  }

  Recorder? _findRecorderById(int cameraId) {
    return _allRecorders
        .where((recorder) => recorder.camera.id == cameraId)
        .firstOrNull;
  }

  String _cameraNameById(int cameraId) {
    return _findRecorderById(cameraId)?.camera.name ?? 'Камера $cameraId';
  }

  bool get _hasMultiCameraSelection =>
      _normalizeSelectedCameraIds(_selectedCameraIds).length > 1;

  void _showSelectionLimitMessage() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Можно выбрать не больше 8 камер')),
    );
  }

  Future<void> _focusCameraInMosaic(int cameraId) async {
    if (!_isMosaicMode || cameraId == _focusedCameraId) {
      return;
    }
    appLog('🎯 [MOSAIC] focus camera=$cameraId');
    setState(() {
      _focusedCameraId = cameraId;
    });
    final cachedEntry = _getTimelineCacheEntry(cameraId);
    if (cachedEntry != null) {
      _applyCachedTimelineData(cachedEntry);
    }
    _applyPanelDataFromCache(
      _normalizeSelectedCameraIds(
        _selectedCameraIds,
        currentCameraId: cameraId,
      ),
    );
    _syncMosaicAudioFocus();
    if (cachedEntry == null) {
      await _loadTimeline();
    }
  }

  Color _cameraAccentColor(int cameraId) {
    final palette = CameraGroup.predefinedColors;
    return palette[cameraId.abs() % palette.length];
  }

  String _selectedCameraIdsQuery(List<int>? cameraIds, {int? currentCameraId}) {
    final normalized = _normalizeSelectedCameraIds(
      cameraIds,
      currentCameraId: currentCameraId,
    );
    return normalized.join(',');
  }

  _CameraDataCacheEntry? _getTimelineCacheEntry(int cameraId) {
    return _timelineDataCache[cameraId];
  }

  void _mergeTimelineCache(
    int cameraId, {
    List<Recording>? recordings,
    List<MotionEvent>? motionEvents,
    List<Detection>? detections,
  }) {
    final now = DateTime.now();
    final previous =
        _timelineDataCache[cameraId] ?? const _CameraDataCacheEntry();
    _timelineDataCache[cameraId] = previous.copyWith(
      recordings: recordings,
      recordingsFetchedAt: recordings != null ? now : null,
      motionEvents: motionEvents,
      motionEventsFetchedAt: motionEvents != null ? now : null,
      detections: detections,
      detectionsFetchedAt: detections != null ? now : null,
    );
  }

  void _applyCachedTimelineData(_CameraDataCacheEntry entry) {
    if (!mounted || _isDisposed) return;

    setState(() {
      if (entry.recordings != null) {
        _recordings = entry.recordings!;
      }
      if (entry.motionEvents != null) {
        _motionEvents = entry.motionEvents!;
      }
      if (entry.detections != null) {
        _detections = entry.detections!;
      }
    });

    if (widget.initialTimestamp != null &&
        !_initialScrollDone &&
        entry.recordings != null) {
      _initialScrollDone = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_isDisposed) {
          _scrollTimelineToTime(widget.initialTimestamp!);
        }
      });
    }
  }

  void _applyPanelDataFromCache(List<int> selectedIds) {
    final motionEvents = <_PanelMotionEvent>[];
    final detections = <Detection>[];

    for (final cameraId in selectedIds) {
      final entry = _getTimelineCacheEntry(cameraId);
      final cameraName = _cameraNameById(cameraId);
      if (entry?.motionEvents != null) {
        motionEvents.addAll(
          entry!.motionEvents!.map(
            (event) => _PanelMotionEvent(
              event: event,
              cameraId: cameraId,
              cameraName: cameraName,
            ),
          ),
        );
      }
      if (entry?.detections != null) {
        detections.addAll(entry!.detections!);
      }
    }

    motionEvents.sort((a, b) => b.event.start.compareTo(a.event.start));
    detections.sort((a, b) => b.timestamp.compareTo(a.timestamp));

    if (!mounted || _isDisposed) return;
    appLog(
      '📦 [PANEL] apply cache cameras=$selectedIds motion=${motionEvents.length} detections=${detections.length}',
    );
    setState(() {
      _panelMotionEvents = motionEvents;
      _panelDetections = detections;
    });
  }

  double _clampEventsPanelWidth(double width, {double? screenWidth}) {
    final effectiveScreenWidth =
        screenWidth ?? MediaQuery.of(context).size.width;
    final maxPanelWidth = (effectiveScreenWidth * 0.5).clamp(360.0, 760.0);
    return width.clamp(340.0, maxPanelWidth);
  }

  double _currentVideoAspectRatio() {
    if (_vpController != null) {
      return _normalizedAspectRatio(_vpController!.value.aspectRatio);
    }
    if (_httpVideoController != null) {
      final width = _httpPlayer?.state.width;
      final height = _httpPlayer?.state.height;
      if (width != null && height != null && height > 0) {
        return width / height;
      }
    }
    final rendererWidth = _videoRenderer.videoWidth;
    final rendererHeight = _videoRenderer.videoHeight;
    if (rendererWidth > 0 && rendererHeight > 0) {
      return rendererWidth / rendererHeight;
    }
    return 16 / 9;
  }

  Future<void> _openCameraContext(
    Recorder recorder, {
    int? timestamp,
    List<int>? selectedCameraIds,
  }) async {
    _timelineCancelToken?.cancel('Switching camera context');
    _timelineRefreshTimer?.cancel();

    final selected = _normalizeSelectedCameraIds(
      selectedCameraIds ?? _selectedCameraIds,
      currentCameraId: recorder.camera.id,
    );
    final selectedParam = _selectedCameraIdsQuery(
      selected,
      currentCameraId: recorder.camera.id,
    );
    final effectiveTimestamp =
        timestamp ?? (!_isLive ? _currentArchiveTimestamp : null);
    final uri = StringBuffer('/camera/${recorder.camera.id}');
    final queryParams = <String>[
      if (effectiveTimestamp != null) 't=$effectiveTimestamp',
      if (selectedParam.isNotEmpty) 'selected=$selectedParam',
      'panel=${_eventsPanelPreferredWidth.toStringAsFixed(1)}',
      if (_isMosaicMode) 'view=mosaic',
    ];
    if (queryParams.isNotEmpty) {
      uri.write('?${queryParams.join('&')}');
    }

    if (!mounted) return;
    appLog(
      '🧭 [CAMERA] replace to=${recorder.camera.id} timestamp=$effectiveTimestamp selected=${selected.join(",")} panel=${_eventsPanelPreferredWidth.toStringAsFixed(1)}',
    );
    context.replace(
      uri.toString(),
      extra: CameraRouteArgs(
        recorder: recorder,
        allRecorders: _allRecorders,
        initialTimestamp: effectiveTimestamp,
        selectedCameraIds: selected,
        eventsPanelWidth: _eventsPanelPreferredWidth,
        isMosaicMode: _isMosaicMode,
      ),
    );
  }

  // Загрузить тип плеера и инициализировать рендерер
  Future<void> _loadPlayerTypeAndInit() async {
    final results = await Future.wait([
      SettingsService.getVideoPlayerType(),
      SettingsService.getDevMode(),
      SettingsService.getHttpPlayerEngine(),
    ]);
    if (mounted) {
      setState(() {
        _playerType = results[0] as VideoPlayerType;
        _devMode = results[1] as bool;
        _httpEngine = results[2] as HttpPlayerEngine;
      });
    }
    await _initializeRenderer();
  }

  Future<void> _initializeRenderer() async {
    await _videoRenderer.initialize();

    // Настройка аудио для правильного типа потока (медиа, а не звонок)
    // Включаем громкоговоритель для воспроизведения медиа
    await _configureAudioForMedia();

    // Запускаем загрузку timeline и запуск видео параллельно для ускорения
    final videoFuture = _isMosaicMode
        ? _syncMosaicPlayback()
        : (widget.initialTimestamp != null
              ? _playArchive(widget.initialTimestamp!)
              : _startLiveVideo());

    // Не блокируем запуск видео ожиданием загрузки timeline
    _loadTimeline(); // Запускаем асинхронно без await
    _loadEventsPanelData();

    // Ждем только запуск видео
    await videoFuture;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ptzHoldTimer?.cancel();
    _stepPreviewDebounceTimer?.cancel();
    unawaited(_stopContinuousPtz());
    _fullScreenControlsTimer?.cancel();
    _screenFocusNode.dispose();
    _fullScreenFocusNode.dispose();
    _detectionTableHeaderScroll.dispose();
    _detectionTableLeftScroll.dispose();
    _detectionTableRightScroll.dispose();
    _mosaicScrollController.dispose();
    _isDisposed = true;

    // Выключаем wakelock при выходе с экрана камеры
    _disableWakelock();

    // Сбрасываем настройки аудио
    _resetAudioMode();

    _pipModeSubscription?.cancel();
    _playbackTimer?.cancel();
    _timelineRefreshTimer?.cancel();
    _playbackCursorNotifier.dispose();
    _reconnectTimer?.cancel();
    _liveReconnectWatchdog?.cancel();
    _timelineCancelToken?.cancel('Widget disposed');
    _whepClient?.close();
    unawaited(_disposeMosaicSessions());
    _confidenceController.dispose();
    _videoRenderer.dispose();
    _httpPlayer?.dispose();
    _vpController?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    final isBackground =
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;

    if (isBackground) {
      _appInBackground = true;
      _cancelReconnectTimer();
      _cancelLiveReconnectWatchdog();
      return;
    }

    if (state == AppLifecycleState.resumed) {
      _appInBackground = false;
    }
  }

  void _checkAndMoveToNextRecording() {
    if (_currentArchiveTimestamp == null) return;

    final currentTime = DateTime.fromMillisecondsSinceEpoch(
      _currentArchiveTimestamp! * 1000,
    );

    // Находим текущую запись
    Recording? currentRecording;
    for (final recording in _recordings) {
      // Важно: начало сегмента включительно, иначе при точном попадании в start
      // следующего сегмента мы можем перескочить сразу через один (+1 баг).
      if (!currentTime.isBefore(recording.startTime) &&
          currentTime.isBefore(recording.endTime)) {
        currentRecording = recording;
        break;
      }
    }

    // Если текущая запись закончилась, ищем следующую
    if (currentRecording == null) {
      // Сортируем записи по времени начала
      final sortedRecordings = List<Recording>.from(_recordings)
        ..sort((a, b) => a.startTime.compareTo(b.startTime));

      // Ищем первую запись, которая начинается в текущий момент или позже.
      for (final recording in sortedRecordings) {
        if (!recording.startTime.isBefore(currentTime)) {
          final nextTimestamp =
              recording.startTime.millisecondsSinceEpoch ~/ 1000;
          if (_currentArchiveTimestamp == nextTimestamp) {
            break;
          }
          if (_archiveChunkTransitionInProgress ||
              _isConnecting ||
              _isLive ||
              _isPaused) {
            break;
          }
          _archiveChunkTransitionInProgress = true;
          unawaited(
            _playArchive(nextTimestamp, isAutoRetry: true).whenComplete(() {
              _archiveChunkTransitionInProgress = false;
            }),
          );
          break;
        }
      }
    }
  }

  void _checkAndMoveToNextArchiveChunk() {
    final archiveChunk = _currentArchiveChunk;
    final currentTimestamp = _currentArchiveTimestamp;
    if (archiveChunk == null ||
        currentTimestamp == null ||
        _archiveChunkTransitionInProgress ||
        _isConnecting ||
        _isLive ||
        _isPaused) {
      return;
    }

    final chunkEndTs = archiveChunk.chunkEnd.millisecondsSinceEpoch ~/ 1000;
    if (currentTimestamp < chunkEndTs) {
      return;
    }

    final nextStart = archiveChunk.nextStart;
    if (nextStart == null) {
      appLog('⚡ [ARCHIVE] current chunk finished, next_start is null');
      if (mounted) {
        setState(() {
          _isArchivePlaybackReady = false;
        });
      } else {
        _isArchivePlaybackReady = false;
      }
      return;
    }

    final nextStartTs = nextStart.millisecondsSinceEpoch ~/ 1000;
    appLog('⚡ [ARCHIVE] switching to next chunk start=$nextStartTs');
    _archiveChunkTransitionInProgress = true;
    unawaited(
      _playArchive(nextStartTs).whenComplete(() {
        _archiveChunkTransitionInProgress = false;
      }),
    );
  }

  void _checkAndMoveToNextMosaicArchiveChunks() {
    final currentTimestamp = _currentArchiveTimestamp;
    if (currentTimestamp == null || _isConnecting || _isLive || _isPaused) {
      return;
    }

    final generation = _mosaicGeneration;
    for (final entry in _mosaicPreviewSessions.entries) {
      final cameraId = entry.key;
      final session = entry.value;
      final archiveChunk = session.archiveChunk;
      if (archiveChunk == null ||
          session.archiveChunkTransitionInProgress ||
          session.isStarting) {
        continue;
      }

      final chunkEndTs = archiveChunk.chunkEnd.millisecondsSinceEpoch ~/ 1000;
      if (currentTimestamp < chunkEndTs) {
        continue;
      }

      final nextStart = archiveChunk.nextStart;
      if (nextStart == null) {
        session.isPlaying = false;
        session.isStarting = false;
        session.error = 'Архив камеры закончился';
        if (mounted) setState(() {});
        continue;
      }

      final recorder = _findRecorderById(cameraId);
      if (recorder == null) {
        continue;
      }

      final nextStartTs = nextStart.millisecondsSinceEpoch ~/ 1000;
      appLog(
        '🎞️ [MOSAIC] archive next chunk camera=$cameraId start=$nextStartTs',
      );
      session.archiveChunkTransitionInProgress = true;
      unawaited(
        _startMosaicSessionArchive(
          recorder,
          nextStartTs,
          generation,
        ).whenComplete(() {
          session.archiveChunkTransitionInProgress = false;
        }),
      );
    }
  }

  Future<void> _loadTimeline({bool forceRefresh = false}) async {
    if (_isDisposed) return;

    final primaryCameraId = _focusedCameraId;
    final selectedIds = _normalizeSelectedCameraIds(
      _selectedCameraIds,
      currentCameraId: primaryCameraId,
    );

    final primaryCachedEntry = _getTimelineCacheEntry(primaryCameraId);
    if (primaryCachedEntry != null) {
      appLog(
        '📦 [TIMELINE] cache hit camera=$primaryCameraId forceRefresh=$forceRefresh fresh=${primaryCachedEntry.timelineFresh(_cameraDataCacheTtl)}',
      );
      _applyCachedTimelineData(primaryCachedEntry);
    }
    _applyPanelDataFromCache(selectedIds);

    final cameraIdsToLoad = <int>[];
    for (final cameraId in selectedIds) {
      final cachedEntry = _getTimelineCacheEntry(cameraId);
      final shouldUseCacheOnly =
          !forceRefresh && cachedEntry != null && cameraId == primaryCameraId;
      if (shouldUseCacheOnly) {
        appLog('⏭️ [TIMELINE] skip network camera=$cameraId reason=cache');
        continue;
      }
      if (!forceRefresh && cachedEntry != null && cameraId != primaryCameraId) {
        appLog('⏭️ [TIMELINE] skip network camera=$cameraId reason=cache');
        continue;
      }
      appLog(
        '🌐 [TIMELINE] load network camera=$cameraId forceRefresh=$forceRefresh',
      );
      cameraIdsToLoad.add(cameraId);
    }

    if (cameraIdsToLoad.isEmpty) {
      await _loadEventsPanelData();
      return;
    }

    // Отменяем предыдущие запросы, если они ещё выполняются
    _timelineCancelToken?.cancel('New timeline load started');
    _timelineCancelToken = CancelToken();
    final cancelToken = _timelineCancelToken!;

    final useNewTimeline = await SettingsService.getUseNewTimeline();
    if (_isDisposed || !mounted) return;

    if (useNewTimeline) {
      await Future.wait(
        cameraIdsToLoad.map(
          (cameraId) => _loadTimelineNew(
            cameraId: cameraId,
            cancelToken: cancelToken,
            isPrimary: cameraId == primaryCameraId,
          ),
        ),
      );
    } else {
      await Future.wait(
        cameraIdsToLoad.map(
          (cameraId) => _loadTimelineLegacy(
            cameraId: cameraId,
            cancelToken: cancelToken,
            isPrimary: cameraId == primaryCameraId,
          ),
        ),
      );
    }

    if (!mounted || _isDisposed || cancelToken.isCancelled) {
      return;
    }
    await _loadEventsPanelData();
  }

  /// Новый таймлайн — единый запрос timeline_events (бета, может быть нестабильным)
  Future<void> _loadTimelineNew({
    required int cameraId,
    required CancelToken cancelToken,
    required bool isPrimary,
  }) async {
    final now = DateTime.now().toUtc();
    final dayStart = DateTime.utc(now.year, now.month, now.day);
    final dayEnd = dayStart.add(const Duration(days: 1));
    try {
      final data = await widget.apiService.getTimelineEvents(
        cameraId,
        cancelToken: cancelToken,
        start: dayStart,
        end: dayEnd,
      );
      if (!mounted || _isDisposed || cancelToken.isCancelled) return;

      final recordings = data.recordings
          .map(
            (e) => Recording(
              id: e.id,
              cameraId: e.cameraId,
              start: e.dateStart,
              end: e.dateEnd,
              duration: e.duration,
              colorHex: e.colorHex,
            ),
          )
          .where((r) => r.isValid)
          .toList(growable: false);
      final motionEvents = data.motionEvents
          .map(
            (e) => MotionEvent(
              id: e.id,
              start: e.dateStart,
              end: e.dateEnd,
              colorHex: e.colorHex,
            ),
          )
          .toList(growable: false);
      final detections = data.detectionEvents
          .map(
            (e) => Detection(
              id: e.id,
              cameraId: e.cameraId,
              dateStartTs: e.dateStart,
              dateEndTs: e.dateEnd,
              duration: e.duration,
              className: e.className,
              classId: e.classId,
              confidence: e.conf,
              camera: {'name': _cameraNameById(e.cameraId)},
              colorHexDirect: e.colorHex,
            ),
          )
          .toList(growable: false);

      _mergeTimelineCache(
        cameraId,
        recordings: recordings,
        motionEvents: motionEvents,
        detections: detections,
      );

      if (!isPrimary || widget.recorder.camera.id != cameraId) return;

      setState(() {
        _recordings = recordings;
        _motionEvents = motionEvents;
        _detections = detections;
        _timelineRecordings = data.recordings;
        _timelineMotionEvents = data.motionEvents;
      });
      _scrollToInitialTimestampIfNeeded();
    } catch (e) {
      if (e is DioException && e.type == DioExceptionType.cancel) return;
      if (!_isDisposed) appLog('Error loading timeline events (new): $e');
    }
  }

  /// Старый таймлайн — раздельные запросы recordings + motion events + detections.
  Future<void> _loadTimelineLegacy({
    required int cameraId,
    required CancelToken cancelToken,
    required bool isPrimary,
  }) async {
    final existingEntry = _getTimelineCacheEntry(cameraId);
    final existingRecordings = existingEntry?.recordings ?? const <Recording>[];
    final existingMotionEvents =
        existingEntry?.motionEvents ?? const <MotionEvent>[];
    final existingDetections = existingEntry?.detections ?? const <Detection>[];
    final recordingsStart = _buildIncrementalCursor(
      existingRecordings,
      (recording) => recording.end,
    );
    final motionEventsStart = _buildIncrementalCursor(
      existingMotionEvents,
      (event) => event.end,
    );
    final detectionsStart = _buildIncrementalCursor(
      existingDetections,
      (detection) => detection.timestamp,
    );

    appLog(
      '📅 [TIMELINE] legacy ${recordingsStart == null && motionEventsStart == null && detectionsStart == null ? "full load" : "incremental"} '
      'camera=$cameraId starts: rec=$recordingsStart motion=$motionEventsStart detections=$detectionsStart '
      'camera=$cameraId existing: ${existingRecordings.length} rec, ${existingMotionEvents.length} events, ${existingDetections.length} detections',
    );

    try {
      final results = await Future.wait([
        widget.apiService.getRecordings(
          cameraId,
          cancelToken: cancelToken,
          start: recordingsStart,
        ),
        widget.apiService.getMotionEvents(
          cameraId,
          cancelToken: cancelToken,
          start: motionEventsStart,
        ),
        widget.apiService.getDetections(
          cameraId,
          cancelToken: cancelToken,
          start: detectionsStart,
        ),
      ]);

      if (!mounted || _isDisposed || cancelToken.isCancelled) return;

      final recordings = (results[0] as RecordingsResponse).recordings
          .where((r) => r.isValid)
          .toList(growable: false);
      final motionEvents = (results[1] as MotionEventsResponse).motionEvents;
      final detections = (results[2] as DetectionsResponse).detections;
      final mergedRecordings = _mergeRecordings(existingRecordings, recordings);
      final mergedMotionEvents = _mergeMotionEvents(
        existingMotionEvents,
        motionEvents,
      );
      final mergedDetections = _mergeDetections(existingDetections, detections);

      appLog(
        '📅 [TIMELINE] legacy done camera=$cameraId: got ${recordings.length} rec, ${motionEvents.length} events, ${detections.length} detections → '
        'merged ${mergedRecordings.length} rec, ${mergedMotionEvents.length} events, ${mergedDetections.length} detections',
      );

      _mergeTimelineCache(
        cameraId,
        recordings: mergedRecordings,
        motionEvents: mergedMotionEvents,
        detections: mergedDetections,
      );

      if (!isPrimary || widget.recorder.camera.id != cameraId) return;

      setState(() {
        _recordings = mergedRecordings;
        _motionEvents = mergedMotionEvents;
        _detections = mergedDetections;
        _timelineRecordings = [];
        _timelineMotionEvents = [];
      });
      _scrollToInitialTimestampIfNeeded();
    } catch (e) {
      if (e is DioException && e.type == DioExceptionType.cancel) return;
      if (!_isDisposed) appLog('Error loading timeline (legacy): $e');
    }
  }

  List<Recording> _mergeRecordings(
    List<Recording> existing,
    List<Recording> incoming,
  ) {
    final byId = <int, Recording>{};
    for (final recording in existing) {
      byId[recording.id] = recording;
    }
    for (final recording in incoming) {
      byId[recording.id] = recording;
    }

    final merged = byId.values.toList(growable: false);
    merged.sort((a, b) => a.start.compareTo(b.start));
    return merged;
  }

  List<MotionEvent> _mergeMotionEvents(
    List<MotionEvent> existing,
    List<MotionEvent> incoming,
  ) {
    final byId = <int, MotionEvent>{};
    final withoutId = <MotionEvent>[];

    void addEvent(MotionEvent event) {
      final id = event.id;
      if (id == null) {
        withoutId.add(event);
        return;
      }
      byId[id] = event;
    }

    for (final event in existing) {
      addEvent(event);
    }
    for (final event in incoming) {
      addEvent(event);
    }

    final merged = [...byId.values, ...withoutId];
    merged.sort((a, b) => a.start.compareTo(b.start));
    return List<MotionEvent>.unmodifiable(merged);
  }

  List<Detection> _mergeDetections(
    List<Detection> existing,
    List<Detection> incoming,
  ) {
    final byId = <int, Detection>{};
    final withoutId = <Detection>[];

    void addDetection(Detection detection) {
      final id = detection.id;
      if (id == null) {
        withoutId.add(detection);
        return;
      }
      byId[id] = detection;
    }

    for (final detection in existing) {
      addDetection(detection);
    }
    for (final detection in incoming) {
      addDetection(detection);
    }

    final merged = [...byId.values, ...withoutId];
    merged.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return List<Detection>.unmodifiable(merged);
  }

  int? _buildIncrementalCursor<T>(
    List<T> items,
    int Function(T item) timestampOf,
  ) {
    final timestamps = items
        .map(timestampOf)
        .where((ts) => ts > 0)
        .toList(growable: false);
    if (timestamps.isEmpty) return null;

    final sorted = [...timestamps]..sort();
    if (sorted.length == 1) {
      return sorted.first;
    }
    return sorted[sorted.length - 2];
  }

  void _scrollToInitialTimestampIfNeeded() {
    if (widget.initialTimestamp != null && !_initialScrollDone) {
      _initialScrollDone = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_isDisposed) {
          _scrollTimelineToTime(widget.initialTimestamp!);
        }
      });
    }
  }

  Future<void> _loadEventsPanelData({bool forceRefresh = false}) async {
    if (_isDisposed) return;

    final selectedIds = _normalizeSelectedCameraIds(_selectedCameraIds);
    _applyPanelDataFromCache(selectedIds);

    appLog(
      '📋 [PANEL] selected=$selectedIds forceRefresh=$forceRefresh sharedMotion=${_panelMotionEvents.length} sharedDetections=${_panelDetections.length}',
    );

    if (mounted) {
      setState(() {
        _selectedCameraIds = selectedIds;
        _isMotionPanelRefreshing = false;
        _isDetectionPanelRefreshing = false;
      });
    }
  }

  Future<void> _loadRecorders() async {
    if (_isDisposed) return;

    try {
      final recorders = await widget.apiService.getRecorders();
      if (mounted && !_isDisposed) {
        // Сортируем по ID для стабильного порядка
        setState(() {
          _allRecorders = recorders.values.toList()
            ..sort((a, b) => a.camera.id.compareTo(b.camera.id));
          _selectedCameraIds = _normalizeSelectedCameraIds(_selectedCameraIds);
        });
      }
    } catch (e) {
      if (!_isDisposed) {
        appLog('Error loading recorders: $e');
      }
    }
  }

  Future<_MosaicPreviewSession> _getOrCreateMosaicSession(int cameraId) async {
    final existing = _mosaicPreviewSessions[cameraId];
    if (existing != null) return existing;

    final renderer = RTCVideoRenderer();
    await renderer.initialize();
    final session = _MosaicPreviewSession(renderer: renderer);
    _mosaicPreviewSessions[cameraId] = session;
    return session;
  }

  void _syncMosaicAudioFocus() {
    for (final entry in _mosaicPreviewSessions.entries) {
      final stream = entry.value.renderer.srcObject;
      if (stream == null) continue;
      final enableAudio = !_isMuted && entry.key == _focusedCameraId;
      for (final track in stream.getAudioTracks()) {
        track.enabled = enableAudio;
      }
    }
    for (final entry in _mosaicPreviewSessions.entries) {
      final player = entry.value.httpPlayer;
      if (player == null) continue;
      final targetVolume = kIsWeb
          ? 0.0
          : (!_isMuted && entry.key == _focusedCameraId ? 100.0 : 0.0);
      unawaited(player.setVolume(targetVolume));
    }
  }

  Future<void> _disposeMosaicSessions({Set<int>? keepIds}) async {
    final idsToRemove = _mosaicPreviewSessions.keys
        .where((id) => keepIds == null || !keepIds.contains(id))
        .toList(growable: false);
    for (final cameraId in idsToRemove) {
      final session = _mosaicPreviewSessions.remove(cameraId);
      if (session == null) continue;
      session.requestId++;
      session.renderer.srcObject = null;
      await session.client?.close();
      session.client = null;
      session.httpPlayer?.dispose();
      session.httpPlayer = null;
      session.httpVideoController = null;
      await session.renderer.dispose();
    }
  }

  Future<void> _releaseSinglePlayerState() async {
    final oldWhepClient = _whepClient;
    final oldHttpPlayer = _httpPlayer;
    final oldVpController = _vpController;
    _whepClient = null;
    _httpPlayer = null;
    _httpVideoController = null;
    _vpController = null;
    _webrtcStreamId = null;
    _videoRenderer.srcObject = null;
    unawaited(oldWhepClient?.close());
    oldHttpPlayer?.dispose();
    unawaited(oldVpController?.dispose());
  }

  Future<void> _startMosaicSessionLive(
    Recorder recorder,
    int generation,
  ) async {
    final session = await _getOrCreateMosaicSession(recorder.camera.id);
    final requestId = ++session.requestId;
    session.isStarting = true;
    session.isPlaying = false;
    session.error = null;
    session.archiveChunk = null;
    session.archiveChunkTransitionInProgress = false;
    if (mounted) setState(() {});

    try {
      final streamResult = await widget.apiService.getWebRTCUrl(
        recorder.camera.id,
      );
      final cookieHeader = await widget.apiService.getCookieHeader();
      final headers = <String, String>{
        'Authorization': 'Bearer ${streamResult.token}',
        if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
      };

      await session.client?.close();
      session.client = null;
      session.httpPlayer?.dispose();
      session.httpPlayer = null;
      session.httpVideoController = null;
      final client = WhepClient(
        onTrack: (stream) {
          if (!mounted ||
              _mosaicGeneration != generation ||
              session.requestId != requestId) {
            return;
          }
          session.renderer.srcObject = stream;
          session.isPlaying = true;
          session.isStarting = false;
          session.error = null;
          _syncMosaicAudioFocus();
          setState(() {});
        },
        onError: (error) {
          if (!mounted ||
              _mosaicGeneration != generation ||
              session.requestId != requestId) {
            return;
          }
          session.isStarting = false;
          session.isPlaying = false;
          session.error = AppErrorMapper.map(
            error,
            fallbackMessage: 'Не удалось открыть поток камеры.',
          ).userMessage;
          setState(() {});
        },
      );
      session.client = client;
      await client.connect(streamResult.url, headers: headers);
    } catch (e) {
      if (!mounted ||
          _mosaicGeneration != generation ||
          session.requestId != requestId) {
        return;
      }
      session.isStarting = false;
      session.isPlaying = false;
      session.error = AppErrorMapper.map(
        e,
        fallbackMessage: 'Не удалось открыть поток камеры.',
      ).userMessage;
      setState(() {});
    }
  }

  Future<void> _startMosaicSessionArchive(
    Recorder recorder,
    int timestamp,
    int generation,
  ) async {
    final session = await _getOrCreateMosaicSession(recorder.camera.id);
    final requestId = ++session.requestId;
    session.isStarting = true;
    session.isPlaying = false;
    session.error = null;
    session.archiveChunkTransitionInProgress = false;
    if (mounted) setState(() {});

    // Declared outside try so the catch block can dispose it on error.
    Player? player;

    try {
      final archiveResult = await widget.apiService.getHttpArchiveUrl(
        recorder.camera.id,
        timestamp,
        speed: _playbackSpeed.toDouble(),
      );
      if (!mounted ||
          _mosaicGeneration != generation ||
          session.requestId != requestId) {
        appLog(
          '🎞️ [MOSAIC] archive stale after url camera=${recorder.camera.id} generation=$generation current=$_mosaicGeneration request=$requestId currentRequest=${session.requestId}',
        );
        return;
      }
      session.archiveChunk = archiveResult;
      var playbackUrl = archiveResult.url;
      final cookieHeader = await widget.apiService.getCookieHeader();
      if (!mounted ||
          _mosaicGeneration != generation ||
          session.requestId != requestId) {
        appLog(
          '🎞️ [MOSAIC] archive stale after cookie camera=${recorder.camera.id} generation=$generation current=$_mosaicGeneration request=$requestId currentRequest=${session.requestId}',
        );
        return;
      }
      final authHeaders = <String, String>{
        'Authorization': 'Bearer ${archiveResult.token}',
        if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
      };
      if (kIsWeb) {
        playbackUrl = widget.apiService.buildAuthorizedMediaUrl(
          playbackUrl,
          archiveResult.token,
        );
      }

      player = Player(
        configuration: const PlayerConfiguration(
          bufferSize: 32 * 1024 * 1024,
          protocolWhitelist: ['http', 'https', 'tcp', 'tls'],
        ),
      );
      final controller = VideoController(
        player,
        configuration: const VideoControllerConfiguration(
          enableHardwareAcceleration: true,
        ),
      );
      await player.setVolume(kIsWeb ? 0 : 100);
      final logUri = Uri.tryParse(playbackUrl);
      final safePlaybackUrl = logUri == null
          ? playbackUrl.split('?').first
          : logUri.replace(queryParameters: const {}).toString();
      appLog(
        '🎞️ [MOSAIC] archive camera=${recorder.camera.id} engine=mediaKit url=$safePlaybackUrl chunkEnd=${archiveResult.chunkEnd.toIso8601String()} nextStart=${archiveResult.nextStart?.toIso8601String()}',
      );
      player.stream.playing.listen((playing) {
        if (!mounted ||
            _mosaicGeneration != generation ||
            session.requestId != requestId) {
          return;
        }
        session.isPlaying = playing;
        if (playing) {
          session.isStarting = false;
          session.error = null;
        }
        setState(() {});
      });
      player.stream.buffering.listen((buffering) {
        if (!mounted ||
            _mosaicGeneration != generation ||
            session.requestId != requestId) {
          return;
        }
      });
      player.stream.error.listen((error) {
        if (!mounted ||
            _mosaicGeneration != generation ||
            session.requestId != requestId) {
          return;
        }
        session.isStarting = false;
        session.isPlaying = false;
        session.error = AppErrorMapper.map(
          error,
          fallbackMessage: 'Не удалось открыть архив камеры.',
        ).userMessage;
        setState(() {});
      });
      player.stream.log.listen((log) {
        if (log.level == 'warn' ||
            log.level == 'error' ||
            log.level == 'fatal') {
          appLog(
            '🎞️ [MOSAIC] archive mpv/web [${log.level}] camera=${recorder.camera.id} ${log.text}',
          );
        }
      });
      // Сначала убираем старый плеер из сессии и из UI, чтобы Video()
      // виджет для этого контроллера был размонтирован до того, как мы
      // смонтируем новый — особенно важно на web, где текстурный слот
      // освобождается только при unmount виджета.
      final oldClient = session.client;
      final oldPlayer = session.httpPlayer;
      session.client = null;
      session.renderer.srcObject = null;
      session.httpPlayer = null;
      session.httpVideoController = null;
      unawaited(oldClient?.close());
      if (oldPlayer != null) {
        // Убираем из UI первым setState — размонтирует старый Video()
        setState(() {});
        // Ждём пост-фреймового колбека: к этому моменту Flutter уже
        // вызвал dispose() на старом Video() и media_kit освободил текстуру.
        if (kIsWeb) {
          await _waitForPostFrame();
        }
        oldPlayer.dispose();
      }

      if (!mounted ||
          _mosaicGeneration != generation ||
          session.requestId != requestId) {
        appLog(
          '🎞️ [MOSAIC] archive stale after old-player teardown camera=${recorder.camera.id} generation=$generation current=$_mosaicGeneration request=$requestId currentRequest=${session.requestId}',
        );
        unawaited(player.dispose());
        return;
      }

      // Выставляем новый контроллер в сессию и UI.
      session.httpPlayer = player;
      session.httpVideoController = controller;
      setState(() {});

      // На web порядок инициализации:
      // 1. VideoController внутри ждёт addPostFrameCallback (фрейм A),
      //    затем вызывает WebVideoController.create() и завершает platform.future.
      // 2. platform.future → notifier.value устанавливается → Video() виджет
      //    перестраивается и вставляет HtmlElementView в DOM (фрейм B).
      // 3. Только когда <video> элемент в DOM, onResize будет работать.
      //
      // Поэтому ждём: сначала platform.future (конец фрейма A),
      // затем ещё один post-frame callback (конец фрейма B, HtmlElementView в DOM).
      if (kIsWeb) {
        await controller.platform.future;
        await _waitForPostFrame();
      }
      appLog(
        '🎞️ [MOSAIC] archive before open camera=${recorder.camera.id} notifier=${controller.notifier.value != null} id=${controller.id.value}',
      );

      if (!mounted ||
          _mosaicGeneration != generation ||
          session.requestId != requestId ||
          !identical(session.httpPlayer, player)) {
        appLog(
          '🎞️ [MOSAIC] archive stale before open camera=${recorder.camera.id} generation=$generation current=$_mosaicGeneration request=$requestId currentRequest=${session.requestId}',
        );
        unawaited(player.dispose());
        session.httpPlayer = null;
        session.httpVideoController = null;
        if (mounted) setState(() {});
        return;
      }

      await player.open(Media(playbackUrl, httpHeaders: authHeaders));
      if (!mounted ||
          _mosaicGeneration != generation ||
          session.requestId != requestId ||
          !identical(session.httpPlayer, player)) {
        appLog(
          '🎞️ [MOSAIC] archive stale after open camera=${recorder.camera.id} generation=$generation current=$_mosaicGeneration request=$requestId currentRequest=${session.requestId}',
        );
        unawaited(player.dispose());
        session.httpPlayer = null;
        session.httpVideoController = null;
        if (mounted) setState(() {});
        return;
      }
      await player.play();
      if (!mounted ||
          _mosaicGeneration != generation ||
          session.requestId != requestId ||
          !identical(session.httpPlayer, player)) {
        appLog(
          '🎞️ [MOSAIC] archive stale after play camera=${recorder.camera.id} generation=$generation current=$_mosaicGeneration request=$requestId currentRequest=${session.requestId}',
        );
        unawaited(player.dispose());
        session.httpPlayer = null;
        session.httpVideoController = null;
        if (mounted) setState(() {});
        return;
      }

      session.isStarting = false;
      session.isPlaying = true;
      session.error = null;
      session.archiveChunkTransitionInProgress = false;
      setState(() {});
    } catch (e) {
      // Always dispose the player that was created in this request, even if
      // the session is stale, to avoid leaked resources.
      if (player != null && identical(session.httpPlayer, player)) {
        session.httpPlayer = null;
        session.httpVideoController = null;
        unawaited(player.dispose());
      } else {
        unawaited(player?.dispose());
      }
      if (!mounted ||
          _mosaicGeneration != generation ||
          session.requestId != requestId) {
        if (mounted) setState(() {});
        return;
      }
      session.isStarting = false;
      session.isPlaying = false;
      session.archiveChunkTransitionInProgress = false;
      session.error = AppErrorMapper.map(
        e,
        fallbackMessage: 'Не удалось открыть архив камеры.',
      ).userMessage;
      setState(() {});
    }
  }

  /// Ждёт завершения текущего фрейма Flutter (post-frame callback).
  /// Используется на web, чтобы дать media_kit зарегистрировать/освободить
  /// текстуру до вызова player.open() / player.dispose().
  Future<void> _waitForPostFrame() {
    final completer = Completer<void>();
    WidgetsBinding.instance.addPostFrameCallback((_) => completer.complete());
    return completer.future;
  }

  Future<void> _startMosaicLive() async {
    final generation = ++_mosaicGeneration;
    await _releaseSinglePlayerState();
    final selectedRecorders = _selectedCameraIds
        .map(_findRecorderById)
        .whereType<Recorder>()
        .toList(growable: false);
    await _disposeMosaicSessions(
      keepIds: selectedRecorders.map((recorder) => recorder.camera.id).toSet(),
    );
    await Future.wait(
      selectedRecorders.map(
        (recorder) => _startMosaicSessionLive(recorder, generation),
      ),
    );
  }

  Future<void> _startMosaicArchive(int timestamp) async {
    final generation = ++_mosaicGeneration;
    await _releaseSinglePlayerState();
    final selectedRecorders = _selectedCameraIds
        .map(_findRecorderById)
        .whereType<Recorder>()
        .toList(growable: false);
    await _disposeMosaicSessions(
      keepIds: selectedRecorders.map((recorder) => recorder.camera.id).toSet(),
    );
    await Future.wait(
      selectedRecorders.map(
        (recorder) =>
            _startMosaicSessionArchive(recorder, timestamp, generation),
      ),
    );
  }

  Future<void> _syncMosaicPlayback() async {
    if (!_isMosaicMode) {
      await _disposeMosaicSessions();
      return;
    }
    if (_isPaused) return;
    if (_isLive || _currentArchiveTimestamp == null) {
      await _startMosaicLive();
      return;
    }
    await _startMosaicArchive(_currentArchiveTimestamp!);
  }

  void _cancelReconnectTimer() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
  }

  void _cancelLiveReconnectWatchdog() {
    _liveReconnectWatchdog?.cancel();
    _liveReconnectWatchdog = null;
  }

  Future<void> _handleError(
    String error, {
    bool shouldReconnect = true,
    Duration retryDelay = const Duration(seconds: 2),
  }) async {
    appLog('❌ Ошибка: $error');
    final appError = AppErrorMapper.map(
      error,
      fallbackMessage: 'Не удалось подключиться к камере.',
    );
    // Не показываем ошибки пользователю
    // _showErrorSnackbar('Ошибка: $error');

    // Сбрасываем pending state в таймлайне, чтобы разблокировать клики
    final state = _timelineKey.currentState;
    if (state != null) {
      try {
        (state as dynamic).controller.clearPendingPlaybackPosition();
      } catch (e) {
        appLog('Failed to clear pending playback: $e');
      }
    }

    if (mounted) {
      setState(() {
        _isLoading = false;
        _isArchivePlaybackReady = false;
      });
    }

    if (appError.type == AppErrorType.forbidden) {
      _cancelReconnectTimer();
      _cancelLiveReconnectWatchdog();
      if (mounted) {
        await handleAppError(
          context,
          AppErrorException(appError),
          redirectToLogin: false,
        );
      }
      return;
    }

    // В режиме паузы не переподключаемся автоматически.
    if (_isPaused) return;

    if (_appInBackground) {
      appLog('⏸️ Автоповтор отключён: приложение в фоне');
      return;
    }

    if (!shouldReconnect || !mounted) {
      return;
    }

    final isLiveRetry = _isLive;
    final retriesUsed = isLiveRetry
        ? _liveAutoRetryCount
        : _archiveAutoRetryCount;
    if (retriesUsed >= 1) {
      appLog(
        '⏹️ Автоповтор отключён: лимит исчерпан mode=${isLiveRetry ? 'live' : 'archive'}',
      );
      return;
    }

    if (isLiveRetry) {
      _liveAutoRetryCount += 1;
    } else {
      _archiveAutoRetryCount += 1;
    }

    _cancelReconnectTimer();
    _cancelLiveReconnectWatchdog();
    appLog(
      '🔄 Автоповтор ${isLiveRetry ? _liveAutoRetryCount : _archiveAutoRetryCount}/1 через ${retryDelay.inMilliseconds}ms...',
    );
    _reconnectTimer = Timer(retryDelay, () {
      _reconnectTimer = null;
      if (!mounted || _isPaused || _appInBackground) return;
      if (isLiveRetry) {
        unawaited(_startLiveVideo(isAutoRetry: true));
      } else if (_currentArchiveTimestamp != null) {
        unawaited(_playArchive(_currentArchiveTimestamp!, isAutoRetry: true));
      }
    });
  }

  Future<void> _startLiveVideo({bool isAutoRetry = false}) async {
    if (_isMosaicMode) {
      if (!isAutoRetry) {
        _cancelReconnectTimer();
        _cancelLiveReconnectWatchdog();
        _liveAutoRetryCount = 0;
      }
      _stepPreviewDebounceTimer?.cancel();
      _stepPreviewRequestId++;
      setState(() {
        _isLoading = false;
        _isLive = true;
        _isPaused = false;
        _isArchivePlaybackReady = false;
        _pausedFrameBytes = null;
        _stepPreviewFrameBytes = null;
        _stepPreviewTimestamp = null;
        _isStepPreviewLoading = false;
        _stepPreviewTransportStopped = false;
        _currentArchiveTimestamp = null;
        _currentArchiveChunk = null;
      });
      _playbackCursorNotifier.value = DateTime.now();
      final currentTimestamp = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      _scrollTimelineToTime(currentTimestamp);
      await _syncMosaicPlayback();
      return;
    }
    if (!isAutoRetry) {
      _cancelReconnectTimer();
      _cancelLiveReconnectWatchdog();
      _liveAutoRetryCount = 0;
    }
    _stepPreviewDebounceTimer?.cancel();
    _stepPreviewRequestId++;
    if (_isConnecting) {
      appLog('⚡ [LIVE] skip — already connecting');
      return;
    }
    _isConnecting = true;
    _archiveSessionId++;
    final t0 = DateTime.now();
    appLog('⚡ [LIVE] start t=0');

    setState(() {
      _isLoading = true;
      _isLive = true;

      _isPaused = false;
      _isArchivePlaybackReady = false;
      _pausedFrameBytes = null;
      _stepPreviewFrameBytes = null;
      _stepPreviewTimestamp = null;
      _isStepPreviewLoading = false;
      _stepPreviewTransportStopped = false;
      _currentArchiveTimestamp = null;
      _currentArchiveChunk = null;
      _webrtcStreamId = null;
    });
    _playbackCursorNotifier.value = DateTime.now();

    // Прокручиваем таймлайн к текущему времени при переходе на онлайн
    final currentTimestamp = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    _scrollTimelineToTime(currentTimestamp);

    try {
      // Закрываем предыдущие плееры в фоне — не блокируем запуск нового
      final oldWhepClient = _whepClient;
      final oldHttpPlayer = _httpPlayer;
      final oldVpController = _vpController;
      _whepClient = null;
      _httpPlayer = null;
      _httpVideoController = null;
      _vpController = null;
      unawaited(oldWhepClient?.close());
      oldHttpPlayer?.dispose();
      unawaited(oldVpController?.dispose());
      appLog(
        '⚡ [LIVE] old players released t=+${DateTime.now().difference(t0).inMilliseconds}ms',
      );

      if (_effectivePlayerType(isLive: true) == VideoPlayerType.webrtc) {
        appLog('⚡ [LIVE] mode=WHEP, fetching url+audio+cookie in parallel...');
        final results = await Future.wait([
          widget.apiService.getWebRTCUrl(widget.recorder.camera.id),
          _configureWebRtcAudioForMedia().then((_) => ''),
          widget.apiService.getCookieHeader(),
        ]);
        final streamResult = results[0] as StreamUrlResult;
        final cookieHeader = results[2] as String;
        appLog(
          '⚡ [LIVE] url+audio+cookie done t=+${DateTime.now().difference(t0).inMilliseconds}ms url=${streamResult.url}',
        );

        final whepHeaders = <String, String>{
          'Authorization': 'Bearer ${streamResult.token}',
          if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
        };

        final trackCompleter = Completer<void>();
        var hasVideoTrack = false;

        void scheduleLiveReconnect(String reason) {
          if (!mounted || _isPaused || _isConnecting || _appInBackground) {
            return;
          }
          if (_effectivePlayerType(isLive: true) != VideoPlayerType.webrtc) {
            return;
          }
          if (_whepClient == null) return;

          _cancelLiveReconnectWatchdog();
          appLog('⚡ [LIVE] reconnect watchdog armed: $reason');
          _liveReconnectWatchdog = Timer(const Duration(milliseconds: 800), () {
            _liveReconnectWatchdog = null;
            if (!mounted ||
                _isPaused ||
                _isConnecting ||
                !_isLive ||
                _appInBackground) {
              return;
            }
            if (_whepClient == null) return;
            appLog('⚡ [LIVE] reconnect watchdog fired: $reason');
            _isConnecting = false;
            unawaited(_whepClient?.close());
            _whepClient = null;
            unawaited(
              _handleError(
                'WebRTC disconnected: $reason',
                retryDelay: const Duration(milliseconds: 500),
              ),
            );
          });
        }

        _whepClient = WhepClient(
          onTrack: (stream) {
            hasVideoTrack = true;
            _cancelLiveReconnectWatchdog();
            appLog(
              '⚡ [LIVE] onTrack t=+${DateTime.now().difference(t0).inMilliseconds}ms streamId=${stream.id}',
            );
            if (mounted) {
              setState(() {
                _videoRenderer.srcObject = stream;
                _webrtcStreamId = stream.id;
                _isLoading = false;
              });
            }
            if (!trackCompleter.isCompleted) {
              trackCompleter.complete();
            }
            // WebRTC может перекинуть маршрут в разговорный динамик после onTrack.
            unawaited(_ensureWebRtcSpeakerRoute());
          },
          onError: (error) {
            _cancelLiveReconnectWatchdog();
            appLog(
              '⚡ [LIVE] onError t=+${DateTime.now().difference(t0).inMilliseconds}ms error=$error',
            );
            if (!trackCompleter.isCompleted) {
              trackCompleter.completeError(error);
            }
            _isConnecting = false;
            _handleError(error, retryDelay: const Duration(milliseconds: 500));
          },
          onIceConnectionStateChanged: (state) {
            if (state == RTCIceConnectionState.RTCIceConnectionStateConnected) {
              _cancelLiveReconnectWatchdog();
              return;
            }
            if (state ==
                RTCIceConnectionState.RTCIceConnectionStateDisconnected) {
              scheduleLiveReconnect('ice=$state');
              return;
            }
            if (state == RTCIceConnectionState.RTCIceConnectionStateFailed) {
              scheduleLiveReconnect('ice=$state');
            }
          },
          onConnectionStateChanged: (state) {
            if (state ==
                RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
              _cancelLiveReconnectWatchdog();
              // WebRTC при установке соединения перехватывает аудиофокус и
              // уводит звук в разговорный динамик — принудительно возвращаем.
              unawaited(_ensureWebRtcSpeakerRoute());
              return;
            }
            if (state ==
                    RTCPeerConnectionState.RTCPeerConnectionStateDisconnected ||
                state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
              scheduleLiveReconnect('peer=$state');
            }
          },
        );

        appLog(
          '⚡ [LIVE] connect() start t=+${DateTime.now().difference(t0).inMilliseconds}ms',
        );
        await _whepClient!.connect(streamResult.url, headers: whepHeaders);
        appLog(
          '⚡ [LIVE] connect() done t=+${DateTime.now().difference(t0).inMilliseconds}ms',
        );

        // Чёрный экран дольше пары секунд выглядит как зависание, поэтому
        // фейлим быстрее и даём автоповтору перезапустить сессию.
        try {
          await trackCompleter.future.timeout(const Duration(seconds: 3));
          appLog(
            '⚡ [LIVE] track received t=+${DateTime.now().difference(t0).inMilliseconds}ms',
          );
        } on TimeoutException {
          appLog(
            '⚡ [LIVE] track timeout t=+${DateTime.now().difference(t0).inMilliseconds}ms, retrying...',
          );
          _cancelLiveReconnectWatchdog();
          _isConnecting = false;
          await _whepClient?.close();
          _whepClient = null;
          throw Exception(
            'Track timeout - no video received within 3 seconds (hasVideoTrack=$hasVideoTrack)',
          );
        }

        unawaited(_ensureWebRtcSpeakerRoute());
      } else {
        // HTTP плеер (MP4)
        final url = widget.apiService.getHttpLiveUrl(widget.recorder.camera.id);
        final cookieHeader = await widget.apiService.getCookieHeader();
        appLog('⚡ [LIVE] mode=MP4 engine=${_httpEngine.name} url=$url');

        if (!kIsWeb && _httpEngine == HttpPlayerEngine.videoPlayer) {
          // --- video_player движок ---
          final controller = vp.VideoPlayerController.networkUrl(
            Uri.parse(url),
            httpHeaders: {'Cookie': cookieHeader},
          );
          await controller.initialize();
          if (!mounted) return;
          controller.addListener(() {
            if (!mounted) return;
            // EOF — перезапускаем для растущего потока
            final pos = controller.value.position;
            final dur = controller.value.duration;
            if (!controller.value.isPlaying &&
                dur.inSeconds > 0 &&
                pos >= dur &&
                !_isPaused) {
              appLog('🎵 [LIVE] vp EOF — restarting');
              controller.seekTo(Duration.zero);
              controller.play();
            }
          });
          setState(() {
            _vpController = controller;
            _isLoading = false;
          });
          await controller.play();
        } else {
          // --- Media Kit движок ---
          late final Player newPlayer;
          newPlayer = Player(
            configuration: PlayerConfiguration(
              bufferSize: 32 * 1024 * 1024,
              protocolWhitelist: const ['http', 'https', 'tcp', 'tls'],
              ready: !kIsWeb
                  ? () async {
                      final native = newPlayer.platform as dynamic;
                      await native.setProperty('demuxer-lavf-o', 'live=1');
                      await native.setProperty('demuxer-max-bytes', '32MiB');
                      await native.setProperty(
                        'demuxer-max-back-bytes',
                        '4MiB',
                      );
                      await native.setProperty('cache', 'yes');
                      await native.setProperty('cache-pause', 'no');
                      await native.setProperty('force-seekable', 'yes');
                    }
                  : null,
            ),
          );
          final newController = VideoController(
            newPlayer,
            configuration: const VideoControllerConfiguration(
              enableHardwareAcceleration: true,
            ),
          );
          if (mounted) {
            setState(() {
              _httpPlayer = newPlayer;
              _httpVideoController = newController;
            });
          } else {
            _httpPlayer = newPlayer;
            _httpVideoController = newController;
          }

          final playingCompleter = Completer<void>();
          _httpPlayer!.stream.playing.listen((playing) {
            final pos = _httpPlayer?.state.position;
            final dur = _httpPlayer?.state.duration;
            appLog(
              '🎵 [LIVE] playing=$playing pos=${pos?.inSeconds}s dur=${dur?.inSeconds}s',
            );
            if (playing && !playingCompleter.isCompleted) {
              playingCompleter.complete();
            }
            if (!kIsWeb &&
                !playing &&
                playingCompleter.isCompleted &&
                !_isPaused) {
              appLog('🎵 [LIVE] native EOF — restarting stream');
              _httpPlayer?.open(
                Media(url, httpHeaders: {'Cookie': cookieHeader}),
              );
            }
          });
          _httpPlayer!.stream.buffering.listen(
            (b) => appLog('🎵 [LIVE] buffering=$b'),
          );
          _httpPlayer!.stream.error.listen((e) {
            appLog('🎵 [LIVE] error=$e');
            if (!playingCompleter.isCompleted) {
              playingCompleter.completeError(e);
            }
          });
          _httpPlayer!.stream.log.listen((log) {
            if (log.level == 'warn' ||
                log.level == 'error' ||
                log.level == 'fatal') {
              appLog('🎵 [LIVE] mpv [${log.level}] ${log.text}');
            }
          });

          await _httpPlayer!.open(
            Media(url, httpHeaders: {'Cookie': cookieHeader}),
          );
          await _httpPlayer!.play();

          try {
            await playingCompleter.future.timeout(const Duration(seconds: 10));
            appLog('🎵 Player started playing successfully');
          } on TimeoutException {
            appLog('🎵 Player playing timeout, retrying...');
            _httpPlayer?.dispose();
            _httpPlayer = null;
            _httpVideoController = null;
            throw Exception('Playback timeout - video did not start');
          }

          if (mounted) setState(() => _isLoading = false);
        }
      }
    } catch (e) {
      final error = e.toString();
      final fastRetry =
          error.contains('Track timeout') ||
          error.contains('WebRTC disconnected');
      _handleError(
        error,
        retryDelay: fastRetry
            ? const Duration(milliseconds: 500)
            : const Duration(seconds: 2),
      );
    } finally {
      _isConnecting = false;
    }
  }

  Future<bool> _playArchive(int timestamp, {bool isAutoRetry = false}) async {
    if (_isMosaicMode) {
      if (!isAutoRetry) {
        _cancelReconnectTimer();
        _archiveAutoRetryCount = 0;
      }
      _stepPreviewDebounceTimer?.cancel();
      _stepPreviewRequestId++;
      _currentArchiveTimestamp = timestamp;
      _archiveChunkTransitionInProgress = false;
      _archiveHttpFallbackInProgress = false;
      _playbackCursorNotifier.value = DateTime.fromMillisecondsSinceEpoch(
        timestamp * 1000,
      );
      setState(() {
        _isLoading = false;
        _isLive = false;
        _isPaused = false;
        _isArchivePlaybackReady = true;
        _pausedFrameBytes = null;
        _stepPreviewFrameBytes = null;
        _stepPreviewTimestamp = null;
        _isStepPreviewLoading = false;
        _stepPreviewTransportStopped = false;
      });
      await _syncMosaicPlayback();
      return true;
    }
    if (!isAutoRetry) {
      _cancelReconnectTimer();
      _archiveAutoRetryCount = 0;
    }
    _stepPreviewDebounceTimer?.cancel();
    _stepPreviewRequestId++;
    if (_isConnecting) {
      appLog('⚡ [ARCHIVE] skip — already connecting');
      return false;
    }
    _isConnecting = true;
    final sessionId = ++_archiveSessionId;
    final t0 = DateTime.now();
    final dt = DateTime.fromMillisecondsSinceEpoch(timestamp * 1000);
    appLog('⚡ [ARCHIVE] start ts=$timestamp ($dt) t=0');

    // Сохраняем timestamp сразу для переподключения при ошибке
    _currentArchiveTimestamp = timestamp;
    _archiveChunkTransitionInProgress = false;
    _archiveHttpFallbackInProgress = false;
    _playbackCursorNotifier.value = DateTime.fromMillisecondsSinceEpoch(
      timestamp * 1000,
    );

    setState(() {
      _isLoading = true;
      _isLive = false;

      _isPaused = false;
      _isArchivePlaybackReady = false;
      _pausedFrameBytes = null;
      _stepPreviewFrameBytes = null;
      _stepPreviewTimestamp = null;
      _isStepPreviewLoading = false;
      _stepPreviewTransportStopped = false;
      _webrtcStreamId = null;
    });

    try {
      // Закрываем предыдущие плееры в фоне — не блокируем запуск нового
      final oldWhepClient = _whepClient;
      final oldHttpPlayer = _httpPlayer;
      final oldVpController = _vpController;
      _whepClient = null;
      _httpPlayer = null;
      _httpVideoController = null;
      _vpController = null;
      unawaited(oldWhepClient?.close());
      oldHttpPlayer?.dispose();
      unawaited(oldVpController?.dispose());
      appLog(
        '⚡ [ARCHIVE] old players released t=+${DateTime.now().difference(t0).inMilliseconds}ms',
      );

      // Архив всегда должен идти через MP4.
      // WHEP оставляем только для live-потока.
      if (_shouldUseArchiveWhep()) {
        appLog(
          '⚡ [ARCHIVE] mode=WHEP, fetching url+audio+cookie in parallel...',
        );
        // WebRTC плеер — параллельно: запрашиваем URL, настраиваем аудио, читаем куки
        final results = await Future.wait([
          widget.apiService.getArchiveUrl(
            widget.recorder.camera.id,
            timestamp,
            readrate: _playbackSpeed,
          ),
          _configureWebRtcAudioForMedia().then((_) => ''),
          widget.apiService.getCookieHeader(),
        ]);
        final archiveUrl = results[0];
        final cookieHeader = results[2];
        appLog(
          '⚡ [ARCHIVE] url+audio+cookie done t=+${DateTime.now().difference(t0).inMilliseconds}ms url=$archiveUrl',
        );

        final whepHeaders = <String, String>{};
        if (cookieHeader.isNotEmpty) {
          whepHeaders['Cookie'] = cookieHeader;
        }

        final trackCompleter = Completer<void>();

        _whepClient = WhepClient(
          onTrack: (stream) {
            appLog(
              '⚡ [ARCHIVE] onTrack t=+${DateTime.now().difference(t0).inMilliseconds}ms',
            );
            if (mounted) {
              setState(() {
                _videoRenderer.srcObject = stream;
                _webrtcStreamId = stream.id;
                _isLoading = false;
              });
            }
            if (!trackCompleter.isCompleted) {
              trackCompleter.complete();
            }
            _markArchiveReadyWithDelay(sessionId);
            unawaited(_ensureWebRtcSpeakerRoute());
          },
          onError: (error) {
            appLog(
              '⚡ [ARCHIVE] onError t=+${DateTime.now().difference(t0).inMilliseconds}ms error=$error',
            );
            if (!trackCompleter.isCompleted) {
              trackCompleter.completeError(error);
            }
            _isConnecting = false;
            _handleError(error);
          },
        );

        appLog(
          '⚡ [ARCHIVE] connect() start t=+${DateTime.now().difference(t0).inMilliseconds}ms',
        );
        await _whepClient!.connect(archiveUrl, headers: whepHeaders);
        appLog(
          '⚡ [ARCHIVE] connect() done t=+${DateTime.now().difference(t0).inMilliseconds}ms',
        );

        // Ждём track с таймаутом 10 секунд
        try {
          await trackCompleter.future.timeout(const Duration(seconds: 10));
          appLog(
            '⚡ [ARCHIVE] track received t=+${DateTime.now().difference(t0).inMilliseconds}ms',
          );
        } on TimeoutException {
          appLog(
            '⚡ [ARCHIVE] track timeout t=+${DateTime.now().difference(t0).inMilliseconds}ms, retrying...',
          );
          _isConnecting = false;
          await _whepClient?.close();
          _whepClient = null;
          throw Exception('Track timeout - no video received');
        }

        unawaited(_ensureWebRtcSpeakerRoute());
      } else {
        final archiveResult = await widget.apiService.getHttpArchiveUrl(
          widget.recorder.camera.id,
          timestamp,
          speed: _playbackSpeed.toDouble(),
        );
        _currentArchiveChunk = archiveResult;
        var playbackUrl = archiveResult.url;
        final cookieHeader = await widget.apiService.getCookieHeader();
        final authHeaders = <String, String>{
          'Authorization': 'Bearer ${archiveResult.token}',
          if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
        };
        if (kIsWeb) {
          playbackUrl = widget.apiService.buildAuthorizedMediaUrl(
            playbackUrl,
            archiveResult.token,
          );
          appLog(
            '⚡ [ARCHIVE] web authorized media url prepared base=${archiveResult.url} hasTokenQuery=yes',
          );
        }
        final archiveHttpEngine = _effectiveArchiveHttpEngine;
        appLog(
          '⚡ [ARCHIVE] mode=MP4 engine=${archiveHttpEngine.name} url=$playbackUrl chunkEnd=${archiveResult.chunkEnd.toIso8601String()} nextStart=${archiveResult.nextStart?.toIso8601String()} t=+${DateTime.now().difference(t0).inMilliseconds}ms',
        );

        if (!kIsWeb && archiveHttpEngine == HttpPlayerEngine.videoPlayer) {
          // --- video_player движок ---
          final controller = vp.VideoPlayerController.networkUrl(
            Uri.parse(playbackUrl),
            httpHeaders: authHeaders,
          );
          await controller.initialize();
          if (!mounted || _archiveSessionId != sessionId) {
            controller.dispose();
            return false;
          }
          controller.addListener(() {
            if (!mounted || _archiveSessionId != sessionId) return;
            final pos = controller.value.position;
            final dur = controller.value.duration;
            if (!controller.value.isPlaying &&
                dur.inSeconds > 0 &&
                pos >= dur &&
                !_isPaused &&
                !_isLive) {
              appLog('⚡ [ARCHIVE] vp EOF — restarting');
              controller.seekTo(Duration.zero);
              controller.play();
            }
          });
          appLog(
            '⚡ [ARCHIVE] vp initialized t=+${DateTime.now().difference(t0).inMilliseconds}ms',
          );
          setState(() {
            _vpController = controller;
            _isLoading = false;
          });
          await controller.play();
          _markArchiveReadyWithDelay(sessionId);
          return true;
        }

        // Completer — сигнализирует когда mpv готов (ready callback)
        final mpvReadyCompleter = Completer<void>();

        // Для архива на Android сохраняем live-edge startup-опции mpv:
        // они были нужны для работы с растущим MP4 на части устройств.
        // На desktop эти же опции ломают range-MP4, поэтому там используем
        // обычный режим без них.
        late final Player newPlayer;
        newPlayer = Player(
          configuration: PlayerConfiguration(
            bufferSize: 32 * 1024 * 1024,
            protocolWhitelist: const ['http', 'https', 'tcp', 'tls'],
            ready: !kIsWeb
                ? () async {
                    if (_isMobileDevice) {
                      final native = newPlayer.platform as dynamic;
                      // live=1 + seekable=0: запрещаем lavf делать byte-seek (moov lookup)
                      await native.setProperty(
                        'demuxer-lavf-o',
                        'live=1,seekable=0',
                      );
                      await native.setProperty('stream-lavf-o', 'seekable=0');
                      await native.setProperty('demuxer-max-bytes', '32MiB');
                      await native.setProperty(
                        'demuxer-max-back-bytes',
                        '4MiB',
                      );
                      // Отключаем файловый кэш — на iOS sandbox не позволяет его создать
                      await native.setProperty('cache', 'yes');
                      await native.setProperty('cache-on-disk', 'no');
                      await native.setProperty('cache-pause', 'no');
                    }
                    if (!mpvReadyCompleter.isCompleted) {
                      mpvReadyCompleter.complete();
                    }
                  }
                : () => mpvReadyCompleter.complete(),
          ),
        );
        final newController = VideoController(
          newPlayer,
          configuration: const VideoControllerConfiguration(
            enableHardwareAcceleration: true,
          ),
        );

        // Присваиваем через setState чтобы Flutter перестроил виджет сразу
        if (mounted) {
          setState(() {
            _httpPlayer = newPlayer;
            _httpVideoController = newController;
          });
        } else {
          _httpPlayer = newPlayer;
          _httpVideoController = newController;
        }

        // Completer для ожидания начала воспроизведения
        final playingCompleter = Completer<void>();
        var archiveSawBuffering = false;

        _httpPlayer!.stream.playing.listen((playing) {
          final pos = _httpPlayer?.state.position;
          final dur = _httpPlayer?.state.duration;
          appLog(
            '⚡ [ARCHIVE] playing=$playing pos=${pos?.inSeconds}s dur=${dur?.inSeconds}s t=+${DateTime.now().difference(t0).inMilliseconds}ms',
          );
          if (!mounted) return;
          if (playing && !playingCompleter.isCompleted) {
            playingCompleter.complete();
          }
          if (_isMobileDevice &&
              !kIsWeb &&
              !playing &&
              playingCompleter.isCompleted &&
              !_isLive &&
              !_isPaused &&
              _archiveSessionId == sessionId) {
            appLog('⚡ [ARCHIVE] native EOF — restarting stream');
            _httpPlayer?.open(
              Media(playbackUrl, httpHeaders: kIsWeb ? null : authHeaders),
            );
          }
        });
        _httpPlayer!.stream.buffering.listen((b) {
          appLog(
            '⚡ [ARCHIVE] buffering=$b t=+${DateTime.now().difference(t0).inMilliseconds}ms',
          );
          if (b) {
            archiveSawBuffering = true;
            return;
          }
          if (archiveSawBuffering &&
              playingCompleter.isCompleted &&
              !_isLive &&
              !_isPaused) {
            _markArchiveReady(sessionId);
          }
        });
        _httpPlayer!.stream.error.listen((e) {
          appLog(
            '⚡ [ARCHIVE] error=$e t=+${DateTime.now().difference(t0).inMilliseconds}ms',
          );
          if (_shouldFallbackFromMpvError(e.toString())) {
            unawaited(
              _fallbackArchiveHttpEngine(
                timestamp: timestamp,
                sessionId: sessionId,
                reason: e.toString(),
              ),
            );
          }
          if (!playingCompleter.isCompleted) {
            playingCompleter.completeError(e);
          }
        });
        // mpv системные логи — помогают понять причину остановки (EOF, ошибка сети и т.д.)
        _httpPlayer!.stream.log.listen((log) {
          if (log.level == 'warn' ||
              log.level == 'error' ||
              log.level == 'fatal') {
            appLog('⚡ [ARCHIVE] mpv [${log.level}] ${log.text}');
            if (_shouldFallbackFromMpvLog(log.text)) {
              unawaited(
                _fallbackArchiveHttpEngine(
                  timestamp: timestamp,
                  sessionId: sessionId,
                  reason: log.text,
                ),
              );
            } else if (playingCompleter.isCompleted &&
                _shouldRecoverArchiveFromMpvLog(log.text)) {
              unawaited(
                _recoverArchivePlayback(sessionId: sessionId, reason: log.text),
              );
            }
          }
        });

        // Ждём инициализации mpv и применения свойств перед open()
        await mpvReadyCompleter.future.timeout(const Duration(seconds: 5));
        appLog(
          '⚡ [ARCHIVE] opening media t=+${DateTime.now().difference(t0).inMilliseconds}ms',
        );

        // Открываем поток с Bearer-токеном для авторизации
        await _httpPlayer!.open(
          Media(playbackUrl, httpHeaders: kIsWeb ? null : authHeaders),
        );
        appLog(
          '⚡ [ARCHIVE] open() done t=+${DateTime.now().difference(t0).inMilliseconds}ms',
        );
        await _httpPlayer!.play();
        appLog(
          '⚡ [ARCHIVE] play() done t=+${DateTime.now().difference(t0).inMilliseconds}ms',
        );

        // Ждём реального начала воспроизведения с таймаутом 10 секунд
        try {
          await playingCompleter.future.timeout(const Duration(seconds: 10));
          appLog(
            '⚡ [ARCHIVE] playback started t=+${DateTime.now().difference(t0).inMilliseconds}ms',
          );
        } on TimeoutException {
          appLog(
            '⚡ [ARCHIVE] playback timeout t=+${DateTime.now().difference(t0).inMilliseconds}ms, retrying...',
          );
          _httpPlayer?.dispose();
          _httpPlayer = null;
          _httpVideoController = null;
          throw Exception('Playback timeout - video did not start');
        }

        if (mounted) {
          setState(() {
            _isLoading = false;
          });
        }
      }
    } catch (e) {
      _isArchivePlaybackReady = false;
      _handleError(e.toString());
      return false; // Возвращаем false при ошибке
    } finally {
      _isConnecting = false;
    }
    return true; // Возвращаем true при успешном запуске
  }

  void _changeSpeed(int newSpeed) {
    setState(() {
      _playbackSpeed = newSpeed;
    });

    if (!_isLive && _currentArchiveTimestamp != null) {
      _playArchive(_currentArchiveTimestamp!);
    }
  }

  // Получить отсортированный список timestamp'ов событий движения
  List<int> _getAllEventTimestamps() {
    final timestamps = <int>[];

    // Добавляем только события движения (motionEvents)
    for (final event in _motionEvents) {
      timestamps.add(event.start);
    }

    // Сортируем
    timestamps.sort();
    return timestamps;
  }

  // Проверяем, поддерживает ли текущий плеер перемотку (seek)
  // Оба режима (WebRTC и HTTP) поддерживают перемотку
  bool get _supportsSeek {
    return true;
  }

  // Проверяем, можно ли перейти к предыдущему событию
  bool get _canGoPreviousEvent {
    if (!_supportsSeek) return false;
    final timestamps = _getAllEventTimestamps();
    if (timestamps.isEmpty) return false;

    // Определяем текущее время
    final currentTime = _isLive
        ? DateTime.now().millisecondsSinceEpoch ~/ 1000
        : _currentArchiveTimestamp;

    if (currentTime == null) return false;

    // Ищем события, которые начинаются раньше текущего времени
    return timestamps.any((t) => t < currentTime);
  }

  // Проверяем, можно ли перейти к следующему событию
  bool get _canGoNextEvent {
    if (!_supportsSeek) return false;
    // В режиме онлайн нельзя перейти к следующему событию
    if (_isLive) return false;

    if (_currentArchiveTimestamp == null) return false;

    final timestamps = _getAllEventTimestamps();
    if (timestamps.isEmpty) return false;

    // Ищем события, которые начинаются позже текущего времени
    return timestamps.any((t) => t > _currentArchiveTimestamp!);
  }

  // Перейти к предыдущему событию движения
  void _goToPreviousEvent() {
    appLog('🔙 _goToPreviousEvent called');
    appLog('   Is live: $_isLive');
    appLog('   Current timestamp: $_currentArchiveTimestamp');
    appLog('   Can go previous: $_canGoPreviousEvent');

    if (!_canGoPreviousEvent) {
      appLog('   ❌ Cannot go to previous event');
      return;
    }

    final timestamps = _getAllEventTimestamps();
    appLog('   Motion events: ${timestamps.length}');

    // Определяем текущее время
    final currentTime = _isLive
        ? DateTime.now().millisecondsSinceEpoch ~/ 1000
        : _currentArchiveTimestamp!;

    // Находим текущее событие движения (если мы внутри него)
    int? currentEventStart;
    for (final event in _motionEvents) {
      if (event.start <= currentTime && event.end >= currentTime) {
        currentEventStart = event.start;
        break;
      }
    }

    // Если мы внутри события, ищем события раньше начала текущего
    // Иначе ищем события раньше текущего времени
    final searchTime = currentEventStart ?? currentTime;
    appLog(
      '   Search time: $searchTime (current event start: $currentEventStart)',
    );

    // Ищем ближайшее событие, которое начинается раньше searchTime
    final previousTimestamps = timestamps.where((t) => t < searchTime).toList();

    if (previousTimestamps.isNotEmpty) {
      final previousTimestamp = previousTimestamps.last;
      appLog('   ✅ Going to previous motion event at: $previousTimestamp');
      _playArchive(previousTimestamp);
      // Прокручиваем таймлайн к событию
      _scrollTimelineToTime(previousTimestamp);
    } else {
      appLog('   ❌ No previous motion events found');
    }
  }

  // Перейти к следующему событию движения
  void _goToNextEvent() {
    appLog('🔜 _goToNextEvent called');
    appLog('   Current timestamp: $_currentArchiveTimestamp');
    appLog('   Can go next: $_canGoNextEvent');

    if (!_canGoNextEvent) {
      appLog('   ❌ Cannot go to next event');
      return;
    }

    final timestamps = _getAllEventTimestamps();
    appLog('   Motion events: ${timestamps.length}');

    final currentTime = _currentArchiveTimestamp!;

    // Находим текущее событие движения (если мы внутри него)
    int? currentEventEnd;
    for (final event in _motionEvents) {
      if (event.start <= currentTime && event.end >= currentTime) {
        currentEventEnd = event.end;
        break;
      }
    }

    // Если мы внутри события, ищем события после конца текущего
    // Иначе ищем события после текущего времени
    final searchTime = currentEventEnd ?? currentTime;
    appLog('   Search time: $searchTime (current event end: $currentEventEnd)');

    // Ищем ближайшее событие, которое начинается после searchTime
    final nextTimestamp = timestamps.firstWhere(
      (t) => t > searchTime,
      orElse: () => currentTime,
    );

    if (nextTimestamp != currentTime) {
      appLog('   ✅ Going to next motion event at: $nextTimestamp');
      _playArchive(nextTimestamp);
      // Прокручиваем таймлайн к событию
      _scrollTimelineToTime(nextTimestamp);
    } else {
      appLog('   ❌ No next motion events found');
    }
  }

  // Прокрутить таймлайн к определённому времени
  void _scrollTimelineToTime(int timestamp) {
    final timelineState = _timelineKey.currentState;
    if (timelineState != null) {
      final controller = (timelineState as dynamic).controller;
      final targetTime = DateTime.fromMillisecondsSinceEpoch(timestamp * 1000);
      controller.animateToTime(
        targetTime,
        duration: const Duration(milliseconds: 500),
      );
      appLog('🎯 Scrolling timeline to: $targetTime');
    }
  }

  // Управление таймлайном (влево, вправо, зум) теперь в header самого таймлайна

  void _toggleMute() {
    setState(() {
      _isMuted = !_isMuted;

      if (_isMosaicMode) {
        _syncMosaicAudioFocus();
        return;
      }

      if (_whepClient != null) {
        // Для WebRTC - управляем enabled свойством аудио треков
        final stream = _videoRenderer.srcObject;
        if (stream != null) {
          final audioTracks = stream.getAudioTracks();
          for (var track in audioTracks) {
            track.enabled = !_isMuted;
          }
        }
      } else if (_vpController != null) {
        _vpController!.setVolume(_isMuted ? 0.0 : 1.0);
      } else {
        // Для HTTP (media_kit) - управляем громкостью плеера
        _httpPlayer?.setVolume(_isMuted ? 0.0 : 100.0);
      }
    });
  }

  void _toggleFullScreen() {
    setState(() {
      _isFullScreen = !_isFullScreen;
      _showFullScreenControls = true;
    });
    if (_isFullScreen) {
      _scheduleHideFullScreenControls();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _fullScreenFocusNode.requestFocus();
        }
      });
    } else {
      _fullScreenControlsTimer?.cancel();
    }
  }

  void _scheduleHideFullScreenControls() {
    _fullScreenControlsTimer?.cancel();
    if (!_isFullScreen) return;
    _fullScreenControlsTimer = Timer(_fullScreenControlsHideDelay, () {
      if (!mounted || !_isFullScreen) return;
      setState(() {
        _showFullScreenControls = false;
      });
    });
  }

  void _revealFullScreenControls() {
    if (!_isFullScreen) return;
    final shouldUpdate = !_showFullScreenControls;
    if (shouldUpdate && mounted) {
      setState(() {
        _showFullScreenControls = true;
      });
    }
    _scheduleHideFullScreenControls();
  }

  KeyEventResult _handleCameraKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent || _isConnecting || _isTextInputFocused) {
      return KeyEventResult.ignored;
    }

    final isCtrlPressed = HardwareKeyboard.instance.isControlPressed;
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      unawaited(_stepArchivePreview(isCtrlPressed ? -5 : -1));
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      unawaited(_stepArchivePreview(isCtrlPressed ? 5 : 1));
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  bool get _isTextInputFocused {
    final focusedContext = FocusManager.instance.primaryFocus?.context;
    return focusedContext?.widget is EditableText;
  }

  KeyEventResult _handleFullScreenKeyEvent(KeyEvent event) {
    if (!_isFullScreen || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }

    _revealFullScreenControls();

    final stepResult = _handleCameraKeyEvent(event);
    if (stepResult == KeyEventResult.handled) return stepResult;

    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _toggleFullScreen();
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  Future<void> _capturePausedFrame() async {
    try {
      // Для HTTP используем нативный stop-frame самого плеера (без overlay),
      // т.к. screenshot на некоторых платформах дает черный кадр.
      if (_httpPlayer != null || _vpController != null) return;

      final boundary =
          _videoFrameKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary == null) return;
      final image = await boundary.toImage(pixelRatio: 1.5);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null || !mounted) return;
      setState(() {
        _pausedFrameBytes = byteData.buffer.asUint8List();
      });
    } catch (_) {
      // Ignore; pause must still work even if frame capture fails.
    }
  }

  Future<void> _togglePlayPause() async {
    final previewTimestamp = _stepPreviewTimestamp;
    if (previewTimestamp != null) {
      _stepPreviewDebounceTimer?.cancel();
      _stepPreviewRequestId++;
      setState(() {
        _isPaused = false;
        _stepPreviewTimestamp = null;
        _stepPreviewFrameBytes = null;
        _isStepPreviewLoading = false;
        _stepPreviewTransportStopped = false;
      });
      await _playArchive(previewTimestamp);
      return;
    }

    // Resume: всегда запрашиваем новый URL и перезапускаем текущий режим.
    if (_isPaused) {
      setState(() {
        _isPaused = false;
      });
      if (_isMosaicMode) {
        await _syncMosaicPlayback();
      } else if (_isLive) {
        await _startLiveVideo();
      } else if (_currentArchiveTimestamp != null) {
        await _playArchive(_currentArchiveTimestamp!);
      }
      return;
    }

    await _capturePausedFrame();

    // Pause: фиксируем последний кадр и останавливаем активный transport.
    setState(() {
      _isPaused = true;
    });

    if (_isMosaicMode) {
      _mosaicGeneration++;
      for (final session in _mosaicPreviewSessions.values) {
        session.requestId++;
        session.isStarting = false;
        session.isPlaying = false;
        session.renderer.srcObject = null;
        session.archiveChunk = null;
        session.archiveChunkTransitionInProgress = false;
        unawaited(session.client?.close());
        session.client = null;
        unawaited(session.httpPlayer?.pause());
      }
      return;
    }

    if (_whepClient != null) {
      // Для WHEP реальной паузы нет: останавливаем transport.
      await _whepClient?.close();
    } else if (_vpController != null) {
      await _vpController?.pause();
    } else {
      await _httpPlayer?.pause();
    }
  }

  Future<void> _stopPlaybackForStepPreview() async {
    if (_isMosaicMode) {
      _mosaicGeneration++;
      for (final session in _mosaicPreviewSessions.values) {
        session.requestId++;
        session.isStarting = false;
        session.isPlaying = false;
        session.renderer.srcObject = null;
        session.archiveChunk = null;
        session.archiveChunkTransitionInProgress = false;
        unawaited(session.client?.close());
        session.client = null;
        unawaited(session.httpPlayer?.pause());
      }
      return;
    }

    if (_whepClient != null) {
      await _whepClient?.close();
      _whepClient = null;
      _videoRenderer.srcObject = null;
      _webrtcStreamId = null;
    } else if (_vpController != null) {
      await _vpController?.pause();
    } else {
      await _httpPlayer?.pause();
    }
  }

  Future<void> _stepArchivePreview(int deltaSeconds) async {
    if (_isConnecting) return;

    final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final baseTimestamp =
        _stepPreviewTimestamp ??
        _currentArchiveTimestamp ??
        (_isLive ? nowTs : null);
    if (baseTimestamp == null) return;

    final targetTimestamp = math.max(0, baseTimestamp + deltaSeconds);
    appLog(
      '🖼️ [STEP_PREVIEW] camera=${_activeRecorder.camera.id} ts=$targetTimestamp delta=$deltaSeconds',
    );

    setState(() {
      _isLive = false;
      _isPaused = true;
      _isArchivePlaybackReady = false;
      _isStepPreviewLoading = true;
      _stepPreviewTimestamp = targetTimestamp;
      _currentArchiveTimestamp = targetTimestamp;
    });
    _playbackCursorNotifier.value = DateTime.fromMillisecondsSinceEpoch(
      targetTimestamp * 1000,
    );
    _scrollTimelineToTime(targetTimestamp);

    if (!_stepPreviewTransportStopped) {
      _stepPreviewTransportStopped = true;
      unawaited(_stopPlaybackForStepPreview());
    }

    _stepPreviewDebounceTimer?.cancel();
    final requestId = ++_stepPreviewRequestId;
    _stepPreviewDebounceTimer = Timer(_stepPreviewDebounceDuration, () {
      unawaited(_loadStepPreviewFrame(targetTimestamp, requestId));
    });
  }

  Future<void> _loadStepPreviewFrame(int targetTimestamp, int requestId) async {
    try {
      final bytes = await widget.apiService.fetchCameraScreenshotBytes(
        _activeRecorder.camera.id,
        timestamp: targetTimestamp,
      );
      if (!mounted ||
          _stepPreviewRequestId != requestId ||
          _stepPreviewTimestamp != targetTimestamp) {
        return;
      }
      setState(() {
        _stepPreviewFrameBytes = Uint8List.fromList(bytes);
        _pausedFrameBytes = null;
        _isStepPreviewLoading = false;
      });
    } catch (e) {
      appLog('Step preview screenshot error: $e');
      if (!mounted ||
          _stepPreviewRequestId != requestId ||
          _stepPreviewTimestamp != targetTimestamp) {
        return;
      }
      setState(() {
        _isStepPreviewLoading = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Не удалось загрузить кадр: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> _enterPipMode() async {
    final success = await PipService.enterPipMode();
    if (!success && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(PipService.getUnavailableMessage()),
          duration: const Duration(seconds: 3),
          backgroundColor: const Color(0xFF1976d2),
        ),
      );
    }
  }

  // Временно скрыто по правкам: диалог вызова аналитики.
  // Future<void> _showAnalyticsDialog() async {
  //   final cursorPosition = _isLive
  //       ? DateTime.now()
  //       : DateTime.fromMillisecondsSinceEpoch(_currentArchiveTimestamp! * 1000);
  //
  //   await showDialog(
  //     context: context,
  //     builder: (context) => ActionPeriodDialog(
  //       apiService: widget.apiService,
  //       cameraId: _activeRecorder.camera.id,
  //       cameraName: _activeRecorder.camera.name,
  //       currentCursorPosition: cursorPosition,
  //       actionType: DialogActionType.analytics,
  //     ),
  //   );
  // }

  Future<void> _openEventsList() async {
    // На десктопе — toggle боковой панели
    final isDesktop = !ResponsiveHelper.isVerticalLayout(context);
    if (isDesktop) {
      setState(() {
        _showEventsPanel = !_showEventsPanel;
      });
      return;
    }

    // На мобильном — открываем экран с табами (События + Детекции)
    final timestamp = await context.push<int>(
      '/camera/${widget.recorder.camera.id}/events',
      extra: CameraRouteArgs(
        recorder: widget.recorder,
        allRecorders: _allRecorders,
        initialDetections: _detections.isNotEmpty ? _detections : null,
        selectedCameraIds: _selectedCameraIds,
      ),
    );

    // Если вернулась временная метка события, воспроизводим архив с этого момента
    if (timestamp != null && mounted) {
      await _playArchive(timestamp);
      // Прокручиваем таймлайн к событию
      _scrollTimelineToTime(timestamp);
    }
  }

  void _addCameraToSelection(int cameraId) {
    if (_selectedCameraIds.contains(cameraId)) return;
    if (_selectedCameraIds.length >= _maxSelectedCameras) {
      _showSelectionLimitMessage();
      return;
    }
    setState(() {
      _selectedCameraIds = [..._selectedCameraIds, cameraId];
    });
    _loadTimeline();
    _loadEventsPanelData();
    if (_isMosaicMode) {
      unawaited(_syncMosaicPlayback());
    }
  }

  void _removeCameraFromSelection(int cameraId) {
    if (!_selectedCameraIds.contains(cameraId) ||
        _selectedCameraIds.length <= 1) {
      return;
    }

    final updatedSelection = _selectedCameraIds
        .where((id) => id != cameraId)
        .toList(growable: false);

    if (cameraId == _focusedCameraId) {
      if (_isMosaicMode) {
        final fallbackFocus = updatedSelection.firstOrNull;
        if (fallbackFocus != null) {
          setState(() {
            _focusedCameraId = fallbackFocus;
            _selectedCameraIds = updatedSelection;
          });
          final cachedEntry = _getTimelineCacheEntry(fallbackFocus);
          if (cachedEntry != null) {
            _applyCachedTimelineData(cachedEntry);
          }
          _applyPanelDataFromCache(updatedSelection);
          unawaited(_syncMosaicPlayback());
          return;
        }
      }
    }

    if (cameraId == widget.recorder.camera.id) {
      final nextRecorder = _findRecorderById(updatedSelection.first);
      if (nextRecorder != null) {
        unawaited(
          _openCameraContext(nextRecorder, selectedCameraIds: updatedSelection),
        );
      }
      return;
    }

    setState(() {
      _selectedCameraIds = updatedSelection;
    });
    _loadEventsPanelData();
    if (_isMosaicMode) {
      unawaited(_syncMosaicPlayback());
    }
  }

  void _toggleCameraSelectionFromSearch(int cameraId) {
    if (_selectedCameraIds.contains(cameraId)) {
      _removeCameraFromSelection(cameraId);
      return;
    }
    _addCameraToSelection(cameraId);
  }

  Future<void> _toggleMosaicMode() async {
    setState(() {
      _isMosaicMode = !_isMosaicMode;
    });
    await _openCameraContext(
      _activeRecorder,
      selectedCameraIds: _selectedCameraIds,
    );
  }

  List<CameraSearchEntry> _buildMultiCameraSearchEntries() {
    return _allRecorders
        .map(
          (recorder) => CameraSearchEntry(
            id: recorder.camera.id.toString(),
            title: recorder.camera.name,
            subtitle: recorder.camera.ip.isNotEmpty
                ? 'ID ${recorder.camera.id} • ${recorder.camera.ip}'
                : 'ID ${recorder.camera.id}',
            groupIds: recorder.camera.groupIds
                .map((groupId) => groupId.toString())
                .toList(growable: false),
            keywords: [
              recorder.camera.id.toString(),
              recorder.camera.name,
              recorder.camera.ip,
              recorder.status?.status ?? '',
              recorder.statusOnvif?.status ?? '',
            ],
          ),
        )
        .toList(growable: false);
  }

  Future<void> _openMultiCameraSearchDialog() async {
    await CameraSearchLauncher.show(
      context,
      entries: _buildMultiCameraSearchEntries(),
      groups: context.read<CameraGroupsNotifier>().groups,
      selectedIds: _selectedCameraIds
          .map((cameraId) => cameraId.toString())
          .toSet(),
      multiSelect: true,
      maxSelectedCount: _maxSelectedCameras,
      onToggleSelected: (entry) {
        final cameraId = int.tryParse(entry.id);
        if (cameraId == null) return;
        _toggleCameraSelectionFromSearch(cameraId);
      },
      onOpenEntry: (entry) {
        final newRecorder = _allRecorders
            .where((recorder) => recorder.camera.id.toString() == entry.id)
            .firstOrNull;
        if (newRecorder == null) return;
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => unawaited(
            _openCameraContext(
              newRecorder,
              selectedCameraIds: _selectedCameraIds,
            ),
          ),
        );
      },
    );
  }

  Future<void> _openPanelEventContext({
    required int cameraId,
    required int timestamp,
  }) async {
    if (cameraId == _focusedCameraId) {
      _scrollTimelineToTime(timestamp);
      await _playArchive(timestamp);
      return;
    }
    if (_isMosaicMode) {
      await _focusCameraInMosaic(cameraId);
      _scrollTimelineToTime(timestamp);
      await _playArchive(timestamp);
      return;
    }

    final recorder = _findRecorderById(cameraId);
    if (recorder == null) return;
    await _openCameraContext(
      recorder,
      timestamp: timestamp,
      selectedCameraIds: _selectedCameraIds,
    );
  }

  Widget _buildControlButton({
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
    bool isActive = false,
    Color? activeColor,
    int? badgeCount,
  }) {
    final isEnabled = onPressed != null;
    final color = isActive && activeColor != null
        ? activeColor
        : (isEnabled ? Colors.white70 : Colors.white30);
    final bgColor = isActive
        ? (activeColor ?? Colors.blue).withOpacity(0.2)
        : (isEnabled ? const Color(0xFF222222) : const Color(0xFF1a1a1a));

    return Material(
      color: bgColor,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: isEnabled ? onPressed : null,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(icon, color: color, size: 20),
                  if (badgeCount != null && badgeCount > 0)
                    Positioned(
                      right: -8,
                      top: -4,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: Colors.red,
                          shape: BoxShape.circle,
                        ),
                        constraints: const BoxConstraints(
                          minWidth: 16,
                          minHeight: 16,
                        ),
                        child: Text(
                          badgeCount > 99 ? '99+' : badgeCount.toString(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSpeedControl() {
    return PopupMenuButton<int>(
      onSelected: _changeSpeed,
      offset: const Offset(0, -200),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      color: const Color(0xFF222222),
      child: Material(
        color: const Color(0xFF222222),
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.speed, color: Colors.white70, size: 20),
              const SizedBox(width: 8),
              Text(
                '${_playbackSpeed}x',
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(width: 4),
              const Icon(
                Icons.arrow_drop_down,
                color: Colors.white70,
                size: 20,
              ),
            ],
          ),
        ),
      ),
      itemBuilder: (context) => [
        PopupMenuItem(
          value: 1,
          child: Row(
            children: [
              Text(
                '1x',
                style: TextStyle(
                  color: _playbackSpeed == 1 ? Colors.blue : Colors.white,
                  fontWeight: _playbackSpeed == 1
                      ? FontWeight.bold
                      : FontWeight.normal,
                ),
              ),
              const Spacer(),
              if (_playbackSpeed == 1)
                const Icon(Icons.check, color: Colors.blue, size: 20),
            ],
          ),
        ),
        PopupMenuItem(
          value: 2,
          child: Row(
            children: [
              Text(
                '2x',
                style: TextStyle(
                  color: _playbackSpeed == 2 ? Colors.blue : Colors.white,
                  fontWeight: _playbackSpeed == 2
                      ? FontWeight.bold
                      : FontWeight.normal,
                ),
              ),
              const Spacer(),
              if (_playbackSpeed == 2)
                const Icon(Icons.check, color: Colors.blue, size: 20),
            ],
          ),
        ),
        PopupMenuItem(
          value: 4,
          child: Row(
            children: [
              Text(
                '4x',
                style: TextStyle(
                  color: _playbackSpeed == 4 ? Colors.blue : Colors.white,
                  fontWeight: _playbackSpeed == 4
                      ? FontWeight.bold
                      : FontWeight.normal,
                ),
              ),
              const Spacer(),
              if (_playbackSpeed == 4)
                const Icon(Icons.check, color: Colors.blue, size: 20),
            ],
          ),
        ),
        PopupMenuItem(
          value: 8,
          child: Row(
            children: [
              Text(
                '8x',
                style: TextStyle(
                  color: _playbackSpeed == 8 ? Colors.blue : Colors.white,
                  fontWeight: _playbackSpeed == 8
                      ? FontWeight.bold
                      : FontWeight.normal,
                ),
              ),
              const Spacer(),
              if (_playbackSpeed == 8)
                const Icon(Icons.check, color: Colors.blue, size: 20),
            ],
          ),
        ),
        PopupMenuItem(
          value: 16,
          child: Row(
            children: [
              Text(
                '16x',
                style: TextStyle(
                  color: _playbackSpeed == 16 ? Colors.blue : Colors.white,
                  fontWeight: _playbackSpeed == 16
                      ? FontWeight.bold
                      : FontWeight.normal,
                ),
              ),
              const Spacer(),
              if (_playbackSpeed == 16)
                const Icon(Icons.check, color: Colors.blue, size: 20),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStepPreviewButton({
    required String label,
    required int deltaSeconds,
  }) {
    final enabled =
        !_isConnecting &&
        (_currentArchiveTimestamp != null ||
            _stepPreviewTimestamp != null ||
            _isLive);
    return TextButton(
      onPressed: enabled ? () => _stepArchivePreview(deltaSeconds) : null,
      style: TextButton.styleFrom(
        foregroundColor: Colors.white,
        disabledForegroundColor: Colors.white30,
        minimumSize: const Size(42, 36),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
      ),
      child: Text(label),
    );
  }

  String _getCurrentTimeDisplay() {
    if (_stepPreviewTimestamp != null) {
      final time = DateTime.fromMillisecondsSinceEpoch(
        _stepPreviewTimestamp! * 1000,
      );
      return 'КАДР • ${time.day}.${time.month}.${time.year} ${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}:${time.second.toString().padLeft(2, '0')}';
    }
    if (_isLive) {
      return 'ОНЛАЙН • ${DateTime.now().hour.toString().padLeft(2, '0')}:${DateTime.now().minute.toString().padLeft(2, '0')}';
    } else if (_currentArchiveTimestamp != null) {
      final time = DateTime.fromMillisecondsSinceEpoch(
        _currentArchiveTimestamp! * 1000,
      );
      return 'АРХИВ ${_playbackSpeed}x • ${time.day}.${time.month}.${time.year} ${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    }
    return '';
  }

  void _markArchiveReady(int sessionId) {
    if (!mounted) return;
    if (_isLive || _isPaused || _archiveSessionId != sessionId) return;
    if (_isArchivePlaybackReady) return;
    setState(() {
      _isArchivePlaybackReady = true;
    });
  }

  void _markArchiveReadyWithDelay(int sessionId) {
    Future<void>.delayed(const Duration(milliseconds: 600), () {
      if (!mounted) return;
      if (_isLive || _isPaused || _archiveSessionId != sessionId) return;
      if (_isArchivePlaybackReady) return;
      setState(() {
        _isArchivePlaybackReady = true;
      });
    });
  }

  bool get _isAndroidDevice {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.android;
  }

  bool get _isMobileDevice {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
  }

  bool get _isMacOSDevice {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.macOS;
  }

  HttpPlayerEngine get _effectiveArchiveHttpEngine {
    if (_isMacOSDevice) {
      return HttpPlayerEngine.mediaKit;
    }
    return _httpEngine;
  }

  bool _shouldFallbackFromMpvLog(String text) {
    // На iOS AVPlayer (videoPlayer) не поддерживает HTTP без Content-Length — fallback бессмысленен
    if (!_isAndroidDevice || _httpEngine != HttpPlayerEngine.mediaKit) {
      return false;
    }
    final normalized = text.toLowerCase();
    return normalized.contains('partial file') ||
        normalized.contains('seek failed') ||
        normalized.contains('treating it as fatal error');
  }

  bool _shouldFallbackFromMpvError(String text) {
    // На iOS AVPlayer (videoPlayer) не поддерживает HTTP без Content-Length — fallback бессмысленен
    if (!_isAndroidDevice || _httpEngine != HttpPlayerEngine.mediaKit) {
      return false;
    }
    final normalized = text.toLowerCase();
    return normalized.contains('partial file') ||
        normalized.contains('seek failed') ||
        normalized.contains('failed to create file cache');
  }

  bool _shouldRecoverArchiveFromMpvLog(String text) {
    if (_isMobileDevice || kIsWeb || _httpEngine != HttpPlayerEngine.mediaKit) {
      return false;
    }
    final normalized = text.toLowerCase();
    return normalized.contains('seek failed') ||
        normalized.contains('failed to create file cache') ||
        normalized.contains('partial file') ||
        normalized.contains('treating it as fatal error');
  }

  bool _shouldUseArchiveWhep() {
    return false;
  }

  Future<void> _fallbackArchiveHttpEngine({
    required int timestamp,
    required int sessionId,
    required String reason,
  }) async {
    if (_archiveHttpFallbackInProgress ||
        !mounted ||
        _archiveSessionId != sessionId ||
        _isLive ||
        _isPaused) {
      return;
    }
    _archiveHttpFallbackInProgress = true;
    appLog('⚡ [ARCHIVE] fallback mediaKit -> videoPlayer reason=$reason');

    final oldPlayer = _httpPlayer;
    _httpPlayer = null;
    _httpVideoController = null;

    if (mounted) {
      setState(() {
        _httpEngine = HttpPlayerEngine.videoPlayer;
        _isLoading = true;
      });
    } else {
      _httpEngine = HttpPlayerEngine.videoPlayer;
    }

    oldPlayer?.dispose();
    await SettingsService.setHttpPlayerEngine(HttpPlayerEngine.videoPlayer);

    _isConnecting = false;
    await _playArchive(timestamp);
  }

  Future<void> _recoverArchivePlayback({
    required int sessionId,
    required String reason,
  }) async {
    if (_archivePlaybackRecoveryInProgress ||
        !mounted ||
        _archiveSessionId != sessionId ||
        _isLive ||
        _isPaused ||
        _isConnecting) {
      return;
    }

    final timestamp = _currentArchiveTimestamp;
    if (timestamp == null) {
      return;
    }

    _archivePlaybackRecoveryInProgress = true;
    appLog('⚡ [ARCHIVE] recovering playback reason=$reason ts=$timestamp');
    try {
      await _playArchive(timestamp, isAutoRetry: true);
    } finally {
      _archivePlaybackRecoveryInProgress = false;
    }
  }

  double _normalizedAspectRatio(double? ratio) {
    if (ratio == null || !ratio.isFinite || ratio <= 0) {
      return 16 / 9;
    }
    return ratio;
  }

  Widget _buildVideoSurface() {
    final Widget content;
    if (_vpController != null) {
      final aspectRatio = _normalizedAspectRatio(
        _vpController!.value.aspectRatio,
      );
      content = Center(
        child: AspectRatio(
          aspectRatio: aspectRatio,
          child: vp.VideoPlayer(_vpController!),
        ),
      );
    } else if (_httpVideoController != null) {
      final width = _httpPlayer?.state.width;
      final height = _httpPlayer?.state.height;
      final aspectRatio = width != null && height != null && height > 0
          ? width / height
          : null;
      content = Center(
        child: Video(
          controller: _httpVideoController!,
          controls: null,
          fit: BoxFit.contain,
          aspectRatio: aspectRatio,
        ),
      );
    } else {
      content = Center(
        child: RTCVideoView(
          _videoRenderer,
          key: ValueKey(_webrtcStreamId ?? 'webrtc'),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        return InteractiveViewer(
          minScale: 1.0,
          maxScale: 4.0,
          panEnabled: true,
          scaleEnabled: true,
          clipBehavior: Clip.none,
          child: SizedBox(
            width: constraints.maxWidth,
            height: constraints.maxHeight,
            child: Stack(
              fit: StackFit.expand,
              children: [
                content,
                if (_stepPreviewFrameBytes != null)
                  Image.memory(_stepPreviewFrameBytes!, fit: BoxFit.contain),
                if (_isPaused &&
                    _httpVideoController == null &&
                    _vpController == null &&
                    _pausedFrameBytes != null)
                  Image.memory(_pausedFrameBytes!, fit: BoxFit.contain),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _sendPtzCommand({String? direction, String? zoom}) async {
    if (!_isLive || !_activeRecorder.camera.ptz || _isSendingPtzCommand) return;

    setState(() {
      _isSendingPtzCommand = true;
    });

    try {
      await widget.apiService.moveCamera(
        cameraId: _activeRecorder.camera.id,
        direction: direction,
        zoom: zoom,
      );
    } catch (e, st) {
      appHandle(e, stackTrace: st, message: 'PTZ command error');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Не удалось отправить PTZ команду'),
          backgroundColor: Colors.redAccent,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isSendingPtzCommand = false;
        });
      }
    }
  }

  Future<void> _startContinuousPtz({
    required String buttonId,
    String? direction,
    String? zoom,
  }) async {
    if (!_isLive || !_activeRecorder.camera.ptz) return;
    if (_activeContinuousPtzButtonId == buttonId) return;

    if (_activeContinuousPtzButtonId != null) {
      await _stopContinuousPtz();
    }

    if (mounted) {
      setState(() {
        _activeContinuousPtzButtonId = buttonId;
      });
    }

    try {
      await widget.apiService.continuousMoveCamera(
        cameraId: _activeRecorder.camera.id,
        direction: direction,
        zoom: zoom,
      );
    } catch (e, st) {
      appHandle(e, stackTrace: st, message: 'PTZ continuous command error');
      if (!mounted) return;
      setState(() {
        _activeContinuousPtzButtonId = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Не удалось запустить непрерывное PTZ движение'),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  Future<void> _stopContinuousPtz() async {
    final hasActiveMove = _activeContinuousPtzButtonId != null;

    _ptzHoldTimer?.cancel();
    _ptzHoldTimer = null;
    _pressedPtzButtonId = null;

    if (!hasActiveMove) {
      if (mounted) {
        setState(() {
          _activeContinuousPtzButtonId = null;
        });
      }
      return;
    }

    if (mounted) {
      setState(() {
        _activeContinuousPtzButtonId = null;
      });
    }

    try {
      final stopped = await widget.apiService.stopMoveCamera(
        cameraId: _activeRecorder.camera.id,
      );
      if (!stopped) {
        appLog('PTZ stop request was not confirmed by server');
      }
    } catch (e) {
      appLog('PTZ stop command error: $e');
    }
  }

  void _handlePtzPressStart({
    required String buttonId,
    String? direction,
    String? zoom,
  }) {
    if (!_isLive || !_activeRecorder.camera.ptz) return;

    _ptzHoldTimer?.cancel();
    _pressedPtzButtonId = buttonId;
    _ptzHoldTimer = Timer(_ptzHoldThreshold, () {
      _ptzHoldTimer = null;
      if (_pressedPtzButtonId != buttonId) return;
      unawaited(
        _startContinuousPtz(
          buttonId: buttonId,
          direction: direction,
          zoom: zoom,
        ),
      );
    });
  }

  void _handlePtzPressEnd({
    required String buttonId,
    String? direction,
    String? zoom,
  }) {
    final wasTap =
        _ptzHoldTimer?.isActive == true && _pressedPtzButtonId == buttonId;
    _ptzHoldTimer?.cancel();
    _ptzHoldTimer = null;
    _pressedPtzButtonId = null;

    if (_activeContinuousPtzButtonId == buttonId) {
      unawaited(_stopContinuousPtz());
      return;
    }

    if (wasTap) {
      unawaited(_sendPtzCommand(direction: direction, zoom: zoom));
    }
  }

  void _handlePtzPressCancel(String buttonId) {
    _ptzHoldTimer?.cancel();
    _ptzHoldTimer = null;
    _pressedPtzButtonId = null;

    if (_activeContinuousPtzButtonId == buttonId) {
      unawaited(_stopContinuousPtz());
    }
  }

  Widget _buildPtzButton({
    required IconData icon,
    required String buttonId,
    String? tooltip,
    bool isActive = false,
  }) {
    return Material(
      color: isActive
          ? const Color(0xFF0F766E).withValues(alpha: 0.78)
          : Colors.black.withValues(alpha: 0.62),
      shape: const CircleBorder(),
      child: InkResponse(
        onTapDown: (_) => _handlePtzPressStart(
          buttonId: buttonId,
          direction: _ptzDirectionForButton(buttonId),
          zoom: _ptzZoomForButton(buttonId),
        ),
        onTapUp: (_) => _handlePtzPressEnd(
          buttonId: buttonId,
          direction: _ptzDirectionForButton(buttonId),
          zoom: _ptzZoomForButton(buttonId),
        ),
        onTapCancel: () => _handlePtzPressCancel(buttonId),
        radius: 24,
        containedInkWell: true,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 32,
          height: 32,
          child: Center(child: Icon(icon, color: Colors.white)),
        ),
      ),
    );
  }

  String? _ptzDirectionForButton(String buttonId) => switch (buttonId) {
    'up' => 'up',
    'down' => 'down',
    'left' => 'left',
    'right' => 'right',
    _ => null,
  };

  String? _ptzZoomForButton(String buttonId) => switch (buttonId) {
    'zoom_in' => 'in',
    'zoom_out' => 'out',
    _ => null,
  };

  Widget _buildPtzOverlay() {
    if (!_isLive || !_activeRecorder.camera.ptz) {
      return const SizedBox.shrink();
    }

    final isBusy = _isSendingPtzCommand;

    return Positioned(
      left: 16,
      bottom: 16,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 150),
        opacity: isBusy ? 0.7 : 1,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          child: Container(
            width: 160,
            height: 120,
            key: const ValueKey('ptz-expanded'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.34),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white30),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                SizedBox(
                  width: 100,
                  height: 100,
                  child: Stack(
                    children: [
                      Align(
                        alignment: Alignment.topCenter,
                        child: _buildPtzButton(
                          buttonId: 'up',
                          icon: Icons.keyboard_arrow_up,
                          tooltip: 'Вверх',
                          isActive: _activeContinuousPtzButtonId == 'up',
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: _buildPtzButton(
                          buttonId: 'left',
                          icon: Icons.keyboard_arrow_left,
                          tooltip: 'Влево',
                          isActive: _activeContinuousPtzButtonId == 'left',
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: _buildPtzButton(
                          buttonId: 'right',
                          icon: Icons.keyboard_arrow_right,
                          tooltip: 'Вправо',
                          isActive: _activeContinuousPtzButtonId == 'right',
                        ),
                      ),
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: _buildPtzButton(
                          buttonId: 'down',
                          icon: Icons.keyboard_arrow_down,
                          tooltip: 'Вниз',
                          isActive: _activeContinuousPtzButtonId == 'down',
                        ),
                      ),
                    ],
                  ),
                ),

                Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _buildPtzButton(
                      buttonId: 'zoom_in',
                      icon: Icons.add,
                      tooltip: 'Приблизить',
                      isActive: _activeContinuousPtzButtonId == 'zoom_in',
                    ),
                    _buildPtzButton(
                      buttonId: 'zoom_out',
                      icon: Icons.remove,
                      tooltip: 'Отдалить',
                      isActive: _activeContinuousPtzButtonId == 'zoom_out',
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // PiP режим - показываем только видео
    if (_isInPipMode) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: _buildVideoSurface(),
      );
    }

    if (_isFullScreen) {
      // Полноэкранный режим
      return Scaffold(
        backgroundColor: Colors.black,
        body: KeyboardListener(
          focusNode: _fullScreenFocusNode,
          autofocus: true,
          onKeyEvent: _handleFullScreenKeyEvent,
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => _revealFullScreenControls(),
            onPointerMove: (_) => _revealFullScreenControls(),
            onPointerHover: (_) => _revealFullScreenControls(),
            onPointerSignal: (_) => _revealFullScreenControls(),
            child: SafeArea(
              child: Stack(
                children: [
                  // Видео плеер (WebRTC или HTTP)
                  RepaintBoundary(
                    key: _videoFrameKey,
                    child: _buildVideoSurface(),
                  ),
                  if (_isLoading || _isStepPreviewLoading)
                    const LoadingIndicator(),
                  _buildPtzOverlay(),
                  Positioned(
                    top: 16,
                    left: 16,
                    right: 16,
                    child: IgnorePointer(
                      ignoring: !_showFullScreenControls,
                      child: AnimatedOpacity(
                        duration: const Duration(milliseconds: 180),
                        opacity: _showFullScreenControls ? 1 : 0,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withOpacity(0.7),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    _isLive ? Icons.circle : Icons.history,
                                    color: _isLive ? Colors.red : Colors.blue,
                                    size: 12,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    _getCurrentTimeDisplay(),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              decoration: BoxDecoration(
                                color: Colors.black.withOpacity(0.7),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _buildStepPreviewButton(
                                    label: '-5s',
                                    deltaSeconds: -5,
                                  ),
                                  _buildStepPreviewButton(
                                    label: '-1s',
                                    deltaSeconds: -1,
                                  ),
                                  IconButton(
                                    icon: Icon(
                                      _isPaused
                                          ? Icons.play_arrow
                                          : Icons.pause,
                                      color: Colors.white,
                                      size: 20,
                                    ),
                                    onPressed: _togglePlayPause,
                                    tooltip: _isPaused ? 'Play' : 'Pause',
                                  ),
                                  _buildStepPreviewButton(
                                    label: '+1s',
                                    deltaSeconds: 1,
                                  ),
                                  _buildStepPreviewButton(
                                    label: '+5s',
                                    deltaSeconds: 5,
                                  ),
                                  TextButton.icon(
                                    icon: Icon(
                                      Icons.fiber_manual_record,
                                      color: _isLive
                                          ? Colors.red
                                          : Colors.white,
                                      size: 16,
                                    ),
                                    label: Text(
                                      'Онлайн',
                                      style: TextStyle(
                                        color: _isLive
                                            ? Colors.red
                                            : Colors.white,
                                        fontSize: 14,
                                      ),
                                    ),
                                    onPressed: _startLiveVideo,
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    icon: Icon(
                                      _isMuted
                                          ? Icons.volume_off
                                          : Icons.volume_up,
                                      color: Colors.white,
                                      size: 20,
                                    ),
                                    onPressed: _toggleMute,
                                    tooltip: _isMuted
                                        ? 'Включить звук'
                                        : 'Выключить звук',
                                  ),
                                  IconButton(
                                    icon: const Icon(
                                      Icons.fullscreen_exit,
                                      color: Colors.white,
                                      size: 20,
                                    ),
                                    onPressed: _toggleFullScreen,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    // Обычный режим
    final isMobile = ResponsiveHelper.isMobile(context);
    final currentRecorder = _activeRecorder;
    final cameraGroups = context.watch<CameraGroupsNotifier>().groups;

    return KeyboardListener(
      focusNode: _screenFocusNode,
      autofocus: true,
      onKeyEvent: _handleCameraKeyEvent,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) {
          if (!_isTextInputFocused && !_screenFocusNode.hasFocus) {
            _screenFocusNode.requestFocus();
          }
        },
        child: Scaffold(
          backgroundColor: const Color(0xFF1a1a1a),
          appBar: AppAppBar(
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () => Navigator.of(context).pop(),
              tooltip: 'Назад',
            ),
            title: GestureDetector(
              onLongPress: () {
                if (mounted) {
                  _showCameraInfoDialog();
                }
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 300),
                child: DropdownButton<Recorder>(
                  value: currentRecorder,
                  icon: const Icon(Icons.arrow_drop_down, color: Colors.white),
                  dropdownColor: const Color(0xFF222222),
                  underline: Container(),
                  style: const TextStyle(color: Colors.white, fontSize: 18),
                  isExpanded: true,
                  items: _allRecorders.map((recorder) {
                    return DropdownMenuItem<Recorder>(
                      value: recorder,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              recorder.camera.name,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Wrap(
                              spacing: 8,
                              runSpacing: 2,
                              children: [
                                Text(
                                  '${recorder.status?.emoji ?? '❔'} Запись: ${recorder.status?.status ?? 'unknown'}',
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 11,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  '${recorder.statusOnvif?.emoji ?? '❔'} ONVIF: ${recorder.statusOnvif?.status ?? 'unknown'}',
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 11,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                  onChanged: (Recorder? newRecorder) {
                    if (newRecorder == null || newRecorder == widget.recorder) {
                      return;
                    }
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => unawaited(
                        _openCameraContext(
                          newRecorder,
                          selectedCameraIds: _selectedCameraIds,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),

            actions: isMobile ? const [] : null,
            apiService: widget.apiService,
            showAnalyticsButton: false,
            onAnalyticsResult: (result) async {
              if (result.cameraId == _focusedCameraId) {
                // Та же камера — просто переходим к моменту
                await _playArchive(result.timestamp);
                _scrollTimelineToTime(result.timestamp);
              } else if (_isMosaicMode) {
                await _focusCameraInMosaic(result.cameraId);
                await _playArchive(result.timestamp);
                _scrollTimelineToTime(result.timestamp);
              } else {
                // Другая камера — переключаемся
                final target = _allRecorders
                    .where((r) => r.camera.id == result.cameraId)
                    .firstOrNull;
                if (target != null && mounted) {
                  _openCameraContext(
                    target,
                    timestamp: result.timestamp,
                    selectedCameraIds: _selectedCameraIds,
                  );
                }
              }
            },
            extraActions: [
              if (_selectedCameraIds.length > 1)
                IconButton(
                  tooltip: _isMosaicMode ? 'Обычный режим' : 'Мозаика',
                  onPressed: _toggleMosaicMode,
                  icon: Icon(
                    _isMosaicMode ? Icons.crop_square : Icons.grid_view_rounded,
                  ),
                ),
              if (_isMosaicMode)
                PopupMenuButton<int>(
                  icon: const Icon(Icons.view_module),
                  tooltip: 'Колонки сетки',
                  onSelected: (value) {
                    setState(() => _mosaicGridColumns = value);
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem(value: 0, child: Text('Авто')),
                    PopupMenuItem(value: 1, child: Text('1 колонка')),
                    PopupMenuItem(value: 2, child: Text('2 колонки')),
                    PopupMenuItem(value: 3, child: Text('3 колонки')),
                    PopupMenuItem(value: 4, child: Text('4 колонки')),
                  ],
                ),
              CameraSearchLauncher(
                entries: _buildMultiCameraSearchEntries(),
                groups: cameraGroups,
                multiSelect: true,
                maxSelectedCount: _maxSelectedCameras,
                selectedIds: _selectedCameraIds
                    .map((cameraId) => cameraId.toString())
                    .toSet(),
                onToggleSelected: (entry) {
                  final cameraId = int.tryParse(entry.id);
                  if (cameraId == null) return;
                  _toggleCameraSelectionFromSearch(cameraId);
                },
                onOpenEntry: (entry) {
                  final newRecorder = _allRecorders
                      .where(
                        (recorder) => recorder.camera.id.toString() == entry.id,
                      )
                      .firstOrNull;
                  if (newRecorder == null) return;
                  WidgetsBinding.instance.addPostFrameCallback(
                    (_) => unawaited(
                      _openCameraContext(
                        newRecorder,
                        selectedCameraIds: _selectedCameraIds,
                      ),
                    ),
                  );
                },
                onSelected: (entry) {
                  final cameraId = int.tryParse(entry.id);
                  if (cameraId == null) return;
                  _toggleCameraSelectionFromSearch(cameraId);
                },
              ),
            ],
          ),
          body: isMobile
              ? Column(
                  children: [
                    _buildMobileActionsRow(),
                    const Divider(height: 1, color: Colors.white12),
                    Expanded(child: _buildAdaptiveLayout()),
                  ],
                )
              : _buildAdaptiveLayout(),
        ),
      ),
    );
  }

  Widget _buildMobileActionsRow() {
    return Container(
      color: const Color(0xFF111111),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Временно скрыто по правкам: кнопка перехода к запросам аналитики.
          // _buildHeaderButton(
          //   icon: Icons.visibility,
          //   tooltip: 'Аналитика',
          //   onPressed: () async {
          //     final result = await context.push<AnalyticsRequestResult>(
          //       '/analytics',
          //     );
          //     if (result != null) {
          //       if (result.cameraId == widget.recorder.camera.id) {
          //         await _playArchive(result.timestamp);
          //         _scrollTimelineToTime(result.timestamp);
          //       } else {
          //         final target = _allRecorders
          //             .where((r) => r.camera.id == result.cameraId)
          //             .firstOrNull;
          //         if (target != null && mounted) {
          //           _openCameraContext(
          //             target,
          //             timestamp: result.timestamp,
          //             selectedCameraIds: _selectedCameraIds,
          //           );
          //         }
          //       }
          //     }
          //   },
          //   showLabel: true,
          // ),
          _buildHeaderButton(
            icon: Icons.download,
            tooltip: 'Загрузки',
            onPressed: () {
              context.push('/downloads');
            },
            showLabel: true,
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
    bool isActive = false,
    Color? activeColor,
    int? badgeCount,
    bool showLabel = false,
  }) {
    final isEnabled = onPressed != null;
    final color = isActive && activeColor != null
        ? activeColor
        : (isEnabled ? Colors.white70 : Colors.white30);

    if (showLabel) {
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                height: 36,
                decoration: BoxDecoration(
                  color: isEnabled
                      ? const Color(0xFF2A2A2A)
                      : const Color(0xFF1A1A1A),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: isEnabled
                        ? Colors.white.withOpacity(0.1)
                        : Colors.white.withOpacity(0.05),
                  ),
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    IconButton(
                      icon: Icon(icon, size: 20),
                      color: color,
                      onPressed: onPressed,
                      padding: EdgeInsets.zero,
                    ),
                    // if (badgeCount != null && badgeCount > 0)
                    //   Positioned(
                    //     right: 4,
                    //     top: 4,
                    //     child: Container(
                    //       padding: const EdgeInsets.all(4),
                    //       decoration: const BoxDecoration(
                    //         color: Colors.red,
                    //         shape: BoxShape.circle,
                    //       ),
                    //       constraints: const BoxConstraints(
                    //         minWidth: 16,
                    //         minHeight: 16,
                    //       ),
                    //       child: Text(
                    //         badgeCount > 99 ? '99+' : badgeCount.toString(),
                    //         style: const TextStyle(
                    //           color: Colors.white,
                    //           fontSize: 10,
                    //           fontWeight: FontWeight.bold,
                    //         ),
                    //         textAlign: TextAlign.center,
                    //       ),
                    //     ),
                    //   ),
                  ],
                ),
              ),
              const SizedBox(height: 2),
              SizedBox(
                height: 24,
                child: Text(
                  tooltip,
                  style: TextStyle(
                    color: isEnabled ? Colors.white60 : Colors.white24,
                    fontSize: 10,
                    height: 1.2,
                  ),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  softWrap: true,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Stack(
      clipBehavior: Clip.none,
      children: [
        IconButton(
          icon: Icon(icon, size: 18),
          color: color,
          onPressed: onPressed,
          tooltip: tooltip,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(),
        ),
        // if (badgeCount != null && badgeCount > 0)
        //   Positioned(
        //     right: -4,
        //     top: -2,
        //     child: Container(
        //       padding: const EdgeInsets.all(4),
        //       decoration: const BoxDecoration(
        //         color: Colors.red,
        //         shape: BoxShape.circle,
        //       ),
        //       constraints: const BoxConstraints(
        //         minWidth: 16,
        //         minHeight: 16,
        //       ),
        //       child: Text(
        //         badgeCount > 99 ? '99+' : badgeCount.toString(),
        //         style: const TextStyle(
        //           color: Colors.white,
        //           fontSize: 10,
        //           fontWeight: FontWeight.bold,
        //         ),
        //         textAlign: TextAlign.center,
        //       ),
        //     ),
        //   ),
      ],
    );
  }

  // Адаптивный layout - без анимации для избежания дублирования GlobalKey
  Widget _buildAdaptiveLayout() {
    final isVertical = ResponsiveHelper.isVerticalLayout(context);
    return isVertical ? _buildVerticalLayout() : _buildHorizontalLayout();
  }

  Widget _buildMosaicPlayerArea() {
    final tiles = _selectedCameraIds
        .map((cameraId) {
          final recorder = _findRecorderById(cameraId);
          if (recorder == null) return null;
          final session = _mosaicPreviewSessions[cameraId];
          return CameraMosaicTileData(
            cameraId: cameraId,
            title: recorder.camera.name,
            isFocused: cameraId == _focusedCameraId,
            isLoading: session?.isStarting ?? false,
            isPlaying: session?.isPlaying ?? false,
            error: session?.error,
            renderer: session?.renderer,
            httpVideoController: session?.httpVideoController,
          );
        })
        .whereType<CameraMosaicTileData>()
        .toList(growable: false);

    return Stack(
      children: [
        Positioned.fill(
          child: CameraMosaicView(
            tiles: tiles,
            onSelect: (cameraId) => unawaited(_focusCameraInMosaic(cameraId)),
            gridColumns: _mosaicGridColumns,
            scrollController: _mosaicScrollController,
            placeholderBuilder: (tile) => AuthenticatedImage(
              key: ValueKey(
                'mosaic_placeholder_${tile.cameraId}_${_isLive ? "live" : "archive"}',
              ),
              cameraId: tile.cameraId,
              fit: BoxFit.contain,
            ),
          ),
        ),
        Positioned(
          right: 16,
          bottom: 16,
          child: Container(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: Icon(
                    _isMuted ? Icons.volume_off : Icons.volume_up,
                    color: Colors.white,
                    size: 20,
                  ),
                  onPressed: _toggleMute,
                  tooltip: _isMuted ? 'Включить звук' : 'Выключить звук',
                ),
                IconButton(
                  icon: Icon(
                    _isPaused ? Icons.play_arrow : Icons.pause,
                    color: Colors.white,
                    size: 20,
                  ),
                  onPressed: _togglePlayPause,
                  tooltip: _isPaused ? 'Play' : 'Pause',
                ),
                TextButton.icon(
                  icon: Icon(
                    Icons.fiber_manual_record,
                    color: _isLive ? Colors.red : Colors.white,
                    size: 16,
                  ),
                  label: Text(
                    'Онлайн',
                    style: TextStyle(
                      color: _isLive ? Colors.red : Colors.white,
                      fontSize: 14,
                    ),
                  ),
                  onPressed: _startLiveVideo,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // Фиксированные высоты таймлайна
  static const double _mobileTimelineHeight = 300.0;
  static const double _desktopTimelineHeight = 180.0;
  static const double _mobileCollapsedTimelineHeight = 90.0;
  static const double _compactCollapsedTimelineHeight = 40.0;

  double _timelinePanelHeight(BuildContext context) {
    if (!_isTimelineCollapsed) {
      return ResponsiveHelper.isVerticalLayout(context)
          ? _mobileTimelineHeight
          : _desktopTimelineHeight;
    }

    return ResponsiveHelper.isMobilePortrait(context)
        ? _mobileCollapsedTimelineHeight
        : _compactCollapsedTimelineHeight;
  }

  void _toggleTimelineCollapsed() {
    setState(() {
      _isTimelineCollapsed = !_isTimelineCollapsed;
    });
  }

  void _toggleMinimap() {
    setState(() {
      _showMinimap = !_showMinimap;
    });
  }

  // Вертикальный layout для мобильных/планшетов
  Widget _buildVerticalLayout() {
    // Получаем отступ для SafeArea снизу
    final bottomPadding = MediaQuery.of(context).padding.bottom;
    final timelineHeight = _timelinePanelHeight(context);

    return Column(
      key: const ValueKey('vertical_layout'),
      children: [
        // Видео занимает всё оставшееся пространство
        Expanded(
          child: _isMosaicMode ? _buildMosaicPlayerArea() : _buildVideoPlayer(),
        ),
        // Таймлайн с фиксированной высотой + отступ SafeArea
        AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          height: timelineHeight + bottomPadding,
          child: Padding(
            padding: EdgeInsets.only(bottom: bottomPadding),
            child: _buildTimelineWidget(),
          ),
        ),
      ],
    );
  }

  // Горизонтальный layout для десктопа
  Widget _buildHorizontalLayout() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final timelineHeight = _timelinePanelHeight(context);

        if (_isMosaicMode) {
          final panelWidth = _showEventsPanel
              ? _clampEventsPanelWidth(
                  _eventsPanelPreferredWidth,
                  screenWidth: constraints.maxWidth,
                )
              : 0.0;
          return Column(
            key: const ValueKey('horizontal_layout_mosaic'),
            children: [
              Expanded(
                child: Row(
                  children: [
                    Expanded(child: _buildMosaicPlayerArea()),
                    if (_showEventsPanel)
                      SizedBox(width: panelWidth, child: _buildEventsPanel()),
                  ],
                ),
              ),
              AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                height: timelineHeight,
                child: _buildTimelineWidget(),
              ),
            ],
          );
        }
        final contentHeight = (constraints.maxHeight - timelineHeight).clamp(
          0.0,
          double.infinity,
        );
        final targetVideoWidth = contentHeight * _currentVideoAspectRatio();
        final autoPanelWidth = _showEventsPanel
            ? math.max(0.0, constraints.maxWidth - targetVideoWidth)
            : 0.0;
        final panelWidth = _showEventsPanel
            ? _clampEventsPanelWidth(
                math.max(_eventsPanelPreferredWidth, autoPanelWidth),
                screenWidth: constraints.maxWidth,
              )
            : 0.0;

        return Column(
          key: const ValueKey('horizontal_layout'),
          children: [
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      width: double.infinity,
                      height: double.infinity,
                      child: _buildVideoPlayer(),
                    ),
                  ),
                  if (_showEventsPanel)
                    SizedBox(
                      width: panelWidth,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned.fill(child: _buildEventsPanel()),
                          Positioned(
                            left: -5,
                            top: 0,
                            bottom: 0,
                            child: MouseRegion(
                              cursor: SystemMouseCursors.resizeLeftRight,
                              child: GestureDetector(
                                behavior: HitTestBehavior.translucent,
                                onHorizontalDragUpdate: (details) {
                                  final box =
                                      context.findRenderObject() as RenderBox?;
                                  if (box == null) return;
                                  final localPosition = box.globalToLocal(
                                    details.globalPosition,
                                  );
                                  setState(() {
                                    _eventsPanelPreferredWidth =
                                        _clampEventsPanelWidth(
                                          constraints.maxWidth -
                                              localPosition.dx,
                                          screenWidth: constraints.maxWidth,
                                        );
                                  });
                                },
                                child: Center(
                                  child: Container(
                                    width: 10,
                                    color: Colors.transparent,
                                    alignment: Alignment.center,
                                    child: Container(
                                      width: 3,
                                      height: 72,
                                      decoration: BoxDecoration(
                                        color: Colors.white24,
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              height: timelineHeight,
              child: _buildTimelineWidget(),
            ),
          ],
        );
      },
    );
  }

  // Виджет видео плеера
  Widget _buildVideoPlayer() {
    return LayoutBuilder(
      builder: (context, constraints) {
        // appLog(
        //   '🎬 Video player constraints: ${constraints.maxWidth}x${constraints.maxHeight}',
        // );

        return Container(
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Базовый слой для определения размера Stack
              Container(color: Colors.black),

              // Видео плеер (WebRTC или HTTP)
              RepaintBoundary(
                key: _videoFrameKey,
                child: SizedBox(
                  width: constraints.maxWidth,
                  height: constraints.maxHeight,
                  child: _buildVideoSurface(),
                ),
              ),
              if (_isLoading || _isStepPreviewLoading) const LoadingIndicator(),
              _buildPtzOverlay(),
              if (!ResponsiveHelper.isVerticalLayout(context) &&
                  (_isEditingDetectionArea || _detectionAreaPolygon.isNotEmpty))
                _buildDetectionAreaOverlay(
                  Size(constraints.maxWidth, constraints.maxHeight),
                ),
              // Индикатор паузы без затемнения кадра
              if (_isPaused && !_isLoading)
                Positioned(
                  left: 12,
                  top: 12,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.pause_circle_filled,
                            size: 16,
                            color: Colors.white70,
                          ),
                          SizedBox(width: 6),
                          Text(
                            'Пауза',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              // Индикатор режима с временем
              Positioned(
                top: 16,
                left: 16,
                right: 16,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.7),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _isLive ? Icons.circle : Icons.history,
                            color: _isLive ? Colors.red : Colors.blue,
                            size: ResponsiveHelper.responsiveValue(
                              context,
                              mobile: 12.0,
                              desktop: 16.0,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _getCurrentTimeDisplay(),
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: ResponsiveHelper.responsiveValue(
                                context,
                                mobile: 12.0,
                                desktop: 14.0,
                              ),
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Кнопки управления
                    Column(
                      children: [
                        Container(
                          decoration: BoxDecoration(
                            color: Colors.black.withOpacity(0.7),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Кнопка звука
                              IconButton(
                                icon: Icon(
                                  _isMuted ? Icons.volume_off : Icons.volume_up,
                                  color: Colors.white,
                                  size: 20,
                                ),
                                onPressed: _toggleMute,
                                tooltip: _isMuted
                                    ? 'Включить звук'
                                    : 'Выключить звук',
                              ),
                              // Кнопка PiP
                              IconButton(
                                icon: const Icon(
                                  Icons.picture_in_picture_alt,
                                  color: Colors.white,
                                  size: 20,
                                ),
                                onPressed: _enterPipMode,
                                tooltip: 'Picture in Picture',
                              ),
                              // Кнопка полного экрана
                              IconButton(
                                icon: Icon(
                                  _isFullScreen
                                      ? Icons.fullscreen_exit
                                      : Icons.fullscreen,
                                  color: Colors.white,
                                  size: 20,
                                ),
                                onPressed: _toggleFullScreen,
                                tooltip: _isFullScreen
                                    ? 'Выйти из полноэкранного режима'
                                    : 'Полный экран',
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Positioned(
                bottom: 16,
                right: 16,
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.7),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildStepPreviewButton(label: '-5s', deltaSeconds: -5),
                      _buildStepPreviewButton(label: '-1s', deltaSeconds: -1),
                      // Кнопка Онлайн
                      TextButton.icon(
                        icon: Icon(
                          Icons.fiber_manual_record,
                          color: _isLive ? Colors.red : Colors.white,
                          size: 16,
                        ),
                        label: Text(
                          'Онлайн',
                          style: TextStyle(
                            color: _isLive ? Colors.red : Colors.white,
                            fontSize: 14,
                          ),
                        ),
                        onPressed: _startLiveVideo,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.restart_alt,
                          color: Colors.white,
                          size: 20,
                        ),
                        onPressed: _rebootCamera,
                        tooltip: 'Перезагрузить камеру',
                      ),
                      // Кнопка play/pause
                      IconButton(
                        icon: Icon(
                          _isPaused ? Icons.play_arrow : Icons.pause,
                          color: Colors.white,
                          size: 20,
                        ),
                        onPressed: _togglePlayPause,
                        tooltip: _isPaused ? 'Play' : 'Pause',
                      ),
                      _buildStepPreviewButton(label: '+1s', deltaSeconds: 1),
                      _buildStepPreviewButton(label: '+5s', deltaSeconds: 5),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Rect _videoContentRect(Size containerSize) {
    final aspectRatio = _currentVideoAspectRatio();
    final containerRatio = containerSize.width / containerSize.height;
    if (containerRatio > aspectRatio) {
      final width = containerSize.height * aspectRatio;
      final left = (containerSize.width - width) / 2;
      return Rect.fromLTWH(left, 0, width, containerSize.height);
    }
    final height = containerSize.width / aspectRatio;
    final top = (containerSize.height - height) / 2;
    return Rect.fromLTWH(0, top, containerSize.width, height);
  }

  Offset? _normalizeVideoPoint(Offset localPosition, Size containerSize) {
    final rect = _videoContentRect(containerSize);
    if (!rect.contains(localPosition)) return null;
    return Offset(
      ((localPosition.dx - rect.left) / rect.width).clamp(0.0, 1.0),
      ((localPosition.dy - rect.top) / rect.height).clamp(0.0, 1.0),
    );
  }

  Offset _denormalizeVideoPoint(Offset normalized, Rect videoRect) {
    return Offset(
      videoRect.left + normalized.dx * videoRect.width,
      videoRect.top + normalized.dy * videoRect.height,
    );
  }

  Widget _buildDetectionAreaOverlay(Size containerSize) {
    final videoRect = _videoContentRect(containerSize);
    final screenPoints = _detectionAreaPolygon
        .map((point) => _denormalizeVideoPoint(point, videoRect))
        .toList(growable: false);

    return Positioned.fill(
      child: Stack(
        children: [
          Positioned.fromRect(
            rect: videoRect,
            child: IgnorePointer(
              ignoring: _isEditingDetectionArea,
              child: CustomPaint(
                painter: _DetectionAreaPainter(
                  points: screenPoints
                      .map(
                        (point) => Offset(
                          point.dx - videoRect.left,
                          point.dy - videoRect.top,
                        ),
                      )
                      .toList(growable: false),
                  isComplete: _detectionAreaPolygon.length >= 3,
                ),
              ),
            ),
          ),
          if (_isEditingDetectionArea)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTapUp: (details) {
                  final normalized = _normalizeVideoPoint(
                    details.localPosition,
                    containerSize,
                  );
                  if (normalized == null) return;
                  setState(() => _detectionAreaPolygon.add(normalized));
                },
              ),
            ),
          if (_isEditingDetectionArea)
            Positioned(
              left: videoRect.left + 12,
              bottom: containerSize.height - videoRect.bottom + 12,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: Colors.orange.withValues(alpha: 0.5),
                    ),
                  ),
                  child: const Text(
                    'Клик по видео добавляет точку',
                    style: TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ),
              ),
            ),
          for (var i = 0; i < screenPoints.length; i++)
            Positioned(
              left: screenPoints[i].dx - 11,
              top: screenPoints[i].dy - 11,
              child: _DetectionAreaHandle(
                index: i,
                enabled: _isEditingDetectionArea,
                onDrag: (delta) {
                  final current = screenPoints[i] + delta;
                  final normalized = _normalizeVideoPoint(
                    current,
                    containerSize,
                  );
                  if (normalized == null) return;
                  setState(() => _detectionAreaPolygon[i] = normalized);
                },
              ),
            ),
        ],
      ),
    );
  }

  // Панель управления (вертикальная для десктопа)
  Widget _buildControlPanelVertical() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Кнопка Онлайн
          _buildControlButton(
            icon: Icons.fiber_manual_record,
            label: 'Онлайн',
            onPressed: _startLiveVideo,
            isActive: _isLive,
            activeColor: Colors.red,
          ),
          const SizedBox(height: 12),
          // Кнопка Движения
          _buildControlButton(
            icon: Icons.event,
            label: 'Движения',
            onPressed: _openEventsList,
            //badgeCount: _motionEvents.length,
          ),
          const SizedBox(height: 12),
          // Кнопка PiP
          _buildControlButton(
            icon: Icons.picture_in_picture_alt,
            label: 'PiP',
            onPressed: _enterPipMode,
          ),
          const SizedBox(height: 12),
          // Скорость воспроизведения
          _buildSpeedControl(),

          // Управление таймлайном (влево, вправо, зум) перенесено в header таймлайна
          // Навигация по событиям остается только в нижней панели таймлайна
        ],
      ),
    );
  }

  // Рендеринг таймлайна (только AdvancedTimeline)
  Widget _buildTimelineWidget() {
    // Преобразуем данные в формат advanced timeline
    // Строим карты цветов из timeline_events (colorHex с бэка)
    final recColorByStart = {
      for (final e in _timelineRecordings) e.dateStart: e.colorHex,
    };
    final motColorByStart = {
      for (final e in _timelineMotionEvents) e.dateStart: e.colorHex,
    };

    final recordingSegments = _recordings.map((rec) {
      return TimelineSegment.fromRecording(
        start: rec.start,
        end: rec.end,
        path: rec.path,
        analyzed: rec.analyzed,
        color: recColorByStart[rec.start] ?? rec.colorHex,
      );
    }).toList();

    final filteredTimelineMotionEvents = _getFilteredMotionEventsFromSource(
      _motionEvents,
    );
    final motionSegments = filteredTimelineMotionEvents.map((event) {
      return TimelineSegment.fromMotionEvent(
        start: event.start,
        end: event.end,
        eventId: event.id,
        color: motColorByStart[event.start] ?? event.colorHex,
      );
    }).toList();

    final filteredTimelineDetections = _limitRenderedDetections(
      _getFilteredDetections(_detections),
    );
    final detectionSegments = filteredTimelineDetections.map((detection) {
      return TimelineSegment.fromDetection(
        id: detection.id ?? 0,
        timestamp: detection.timestamp,
        endTimestamp: detection.endTimestamp,
        detectionType: detection.type ?? 'Объект',
        color: detection.colorHex,
        confidence: detection.confidence ?? 0,
      );
    }).toList();

    final tracks = [
      TimelineTrack.recordings(segments: recordingSegments),
      TimelineTrack.motion(segments: motionSegments),
      if (detectionSegments.isNotEmpty)
        TimelineTrack.detections(segments: detectionSegments),
    ];

    // Определяем initial center
    DateTime? initialCenter;
    if (_isLive) {
      initialCenter = DateTime.now();
    } else if (_currentArchiveTimestamp != null) {
      initialCenter = DateTime.fromMillisecondsSinceEpoch(
        _currentArchiveTimestamp! * 1000,
      );
    }

    return ValueListenableBuilder<DateTime?>(
      valueListenable: _playbackCursorNotifier,
      builder: (context, cursorTime, _) => AdvancedTimelineWidget(
        key: _timelineKey,
        tracks: tracks,
        initialCenter: initialCenter,
        initialZoom: 0.2, // LOD уровень 5 (veryHigh) - максимальная детализация
        currentPlaybackTime: cursorTime,
        onSegmentClick: (segment) {
          // Логируем для отладки, но НЕ вызываем _playArchive здесь
          // т.к. onTimeClick вызывается сразу после с точным временем
          appLog(
            '🎯 Segment clicked (ignored): timestamp = ${segment.range.startTimestamp}',
          );
          appLog(
            '🎯 Segment range: ${segment.range.start} - ${segment.range.end}',
          );
        },
        onTimeClick: (time) async {
          // При клике на таймлайн - переходим к точному времени клика
          final timestamp = time.millisecondsSinceEpoch ~/ 1000;
          appLog('🎯 Time clicked: timestamp = $timestamp, date = $time');
          final started = await _playArchive(timestamp);
          if (started) {
            // Небольшая задержка для инициализации плеера, потом прокручиваем таймлайн
            await Future.delayed(const Duration(milliseconds: 500));
            _scrollTimelineToTime(timestamp);
          }
        },
        // Навигация по событиям
        onPrevious: _goToPreviousEvent,
        onNext: _goToNextEvent,
        canGoPrevious: _canGoPreviousEvent,
        canGoNext: _canGoNextEvent,
        // Кнопки управления
        onLive: _startLiveVideo,
        onEvents: _openEventsList,
        onSpeed: _showSpeedMenu,
        onDownload: _showDownloadDialog,
        // Временно скрыто по правкам: кнопка вызова аналитики на таймлайне.
        // onAnalytics: _showAnalyticsDialog,
        isLive: _isLive,
        isEventsOpen: _showEventsPanel,
        eventsCount: _panelMotionEvents.length,
        speedLabel: _supportsSeek ? '${_playbackSpeed}x' : 'LIVE',
        onToggleMinimap: _toggleMinimap,
        isMiniMapVisible: _showMinimap,
        onToggleCollapsed: _toggleTimelineCollapsed,
        isCollapsed: _isTimelineCollapsed,
        cameraId: widget.recorder.camera.id,
      ),
    );
  }

  // Панель событий справа (для десктопа)
  Widget _buildEventsPanel() {
    return Container(
      color: const Color(0xFF1a1a1a),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(10, 6, 8, 8),
            decoration: const BoxDecoration(
              color: Color(0xFF141414),
              border: Border(bottom: BorderSide(color: Colors.white12)),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            ..._selectedCameraIds.map(
                              (cameraId) => _buildSelectedCameraChip(cameraId),
                            ),
                            _buildAddCameraChip(),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      icon: Icon(
                        _isFiltersExpanded ? Icons.tune : Icons.tune_outlined,
                        color: Colors.white54,
                        size: 18,
                      ),
                      onPressed: () {
                        setState(
                          () => _isFiltersExpanded = !_isFiltersExpanded,
                        );
                      },
                      tooltip: _isFiltersExpanded
                          ? 'Скрыть фильтры'
                          : 'Показать фильтры',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.close,
                        color: Colors.white54,
                        size: 18,
                      ),
                      onPressed: () => setState(() => _showEventsPanel = false),
                      tooltip: 'Закрыть',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                    ),
                  ],
                ),
                if (!_isFiltersExpanded) ...[
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _eventsPanelTab == 0
                          ? 'Период: ${_panelDateRangeLabel()}'
                          : [
                              _panelDateRangeLabel(),
                              if (_detectionTypeFilter != null)
                                'тип: $_detectionTypeFilter',
                              'порог: ${(_detectionMinConfidence * 100).round()}%',
                              if (_detectionAreaPolygon.length >= 3)
                                'область: ${(_detectionAreaOverlapThreshold * 100).round()}%',
                            ].join('  •  '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white38,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          Container(
            decoration: const BoxDecoration(
              color: Color(0xFF111111),
              border: Border(bottom: BorderSide(color: Colors.white12)),
            ),
            child: Row(
              children: [
                // Вкладка События
                Expanded(
                  child: InkWell(
                    onTap: () => setState(() => _eventsPanelTab = 0),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: _eventsPanelTab == 0
                                ? Colors.green
                                : Colors.transparent,
                            width: 2,
                          ),
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.motion_photos_on,
                            color: _eventsPanelTab == 0
                                ? Colors.green
                                : Colors.white54,
                            size: 18,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Движения',
                            style: TextStyle(
                              color: _eventsPanelTab == 0
                                  ? Colors.white
                                  : Colors.white54,
                              fontSize: 13,
                              fontWeight: _eventsPanelTab == 0
                                  ? FontWeight.w500
                                  : FontWeight.normal,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '${_panelMotionEvents.length}',
                            style: TextStyle(
                              color: _eventsPanelTab == 0
                                  ? Colors.green
                                  : Colors.white38,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                // Вкладка Детекции
                Expanded(
                  child: InkWell(
                    onTap: () => setState(() => _eventsPanelTab = 1),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: _eventsPanelTab == 1
                                ? Colors.orange
                                : Colors.transparent,
                            width: 2,
                          ),
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.visibility,
                            color: _eventsPanelTab == 1
                                ? Colors.orange
                                : Colors.white54,
                            size: 18,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Детекции',
                            style: TextStyle(
                              color: _eventsPanelTab == 1
                                  ? Colors.white
                                  : Colors.white54,
                              fontSize: 13,
                              fontWeight: _eventsPanelTab == 1
                                  ? FontWeight.w500
                                  : FontWeight.normal,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '${_panelDetections.length}',
                            style: TextStyle(
                              color: _eventsPanelTab == 1
                                  ? Colors.orange
                                  : Colors.white38,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_isFiltersExpanded) _buildEventsPanelFilters(),
          if (_isPanelRefreshing)
            const LinearProgressIndicator(
              minHeight: 2,
              backgroundColor: Colors.transparent,
              color: Colors.orange,
            ),
          // Контент вкладки
          Expanded(
            child: _eventsPanelTab == 0
                ? _buildMotionEventsList()
                : _buildDetectionsList(),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectedCameraChip(int cameraId) {
    final isActive = cameraId == _focusedCameraId;
    final canRemove = _selectedCameraIds.length > 1;
    final accentColor = _cameraAccentColor(cameraId);
    final useAccent = _hasMultiCameraSelection;
    return SizedBox(
      height: 32,
      child: InputChip(
        label: Text(
          _cameraNameById(cameraId),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        selected: isActive,
        onPressed: isActive
            ? null
            : () {
                if (_isMosaicMode) {
                  unawaited(_focusCameraInMosaic(cameraId));
                  return;
                }
                final recorder = _findRecorderById(cameraId);
                if (recorder != null) {
                  unawaited(
                    _openCameraContext(
                      recorder,
                      selectedCameraIds: _selectedCameraIds,
                    ),
                  );
                }
              },
        onDeleted: canRemove
            ? () => _removeCameraFromSelection(cameraId)
            : null,
        deleteIcon: const Icon(Icons.close, size: 16),
        labelStyle: TextStyle(
          color: isActive ? Colors.white : Colors.white70,
          fontSize: 12,
        ),
        selectedColor: useAccent
            ? accentColor.withValues(alpha: 0.24)
            : Colors.blue.withValues(alpha: 0.24),
        backgroundColor: useAccent
            ? accentColor.withValues(alpha: isActive ? 0.18 : 0.08)
            : Colors.white10,
        side: BorderSide(
          color: useAccent
              ? accentColor.withValues(alpha: isActive ? 0.9 : 0.5)
              : (isActive ? Colors.blueAccent : Colors.white24),
          width: useAccent ? 1.2 : 1,
        ),
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
    );
  }

  Widget _buildAddCameraChip() {
    return SizedBox(
      height: 32,
      child: ActionChip(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        avatar: Container(
          width: 18,
          height: 18,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.08),
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.add_rounded, size: 14, color: Colors.white70),
        ),
        label: SizedBox.shrink(),
        labelPadding: EdgeInsets.zero,

        onPressed: _openMultiCameraSearchDialog,
        backgroundColor: Colors.white10,
        side: const BorderSide(color: Colors.white24),
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
    );
  }

  Widget _buildEventsPanelFilters() {
    final detectionTypes = _getDetectionTypes();
    final isDetectionsTab = _eventsPanelTab == 1;
    final activeTotal = isDetectionsTab
        ? _panelDetections.length
        : _panelMotionEvents.length;
    final filteredTotal = isDetectionsTab
        ? _getFilteredDetections().length
        : _getFilteredMotionEvents().length;
    final renderedDetectionsTotal = isDetectionsTab
        ? math.min(filteredTotal, _maxRenderedDetections)
        : filteredTotal;
    final isCustomMode = _panelDatePreset == _PanelDatePreset.custom;

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: const BoxDecoration(
        color: Color(0xFF141414),
        border: Border(bottom: BorderSide(color: Colors.white12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1A1A1A),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isCustomMode
                          ? Colors.blue.withValues(alpha: 0.34)
                          : Colors.orange.withValues(alpha: 0.34),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: isCustomMode
                            ? _buildPanelDateActionButton(
                                value: _panelDateRangeLabel(),
                                accentColor: Colors.blue,
                                onTap: _openPanelCustomRangeDialog,
                              )
                            : _buildPanelDateActionButton(
                                value: _panelDateRangeLabel(),
                                accentColor: Colors.orange,
                                onTap: _openPanelPresetDialog,
                              ),
                      ),
                      const SizedBox(width: 6),
                      _buildPanelDateModeIconButton(
                        tooltip: 'Готовый пресет',
                        icon: Icons.schedule_outlined,
                        active: !isCustomMode,
                        accentColor: Colors.orange,
                        onTap: () {
                          if (_panelDatePreset == _PanelDatePreset.custom) {
                            _applyPanelDatePreset(_PanelDatePreset.all);
                          }
                        },
                      ),
                      const SizedBox(width: 4),
                      _buildPanelDateModeIconButton(
                        tooltip: 'Свой интервал',
                        icon: Icons.edit_calendar_outlined,
                        active: isCustomMode,
                        accentColor: Colors.blue,
                        onTap: () {
                          if (!isCustomMode) {
                            _openPanelCustomRangeDialog();
                          } else {
                            _openPanelCustomRangeDialog();
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ),
              if (_panelDateRange != null)
                TextButton(
                  onPressed: () => setState(() {
                    _panelDateRange = null;
                    _panelDatePreset = _PanelDatePreset.all;
                  }),
                  child: const Text(
                    'Сбросить период',
                    style: TextStyle(fontSize: 11),
                  ),
                ),
              IconButton(
                onPressed: () {
                  setState(() {
                    if (isDetectionsTab) {
                      _detectionsSortNewestFirst = !_detectionsSortNewestFirst;
                    } else {
                      _motionSortNewestFirst = !_motionSortNewestFirst;
                    }
                  });
                },
                tooltip: 'Сортировка',
                icon: Icon(
                  (isDetectionsTab
                          ? _detectionsSortNewestFirst
                          : _motionSortNewestFirst)
                      ? Icons.arrow_downward
                      : Icons.arrow_upward,
                  color: Colors.white70,
                ),
              ),
            ],
          ),
          if (isDetectionsTab) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF2a2a2a),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String?>(
                        value: _detectionTypeFilter,
                        isExpanded: true,
                        dropdownColor: const Color(0xFF2a2a2a),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                        icon: const Icon(
                          Icons.arrow_drop_down,
                          color: Colors.white54,
                        ),
                        items: [
                          const DropdownMenuItem<String?>(
                            value: null,
                            child: Text('Все типы'),
                          ),
                          ...detectionTypes.map(
                            (type) => DropdownMenuItem<String?>(
                              value: type,
                              child: Text(type),
                            ),
                          ),
                        ],
                        onChanged: (value) {
                          setState(() => _detectionTypeFilter = value);
                        },
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Row(
                  children: [
                    const Icon(Icons.verified, color: Colors.white38, size: 16),
                    const SizedBox(width: 6),
                    const Text(
                      'от',
                      style: TextStyle(color: Colors.white38, fontSize: 11),
                    ),
                    const SizedBox(width: 4),
                    _buildConfidenceStepButton(
                      icon: Icons.remove,
                      onTap: () => _adjustDetectionConfidence(-1),
                    ),
                    const SizedBox(width: 4),
                    SizedBox(
                      width: 60,
                      //height: 24,
                      child: TextField(
                        controller: _confidenceController,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                        decoration: InputDecoration(
                          suffixText: '%',
                          suffixStyle: const TextStyle(
                            color: Colors.white54,
                            fontSize: 10,
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                          ),
                          isDense: true,
                          filled: true,
                          fillColor: Colors.white12,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(4),
                            borderSide: BorderSide.none,
                          ),
                        ),
                        onSubmitted: (value) {
                          final percent = int.tryParse(value);
                          if (percent != null) {
                            final clamped = percent.clamp(0, 100);
                            setState(
                              () => _detectionMinConfidence = clamped / 100,
                            );
                            _confidenceController.text = clamped.toString();
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 4),
                    _buildConfidenceStepButton(
                      icon: Icons.add,
                      onTap: () => _adjustDetectionConfidence(1),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      setState(() {
                        _isEditingDetectionArea = !_isEditingDetectionArea;
                      });
                    },
                    icon: Icon(
                      _isEditingDetectionArea ? Icons.check : Icons.crop_free,
                      size: 16,
                    ),
                    label: Text(
                      _detectionAreaPolygon.length >= 3
                          ? 'Область: ${_detectionAreaPolygon.length} точ.'
                          : 'Область',
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _detectionAreaPolygon.length >= 3
                          ? Colors.orange
                          : Colors.white70,
                      side: BorderSide(
                        color: _detectionAreaPolygon.length >= 3
                            ? Colors.orange.withValues(alpha: 0.65)
                            : Colors.white24,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: const Size(0, 34),
                      textStyle: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _buildPanelDateModeIconButton(
                  tooltip: 'Убрать последнюю точку',
                  icon: Icons.undo,
                  active: false,
                  accentColor: Colors.orange,
                  onTap: _detectionAreaPolygon.isEmpty
                      ? null
                      : () =>
                            setState(() => _detectionAreaPolygon.removeLast()),
                ),
                const SizedBox(width: 4),
                _buildPanelDateModeIconButton(
                  tooltip: 'Сбросить область',
                  icon: Icons.clear,
                  active: false,
                  accentColor: Colors.orange,
                  onTap: _detectionAreaPolygon.isEmpty
                      ? null
                      : () => setState(() {
                          _detectionAreaPolygon.clear();
                          _isEditingDetectionArea = false;
                        }),
                ),
              ],
            ),
            if (_detectionAreaPolygon.length >= 3) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  const Icon(Icons.select_all, color: Colors.white38, size: 16),
                  const SizedBox(width: 6),
                  const Text(
                    'перекрытие',
                    style: TextStyle(color: Colors.white38, fontSize: 11),
                  ),
                  const SizedBox(width: 8),
                  _buildConfidenceStepButton(
                    icon: Icons.remove,
                    onTap: () => _adjustDetectionAreaOverlap(-5),
                  ),
                  const SizedBox(width: 6),
                  SizedBox(
                    width: 44,
                    child: Text(
                      '${(_detectionAreaOverlapThreshold * 100).round()}%',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  _buildConfidenceStepButton(
                    icon: Icons.add,
                    onTap: () => _adjustDetectionAreaOverlap(5),
                  ),
                ],
              ),
            ],
          ],
          if (activeTotal != filteredTotal ||
              _detectionTypeFilter != null ||
              _panelDateRange != null ||
              (isDetectionsTab && _detectionAreaPolygon.length >= 3) ||
              (isDetectionsTab && filteredTotal > _maxRenderedDetections) ||
              (isDetectionsTab && _detectionMinConfidence > 0))
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                isDetectionsTab && filteredTotal > _maxRenderedDetections
                    ? 'Показано: $renderedDetectionsTotal из $filteredTotal по фильтру, всего $activeTotal'
                    : 'Показано: $filteredTotal из $activeTotal',
                style: const TextStyle(color: Colors.white38, fontSize: 11),
              ),
            ),
        ],
      ),
    );
  }

  // Список событий движения
  Widget _buildMotionEventsList() {
    final items = _getFilteredMotionEvents();

    if (items.isEmpty) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.event_busy, color: Colors.white38, size: 48),
            SizedBox(height: 8),
            Text(
              'Нет событий',
              style: TextStyle(color: Colors.white38, fontSize: 14),
            ),
          ],
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(8),
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, index) => _buildEventCard(items[index]),
    );
  }

  // Список детекций
  // Получить уникальные типы детекций для фильтра
  List<String> _getDetectionTypes() {
    final types = _panelDetections
        .map((d) => d.type)
        .where((t) => t != null && t.isNotEmpty)
        .cast<String>()
        .toSet()
        .toList();
    types.sort();
    return types;
  }

  // Отфильтрованные и отсортированные детекции
  List<Detection> _getFilteredDetections([List<Detection>? source]) {
    var filtered = (source ?? _panelDetections).toList();

    // Фильтр по дате
    if (_panelDateRange != null) {
      final startTs = _panelDateRange!.start.millisecondsSinceEpoch ~/ 1000;
      final endTs = _panelDateRange!.end.millisecondsSinceEpoch ~/ 1000;
      filtered = filtered
          .where((d) => d.timestamp >= startTs && d.timestamp <= endTs)
          .toList();
    }

    // Фильтр по типу
    if (_detectionTypeFilter != null) {
      filtered = filtered.where((d) => d.type == _detectionTypeFilter).toList();
    }

    // Фильтр по минимальной уверенности
    if (_detectionMinConfidence > 0) {
      filtered = filtered
          .where((d) => (d.confidence ?? 0) >= _detectionMinConfidence)
          .toList();
    }

    if (_detectionAreaPolygon.length >= 3) {
      final coordinateSize = _detectionCoordinateSize([
        ..._panelDetections,
        ..._detections,
      ]);
      filtered = filtered
          .where(
            (detection) =>
                _isDetectionInsideSelectedArea(detection, coordinateSize),
          )
          .toList(growable: false);
    }

    // Сортировка
    filtered.sort(
      (a, b) => _detectionsSortNewestFirst
          ? b.timestamp.compareTo(a.timestamp)
          : a.timestamp.compareTo(b.timestamp),
    );

    return filtered;
  }

  List<Detection> _limitRenderedDetections(List<Detection> detections) {
    if (detections.length <= _maxRenderedDetections) return detections;

    final latest = detections.toList(growable: false)
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    final limited = latest.take(_maxRenderedDetections).toList(growable: false);
    limited.sort(
      (a, b) => _detectionsSortNewestFirst
          ? b.timestamp.compareTo(a.timestamp)
          : a.timestamp.compareTo(b.timestamp),
    );
    return limited;
  }

  Widget _buildDetectionsRenderLimitNotice(int totalFiltered) {
    if (totalFiltered <= _maxRenderedDetections) {
      return const SizedBox.shrink();
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.orange.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.orange.withValues(alpha: 0.35)),
      ),
      child: Text(
        'Показаны последние $_maxRenderedDetections из $totalFiltered. Уточните фильтр, чтобы увидеть меньше элементов.',
        style: const TextStyle(color: Colors.white70, fontSize: 11),
      ),
    );
  }

  Size? _detectionCoordinateSize(List<Detection> detections) {
    // Временный размер картинки, относительно которой сервер отдает x1/y1/x2/y2.
    // Проверено по detection_pic: [DETECTION_IMAGE_SIZE] size=864x480.
    // Правильное решение — получать эти размеры из API вместе с детекциями.
    return const Size(864, 480);
  }

  bool _isDetectionInsideSelectedArea(
    Detection detection,
    Size? coordinateSize,
  ) {
    final x1 = detection.x1;
    final x2 = detection.x2;
    final y1 = detection.y1;
    final y2 = detection.y2;
    if (x1 == null || x2 == null || y1 == null || y2 == null) return false;

    if (coordinateSize == null ||
        coordinateSize.width <= 0 ||
        coordinateSize.height <= 0) {
      return false;
    }

    final point = Offset(
      (math.min(x1, x2) / coordinateSize.width).clamp(0.0, 1.0),
      (math.min(y1, y2) / coordinateSize.height).clamp(0.0, 1.0),
    );
    final bottomRight = Offset(
      (math.max(x1, x2) / coordinateSize.width).clamp(0.0, 1.0),
      (math.max(y1, y2) / coordinateSize.height).clamp(0.0, 1.0),
    );
    final bbox = Rect.fromLTRB(
      point.dx,
      point.dy,
      bottomRight.dx,
      bottomRight.dy,
    );
    final overlap = _normalizedPolygonRectOverlap(_detectionAreaPolygon, bbox);
    return overlap >= _detectionAreaOverlapThreshold;
  }

  double _normalizedPolygonRectOverlap(List<Offset> polygon, Rect rect) {
    final bboxArea = rect.width * rect.height;
    if (polygon.length < 3 || bboxArea <= 0) return 0;

    final clipped = _clipPolygonToRect(polygon, rect);
    final intersectionArea = _polygonArea(clipped);
    return (intersectionArea / bboxArea).clamp(0.0, 1.0);
  }

  List<Offset> _clipPolygonToRect(List<Offset> polygon, Rect rect) {
    var output = polygon;
    output = _clipPolygon(
      output,
      (point) => point.dx >= rect.left,
      (start, end) => _lineIntersectionAtX(start, end, rect.left),
    );
    output = _clipPolygon(
      output,
      (point) => point.dx <= rect.right,
      (start, end) => _lineIntersectionAtX(start, end, rect.right),
    );
    output = _clipPolygon(
      output,
      (point) => point.dy >= rect.top,
      (start, end) => _lineIntersectionAtY(start, end, rect.top),
    );
    output = _clipPolygon(
      output,
      (point) => point.dy <= rect.bottom,
      (start, end) => _lineIntersectionAtY(start, end, rect.bottom),
    );
    return output;
  }

  List<Offset> _clipPolygon(
    List<Offset> polygon,
    bool Function(Offset point) isInside,
    Offset Function(Offset start, Offset end) intersect,
  ) {
    if (polygon.isEmpty) return const [];

    final output = <Offset>[];
    var start = polygon.last;
    var startInside = isInside(start);

    for (final end in polygon) {
      final endInside = isInside(end);
      if (endInside) {
        if (!startInside) output.add(intersect(start, end));
        output.add(end);
      } else if (startInside) {
        output.add(intersect(start, end));
      }
      start = end;
      startInside = endInside;
    }
    return output;
  }

  Offset _lineIntersectionAtX(Offset start, Offset end, double x) {
    final dx = end.dx - start.dx;
    if (dx.abs() < 1e-12) return Offset(x, start.dy);
    final t = (x - start.dx) / dx;
    return Offset(x, start.dy + (end.dy - start.dy) * t);
  }

  Offset _lineIntersectionAtY(Offset start, Offset end, double y) {
    final dy = end.dy - start.dy;
    if (dy.abs() < 1e-12) return Offset(start.dx, y);
    final t = (y - start.dy) / dy;
    return Offset(start.dx + (end.dx - start.dx) * t, y);
  }

  double _polygonArea(List<Offset> polygon) {
    if (polygon.length < 3) return 0;
    var area = 0.0;
    for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
      area += (polygon[j].dx + polygon[i].dx) * (polygon[j].dy - polygon[i].dy);
    }
    return area.abs() / 2;
  }

  List<MotionEvent> _getFilteredMotionEventsFromSource(
    List<MotionEvent> source,
  ) {
    var filtered = source.toList();
    if (_panelDateRange != null) {
      final startTs = _panelDateRange!.start.millisecondsSinceEpoch ~/ 1000;
      final endTs = _panelDateRange!.end.millisecondsSinceEpoch ~/ 1000;
      filtered = filtered
          .where((event) => event.start >= startTs && event.start <= endTs)
          .toList();
    }

    filtered.sort(
      (a, b) => _motionSortNewestFirst
          ? b.start.compareTo(a.start)
          : a.start.compareTo(b.start),
    );

    return filtered;
  }

  List<_PanelMotionEvent> _getFilteredMotionEvents() {
    var filtered = _panelMotionEvents.toList();
    if (_panelDateRange != null) {
      final startTs = _panelDateRange!.start.millisecondsSinceEpoch ~/ 1000;
      final endTs = _panelDateRange!.end.millisecondsSinceEpoch ~/ 1000;
      filtered = filtered
          .where(
            (item) => item.event.start >= startTs && item.event.start <= endTs,
          )
          .toList();
    }

    filtered.sort(
      (a, b) => _motionSortNewestFirst
          ? b.event.start.compareTo(a.event.start)
          : a.event.start.compareTo(b.event.start),
    );
    return filtered;
  }

  String _panelDateRangeLabel() {
    if (_panelDatePreset != _PanelDatePreset.custom) {
      return _panelPresetSummaryLabel(_panelDatePreset);
    }
    if (_panelDateRange == null) return 'Все';
    final start = DateFormat('dd.MM.yyyy HH:mm').format(_panelDateRange!.start);
    final end = DateFormat('dd.MM.yyyy HH:mm').format(_panelDateRange!.end);
    return '$start - $end';
  }

  List<_PanelDatePreset> get _panelPresetOptions => const [
    _PanelDatePreset.all,
    _PanelDatePreset.last1h,
    _PanelDatePreset.last3h,
    _PanelDatePreset.last6h,
    _PanelDatePreset.last12h,
    _PanelDatePreset.last24h,
    _PanelDatePreset.last3d,
    _PanelDatePreset.last5d,
    _PanelDatePreset.last7d,
  ];

  String _panelPresetLabel(_PanelDatePreset preset) {
    switch (preset) {
      case _PanelDatePreset.all:
        return 'Все';
      case _PanelDatePreset.last1h:
        return 'Последний час';
      case _PanelDatePreset.last3h:
        return 'Последние 3 часа';
      case _PanelDatePreset.last6h:
        return 'Последние 6 часов';
      case _PanelDatePreset.last12h:
        return 'Последние 12 часов';
      case _PanelDatePreset.last24h:
        return 'Последние 24 часа';
      case _PanelDatePreset.last3d:
        return 'Последние 3 дня';
      case _PanelDatePreset.last5d:
        return 'Последние 5 дней';
      case _PanelDatePreset.last7d:
        return 'Последние 7 дней';
      case _PanelDatePreset.custom:
        return 'Свой интервал';
    }
  }

  String _panelPresetSummaryLabel(_PanelDatePreset preset) {
    if (preset == _PanelDatePreset.all) {
      return _panelPresetLabel(preset);
    }
    if (_panelDatePresetAnchor == _PanelDatePresetAnchor.now) {
      return _panelPresetLabel(preset);
    }
    final prefix =
        _panelDatePresetDirection == _PanelDatePresetDirection.forward
        ? 'После курсора'
        : 'До курсора';
    return '$prefix • ${_panelPresetShortLabel(preset)}';
  }

  String _panelPresetShortLabel(_PanelDatePreset preset) {
    switch (preset) {
      case _PanelDatePreset.last1h:
        return '1 час';
      case _PanelDatePreset.last3h:
        return '3 часа';
      case _PanelDatePreset.last6h:
        return '6 часов';
      case _PanelDatePreset.last12h:
        return '12 часов';
      case _PanelDatePreset.last24h:
        return '24 часа';
      case _PanelDatePreset.last3d:
        return '3 дня';
      case _PanelDatePreset.last5d:
        return '5 дней';
      case _PanelDatePreset.last7d:
        return '7 дней';
      case _PanelDatePreset.all:
        return 'Все';
      case _PanelDatePreset.custom:
        return 'Свой интервал';
    }
  }

  Duration? _panelPresetDuration(_PanelDatePreset preset) {
    switch (preset) {
      case _PanelDatePreset.all:
      case _PanelDatePreset.custom:
        return null;
      case _PanelDatePreset.last1h:
        return const Duration(hours: 1);
      case _PanelDatePreset.last3h:
        return const Duration(hours: 3);
      case _PanelDatePreset.last6h:
        return const Duration(hours: 6);
      case _PanelDatePreset.last12h:
        return const Duration(hours: 12);
      case _PanelDatePreset.last24h:
        return const Duration(hours: 24);
      case _PanelDatePreset.last3d:
        return const Duration(days: 3);
      case _PanelDatePreset.last5d:
        return const Duration(days: 5);
      case _PanelDatePreset.last7d:
        return const Duration(days: 7);
    }
  }

  DateTime _panelPresetAnchorTime() {
    if (_panelDatePresetAnchor == _PanelDatePresetAnchor.cursor) {
      if (_currentArchiveTimestamp != null) {
        return DateTime.fromMillisecondsSinceEpoch(
          _currentArchiveTimestamp! * 1000,
        );
      }
      if (widget.initialTimestamp != null) {
        return DateTime.fromMillisecondsSinceEpoch(
          widget.initialTimestamp! * 1000,
        );
      }
    }
    return DateTime.now();
  }

  void _applyPanelDatePreset(_PanelDatePreset preset) {
    final anchor = _panelPresetAnchorTime();
    DateTimeRange? range;

    switch (preset) {
      case _PanelDatePreset.all:
        range = null;
        break;
      case _PanelDatePreset.last1h:
      case _PanelDatePreset.last3h:
      case _PanelDatePreset.last6h:
      case _PanelDatePreset.last12h:
      case _PanelDatePreset.last24h:
      case _PanelDatePreset.last3d:
      case _PanelDatePreset.last5d:
      case _PanelDatePreset.last7d:
        final duration = _panelPresetDuration(preset)!;
        if (_panelDatePresetAnchor == _PanelDatePresetAnchor.cursor) {
          if (_panelDatePresetDirection == _PanelDatePresetDirection.forward) {
            range = DateTimeRange(start: anchor, end: anchor.add(duration));
          } else {
            range = DateTimeRange(
              start: anchor.subtract(duration),
              end: anchor,
            );
          }
        } else {
          range = DateTimeRange(start: anchor.subtract(duration), end: anchor);
        }
        break;
      case _PanelDatePreset.custom:
        range = _panelDateRange;
        break;
    }

    setState(() {
      _panelDatePreset = preset;
      _panelDateRange = range;
    });
  }

  void _setPanelDateRange({DateTime? start, DateTime? end}) {
    final now = DateTime.now();
    final current =
        _panelDateRange ??
        DateTimeRange(start: now.subtract(const Duration(hours: 24)), end: now);
    var nextStart = start ?? current.start;
    var nextEnd = end ?? current.end;

    if (nextEnd.isBefore(nextStart)) {
      if (start != null) {
        nextEnd = nextStart;
      } else if (end != null) {
        nextStart = nextEnd;
      }
    }

    setState(() {
      _panelDatePreset = _PanelDatePreset.custom;
      _panelDateRange = DateTimeRange(start: nextStart, end: nextEnd);
    });
  }

  Future<void> _openPanelCustomRangeDialog() async {
    final now = DateTime.now();
    final initialRange =
        _panelDateRange ??
        DateTimeRange(start: now.subtract(const Duration(hours: 24)), end: now);
    var draftStart = initialRange.start;
    var draftEnd = initialRange.end;

    await showDialog<void>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1A1A1A),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: Colors.blue.withValues(alpha: 0.28)),
              ),
              titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
              contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              actionsPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              title: const Text(
                'Свой интервал',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              content: SizedBox(
                width: 340,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildPanelDateTimeFilterField(
                      label: 'От',
                      value: draftStart,
                      onChanged: (value) {
                        setDialogState(() {
                          draftStart = value;
                          if (draftEnd.isBefore(draftStart)) {
                            draftEnd = draftStart;
                          }
                        });
                      },
                    ),
                    const SizedBox(height: 8),
                    _buildPanelDateTimeFilterField(
                      label: 'До',
                      value: draftEnd,
                      onChanged: (value) {
                        setDialogState(() {
                          draftEnd = value;
                          if (draftEnd.isBefore(draftStart)) {
                            draftStart = draftEnd;
                          }
                        });
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                if (_panelDateRange != null)
                  TextButton(
                    onPressed: () {
                      Navigator.of(context).pop();
                      setState(() {
                        _panelDateRange = null;
                        _panelDatePreset = _PanelDatePreset.all;
                      });
                    },
                    child: const Text('Сбросить'),
                  ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Отмена'),
                ),
                FilledButton(
                  onPressed: () {
                    Navigator.of(context).pop();
                    _setPanelDateRange(start: draftStart, end: draftEnd);
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.blue,
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('Применить'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _openPanelPresetDialog() async {
    var draftAnchor = _panelDatePresetAnchor;
    var draftDirection = _panelDatePresetDirection;

    await showDialog<void>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1A1A1A),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: Colors.orange.withValues(alpha: 0.28)),
              ),
              titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
              contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              actionsPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              title: const Text(
                'Готовый пресет',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              content: SizedBox(
                width: 340,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildPanelPresetDialogSectionLabel('Точка отсчёта'),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: _buildPanelPresetToggleButton(
                            label: 'Текущее время',
                            active: draftAnchor == _PanelDatePresetAnchor.now,
                            accentColor: Colors.orange,
                            onTap: () {
                              setDialogState(() {
                                draftAnchor = _PanelDatePresetAnchor.now;
                                draftDirection =
                                    _PanelDatePresetDirection.backward;
                              });
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _buildPanelPresetToggleButton(
                            label: 'Позиция курсора',
                            active:
                                draftAnchor == _PanelDatePresetAnchor.cursor,
                            accentColor: Colors.tealAccent,
                            onTap: () {
                              setDialogState(() {
                                draftAnchor = _PanelDatePresetAnchor.cursor;
                              });
                            },
                          ),
                        ),
                      ],
                    ),
                    if (draftAnchor == _PanelDatePresetAnchor.cursor) ...[
                      const SizedBox(height: 12),
                      _buildPanelPresetDialogSectionLabel('Направление'),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: _buildPanelPresetToggleButton(
                              label: 'До курсора',
                              active:
                                  draftDirection ==
                                  _PanelDatePresetDirection.backward,
                              accentColor: Colors.tealAccent,
                              onTap: () {
                                setDialogState(() {
                                  draftDirection =
                                      _PanelDatePresetDirection.backward;
                                });
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _buildPanelPresetToggleButton(
                              label: 'После курсора',
                              active:
                                  draftDirection ==
                                  _PanelDatePresetDirection.forward,
                              accentColor: Colors.tealAccent,
                              onTap: () {
                                setDialogState(() {
                                  draftDirection =
                                      _PanelDatePresetDirection.forward;
                                });
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Курсор: ${DateFormat('dd.MM.yyyy HH:mm').format(_panelPresetAnchorTime())}',
                        style: const TextStyle(
                          color: Colors.white38,
                          fontSize: 11,
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    _buildPanelPresetDialogSectionLabel('Период'),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _panelPresetOptions.map((preset) {
                        final isActive = _panelDatePreset == preset;
                        return _buildPanelPresetChoiceChip(
                          label: _panelPresetLabel(preset),
                          active: isActive,
                          onTap: () {
                            setState(() {
                              _panelDatePresetAnchor = draftAnchor;
                              _panelDatePresetDirection = draftDirection;
                            });
                            Navigator.of(context).pop();
                            _applyPanelDatePreset(preset);
                          },
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Закрыть'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildPanelDateActionButton({
    required String value,
    required Color accentColor,
    VoidCallback? onTap,
  }) {
    final button = Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF2A2A2A),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: accentColor.withValues(alpha: 0.22)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Icon(
            onTap == null ? Icons.arrow_drop_down : Icons.chevron_right,
            color: Colors.white54,
            size: 18,
          ),
        ],
      ),
    );

    if (onTap == null) {
      return button;
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: button,
      ),
    );
  }

  Widget _buildPanelPresetDialogSectionLabel(String label) {
    return Text(
      label,
      style: const TextStyle(
        color: Colors.white54,
        fontSize: 11,
        fontWeight: FontWeight.w600,
      ),
    );
  }

  Widget _buildPanelPresetToggleButton({
    required String label,
    required bool active,
    required Color accentColor,
    required VoidCallback? onTap,
  }) {
    return Material(
      color: active
          ? accentColor.withValues(alpha: 0.18)
          : const Color(0xFF222222),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: active
                  ? accentColor.withValues(alpha: 0.7)
                  : Colors.white12,
            ),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: active ? Colors.white : Colors.white70,
              fontSize: 12,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPanelPresetChoiceChip({
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return Material(
      color: active
          ? Colors.orange.withValues(alpha: 0.18)
          : const Color(0xFF222222),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: active ? Colors.orange : Colors.white12),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: active ? Colors.white : Colors.white70,
              fontSize: 12,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPanelDateModeIconButton({
    required String tooltip,
    required IconData icon,
    required bool active,
    required Color accentColor,
    required VoidCallback? onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: active
            ? accentColor.withValues(alpha: 0.16)
            : Colors.white.withValues(alpha: onTap == null ? 0.02 : 0.04),
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: active
                    ? accentColor.withValues(alpha: 0.65)
                    : Colors.white12,
              ),
            ),
            child: Icon(
              icon,
              size: 16,
              color: active
                  ? accentColor
                  : (onTap == null ? Colors.white24 : Colors.white70),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPanelDateTimeFilterField({
    required String label,
    required DateTime? value,
    required ValueChanged<DateTime> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A1A),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white12),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 24,
            child: Text(
              label,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SmartDateTimeField(
              key: ValueKey(
                '${label}_${value?.millisecondsSinceEpoch ?? 'all'}',
              ),
              mode: DateTimeMode.dateTime,
              initialValue: value,
              style: const TextStyle(color: Colors.white, fontSize: 12),
              segmentHintStyle: const TextStyle(
                color: Colors.white38,
                fontSize: 12,
              ),
              showPickerIcon: true,
              clearable: false,
              firstDate: DateTime(2020),
              lastDate: DateTime.now(),
              dateOrder: DateFieldOrder.dmy,
              dateSeparator: '.',
              timeSeparator: ':',
              onChanged: (newValue) {
                if (newValue != null) {
                  onChanged(newValue);
                }
              },
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: const Color(0xFF2A2A2A),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 10,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide.none,
                ),
                hintText: 'дд.мм.гггг чч:мм',
                hintStyle: const TextStyle(color: Colors.white38, fontSize: 12),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConfidenceStepButton({
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            color: Colors.white12,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Icon(icon, size: 14, color: Colors.white54),
        ),
      ),
    );
  }

  void _adjustDetectionConfidence(int deltaPercent) {
    final newValue = ((_detectionMinConfidence * 100).round() + deltaPercent)
        .clamp(0, 100);
    setState(() {
      _detectionMinConfidence = newValue / 100;
      _confidenceController.text = newValue.toString();
    });
  }

  void _adjustDetectionAreaOverlap(int deltaPercent) {
    final newValue =
        ((_detectionAreaOverlapThreshold * 100).round() + deltaPercent).clamp(
          1,
          100,
        );
    setState(() {
      _detectionAreaOverlapThreshold = newValue / 100;
    });
  }

  Widget _buildDetectionsList() {
    final selectedIds = _normalizeSelectedCameraIds(_selectedCameraIds);
    final isMultiCamera = selectedIds.length > 1;
    final allItems = _panelDetections;
    final filteredItems = _getFilteredDetections(allItems);
    final renderedItems = _limitRenderedDetections(filteredItems);

    if (_eventsPanelGridView && isMultiCamera) {
      return _buildDetectionsColumnGrid(
        renderedItems,
        selectedIds,
        totalFiltered: filteredItems.length,
      );
    }

    if (_eventsPanelGridView) {
      return _buildFilteredDetectionsGrid(
        items: renderedItems,
        allItems: allItems,
        totalFiltered: filteredItems.length,
      );
    }

    return _buildFilteredDetectionsList(
      items: renderedItems,
      allItems: allItems,
      totalFiltered: filteredItems.length,
    );
  }

  Widget _buildFilteredDetectionsList({
    required List<Detection> items,
    required List<Detection> allItems,
    required int totalFiltered,
  }) {
    if (allItems.isEmpty) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.visibility_off, color: Colors.white38, size: 48),
            SizedBox(height: 8),
            Text(
              'Нет детекций',
              style: TextStyle(color: Colors.white38, fontSize: 14),
            ),
            SizedBox(height: 4),
            Text(
              'Создайте запрос аналитики',
              style: TextStyle(color: Colors.white24, fontSize: 12),
            ),
          ],
        ),
      );
    }

    if (items.isEmpty) {
      return const Center(
        child: Text(
          'Нет детекций по фильтру',
          style: TextStyle(color: Colors.white38, fontSize: 14),
        ),
      );
    }

    return Column(
      children: [
        _buildDetectionsRenderLimitNotice(totalFiltered),
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: (_) => false,
            child: ListView.separated(
              padding: const EdgeInsets.all(8),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                return _buildDetectionCard(items[index]);
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFilteredDetectionsGrid({
    required List<Detection> items,
    required List<Detection> allItems,
    required int totalFiltered,
  }) {
    if (allItems.isEmpty) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.visibility_off, color: Colors.white38, size: 48),
            SizedBox(height: 8),
            Text(
              'Нет детекций',
              style: TextStyle(color: Colors.white38, fontSize: 14),
            ),
            SizedBox(height: 4),
            Text(
              'Создайте запрос аналитики',
              style: TextStyle(color: Colors.white24, fontSize: 12),
            ),
          ],
        ),
      );
    }

    if (items.isEmpty) {
      return const Center(
        child: Text(
          'Нет детекций по фильтру',
          style: TextStyle(color: Colors.white38, fontSize: 14),
        ),
      );
    }

    return Column(
      children: [
        _buildDetectionsRenderLimitNotice(totalFiltered),
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: (_) => false,
            child: GridView.builder(
              padding: const EdgeInsets.all(8),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
                mainAxisExtent: 104,
              ),
              itemCount: items.length,
              itemBuilder: (context, index) {
                return _buildDetectionCard(items[index]);
              },
            ),
          ),
        ),
      ],
    );
  }

  /// Таблица детекций по камерам с синхронизацией по времени.
  /// Левый столбец времени зафиксирован, камеры скроллятся горизонтально.
  /// Вертикальный скролл синхронизирован между левым столбцом и телом.
  Widget _buildDetectionsColumnGrid(
    List<Detection> detections,
    List<int> cameraIds, {
    required int totalFiltered,
  }) {
    if (detections.isEmpty) {
      return const Center(
        child: Text(
          'Нет детекций по фильтру',
          style: TextStyle(color: Colors.white38, fontSize: 14),
        ),
      );
    }

    // Шаг слота по плотности данных
    final timestamps = detections.map((d) => d.timestamp).toList()..sort();
    final spanSeconds = timestamps.last - timestamps.first;
    final slotSeconds = spanSeconds <= 3600
        ? 60
        : spanSeconds <= 3 * 3600
        ? 300
        : spanSeconds <= 12 * 3600
        ? 900
        : 3600;

    final firstSlot = (timestamps.first ~/ slotSeconds) * slotSeconds;
    final lastSlot = (timestamps.last ~/ slotSeconds) * slotSeconds;
    final slots = <int>[];
    for (var t = firstSlot; t <= lastSlot; t += slotSeconds) {
      slots.add(t);
    }

    final table = <int, Map<int, List<Detection>>>{
      for (final s in slots) s: {for (final id in cameraIds) id: []},
    };
    for (final d in detections) {
      final slot = (d.timestamp ~/ slotSeconds) * slotSeconds;
      table[slot]?[d.cameraId]?.add(d);
    }

    final nonEmptySlots = slots
        .where((s) => table[s]!.values.any((list) => list.isNotEmpty))
        .toList();

    const timeColWidth = 52.0;
    const camColWidth = 200.0;
    const headerHeight = 40.0;
    const minRowHeight = 112.0;

    // Строим высоты строк заранее (по числу карточек в самой заполненной ячейке)
    final rowHeights = nonEmptySlots.map((slot) {
      final maxCards = cameraIds
          .map((id) => table[slot]![id]?.length ?? 0)
          .fold(0, (a, b) => a > b ? a : b);
      return (maxCards * (minRowHeight + 4)).clamp(
        minRowHeight,
        double.infinity,
      );
    }).toList();

    // Контроллеры вертикального скролла — синхронизируем левый и правый
    final leftVScroll = _detectionTableLeftScroll;
    final rightVScroll = _detectionTableRightScroll;

    String timeLabel(int slot) {
      final t = DateTime.fromMillisecondsSinceEpoch(slot * 1000);
      return slotSeconds < 3600
          ? '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}'
          : '${t.hour.toString().padLeft(2, '0')}:00';
    }

    final tableWidget = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── Левый фиксированный столбец: заголовок + время ──
        SizedBox(
          width: timeColWidth,
          child: Column(
            children: [
              // Угловая ячейка
              Container(
                height: headerHeight,
                decoration: const BoxDecoration(
                  color: Color(0xFF1A1A1A),
                  border: Border(
                    bottom: BorderSide(color: Color(0xFF333333)),
                    right: BorderSide(color: Color(0xFF2A2A2A)),
                  ),
                ),
              ),
              // Ячейки времени
              Expanded(
                child: NotificationListener<ScrollNotification>(
                  onNotification: (n) {
                    if (n is ScrollUpdateNotification &&
                        rightVScroll.hasClients) {
                      rightVScroll.jumpTo(n.metrics.pixels);
                    }
                    return false;
                  },
                  child: ListView.builder(
                    controller: leftVScroll,
                    physics: const ClampingScrollPhysics(),
                    itemCount: nonEmptySlots.length,
                    itemBuilder: (_, i) {
                      final slot = nonEmptySlots[i];
                      return Container(
                        height: rowHeights[i],
                        decoration: const BoxDecoration(
                          color: Color(0xFF1A1A1A),
                          border: Border(
                            bottom: BorderSide(color: Color(0xFF2A2A2A)),
                            right: BorderSide(color: Color(0xFF2A2A2A)),
                          ),
                        ),
                        alignment: Alignment.topCenter,
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          timeLabel(slot),
                          style: const TextStyle(
                            color: Colors.white38,
                            fontSize: 10,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),

        // ── Правая часть: заголовки камер + тело (горизонт. + вертик. скролл) ──
        Expanded(
          child: Column(
            children: [
              // Заголовки камер (липкие сверху)
              Container(
                height: headerHeight,
                decoration: const BoxDecoration(
                  color: Color(0xFF1A1A1A),
                  border: Border(bottom: BorderSide(color: Color(0xFF333333))),
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  controller: _detectionTableHeaderScroll,
                  child: Row(
                    children: cameraIds.map((cameraId) {
                      final name = _cameraNameById(cameraId);
                      final count = detections
                          .where((d) => d.cameraId == cameraId)
                          .length;
                      return Container(
                        width: camColWidth,
                        height: headerHeight,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        decoration: const BoxDecoration(
                          border: Border(
                            left: BorderSide(color: Color(0xFF2A2A2A)),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.videocam,
                              color: Colors.white38,
                              size: 13,
                            ),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                name,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Text(
                              '$count',
                              style: const TextStyle(
                                color: Colors.white38,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),

              // Тело таблицы
              Expanded(
                child: NotificationListener<ScrollNotification>(
                  onNotification: (n) {
                    if (n is ScrollUpdateNotification) {
                      if (n.metrics.axis == Axis.horizontal &&
                          _detectionTableHeaderScroll.hasClients) {
                        _detectionTableHeaderScroll.jumpTo(n.metrics.pixels);
                      }
                      if (n.metrics.axis == Axis.vertical &&
                          leftVScroll.hasClients) {
                        leftVScroll.jumpTo(n.metrics.pixels);
                      }
                    }
                    return false;
                  },
                  child: SingleChildScrollView(
                    controller: rightVScroll,
                    scrollDirection: Axis.vertical,
                    physics: const ClampingScrollPhysics(),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SizedBox(
                        width: camColWidth * cameraIds.length,
                        child: Column(
                          children: List.generate(nonEmptySlots.length, (i) {
                            final slot = nonEmptySlots[i];
                            final rowData = table[slot]!;
                            return SizedBox(
                              height: rowHeights[i],
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: cameraIds.map((cameraId) {
                                  final items = rowData[cameraId] ?? [];
                                  return Container(
                                    width: camColWidth,
                                    height: rowHeights[i],
                                    decoration: const BoxDecoration(
                                      border: Border(
                                        left: BorderSide(
                                          color: Color(0xFF2A2A2A),
                                        ),
                                        bottom: BorderSide(
                                          color: Color(0xFF2A2A2A),
                                        ),
                                      ),
                                    ),
                                    child: items.isEmpty
                                        ? const SizedBox.shrink()
                                        : Padding(
                                            padding: const EdgeInsets.all(4),
                                            child: Column(
                                              children: items
                                                  .map(
                                                    (d) => Padding(
                                                      padding:
                                                          const EdgeInsets.only(
                                                            bottom: 4,
                                                          ),
                                                      child:
                                                          _buildDetectionCard(
                                                            d,
                                                          ),
                                                    ),
                                                  )
                                                  .toList(),
                                            ),
                                          ),
                                  );
                                }).toList(),
                              ),
                            );
                          }),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );

    return Column(
      children: [
        _buildDetectionsRenderLimitNotice(totalFiltered),
        Expanded(child: tableWidget),
      ],
    );
  }

  // Открыть фото в полноэкранном просмотрщике с зумом
  void _openPhotoViewer({
    required int cameraId,
    int? eventId,
    int? detectionId,
    String? title,
  }) {
    FullscreenImageViewer.open(
      context: context,
      child: AuthenticatedImage(
        cameraId: cameraId,
        eventId: eventId,
        detectionId: detectionId,
        fit: BoxFit.contain,
      ),
    );
  }

  // Виджет превью с иконкой увеличения
  // На мобильных - по тапу, на десктопе - при наведении
  Widget _buildZoomablePreview({
    required int cameraId,
    int? eventId,
    int? detectionId,
    String? title,
    Widget? placeholder,
    bool enableDesktopHover = true,
  }) {
    final isDesktop = !ResponsiveHelper.isVerticalLayout(context);

    final imageWidget = Stack(
      fit: StackFit.expand,
      children: [
        if (eventId != null || detectionId != null)
          AuthenticatedImage(
            cameraId: cameraId,
            fit: BoxFit.cover,
            eventId: eventId,
            detectionId: detectionId,
          )
        else if (placeholder != null)
          placeholder,
        // Иконка увеличения (только на мобильных)
        if (!isDesktop)
          Positioned(
            right: 2,
            bottom: 2,
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(4),
              ),
              child: const Icon(
                Icons.open_in_full,
                color: Colors.white70,
                size: 12,
              ),
            ),
          ),
      ],
    );

    if (isDesktop && enableDesktopHover) {
      // Десктоп - показываем увеличенное изображение при наведении
      return _HoverZoomPreview(
        cameraId: cameraId,
        eventId: eventId,
        detectionId: detectionId,
        child: imageWidget,
      );
    }

    // Мобильные - по тапу открываем fullscreen
    return GestureDetector(
      onTap: () => _openPhotoViewer(
        cameraId: cameraId,
        eventId: eventId,
        detectionId: detectionId,
        title: title,
      ),
      child: imageWidget,
    );
  }

  Widget _wrapDesktopHoverPreview({
    required Widget child,
    required int cameraId,
    int? eventId,
    int? detectionId,
  }) {
    final isDesktop = !ResponsiveHelper.isVerticalLayout(context);
    if (!isDesktop || (eventId == null && detectionId == null)) {
      return child;
    }

    return _HoverZoomPreview(
      cameraId: cameraId,
      eventId: eventId,
      detectionId: detectionId,
      child: child,
    );
  }

  // Карточка события для панели
  Widget _buildEventCard(_PanelMotionEvent panelEvent) {
    final event = panelEvent.event;
    final startTime = DateTime.fromMillisecondsSinceEpoch(event.start * 1000);
    final duration = event.end - event.start;
    final isActiveCamera = panelEvent.cameraId == _focusedCameraId;
    final accentColor = _cameraAccentColor(panelEvent.cameraId);
    final useAccent = _hasMultiCameraSelection;
    final durationStr = duration < 60
        ? '$duration сек'
        : '${(duration / 60).floor()} мин ${duration % 60} сек';

    return _wrapDesktopHoverPreview(
      cameraId: panelEvent.cameraId,
      eventId: event.id,
      child: Card(
        key: ValueKey('event_${event.id}'),
        color: useAccent
            ? accentColor.withValues(alpha: isActiveCamera ? 0.12 : 0.06)
            : const Color(0xFF222222),
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(
            color: useAccent
                ? accentColor.withValues(alpha: isActiveCamera ? 0.75 : 0.4)
                : Colors.transparent,
            width: useAccent ? 1.1 : 0,
          ),
        ),
        child: InkWell(
          onTap: () async {
            await _openPanelEventContext(
              cameraId: panelEvent.cameraId,
              timestamp: event.start,
            );
          },
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                // Превью (если есть)
                Container(
                  width: 80,
                  height: 50,
                  decoration: BoxDecoration(
                    color: const Color(0xFF1a1a1a),
                    borderRadius: BorderRadius.circular(4),
                    border: useAccent
                        ? Border.all(color: accentColor.withValues(alpha: 0.35))
                        : null,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: event.id != null
                      ? _buildZoomablePreview(
                          cameraId: panelEvent.cameraId,
                          eventId: event.id,
                          enableDesktopHover: false,
                          title: DateFormat('dd.MM HH:mm:ss').format(
                            DateTime.fromMillisecondsSinceEpoch(
                              event.start * 1000,
                            ),
                          ),
                        )
                      : const Center(
                          child: Icon(
                            Icons.motion_photos_on,
                            color: Colors.green,
                            size: 24,
                          ),
                        ),
                ),
                const SizedBox(width: 8),
                // Информация
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        panelEvent.cameraName,
                        style: TextStyle(
                          color: useAccent
                              ? accentColor.withValues(
                                  alpha: isActiveCamera ? 1 : 0.9,
                                )
                              : Colors.white70,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        DateFormat('dd.MM HH:mm:ss').format(startTime),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        durationStr,
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 11,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.play_circle_outline,
                  color: Colors.green,
                  size: 24,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // Карточка детекции для панели
  Widget _buildDetectionCard(Detection detection) {
    final time = detection.time;
    final typeLabel = detection.type ?? 'Объект';
    final confidenceStr = detection.confidence != null
        ? '${(detection.confidence! * 100).toInt()}%'
        : null;
    final cameraId = detection.cameraId;
    final cameraName = detection.cameraName ?? _cameraNameById(cameraId);
    final isActiveCamera = cameraId == _focusedCameraId;
    final accentColor = _cameraAccentColor(cameraId);
    final useAccent = _hasMultiCameraSelection;

    return _wrapDesktopHoverPreview(
      cameraId: cameraId,
      detectionId: detection.id,
      child: Card(
        key: ValueKey('detection_${detection.id}'),
        color: useAccent
            ? accentColor.withValues(alpha: isActiveCamera ? 0.12 : 0.06)
            : const Color(0xFF222222),
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(
            color: useAccent
                ? accentColor.withValues(alpha: isActiveCamera ? 0.75 : 0.4)
                : Colors.transparent,
            width: useAccent ? 1.1 : 0,
          ),
        ),
        child: InkWell(
          onTap: () async {
            await _openPanelEventContext(
              cameraId: cameraId,
              timestamp: detection.timestamp,
            );
          },
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                // Превью детекции
                Container(
                  width: 80,
                  height: 50,
                  decoration: BoxDecoration(
                    color: const Color(0xFF1a1a1a),
                    borderRadius: BorderRadius.circular(4),
                    border: useAccent
                        ? Border.all(color: accentColor.withValues(alpha: 0.35))
                        : null,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: detection.id != null
                      ? _buildZoomablePreview(
                          cameraId: cameraId,
                          detectionId: detection.id,
                          enableDesktopHover: false,
                          title:
                              '${detection.type ?? "Объект"} ${detection.confidence != null ? "${(detection.confidence! * 100).toInt()}%" : ""}',
                        )
                      : Center(
                          child: Icon(
                            Icons.image_not_supported,
                            color: Colors.white38,
                            size: 24,
                          ),
                        ),
                ),
                const SizedBox(width: 8),
                // Информация
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Тип детекции
                      Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: _getDetectionColor(
                                detection.colorHex ??
                                    _getDetectionColorByType(
                                      detection.className,
                                    ),
                              ),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              typeLabel,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (confidenceStr != null)
                            Flexible(
                              child: Text(
                                confidenceStr,
                                style: const TextStyle(
                                  color: Colors.white38,
                                  fontSize: 10,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.right,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        cameraName,
                        style: TextStyle(
                          color: useAccent
                              ? accentColor.withValues(
                                  alpha: isActiveCamera ? 1 : 0.9,
                                )
                              : Colors.white70,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      // Время
                      if (time != null)
                        Text(
                          DateFormat('dd.MM HH:mm:ss').format(time),
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 11,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.play_circle_outline,
                  color: Colors.orange,
                  size: 24,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // Получить цвет детекции
  Color _getDetectionColor(String? colorStr) {
    if (colorStr == null) return Colors.orange;

    // Пробуем распарсить hex цвет
    if (colorStr.startsWith('#')) {
      try {
        final hex = colorStr.replaceFirst('#', '');
        return Color(int.parse('FF$hex', radix: 16));
      } catch (_) {}
    }

    // Именованные цвета
    switch (colorStr.toLowerCase()) {
      case 'red':
        return Colors.red;
      case 'green':
        return Colors.green;
      case 'blue':
        return Colors.blue;
      case 'yellow':
        return Colors.yellow;
      case 'orange':
        return Colors.orange;
      case 'purple':
        return Colors.purple;
      default:
        return Colors.orange;
    }
  }

  // Получить цвет детекции по типу класса (person, car, etc.)
  String _getDetectionColorByType(String? className) {
    switch (className?.toLowerCase()) {
      case 'person':
        return '#2196F3'; // blue
      case 'car':
        return '#FF9800'; // orange
      case 'truck':
      case 'bus':
        return '#FF5722'; // deep orange
      case 'motorcycle':
      case 'bicycle':
        return '#FFC107'; // amber
      case 'dog':
      case 'cat':
      case 'bird':
      case 'animal':
        return '#4CAF50'; // green
      default:
        return '#9C27B0'; // purple
    }
  }

  // Показать информацию о текущей камере
  void _showCameraInfoDialog() {
    final currentRecorder = _allRecorders.firstWhere(
      (r) => r.camera.id == widget.recorder.camera.id,
      orElse: () => widget.recorder,
    );
    _showCameraInfoDialogFor(currentRecorder);
  }

  // Показать информацию о конкретной камере
  void _showCameraInfoDialogFor(Recorder recorder) {
    if (!mounted) return;

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF222222),
        title: Row(
          children: [
            const Icon(Icons.videocam, color: Colors.blue),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                recorder.camera.name,
                style: const TextStyle(color: Colors.white),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildInfoRow('ID', '${recorder.camera.id}'),
              const Divider(color: Colors.white24),
              _buildInfoRow('IP адрес', recorder.camera.ip),
              _buildInfoRow('PTZ', recorder.camera.ptz ? 'Да' : 'Нет'),
              const Divider(color: Colors.white24),
              _buildInfoSection(
                'Статус записи',
                recorder.status?.emoji ?? '❔',
                recorder.status?.status ?? 'unknown',
                recorder.status?.message,
                'Обновлено: ${recorder.status?.lastUpdate ?? '-'}',
                'Ошибок: ${recorder.status?.errorCount ?? 0}',
              ),
              const Divider(color: Colors.white24),
              _buildInfoSection(
                'ONVIF статус',
                recorder.statusOnvif?.emoji ?? '❔',
                recorder.statusOnvif?.status ?? 'unknown',
                recorder.statusOnvif?.message,
                'Обновлено: ${recorder.statusOnvif?.lastUpdate ?? '-'}',
                'Ошибок: ${recorder.statusOnvif?.errorCount ?? 0}',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Закрыть', style: TextStyle(color: Colors.blue)),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(
              '$label:',
              style: const TextStyle(color: Colors.white70, fontSize: 14),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoSection(
    String title,
    String emoji,
    String status,
    String? message,
    String lastUpdate,
    String errorCount,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 15,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        _buildInfoRow('Статус', '$emoji $status'),
        if (message != null && message.isNotEmpty)
          _buildInfoRow('Сообщение', message),
        Padding(
          padding: const EdgeInsets.only(left: 120, top: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                lastUpdate,
                style: const TextStyle(color: Colors.white60, fontSize: 12),
              ),
              Text(
                errorCount,
                style: const TextStyle(color: Colors.white60, fontSize: 12),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // Показать диалог скачивания архива
  void _showDownloadDialog() async {
    // Используем текущую позицию курсора (или текущее время для онлайна)
    final cursorPosition = _isLive
        ? DateTime.now()
        : DateTime.fromMillisecondsSinceEpoch(_currentArchiveTimestamp! * 1000);

    final result = await showDialog<int>(
      context: context,
      builder: (context) => ActionPeriodDialog(
        apiService: widget.apiService,
        cameraId: widget.recorder.camera.id,
        cameraName: widget.recorder.camera.name,
        currentCursorPosition: cursorPosition,
        actionType: DialogActionType.download,
      ),
    );

    // Если вернулся timestamp - воспроизводим с этого момента
    if (result != null) {
      _playArchive(result);
    }
  }

  // Показать меню выбора скорости
  void _showSpeedMenu(BuildContext buttonContext) {
    final RenderBox button = buttonContext.findRenderObject() as RenderBox;
    final RenderBox overlay =
        Navigator.of(buttonContext).overlay!.context.findRenderObject()
            as RenderBox;
    final RelativeRect position = RelativeRect.fromRect(
      Rect.fromPoints(
        button.localToGlobal(Offset.zero, ancestor: overlay),
        button.localToGlobal(
          button.size.bottomRight(Offset.zero),
          ancestor: overlay,
        ),
      ),
      Offset.zero & overlay.size,
    );

    showMenu<int>(
      context: buttonContext,
      position: position,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      color: const Color(0xFF222222),
      items: [
        const PopupMenuItem(
          value: 1,
          child: Text('1x', style: TextStyle(color: Colors.white70)),
        ),
        const PopupMenuItem(
          value: 2,
          child: Text('2x', style: TextStyle(color: Colors.white70)),
        ),
        const PopupMenuItem(
          value: 4,
          child: Text('4x', style: TextStyle(color: Colors.white70)),
        ),
        const PopupMenuItem(
          value: 8,
          child: Text('8x', style: TextStyle(color: Colors.white70)),
        ),
        const PopupMenuItem(
          value: 16,
          child: Text('16x', style: TextStyle(color: Colors.white70)),
        ),
      ],
    ).then((value) {
      if (value != null) {
        _changeSpeed(value);
      }
    });
  }

  Future<void> _offerToDeleteEmptyGroupIfNeeded(
    CameraGroup? emptiedGroup,
  ) async {
    if (emptiedGroup == null || !mounted) return;
    final delete = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF222222),
        title: const Text(
          'Удалить группу?',
          style: TextStyle(color: Colors.white),
        ),
        content: Text(
          'В группе «${emptiedGroup.name}» не осталось камер. Удалить группу?',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Оставить'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (delete == true && mounted) {
      await CameraGroupsService.removeCameraGroup(emptiedGroup.id);
      await context.read<CameraGroupsNotifier>().loadGroups();
    }
  }

  Future<void> _rebootCamera() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF222222),
        title: const Text(
          'Перезагрузка камеры',
          style: TextStyle(color: Colors.white),
        ),
        content: Text(
          'Перезагрузить камеру "${widget.recorder.camera.name}"?',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.orange),
            child: const Text(
              'Перезагрузить',
              style: TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    try {
      final result = await widget.apiService.rebootCamera(
        widget.recorder.camera.id,
      );
      if (!mounted) return;

      if (result['rebooted'] == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Камера перезагружается'),
            backgroundColor: Colors.green,
          ),
        );
      } else {
        await handleAppError(
          context,
          AppErrorException(
            AppError(
              type: AppErrorType.server,
              userMessage: 'Не удалось перезагрузить камеру.',
              technicalMessage: result.toString(),
              shouldLog: false,
            ),
          ),
          redirectToLogin: false,
        );
      }
    } catch (e) {
      if (!mounted) return;
      await handleAppError(
        context,
        e,
        fallbackMessage: 'Не удалось перезагрузить камеру.',
        logMessage: 'Reboot camera error',
        redirectToLogin: false,
      );
    }
  }

  Future<void> _showCameraGroupDialog() async {
    final notifier = context.read<CameraGroupsNotifier>();
    final groups = notifier.groups;
    bool isBusy = false;

    // Определяем текущую группу камеры (по camera.groupIds)
    CameraGroup? currentGroup;
    final cameraGroupIds = widget.recorder.camera.groupIds;
    if (cameraGroupIds.isNotEmpty) {
      final firstGroupId = cameraGroupIds.first.toString();
      currentGroup = groups.where((g) => g.id == firstGroupId).firstOrNull;
    }

    await showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          Future<void> runBusy(Future<void> Function() action) async {
            if (isBusy) return;
            setDialogState(() => isBusy = true);
            try {
              await action();
            } finally {
              if (dialogContext.mounted) {
                setDialogState(() => isBusy = false);
              }
            }
          }

          return Stack(
            children: [
              AlertDialog(
                backgroundColor: const Color(0xFF222222),
                title: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Группа для камеры',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                            ),
                          ),
                          Text(
                            widget.recorder.camera.name,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 14,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: isBusy
                          ? null
                          : () {
                              // Закрываем диалог и возвращаемся на HomeScreen
                              Navigator.of(
                                dialogContext,
                              ).pop(); // закрыть диалог
                              Navigator.of(
                                context,
                              ).pop(); // вернуться на HomeScreen
                            },
                      icon: const Icon(
                        Icons.grid_view,
                        color: Colors.white70,
                        size: 20,
                      ),
                      tooltip: 'Назад',
                    ),
                  ],
                ),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Быстрое назначение:',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Быстрые кнопки с цветами для создания групп
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          // Кнопка "Без группы"
                          GestureDetector(
                            onTap: isBusy
                                ? null
                                : () => runBusy(() async {
                                    final oldGroup = currentGroup;
                                    final willBeEmpty =
                                        oldGroup != null &&
                                        oldGroup.cameraIds.length == 1;

                                    if (oldGroup != null) {
                                      await CameraGroupsService.removeCameraFromGroup(
                                        oldGroup.id,
                                        widget.recorder.camera.id,
                                      );
                                    }
                                    await context
                                        .read<CameraGroupsNotifier>()
                                        .loadGroups();
                                    if (mounted) {
                                      Navigator.of(dialogContext).pop();
                                    }
                                    await _offerToDeleteEmptyGroupIfNeeded(
                                      willBeEmpty ? oldGroup : null,
                                    );
                                  }),
                            child: Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: Colors.grey.withOpacity(0.3),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: currentGroup == null
                                      ? Colors.white
                                      : Colors.white30,
                                  width: currentGroup == null ? 2 : 1,
                                ),
                              ),
                              child: currentGroup == null
                                  ? const Icon(
                                      Icons.clear,
                                      size: 20,
                                      color: Colors.white,
                                    )
                                  : const Icon(
                                      Icons.clear,
                                      size: 16,
                                      color: Colors.white54,
                                    ),
                            ),
                          ),

                          // Цветные кнопки для быстрого создания групп
                          ...CameraGroup.predefinedColors.take(8).map((color) {
                            final existingGroup = groups.firstWhere(
                              (group) => group.color == color,
                              orElse: () => CameraGroup(
                                id: '',
                                name: '',
                                color: color,
                                cameraIds: [],
                              ),
                            );

                            return GestureDetector(
                              onTap: isBusy
                                  ? null
                                  : () => runBusy(() async {
                                      if (existingGroup.id.isEmpty) {
                                        if (currentGroup != null) {
                                          await CameraGroupsService.removeCameraFromGroup(
                                            currentGroup.id,
                                            widget.recorder.camera.id,
                                          );
                                        }
                                        final newGroup = CameraGroup.createNew(
                                          name: 'Группа ${groups.length + 1}',
                                          color: color,
                                          cameraIds: [
                                            widget.recorder.camera.id,
                                          ],
                                        );
                                        await CameraGroupsService.addCameraGroup(
                                          newGroup,
                                        );
                                      } else {
                                        await CameraGroupsService.addCameraToGroup(
                                          existingGroup.id,
                                          widget.recorder.camera.id,
                                        );
                                      }
                                      await context
                                          .read<CameraGroupsNotifier>()
                                          .loadGroups();
                                      if (mounted) {
                                        Navigator.of(dialogContext).pop();
                                      }
                                    }),
                              child: Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: color,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color:
                                        existingGroup.id.isNotEmpty &&
                                            currentGroup?.id == existingGroup.id
                                        ? Colors.white
                                        : Colors.white30,
                                    width:
                                        existingGroup.id.isNotEmpty &&
                                            currentGroup?.id == existingGroup.id
                                        ? 2
                                        : 1,
                                  ),
                                ),
                                child:
                                    existingGroup.id.isNotEmpty &&
                                        currentGroup?.id == existingGroup.id
                                    ? const Icon(
                                        Icons.check,
                                        size: 20,
                                        color: Colors.white,
                                      )
                                    : null,
                              ),
                            );
                          }),

                          // Кнопка для создания новой группы
                          GestureDetector(
                            onTap: isBusy
                                ? null
                                : () {
                                    Navigator.of(dialogContext).pop();
                                    _showCreateGroupDialog();
                                  },
                            child: Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: Colors.transparent,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white30,
                                  width: 1,
                                ),
                              ),
                              child: const Icon(
                                Icons.add,
                                color: Colors.white70,
                                size: 24,
                              ),
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 20),
                      const Text(
                        'Или выберите существующую группу:',
                        style: TextStyle(color: Colors.white),
                      ),
                      const SizedBox(height: 8),

                      // Список существующих групп
                      ...groups.map((group) {
                        final isSelected = currentGroup?.id == group.id;
                        return ListTile(
                          dense: true,
                          title: Row(
                            children: [
                              Container(
                                width: 16,
                                height: 16,
                                decoration: BoxDecoration(
                                  color: group.color,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  group.name,
                                  style: const TextStyle(color: Colors.white),
                                ),
                              ),
                              if (isSelected)
                                const Icon(
                                  Icons.check_circle,
                                  color: Colors.green,
                                  size: 20,
                                ),
                            ],
                          ),
                          onTap: () async {
                            await runBusy(() async {
                              await CameraGroupsService.addCameraToGroup(
                                group.id,
                                widget.recorder.camera.id,
                              );
                              await context
                                  .read<CameraGroupsNotifier>()
                                  .loadGroups();
                              if (mounted) {
                                Navigator.of(dialogContext).pop();
                              }
                            });
                          },
                          trailing: PopupMenuButton<String>(
                            icon: const Icon(
                              Icons.more_vert,
                              color: Colors.white54,
                              size: 20,
                            ),
                            onSelected: (value) {
                              switch (value) {
                                case 'edit':
                                  Navigator.of(dialogContext).pop();
                                  _showEditGroupDialog(group);
                                  break;
                                case 'delete':
                                  _showDeleteGroupDialog(group);
                                  break;
                              }
                            },
                            itemBuilder: (context) => [
                              const PopupMenuItem(
                                value: 'edit',
                                child: Row(
                                  children: [
                                    Icon(Icons.edit, size: 18),
                                    SizedBox(width: 8),
                                    Text('Редактировать'),
                                  ],
                                ),
                              ),
                              const PopupMenuItem(
                                value: 'delete',
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.delete,
                                      color: Colors.red,
                                      size: 18,
                                    ),
                                    SizedBox(width: 8),
                                    Text('Удалить'),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: isBusy
                        ? null
                        : () => Navigator.of(dialogContext).pop(),
                    child: const Text('Закрыть'),
                  ),
                ],
              ),
              if (isBusy) ...[
                const Positioned.fill(
                  child: ModalBarrier(
                    dismissible: false,
                    color: Colors.black38,
                  ),
                ),
                const Positioned.fill(
                  child: Center(child: CircularProgressIndicator()),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Future<void> _showCreateGroupDialog() async {
    final controller = TextEditingController();
    Color selectedColor = CameraGroup.predefinedColors[0];
    bool isBusy = false;

    await showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (dialogContext, setState) {
          Future<void> runBusy(Future<void> Function() action) async {
            if (isBusy) return;
            setState(() => isBusy = true);
            try {
              await action();
            } finally {
              if (dialogContext.mounted) {
                setState(() => isBusy = false);
              }
            }
          }

          return Stack(
            children: [
              AlertDialog(
                backgroundColor: const Color(0xFF222222),
                title: const Text(
                  'Создать новую группу',
                  style: TextStyle(color: Colors.white),
                ),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: controller,
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(
                        labelText: 'Название группы',
                        labelStyle: TextStyle(color: Colors.white70),
                        enabledBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: Colors.white30),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Выберите цвет:',
                      style: TextStyle(color: Colors.white),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: CameraGroup.predefinedColors.map((color) {
                        return GestureDetector(
                          onTap: isBusy
                              ? null
                              : () {
                                  setState(() {
                                    selectedColor = color;
                                  });
                                },
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: color,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: selectedColor == color
                                    ? Colors.white
                                    : Colors.transparent,
                                width: 2,
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: isBusy
                        ? null
                        : () => Navigator.of(dialogContext).pop(),
                    child: const Text('Отмена'),
                  ),
                  TextButton(
                    onPressed: isBusy
                        ? null
                        : () => runBusy(() async {
                            if (controller.text.trim().isNotEmpty) {
                              final notifier = context
                                  .read<CameraGroupsNotifier>();
                              CameraGroup? oldGroup;
                              final cameraGroupIds =
                                  widget.recorder.camera.groupIds;
                              if (cameraGroupIds.isNotEmpty) {
                                final firstGroupId = cameraGroupIds.first
                                    .toString();
                                oldGroup = notifier.groups
                                    .where((g) => g.id == firstGroupId)
                                    .firstOrNull;
                              }
                              final willBeEmpty =
                                  oldGroup != null &&
                                  oldGroup.cameraIds.length == 1;

                              if (oldGroup != null) {
                                await CameraGroupsService.removeCameraFromGroup(
                                  oldGroup.id,
                                  widget.recorder.camera.id,
                                );
                              }
                              final newGroup = CameraGroup.createNew(
                                name: controller.text.trim(),
                                color: selectedColor,
                                cameraIds: [widget.recorder.camera.id],
                              );
                              await CameraGroupsService.addCameraGroup(
                                newGroup,
                              );
                              await context
                                  .read<CameraGroupsNotifier>()
                                  .loadGroups();
                              if (mounted) {
                                Navigator.of(dialogContext).pop();
                              }
                              await _offerToDeleteEmptyGroupIfNeeded(
                                willBeEmpty ? oldGroup : null,
                              );
                            }
                          }),
                    child: const Text('Создать'),
                  ),
                ],
              ),
              if (isBusy) ...[
                const Positioned.fill(
                  child: ModalBarrier(
                    dismissible: false,
                    color: Colors.black38,
                  ),
                ),
                const Positioned.fill(
                  child: Center(child: CircularProgressIndicator()),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Future<void> _showEditGroupDialog(CameraGroup group) async {
    final controller = TextEditingController(text: group.name);
    Color selectedColor = group.color;
    bool isBusy = false;

    await showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (dialogContext, setState) {
          Future<void> runBusy(Future<void> Function() action) async {
            if (isBusy) return;
            setState(() => isBusy = true);
            try {
              await action();
            } finally {
              if (dialogContext.mounted) {
                setState(() => isBusy = false);
              }
            }
          }

          return Stack(
            children: [
              AlertDialog(
                backgroundColor: const Color(0xFF222222),
                title: const Text(
                  'Редактировать группу',
                  style: TextStyle(color: Colors.white),
                ),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: controller,
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(
                        labelText: 'Название группы',
                        labelStyle: TextStyle(color: Colors.white70),
                        enabledBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: Colors.white30),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Выберите цвет:',
                      style: TextStyle(color: Colors.white),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: CameraGroup.predefinedColors.map((color) {
                        return GestureDetector(
                          onTap: isBusy
                              ? null
                              : () {
                                  setState(() {
                                    selectedColor = color;
                                  });
                                },
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: color,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: selectedColor == color
                                    ? Colors.white
                                    : Colors.transparent,
                                width: 2,
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: isBusy
                        ? null
                        : () => Navigator.of(dialogContext).pop(),
                    child: const Text('Отмена'),
                  ),
                  TextButton(
                    onPressed: isBusy
                        ? null
                        : () => runBusy(() async {
                            final updatedGroup = group.copyWith(
                              name: controller.text.trim().isEmpty
                                  ? group.name
                                  : controller.text.trim(),
                              color: selectedColor,
                            );
                            await CameraGroupsService.updateCameraGroup(
                              updatedGroup,
                            );
                            await context
                                .read<CameraGroupsNotifier>()
                                .loadGroups();
                            Navigator.of(dialogContext).pop();
                          }),
                    child: const Text('Сохранить'),
                  ),
                ],
              ),
              if (isBusy) ...[
                const Positioned.fill(
                  child: ModalBarrier(
                    dismissible: false,
                    color: Colors.black38,
                  ),
                ),
                const Positioned.fill(
                  child: Center(child: CircularProgressIndicator()),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Future<void> _showDeleteGroupDialog(CameraGroup group) async {
    final notifier = context.read<CameraGroupsNotifier>();
    bool isDeleting = false;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (_, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF222222),
          title: const Text(
            'Удалить группу',
            style: TextStyle(color: Colors.white),
          ),
          content: Text(
            'Удалить группу "${group.name}"?',
            style: const TextStyle(color: Colors.white70),
          ),
          actions: [
            TextButton(
              onPressed: isDeleting
                  ? null
                  : () => Navigator.of(dialogContext).pop(),
              child: const Text('Отмена'),
            ),
            TextButton(
              onPressed: isDeleting
                  ? null
                  : () async {
                      setDialogState(() => isDeleting = true);
                      await CameraGroupsService.removeCameraGroup(group.id);
                      await notifier.loadGroups();
                      if (mounted) {
                        Navigator.of(dialogContext).pop();
                        Navigator.of(context).pop();
                      }
                    },
              style: TextButton.styleFrom(foregroundColor: Colors.red),
              child: isDeleting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.red,
                      ),
                    )
                  : const Text('Удалить'),
            ),
          ],
        ),
      ),
    );
  }
}

class _DetectionAreaHandle extends StatelessWidget {
  final int index;
  final bool enabled;
  final ValueChanged<Offset> onDrag;

  const _DetectionAreaHandle({
    required this.index,
    required this.enabled,
    required this.onDrag,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanUpdate: enabled ? (details) => onDrag(details.delta) : null,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.move : MouseCursor.defer,
        child: Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: enabled ? Colors.orange : Colors.black54,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Text(
            '${index + 1}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}

class _DetectionAreaPainter extends CustomPainter {
  final List<Offset> points;
  final bool isComplete;

  const _DetectionAreaPainter({required this.points, required this.isComplete});

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;

    final linePaint = Paint()
      ..color = Colors.orange
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final fillPaint = Paint()
      ..color = Colors.orange.withValues(alpha: 0.16)
      ..style = PaintingStyle.fill;

    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final point in points.skip(1)) {
      path.lineTo(point.dx, point.dy);
    }
    if (isComplete) {
      path.close();
      canvas.drawPath(path, fillPaint);
    }
    canvas.drawPath(path, linePaint);

    final pointPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    for (final point in points) {
      canvas.drawCircle(point, 3, pointPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _DetectionAreaPainter oldDelegate) {
    return oldDelegate.points != points || oldDelegate.isComplete != isComplete;
  }
}

/// Виджет с увеличением изображения при наведении (для десктопа)
class _HoverZoomPreview extends StatefulWidget {
  final int cameraId;
  final int? eventId;
  final int? detectionId;
  final Widget child;

  const _HoverZoomPreview({
    required this.cameraId,
    this.eventId,
    this.detectionId,
    required this.child,
  });

  @override
  State<_HoverZoomPreview> createState() => _HoverZoomPreviewState();
}

class _HoverZoomPreviewState extends State<_HoverZoomPreview> {
  static _HoverZoomPreviewState? _activeState;
  OverlayEntry? _overlayEntry;
  final GlobalKey _key = GlobalKey();
  Timer? _hideTimer;
  bool _isHovered = false;

  void _showOverlay() {
    if (_overlayEntry != null) {
      _overlayEntry!.markNeedsBuild();
      return;
    }

    final renderBox = _key.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return;

    const overlayWidth = 864.0;
    const overlayHeight = 480.0;
    const margin = 8.0;

    _overlayEntry = OverlayEntry(
      builder: (context) {
        final renderBox = _key.currentContext?.findRenderObject() as RenderBox?;
        if (renderBox == null) {
          return const SizedBox.shrink();
        }

        final position = renderBox.localToGlobal(Offset.zero);
        final screenSize = MediaQuery.of(context).size;

        // Ставим слева от раздела/карточки панели, а не от курсора.
        double left = position.dx - overlayWidth - margin;
        if (left < margin) {
          left = position.dx + renderBox.size.width + margin;
        }

        // Ограничиваем по краям экрана
        if (left + overlayWidth > screenSize.width - margin) {
          left = screenSize.width - overlayWidth - margin;
        }
        if (left < margin) {
          left = margin;
        }

        // Вертикально держим рядом с карточкой, но не двигаем за курсором.
        double top =
            position.dy + renderBox.size.height / 2 - overlayHeight / 2;
        if (top < margin) {
          top = margin;
        }
        if (top + overlayHeight > screenSize.height - margin) {
          top = screenSize.height - overlayHeight - margin;
        }

        return Positioned(
          left: left,
          top: top,
          child: IgnorePointer(
            child: Material(
              elevation: 8,
              borderRadius: BorderRadius.circular(8),
              clipBehavior: Clip.antiAlias,
              color: const Color(0xFF1a1a1a),
              child: Container(
                width: overlayWidth,
                height: overlayHeight,
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.white24, width: 1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: AuthenticatedImage(
                  cameraId: widget.cameraId,
                  eventId: widget.eventId,
                  detectionId: widget.detectionId,
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ),
        );
      },
    );
    Overlay.of(context).insert(_overlayEntry!);
  }

  void _hideOverlay() {
    _overlayEntry?.remove();
    _overlayEntry = null;
  }

  void _activateOverlay() {
    _hideTimer?.cancel();
    if (!identical(_activeState, this)) {
      _activeState?._hideOverlay();
      _activeState = this;
    }
    _showOverlay();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(milliseconds: 220), () {
      if (!_isHovered && identical(_activeState, this)) {
        _hideOverlay();
        _activeState = null;
      }
    });
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    if (identical(_activeState, this)) {
      _activeState = null;
    }
    _hideOverlay();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      key: _key,
      onEnter: (event) {
        _isHovered = true;
        _activateOverlay();
      },
      onHover: (event) {
        _isHovered = true;
      },
      onExit: (_) {
        _isHovered = false;
        _scheduleHide();
      },
      child: widget.child,
    );
  }
}
