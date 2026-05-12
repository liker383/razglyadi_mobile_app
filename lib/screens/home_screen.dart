import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../errors/app_error.dart';
import '../services/api_service.dart';
import '../services/camera_groups_service.dart';
import '../services/camera_groups_notifier.dart';
import '../services/app_state.dart';
import '../services/settings_service.dart';
import '../services/whep_client.dart';
import '../models/recorder.dart';
import '../models/camera_group.dart';
import '../models/app_config.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/authenticated_image.dart';
import '../router/app_router.dart';

class HomeScreen extends StatefulWidget {
  final ApiService apiService;
  final bool autoOpenFirstCamera;

  const HomeScreen({
    super.key,
    required this.apiService,
    this.autoOpenFirstCamera = false,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _scrollbarController = ScrollController();
  final _cameraSearchController = TextEditingController();
  Map<String, Recorder>? _recorders;
  String? _selectedGroupId; // null = показать все камеры
  String _cameraSearchQuery = '';
  bool _isLoading = true;
  String? _error;
  bool _appInBackground = false;
  Timer? _refreshTimer;
  Timer? _retryTimer;
  int _retryCountdown = 0;
  int _retryAttempt = 0;
  static const int _maxRetryAttempts = 3;
  static const int _retryDelaySec = 5;
  bool _hasAutoOpened = false;
  final Map<int, _LivePreviewSession> _livePreviewSessions = {};
  final Set<int> _hoveredPreviewCameraIds = {};
  int? _audioFocusedCameraId;
  int _startAllGeneration =
      0; // инкрементируем при остановке, чтобы отменить фоновый цикл
  final List<int> _cameraOrder = [];
  int _gridColumns = 0; // 0 = авто по ширине экрана
  int _previewRefreshVersion = 0;
  late final AnimationController _livePulseController;

  /// Получить группы камер (используйте в callbacks и async методах)
  List<CameraGroup> _readCameraGroups() =>
      context.read<CameraGroupsNotifier>().groups;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _livePulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
    SettingsService.getGridColumns().then((v) {
      if (mounted) setState(() => _gridColumns = v);
    });
    _loadData();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(context.read<AppState>().checkForceUpdate(context));
    });

    // Запускаем таймер обновления каждую минуту (тихое обновление)
    _refreshTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      _loadRecorders(silent: true);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refreshTimer?.cancel();
    _retryTimer?.cancel();
    _cameraSearchController.dispose();
    _disposeLivePreviewSessions();
    _livePulseController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _appInBackground = true;
      // Отменяем автоповтор при уходе в фон
      _retryTimer?.cancel();
      if (mounted) setState(() => _retryCountdown = 0);
    } else if (state == AppLifecycleState.resumed) {
      _appInBackground = false;
      // Перезагружаем данные при возврате, но тихо — без показа ошибки
      _loadRecorders(silent: true);
    }
  }

  bool get _isDesktopLike {
    return kIsWeb ||
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux;
  }

  Future<_LivePreviewSession> _getOrCreateLiveSession(int cameraId) async {
    final existing = _livePreviewSessions[cameraId];
    if (existing != null) return existing;

    final renderer = RTCVideoRenderer();
    await renderer.initialize();
    final session = _LivePreviewSession(renderer: renderer);
    _livePreviewSessions[cameraId] = session;
    return session;
  }

  Future<void> _startLivePreview(Recorder recorder) async {
    final session = await _getOrCreateLiveSession(recorder.camera.id);
    if (session.isStarting || session.isPlaying) return;

    _audioFocusedCameraId = recorder.camera.id;
    _syncPreviewAudioFocus();

    final requestId = ++session.requestId;
    session.isStarting = true;
    session.error = null;
    session.errorDismissed = false;
    if (mounted) setState(() {});

    try {
      final streamResult = await widget.apiService.getMediamtxSecondaryUrl(
        recorder.camera.id,
      );
      final cookieHeader = await widget.apiService.getCookieHeader();
      final headers = <String, String>{
        'Authorization': 'Bearer ${streamResult.token}',
        if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
      };

      await session.client?.close();
      final client = WhepClient(
        onTrack: (stream) {
          if (!mounted || session.requestId != requestId) return;
          _applyStreamAudioState(stream, recorder.camera.id);
          session.renderer.srcObject = stream;
          session.isPlaying = true;
          session.isStarting = false;
          session.error = null;
          _syncPreviewAudioFocus();
          setState(() {});
        },
        onError: (error) {
          if (!mounted || session.requestId != requestId) return;
          session.isStarting = false;
          session.isPlaying = false;
          session.error = AppErrorMapper.map(
            error,
            fallbackMessage: 'Не удалось открыть превью камеры.',
          ).userMessage;
          session.errorDismissed = false;
          setState(() {});
        },
      );
      session.client = client;
      await client.connect(streamResult.url, headers: headers);
    } catch (e) {
      if (!mounted || session.requestId != requestId) return;
      session.isStarting = false;
      session.isPlaying = false;
      session.error = AppErrorMapper.map(
        e,
        fallbackMessage: 'Не удалось открыть превью камеры.',
      ).userMessage;
      session.errorDismissed = false;
      setState(() {});
    }
  }

  Future<void> _stopLivePreview(int cameraId) async {
    final session = _livePreviewSessions[cameraId];
    if (session == null) return;

    session.requestId++;
    session.isStarting = false;
    session.isPlaying = false;
    session.error = null;
    session.renderer.srcObject = null;
    await session.client?.close();
    session.client = null;

    if (_audioFocusedCameraId == cameraId) {
      _audioFocusedCameraId = _livePreviewSessions.entries
          .where((entry) => entry.value.isPlaying)
          .map((entry) => entry.key)
          .firstOrNull;
    }
    _syncPreviewAudioFocus();

    if (mounted) setState(() {});
  }

  Future<void> _stopAllLivePreviews() async {
    _startAllGeneration++; // отменяет любой текущий цикл _startAllVisibleSecondaryPreviews
    final ids = _livePreviewSessions.keys.toList();
    for (final cameraId in ids) {
      await _stopLivePreview(cameraId);
    }
  }

  Future<void> _toggleLivePreview(Recorder recorder) async {
    final session = _livePreviewSessions[recorder.camera.id];
    if (session?.isPlaying == true || session?.isStarting == true) {
      await _stopLivePreview(recorder.camera.id);
      return;
    }
    await _startLivePreview(recorder);
  }

  void _dismissPreviewError(int cameraId) {
    final session = _livePreviewSessions[cameraId];
    if (session == null) return;
    session.errorDismissed = true;
    if (mounted) setState(() {});
  }

  Future<void> _startAllVisibleSecondaryPreviews() async {
    final generation = ++_startAllGeneration;
    final visible = _getFilteredRecorders();
    if (visible.isEmpty) return;
    for (final recorder in visible) {
      if (_startAllGeneration != generation) return; // отменено
      await _startLivePreview(recorder);
    }
  }

  Future<void> _disposeLivePreviewSessions() async {
    _startAllGeneration++;
    for (final session in _livePreviewSessions.values) {
      await session.client?.close();
      session.client = null;
      session.renderer.srcObject = null;
      await session.renderer.dispose();
    }
    _livePreviewSessions.clear();
    _hoveredPreviewCameraIds.clear();
    _audioFocusedCameraId = null;
  }

  void _syncPreviewAudioFocus() {
    for (final entry in _livePreviewSessions.entries) {
      final stream = entry.value.renderer.srcObject;
      if (stream != null) {
        _applyStreamAudioState(stream, entry.key);
      }
    }
  }

  void _applyStreamAudioState(MediaStream stream, int cameraId) {
    final shouldEnableAudio = cameraId == _audioFocusedCameraId;
    for (final track in stream.getAudioTracks()) {
      track.enabled = shouldEnableAudio;
    }
  }

  Future<bool> _loadData() async {
    final savedOrder = await SettingsService.getCameraOrder();
    if (savedOrder.isNotEmpty) {
      _cameraOrder
        ..clear()
        ..addAll(savedOrder);
    }
    final groupsFuture = context.read<CameraGroupsNotifier>().loadGroups();
    final recordersLoaded = await _loadRecorders();
    await groupsFuture;
    return recordersLoaded;
  }

  Future<void> _refreshHomeData() async {
    final refreshed = await _loadData();
    if (!mounted || !refreshed) return;

    AuthenticatedImage.clearCache();
    await _disposeLivePreviewSessions();

    if (!mounted) return;
    setState(() {
      _previewRefreshVersion++;
    });

    final selectedGroupId = _selectedGroupId;
    if (selectedGroupId == null) return;

    final groups = context.read<CameraGroupsNotifier>().groups;
    final selectedGroupExists = groups.any(
      (group) => group.id == selectedGroupId,
    );
    if (!selectedGroupExists) {
      setState(() {
        _selectedGroupId = null;
      });
    }
  }

  void _syncCameraOrder(Iterable<Recorder> recorders) {
    var changed = false;
    final ids = recorders.map((r) => r.camera.id).toSet();
    _cameraOrder.removeWhere((id) {
      final shouldRemove = !ids.contains(id);
      if (shouldRemove) changed = true;
      return shouldRemove;
    });
    for (final recorder in recorders) {
      if (!_cameraOrder.contains(recorder.camera.id)) {
        _cameraOrder.add(recorder.camera.id);
        changed = true;
      }
    }
    if (changed) {
      unawaited(SettingsService.setCameraOrder(_cameraOrder));
    }
  }

  void _swapCameraOrder(int draggedCameraId, int targetCameraId) {
    if (draggedCameraId == targetCameraId) return;

    final fromIndex = _cameraOrder.indexOf(draggedCameraId);
    final toIndex = _cameraOrder.indexOf(targetCameraId);
    if (fromIndex < 0 || toIndex < 0) return;

    setState(() {
      final tmp = _cameraOrder[fromIndex];
      _cameraOrder[fromIndex] = _cameraOrder[toIndex];
      _cameraOrder[toIndex] = tmp;
    });
    unawaited(SettingsService.setCameraOrder(_cameraOrder));
  }

  /// Если после переноса камеры старая группа пуста — предлагает удалить её.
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
      await context.read<CameraGroupsNotifier>().removeGroup(emptiedGroup.id);
    }
  }

  /// Получить первую группу камеры по её groupIds
  CameraGroup? _getFirstGroupForCamera(int cameraId) {
    final recorders = _recorders;
    if (recorders == null) return null;

    final recorder = recorders.values
        .where((r) => r.camera.id == cameraId)
        .firstOrNull;
    if (recorder == null || recorder.camera.groupIds.isEmpty) return null;

    final groups = _readCameraGroups();
    final firstGroupId = recorder.camera.groupIds.first.toString();
    return groups.where((g) => g.id == firstGroupId).firstOrNull;
  }

  /// Подсчитать количество камер в группе
  int _countCamerasInGroup(String groupId) {
    final recorders = _recorders;
    if (recorders == null) return 0;

    final groupIdInt = int.tryParse(groupId);
    if (groupIdInt == null) return 0;

    return recorders.values
        .where((r) => r.camera.groupIds.contains(groupIdInt))
        .length;
  }

  Future<void> _removeCameraFromSelectedGroup(int cameraId) async {
    if (_selectedGroupId == null) return;
    final notifier = context.read<CameraGroupsNotifier>();
    final group = notifier.groups
        .where((g) => g.id == _selectedGroupId)
        .firstOrNull;
    if (group == null) return;

    final willBeEmpty = _countCamerasInGroup(group.id) == 1;

    await CameraGroupsService.removeCameraFromGroup(group.id, cameraId);
    await notifier.loadGroups();
    await _loadRecorders(silent: true);

    if (willBeEmpty) {
      await _offerToDeleteEmptyGroupIfNeeded(group);
      if (mounted) {
        setState(() => _selectedGroupId = null);
      }
    }
  }

  void _scheduleRetry() {
    _retryTimer?.cancel();
    _retryCountdown = _retryDelaySec;
    _retryTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_retryCountdown <= 1) {
        t.cancel();
        setState(() => _retryCountdown = 0);
        _retryAttempt++;
        _loadRecorders();
      } else {
        setState(() => _retryCountdown--);
      }
    });
  }

  Future<bool> _loadRecorders({bool silent = false}) async {
    final hasCachedRecorders = _recorders != null && _recorders!.isNotEmpty;

    // Показываем лоадер только при первой загрузке
    if (!silent && !hasCachedRecorders) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    } else if (!silent && _error != null) {
      setState(() => _error = null);
    }

    try {
      final recorders = await widget.apiService.getRecorders();

      if (mounted) {
        _syncCameraOrder(recorders.values);
        _retryTimer?.cancel();
        setState(() {
          _recorders = recorders;
          _retryAttempt = 0;
          _retryCountdown = 0;
          if (!silent) {
            _isLoading = false;
          }
        });

        // Автоматически открываем первую камеру при первой загрузке
        if (widget.autoOpenFirstCamera &&
            !_hasAutoOpened &&
            recorders.isNotEmpty) {
          _hasAutoOpened = true;

          // Сортируем и открываем первую камеру
          final sortedRecorders = recorders.entries.toList()
            ..sort((a, b) => a.value.camera.id.compareTo(b.value.camera.id));

          final firstRecorder = sortedRecorders.first.value;

          // Используем pushReplacement чтобы не накапливать экраны в истории
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              context.go(
                '/camera/${firstRecorder.camera.id}',
                extra: CameraRouteArgs(
                  recorder: firstRecorder,
                  allRecorders: recorders.values.toList(),
                ),
              );
            }
          });
        }
      }
      return true;
    } catch (e) {
      final appError = AppErrorMapper.map(
        e,
        fallbackMessage: 'Не удалось загрузить список камер.',
      );

      // Если сессия истекла - возвращаемся на логин
      if (appError.requiresLogin) {
        if (mounted) {
          context.read<CameraGroupsNotifier>().clear();
          await context.read<AppState>().logout();
          if (context.mounted) {
            context.go('/login');
          }
        }
        return false;
      }

      if (appError.type == AppErrorType.forbidden) {
        _retryTimer?.cancel();
        if (mounted) {
          setState(() {
            _error = appError.userMessage;
            _isLoading = false;
            _retryAttempt = 0;
            _retryCountdown = 0;
          });
        }
        return false;
      }

      if (hasCachedRecorders || silent) {
        if (mounted) {
          setState(() {
            _isLoading = false;
            _retryAttempt = 0;
            _retryCountdown = 0;
          });
          if (!silent) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text(appError.userMessage)));
          }
        }
        return false;
      }

      if (mounted && !_appInBackground) {
        setState(() {
          _error = appError.userMessage;
          _isLoading = false;
        });
        if (_retryAttempt < _maxRetryAttempts) {
          _scheduleRetry();
        }
      } else if (mounted) {
        setState(() => _isLoading = false);
      }
      return false;
    }
  }

  Future<void> _logout() async {
    context.read<CameraGroupsNotifier>().clear();
    await context.read<AppState>().logout();
    if (mounted) context.go('/login');
  }

  void _showAddGroupDialog() {
    final nameController = TextEditingController();
    Color selectedColor = CameraGroup.predefinedColors[0];

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF222222),
          title: const Text(
            'Новая группа',
            style: TextStyle(color: Colors.white),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: nameController,
                autofocus: true,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  hintText: 'Название группы',
                  hintStyle: TextStyle(color: Colors.white38),
                  enabledBorder: UnderlineInputBorder(
                    borderSide: BorderSide(color: Colors.white24),
                  ),
                  focusedBorder: UnderlineInputBorder(
                    borderSide: BorderSide(color: Colors.blue),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Цвет',
                style: TextStyle(color: Colors.white70, fontSize: 12),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: CameraGroup.predefinedColors.map((color) {
                  final isSelected = selectedColor == color;
                  return GestureDetector(
                    onTap: () => setDialogState(() => selectedColor = color),
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                        border: isSelected
                            ? Border.all(color: Colors.white, width: 3)
                            : null,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Отмена'),
            ),
            ElevatedButton(
              onPressed: () async {
                final name = nameController.text.trim();
                if (name.isEmpty) return;

                final newGroup = CameraGroup.createNew(
                  name: name,
                  color: selectedColor,
                );
                await context.read<CameraGroupsNotifier>().addGroup(newGroup);
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF1976d2),
              ),
              child: const Text(
                'Создать',
                style: TextStyle(color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showEditGroupDialog(CameraGroup group) {
    final nameController = TextEditingController(text: group.name);
    Color selectedColor = group.color;
    final groupIdInt = int.tryParse(group.id);

    List<Recorder> getCamerasInGroup() {
      final recorders = _recorders;
      if (recorders == null || groupIdInt == null) return [];

      return recorders.values
          .where((r) => r.camera.groupIds.contains(groupIdInt))
          .toList()
        ..sort((a, b) => a.camera.name.compareTo(b.camera.name));
    }

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final camerasInGroup = getCamerasInGroup();

          return AlertDialog(
            backgroundColor: const Color(0xFF222222),
            actionsAlignment: MainAxisAlignment.spaceBetween,
            title: const Text(
              'Редактировать группу',
              style: TextStyle(color: Colors.white),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: nameController,
                    autofocus: true,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      hintText: 'Название группы',
                      hintStyle: TextStyle(color: Colors.white38),
                      enabledBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: Colors.white24),
                      ),
                      focusedBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: Colors.blue),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Цвет',
                    style: TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: CameraGroup.predefinedColors.map((color) {
                      final isSelected = selectedColor == color;
                      return GestureDetector(
                        onTap: () =>
                            setDialogState(() => selectedColor = color),
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                            border: isSelected
                                ? Border.all(color: Colors.white, width: 3)
                                : null,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  if (camerasInGroup.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    Text(
                      'Камеры (${camerasInGroup.length})',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ...camerasInGroup.map(
                      (recorder) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.symmetric(horizontal: 24),
                        title: Text(
                          recorder.camera.name,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                          ),
                        ),

                        // subtitle: Text(
                        //   recorder.camera.ip,
                        //   style: const TextStyle(
                        //     color: Colors.white38,
                        //     fontSize: 11,
                        //   ),
                        // ),
                        trailing: IconButton(
                          icon: const Icon(
                            Icons.close,
                            color: Colors.red,
                            size: 18,
                          ),
                          tooltip: 'Убрать из группы',
                          constraints: const BoxConstraints(),
                          padding: const EdgeInsets.all(4),
                          onPressed: () async {
                            await CameraGroupsService.removeCameraFromGroup(
                              group.id,
                              recorder.camera.id,
                            );
                            await context
                                .read<CameraGroupsNotifier>()
                                .loadGroups();
                            await _loadRecorders(silent: true);
                            if (ctx.mounted) setDialogState(() {});
                          },
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              // Кнопка удаления
              TextButton(
                onPressed: () async {
                  final confirm = await showDialog<bool>(
                    context: ctx,
                    builder: (c) => AlertDialog(
                      backgroundColor: const Color(0xFF222222),
                      title: const Text(
                        'Удалить группу?',
                        style: TextStyle(color: Colors.white),
                      ),
                      content: Text(
                        'Группа «${group.name}» будет удалена. Камеры останутся без группы.',
                        style: const TextStyle(color: Colors.white70),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.of(c).pop(false),
                          child: const Text('Отмена'),
                        ),
                        TextButton(
                          onPressed: () => Navigator.of(c).pop(true),
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.red,
                          ),
                          child: const Text('Удалить'),
                        ),
                      ],
                    ),
                  );
                  if (confirm == true) {
                    await context.read<CameraGroupsNotifier>().removeGroup(
                      group.id,
                    );
                    if (_selectedGroupId == group.id) {
                      setState(() => _selectedGroupId = null);
                    }
                    if (ctx.mounted) Navigator.of(ctx).pop();
                  }
                },
                style: TextButton.styleFrom(foregroundColor: Colors.red),
                child: const Text('Удалить'),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Отмена'),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: () async {
                      final name = nameController.text.trim();
                      if (name.isEmpty) return;

                      final updatedGroup = group.copyWith(
                        name: name,
                        color: selectedColor,
                      );
                      await context.read<CameraGroupsNotifier>().updateGroup(
                        updatedGroup,
                      );
                      if (ctx.mounted) Navigator.of(ctx).pop();
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF1976d2),
                    ),
                    child: const Text(
                      'Сохранить',
                      style: TextStyle(color: Colors.white),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildGroupsBar(List<CameraGroup> cameraGroups) {
    return Container(
      height: 50,
      color: const Color(0xFF1a1a1a),
      child: Row(
        children: [
          // Кнопка "Все камеры"
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () async {
                  await _stopAllLivePreviews();
                  setState(() {
                    _selectedGroupId = null;
                  });
                },
                borderRadius: BorderRadius.circular(20),
                hoverColor: Colors.white.withOpacity(0.1),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: _selectedGroupId == null
                        ? const Color(0xFF333333)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: _selectedGroupId == null
                          ? Colors.white30
                          : Colors.transparent,
                      width: 1,
                    ),
                  ),
                  child: const Text(
                    'Все',
                    style: TextStyle(color: Colors.white, fontSize: 14),
                  ),
                ),
              ),
            ),
          ),

          // Список групп
          Expanded(
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: cameraGroups.length,
              itemBuilder: (context, index) {
                final group = cameraGroups[index];
                final isSelected = _selectedGroupId == group.id;

                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () async {
                        await _stopAllLivePreviews();
                        setState(() {
                          _selectedGroupId = group.id;
                        });
                      },
                      borderRadius: BorderRadius.circular(20),
                      hoverColor: Colors.white.withOpacity(0.1),
                      child: Container(
                        padding: EdgeInsets.only(
                          left: 12,
                          right: isSelected ? 6 : 12,
                          top: 8,
                          bottom: 8,
                        ),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? const Color(0xFF333333)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: isSelected
                                ? Colors.white30
                                : Colors.transparent,
                            width: 1,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(
                                color: group.color,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              group.name,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                              ),
                            ),
                            // Иконка редактирования (только когда выбрана)
                            if (isSelected) ...[
                              const SizedBox(width: 4),
                              InkWell(
                                onTap: () => _showEditGroupDialog(group),
                                borderRadius: BorderRadius.circular(12),
                                hoverColor: Colors.white.withOpacity(0.2),
                                child: const Padding(
                                  padding: EdgeInsets.all(4),
                                  child: Icon(
                                    Icons.edit,
                                    color: Colors.white54,
                                    size: 14,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),

          // Кнопка добавления группы
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: _showAddGroupDialog,
                borderRadius: BorderRadius.circular(20),
                hoverColor: Colors.white.withOpacity(0.1),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: Colors.white24, width: 1),
                  ),
                  child: const Icon(Icons.add, color: Colors.white54, size: 18),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  bool _isCompactAppBar(BuildContext context) {
    final size = MediaQuery.of(context).size;
    return size.width < 900;
  }

  double _calculateCompactActionsHeight(BuildContext context) {
    const itemWidth = 92.0;
    const horizontalPadding = 16.0;
    const spacing = 8.0;
    const runSpacing = 8.0;
    const rowHeight = 61.0;
    const verticalPadding = 18.0;
    const itemCount = 5;

    final availableWidth =
        MediaQuery.of(context).size.width - horizontalPadding;
    final columns = ((availableWidth + spacing) / (itemWidth + spacing))
        .floor()
        .clamp(1, itemCount);
    final rows = (itemCount / columns).ceil();

    return (rows * rowHeight) + ((rows - 1) * runSpacing) + verticalPadding;
  }

  Widget _buildCompactAppBarActions() {
    final items = <_HeaderActionItem>[
      _HeaderActionItem(
        icon: Icons.map,
        label: 'Моя карта',
        onPressed: () async {
          await _stopAllLivePreviews();
          if (!mounted) return;
          context.push('/public-map');
        },
      ),
      _HeaderActionItem(
        icon: Icons.play_circle_fill,
        label: 'Запустить все',
        onPressed: _startAllVisibleSecondaryPreviews,
      ),
      _HeaderActionItem(
        icon: Icons.download,
        label: 'Загрузки',
        onPressed: () => context.push('/downloads'),
      ),
      _HeaderActionItem(
        icon: Icons.refresh,
        label: 'Обновить',
        onPressed: _refreshHomeData,
      ),
      _HeaderActionItem(icon: Icons.logout, label: 'Выход', onPressed: _logout),
    ];

    return Container(
      color: const Color(0xFF111111),
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: items.map(_buildHeaderActionItem).toList(),
      ),
    );
  }

  Widget _buildHeaderActionItem(_HeaderActionItem item) {
    return SizedBox(
      width: 92,
      child: InkWell(
        onTap: item.onPressed,
        borderRadius: BorderRadius.circular(8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: 34,
              decoration: BoxDecoration(
                color: const Color(0xFF2A2A2A),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
              ),
              child: Center(
                child: Icon(item.icon, size: 18, color: Colors.white70),
              ),
            ),
            const SizedBox(height: 3),
            SizedBox(
              height: 24,
              child: Text(
                item.label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white60,
                  fontSize: 10,
                  height: 1.2,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Подписываемся на изменения групп для автоматического обновления UI
    final cameraGroups = context.watch<CameraGroupsNotifier>().groups;
    final isCompactAppBar = _isCompactAppBar(context);
    final compactActionsHeight = _calculateCompactActionsHeight(context);

    return Scaffold(
      backgroundColor: const Color(0xFF1a1a1a),
      body: SafeArea(
        bottom: false,
        child: _buildBody(cameraGroups, isCompactAppBar, compactActionsHeight),
      ),
    );
  }

  Widget _buildSearchBar(List<CameraGroup> cameraGroups) {
    final totalCount = _recorders?.length ?? 0;
    final filteredCount = _getFilteredRecorders().length;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      color: const Color(0xFF1a1a1a),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _cameraSearchController,
            style: const TextStyle(color: Colors.white),
            onChanged: (value) {
              setState(() {
                _cameraSearchQuery = value;
              });
            },
            decoration: InputDecoration(
              hintText: "Поиск по имени, ID или адресу камеры",
              hintStyle: const TextStyle(color: Colors.white38),
              prefixIcon: const Icon(Icons.search, color: Colors.white54),
              suffixIcon: _cameraSearchQuery.trim().isEmpty
                  ? null
                  : IconButton(
                      onPressed: () {
                        _cameraSearchController.clear();
                        setState(() => _cameraSearchQuery = '');
                      },
                      icon: const Icon(
                        Icons.close_rounded,
                        color: Colors.white54,
                      ),
                    ),
              filled: true,
              fillColor: const Color(0xFF222222),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Colors.white12),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Colors.blueAccent),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Показано: $filteredCount из $totalCount',
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNoticesBanner(List<AppNotice> notices) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: notices.map((notice) {
        final type = notice.type;
        final Color bgColor;
        final Color textColor;
        final IconData icon;
        switch (type) {
          case 'error':
            bgColor = const Color(0xFFB71C1C);
            textColor = Colors.white;
            icon = Icons.error_outline;
            break;
          case 'warning':
            bgColor = const Color(0xFFE65100);
            textColor = Colors.white;
            icon = Icons.warning_amber_outlined;
            break;
          default:
            bgColor = const Color(0xFF1565C0);
            textColor = Colors.white;
            icon = Icons.info_outline;
        }
        return Material(
          color: bgColor,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                Icon(icon, color: textColor, size: 18),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (notice.title != null)
                        Text(
                          notice.title!,
                          style: TextStyle(
                            color: textColor,
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                      Text(
                        notice.message,
                        style: TextStyle(color: textColor, fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildServiceStatusBanner(String message) {
    return Material(
      color: const Color(0xFFF9A825),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: Colors.black87),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(
                  color: Colors.black87,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(
    List<CameraGroup> cameraGroups,
    bool isCompactAppBar,
    double compactActionsHeight,
  ) {
    final appConfig = context.watch<AppState>().appConfig;
    final notices = appConfig?.notices ?? <AppNotice>[];
    final serviceStatus = appConfig?.serviceStatus;
    final showServiceStatusBanner = serviceStatus?.operational == false;
    final serviceStatusMessage =
        serviceStatus?.message?.trim().isNotEmpty == true
        ? serviceStatus!.message!.trim()
        : 'Сервис временно недоступен';

    // SliverAppBar — floating, уезжает при скролле вниз и возвращается при свайпе вверх
    final appBarSliver = SliverAppBar(
      floating: true,
      snap: true,
      backgroundColor: const Color(0xFF111111),
      foregroundColor: Colors.white,
      elevation: 0,
      scrolledUnderElevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      iconTheme: const IconThemeData(color: Colors.white),
      titleTextStyle: const TextStyle(
        color: Colors.white,
        fontSize: 20,
        fontWeight: FontWeight.w500,
      ),
      title: const Text('Камеры'),
      leading: isCompactAppBar
          ? null
          : IconButton(
              icon: const Icon(Icons.map),
              tooltip: 'Моя карта',
              onPressed: () async {
                await _stopAllLivePreviews();
                if (!mounted) return;
                context.push('/public-map');
              },
            ),
      actions: isCompactAppBar
          ? const []
          : [
              IconButton(
                icon: const Icon(Icons.play_circle_fill),
                tooltip: 'Запустить все (вторичные)',
                onPressed: _startAllVisibleSecondaryPreviews,
              ),
              PopupMenuButton<int>(
                icon: const Icon(Icons.grid_view),
                tooltip: 'Колонки сетки',
                onSelected: (value) async {
                  setState(() => _gridColumns = value);
                  await SettingsService.setGridColumns(value);
                },
                itemBuilder: (context) => [
                  const PopupMenuItem(value: 0, child: Text('Авто')),
                  const PopupMenuItem(value: 2, child: Text('2 колонки')),
                  const PopupMenuItem(value: 3, child: Text('3 колонки')),
                  const PopupMenuItem(value: 4, child: Text('4 колонки')),
                  const PopupMenuItem(value: 5, child: Text('5 колонок')),
                ],
              ),
              _buildStandardAppBarActions(context),
            ],
      bottom: isCompactAppBar
          ? PreferredSize(
              preferredSize: Size.fromHeight(compactActionsHeight),
              child: _buildCompactAppBarActions(),
            )
          : null,
    );

    // Groups bar — прилипает к верху при скролле
    final groupsBarSliver = SliverPersistentHeader(
      pinned: true,
      delegate: _GroupsBarDelegate(
        child: _buildGroupsBar(cameraGroups),
        height: 50,
      ),
    );

    if (_isLoading) {
      return CustomScrollView(
        slivers: [
          appBarSliver,
          groupsBarSliver,
          const SliverFillRemaining(child: LoadingIndicator.splash()),
        ],
      );
    }

    if (_error != null) {
      return CustomScrollView(
        slivers: [
          appBarSliver,
          groupsBarSliver,
          SliverFillRemaining(
            child: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.error_outline, color: Colors.red, size: 48),
                  const SizedBox(height: 16),
                  const Text(
                    'Ошибка загрузки',
                    style: TextStyle(color: Colors.white, fontSize: 18),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    style: const TextStyle(color: Colors.white70, fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  if (_retryCountdown > 0)
                    Text(
                      'Повтор через $_retryCountdown сек...',
                      style: const TextStyle(
                        color: Colors.white38,
                        fontSize: 13,
                      ),
                    ),
                  const SizedBox(height: 8),
                  ElevatedButton(
                    onPressed: () {
                      _retryTimer?.cancel();
                      setState(() {
                        _retryAttempt = 0;
                        _retryCountdown = 0;
                      });
                      _loadData();
                    },
                    child: const Text('Повторить'),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    if (_recorders == null || _recorders!.isEmpty) {
      return CustomScrollView(
        slivers: [
          appBarSliver,
          groupsBarSliver,
          const SliverFillRemaining(
            child: Center(
              child: Text(
                'Нет доступных камер',
                style: TextStyle(color: Colors.white70, fontSize: 16),
              ),
            ),
          ),
        ],
      );
    }

    final filteredRecorders = _getFilteredRecorders();
    final crossAxisCount = _gridColumns > 0
        ? _gridColumns
        : MediaQuery.of(context).size.width > 1200
        ? 4
        : MediaQuery.of(context).size.width > 800
        ? 3
        : MediaQuery.of(context).size.width > 600
        ? 2
        : 1;

    return Scrollbar(
      controller: _scrollbarController,
      thumbVisibility: true,
      thickness: 8,
      radius: const Radius.circular(8),
      interactive: true,
      child: CustomScrollView(
        controller: _scrollbarController,
        slivers: [
          appBarSliver,
          groupsBarSliver,
          if (notices.isNotEmpty)
            SliverToBoxAdapter(child: _buildNoticesBanner(notices)),
          SliverToBoxAdapter(child: _buildSearchBar(cameraGroups)),
          if (showServiceStatusBanner)
            SliverToBoxAdapter(
              child: _buildServiceStatusBanner(serviceStatusMessage),
            ),
          if (filteredRecorders.isEmpty)
            SliverFillRemaining(
              child: Center(
                child: Text(
                  _cameraSearchQuery.trim().isEmpty
                      ? 'Нет камер в выбранном фильтре'
                      : 'По запросу ничего не найдено',
                  style: const TextStyle(color: Colors.white70, fontSize: 16),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.all(16),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: crossAxisCount,
                  crossAxisSpacing: 16,
                  mainAxisSpacing: 16,
                  childAspectRatio: 1.5,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  final recorder = filteredRecorders[index];
                  return DragTarget<int>(
                    onWillAcceptWithDetails: (details) =>
                        details.data != recorder.camera.id,
                    onAcceptWithDetails: (details) {
                      _swapCameraOrder(details.data, recorder.camera.id);
                    },
                    builder: (context, candidateData, rejectedData) {
                      final isOver = candidateData.isNotEmpty;
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          border: isOver
                              ? Border.all(
                                  color: Colors.blue.withValues(alpha: 0.7),
                                  width: 2,
                                )
                              : null,
                        ),
                        child: _buildCameraCard(recorder, cameraGroups),
                      );
                    },
                  );
                }, childCount: filteredRecorders.length),
              ),
            ),
        ],
      ),
    );
  }

  // Стандартные кнопки AppBar для широкого экрана (загрузки, обновить, выход)
  Widget _buildStandardAppBarActions(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          icon: const Icon(Icons.download),
          tooltip: 'Загрузки',
          onPressed: () => context.push('/downloads'),
        ),
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: 'Обновить',
          onPressed: _refreshHomeData,
        ),
        IconButton(
          icon: const Icon(Icons.logout),
          tooltip: 'Выход',
          onPressed: _logout,
        ),
      ],
    );
  }

  List<Color> _getCameraGroupColors(int cameraId, List<CameraGroup> groups) {
    // Находим recorder по cameraId
    final recorders = _recorders;
    if (recorders == null) return [];

    final recorder = recorders.values
        .where((r) => r.camera.id == cameraId)
        .firstOrNull;
    if (recorder == null || recorder.camera.groupIds.isEmpty) return [];

    // Собираем цвета всех групп камеры
    final colors = <Color>[];
    for (final groupId in recorder.camera.groupIds) {
      final group = groups.where((g) => g.id == groupId.toString()).firstOrNull;
      if (group != null) {
        colors.add(group.color);
      }
    }
    return colors;
  }

  Future<void> _showCameraGroupDialog(Recorder recorder) async {
    // Сохраняем ссылку на notifier перед async
    final notifier = context.read<CameraGroupsNotifier>();
    final nameController = TextEditingController(
      text: 'Группа ${notifier.groups.length + 1}',
    );
    Color? selectedNewColor;
    bool isBusy = false;

    await showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => ListenableBuilder(
          listenable: notifier,
          builder: (context, _) {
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

            // Определяем текущую группу камеры внутри builder чтобы обновлялось
            CameraGroup? currentGroup;
            for (final group in notifier.groups) {
              if (group.cameraIds.contains(recorder.camera.id)) {
                currentGroup = group;
                break;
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
                              recorder.camera.name,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 14,
                              ),
                            ),
                          ],
                        ),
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
                        const SizedBox(height: 8),
                        TextField(
                          controller: nameController,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                          ),
                          decoration: const InputDecoration(
                            hintText: 'Название новой группы',
                            hintStyle: TextStyle(
                              color: Colors.white38,
                              fontSize: 14,
                            ),
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderSide: BorderSide(color: Colors.white24),
                              borderRadius: BorderRadius.all(
                                Radius.circular(8),
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderSide: BorderSide(color: Colors.white54),
                              borderRadius: BorderRadius.all(
                                Radius.circular(8),
                              ),
                            ),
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
                                      final oldGroup = _getFirstGroupForCamera(
                                        recorder.camera.id,
                                      );
                                      final willBeEmpty =
                                          oldGroup != null &&
                                          _countCamerasInGroup(oldGroup.id) ==
                                              1;

                                      if (oldGroup != null) {
                                        await CameraGroupsService.removeCameraFromGroup(
                                          oldGroup.id,
                                          recorder.camera.id,
                                        );
                                      }
                                      await notifier.loadGroups();
                                      await _loadRecorders(silent: true);
                                      if (dialogContext.mounted) {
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

                            // Цветные кнопки для выбора цвета новой группы
                            ...CameraGroup.predefinedColors.take(8).map((
                              color,
                            ) {
                              final existingGroup = notifier.groups.firstWhere(
                                (group) => group.color == color,
                                orElse: () => CameraGroup(
                                  id: '',
                                  name: '',
                                  color: color,
                                  cameraIds: [],
                                ),
                              );
                              final isInExistingGroup =
                                  existingGroup.id.isNotEmpty &&
                                  existingGroup.cameraIds.contains(
                                    recorder.camera.id,
                                  );
                              final isSelected = selectedNewColor == color;

                              return GestureDetector(
                                onTap: isBusy
                                    ? null
                                    : () {
                                        // Просто выбираем цвет
                                        setDialogState(() {
                                          selectedNewColor = isSelected
                                              ? null
                                              : color;
                                        });
                                      },
                                child: Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    color: color,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: isSelected || isInExistingGroup
                                          ? Colors.white
                                          : Colors.white30,
                                      width: isSelected || isInExistingGroup
                                          ? 2
                                          : 1,
                                    ),
                                  ),
                                  child: isInExistingGroup
                                      ? const Icon(
                                          Icons.check,
                                          size: 20,
                                          color: Colors.white,
                                        )
                                      : isSelected
                                      ? const Icon(
                                          Icons.radio_button_checked,
                                          size: 20,
                                          color: Colors.white,
                                        )
                                      : null,
                                ),
                              );
                            }),
                          ],
                        ),

                        // Кнопка "Создать" для создания новой группы
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: SizedBox(
                            width: double.infinity,
                            child: ElevatedButton(
                              onPressed: (selectedNewColor == null || isBusy)
                                  ? null
                                  : () => runBusy(() async {
                                      final groupName = nameController.text
                                          .trim();
                                      if (groupName.isEmpty) return;

                                      final oldGroup = _getFirstGroupForCamera(
                                        recorder.camera.id,
                                      );
                                      final willBeEmpty =
                                          oldGroup != null &&
                                          _countCamerasInGroup(oldGroup.id) ==
                                              1;

                                      // Создаём новую группу с камерой
                                      final newGroup = CameraGroup.createNew(
                                        name: groupName,
                                        color: selectedNewColor!,
                                        cameraIds: [recorder.camera.id],
                                      );
                                      final createdGroup =
                                          await CameraGroupsService.addCameraGroup(
                                            newGroup,
                                          );
                                      // Добавляем камеру в созданную группу
                                      if (createdGroup != null) {
                                        await CameraGroupsService.addCameraToGroup(
                                          createdGroup.id,
                                          recorder.camera.id,
                                        );
                                      }
                                      await notifier.loadGroups();
                                      await _loadRecorders(silent: true);
                                      if (dialogContext.mounted) {
                                        Navigator.of(dialogContext).pop();
                                      }
                                      await _offerToDeleteEmptyGroupIfNeeded(
                                        willBeEmpty ? oldGroup : null,
                                      );
                                    }),
                              style: ElevatedButton.styleFrom(
                                backgroundColor:
                                    selectedNewColor ?? Colors.grey,
                                foregroundColor: Colors.white,
                                disabledBackgroundColor: Colors.grey.shade700,
                                disabledForegroundColor: Colors.white38,
                              ),
                              child: const Text('Создать'),
                            ),
                          ),
                        ),

                        const SizedBox(height: 64),
                        const Text(
                          'Или выберите существующую группу:',
                          style: TextStyle(color: Colors.white),
                        ),
                        const SizedBox(height: 8),

                        // Список существующих групп
                        ...notifier.groups.map((group) {
                          final isSelected = currentGroup?.id == group.id;
                          final cameraCount = group.cameraIds.length;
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
                                    '${group.name} ($cameraCount)',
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
                            onTap: isBusy
                                ? null
                                : () => runBusy(() async {
                                    final oldGroup = _getFirstGroupForCamera(
                                      recorder.camera.id,
                                    );
                                    final willBeEmpty =
                                        oldGroup != null &&
                                        _countCamerasInGroup(oldGroup.id) == 1;
                                    final movingToSame =
                                        oldGroup != null &&
                                        oldGroup.id == group.id;

                                    await CameraGroupsService.addCameraToGroup(
                                      group.id,
                                      recorder.camera.id,
                                    );
                                    await notifier.loadGroups();
                                    await _loadRecorders(silent: true);
                                    if (dialogContext.mounted) {
                                      Navigator.of(dialogContext).pop();
                                    }
                                    await _offerToDeleteEmptyGroupIfNeeded(
                                      willBeEmpty && !movingToSame
                                          ? oldGroup
                                          : null,
                                    );
                                  }),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(
                                    Icons.edit,
                                    color: Colors.white54,
                                    size: 18,
                                  ),
                                  onPressed: isBusy
                                      ? null
                                      : () {
                                          Navigator.of(dialogContext).pop();
                                          _showEditGroupDialog(group);
                                        },
                                  tooltip: 'Редактировать',
                                  constraints: const BoxConstraints(),
                                  padding: const EdgeInsets.all(4),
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
      ),
    );
  }

  Future<void> _showCreateGroupDialog(int cameraId) async {
    final notifier = context.read<CameraGroupsNotifier>();
    final controller = TextEditingController();
    Color selectedColor = CameraGroup.predefinedColors[0];
    bool isBusy = false;

    await showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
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
                              final oldGroup = _getFirstGroupForCamera(
                                cameraId,
                              );
                              final willBeEmpty =
                                  oldGroup != null &&
                                  _countCamerasInGroup(oldGroup.id) == 1;

                              // Создаём новую группу с камерой
                              final newGroup = CameraGroup.createNew(
                                name: controller.text.trim(),
                                color: selectedColor,
                                cameraIds: [cameraId],
                              );
                              final createdGroup =
                                  await CameraGroupsService.addCameraGroup(
                                    newGroup,
                                  );
                              // Добавляем камеру в созданную группу
                              if (createdGroup != null) {
                                await CameraGroupsService.addCameraToGroup(
                                  createdGroup.id,
                                  cameraId,
                                );
                              }
                              await notifier.loadGroups();
                              await _loadRecorders(silent: true);
                              if (dialogContext.mounted) {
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

  Future<void> _showDeleteGroupDialog(CameraGroup group) async {
    final notifier = context.read<CameraGroupsNotifier>();
    final cameraCount = _countCamerasInGroup(group.id);
    bool isBusy = false;

    await showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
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
                  'Удалить группу',
                  style: TextStyle(color: Colors.white),
                ),
                content: Text(
                  'Удалить группу "${group.name}"?\n\n'
                  '${cameraCount > 0 ? '$cameraCount камер будут перемещены в "Без группы".' : ''}',
                  style: const TextStyle(color: Colors.white70),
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
                            await CameraGroupsService.removeCameraGroup(
                              group.id,
                            );
                            await notifier.loadGroups();
                            if (dialogContext.mounted) {
                              Navigator.of(dialogContext).pop();
                            }
                          }),
                    style: TextButton.styleFrom(foregroundColor: Colors.red),
                    child: const Text('Удалить'),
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

  List<Recorder> _getFilteredRecorders() {
    if (_recorders == null) return [];

    final orderIndex = <int, int>{
      for (int i = 0; i < _cameraOrder.length; i++) _cameraOrder[i]: i,
    };
    final allRecorders = _recorders!.values.toList()
      ..sort((a, b) {
        final ai = orderIndex[a.camera.id] ?? 1 << 20;
        final bi = orderIndex[b.camera.id] ?? 1 << 20;
        if (ai != bi) return ai.compareTo(bi);
        return a.camera.id.compareTo(b.camera.id);
      });

    final selectedGroupId = _selectedGroupId;
    final searchQuery = _cameraSearchQuery.trim().toLowerCase();

    Iterable<Recorder> filtered = allRecorders;

    if (selectedGroupId != null) {
      final selectedGroup = _readCameraGroups().firstWhere(
        (group) => group.id == selectedGroupId,
        orElse: () =>
            CameraGroup(id: '', name: '', color: Colors.grey, cameraIds: []),
      );

      if (selectedGroup.id.isNotEmpty) {
        final groupIdInt = int.tryParse(selectedGroup.id);
        filtered = filtered.where(
          (recorder) =>
              groupIdInt != null &&
              recorder.camera.groupIds.contains(groupIdInt),
        );
      }
    }

    if (searchQuery.isNotEmpty) {
      final groupsById = {
        for (final group in _readCameraGroups())
          group.id: group.name.toLowerCase(),
      };
      filtered = filtered.where(
        (recorder) =>
            _matchesSearchQuery(recorder, searchQuery, groupsById: groupsById),
      );
    }

    return filtered.toList();
  }

  bool _matchesSearchQuery(
    Recorder recorder,
    String query, {
    required Map<String, String> groupsById,
  }) {
    final camera = recorder.camera;
    final groupNames = camera.groupIds
        .map((id) => groupsById[id.toString()])
        .whereType<String>()
        .join(' ');
    final fields = <String>[
      camera.id.toString(),
      camera.name,
      camera.ip,
      recorder.status?.status ?? '',
      recorder.status?.message ?? '',
      recorder.statusOnvif?.status ?? '',
      recorder.statusOnvif?.message ?? '',
      groupNames,
    ];

    return fields.any((field) => field.toLowerCase().contains(query));
  }

  Widget _buildFeedbackCard(
    Recorder recorder,
    List<Color> groupColors,
    double width,
  ) {
    Widget card = Card(
      color: const Color(0xFF222222),
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.videocam, color: Colors.white70, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    recorder.camera.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (groupColors.isNotEmpty)
            Positioned(
              top: 6,
              right: 6,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: groupColors
                    .map(
                      (color) => Container(
                        width: 10,
                        height: 10,
                        margin: const EdgeInsets.only(left: 2),
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 1),
                        ),
                      ),
                    )
                    .toList(),
              ),
            ),
        ],
      ),
    );

    if (groupColors.length > 1) {
      final gradientColors = [...groupColors, groupColors.first];
      return Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          gradient: LinearGradient(
            colors: gradientColors,
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        padding: const EdgeInsets.all(2),
        child: card,
      );
    } else if (groupColors.length == 1) {
      return Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: groupColors.first,
        ),
        padding: const EdgeInsets.all(2),
        child: card,
      );
    }
    return card;
  }

  Widget _buildCameraCard(Recorder recorder, List<CameraGroup> groups) {
    final groupColors = _getCameraGroupColors(recorder.camera.id, groups);
    final liveSession = _livePreviewSessions[recorder.camera.id];
    final isPreviewPlaying = liveSession?.isPlaying ?? false;
    final isPreviewStarting = liveSession?.isStarting ?? false;

    Widget card = LayoutBuilder(
      builder: (context, constraints) {
        final cardWidth = constraints.maxWidth;
        final cardHeight = constraints.maxHeight;
        return LongPressDraggable<int>(
          data: recorder.camera.id,
          delay: const Duration(milliseconds: 400),
          feedback: Opacity(
            opacity: 0.85,
            child: SizedBox(
              width: cardWidth * 0.85,
              height: cardHeight * 0.85,
              child: Material(
                color: Colors.transparent,
                child: _buildFeedbackCard(
                  recorder,
                  groupColors,
                  cardWidth * 0.85,
                ),
              ),
            ),
          ),
          childWhenDragging: Opacity(
            opacity: 0.3,
            child: Card(
              color: const Color(0xFF222222),
              margin: EdgeInsets.zero,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              child: const SizedBox.expand(),
            ),
          ),
          child: Card(
            color: const Color(0xFF222222),
            clipBehavior: Clip.antiAlias,
            margin: EdgeInsets.zero,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Превью камеры
                Expanded(
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    onEnter: (_) {
                      if (!_isDesktopLike) return;
                      setState(() {
                        _hoveredPreviewCameraIds.add(recorder.camera.id);
                      });
                    },
                    onExit: (_) {
                      if (!_isDesktopLike) return;
                      setState(() {
                        _hoveredPreviewCameraIds.remove(recorder.camera.id);
                      });
                    },
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () async {
                        if (!mounted) return;
                        final allRecorders = _recorders!.values.toList();
                        await _disposeLivePreviewSessions();
                        if (!mounted) return;
                        // ignore: use_build_context_synchronously
                        await context.push(
                          '/camera/${recorder.camera.id}',
                          extra: CameraRouteArgs(
                            recorder: recorder,
                            allRecorders: allRecorders,
                          ),
                        );
                      },
                      child: Container(
                        color: const Color(0xFF1a1a1a),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (isPreviewPlaying && liveSession != null)
                              RTCVideoView(
                                liveSession.renderer,
                                objectFit: RTCVideoViewObjectFit
                                    .RTCVideoViewObjectFitContain,
                              )
                            else
                              AuthenticatedImage(
                                key: ValueKey(
                                  'camera_preview_${recorder.camera.id}_$_previewRefreshVersion',
                                ),
                                cameraId: recorder.camera.id,
                                fit: BoxFit.contain,
                                placeholder: (context) =>
                                    _buildPlaceholder(recorder),
                                errorBuilder: (context, error) {
                                  return _buildPlaceholder(recorder);
                                },
                              ),

                            // Цветовые метки групп + кнопка добавления
                            if (!isPreviewPlaying)
                              Positioned(
                                top: 8,
                                left: 8,
                                child: GestureDetector(
                                  onTap: () => _showCameraGroupDialog(recorder),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      // Кружки существующих групп
                                      ...groupColors.map(
                                        (color) => Container(
                                          width: 14,
                                          height: 14,
                                          margin: const EdgeInsets.only(
                                            right: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: color,
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: Colors.white,
                                              width: 1,
                                            ),
                                          ),
                                        ),
                                      ),
                                      // Кружок с плюсом для добавления
                                      Container(
                                        width: 14,
                                        height: 14,
                                        decoration: BoxDecoration(
                                          color: Colors.black54,
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: Colors.white,
                                            width: 1,
                                          ),
                                        ),
                                        child: const Icon(
                                          Icons.add,
                                          size: 10,
                                          color: Colors.white70,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),

                            // Статус поверх превью
                            if (!isPreviewPlaying)
                              Positioned(
                                top: 8,
                                right: 8,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (recorder.camera.ptz) _buildPtzBadge(),
                                    if (recorder.camera.ptz)
                                      const SizedBox(height: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.black.withOpacity(0.7),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            recorder.status?.emoji ?? '❔',
                                            style: const TextStyle(
                                              fontSize: 12,
                                            ),
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            recorder.statusOnvif?.emoji ?? '❔',
                                            style: const TextStyle(
                                              fontSize: 12,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),

                            if (isPreviewStarting)
                              const Center(
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),

                            // Cinema mode: имя камеры поверх видео
                            if (isPreviewPlaying)
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                  decoration: const BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.bottomCenter,
                                      end: Alignment.topCenter,
                                      colors: [
                                        Color(0xCC000000),
                                        Colors.transparent,
                                      ],
                                    ),
                                  ),
                                  child: Text(
                                    recorder.camera.name,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),

                            if ((liveSession?.error ?? '').isNotEmpty &&
                                !(liveSession?.errorDismissed ?? false))
                              Positioned(
                                left: 8,
                                right: 8,
                                bottom: 8,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.red.withOpacity(0.7),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          liveSession?.error ??
                                              'Ошибка запуска потока',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 11,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      GestureDetector(
                                        onTap: () => _dismissPreviewError(
                                          recorder.camera.id,
                                        ),
                                        child: const Icon(
                                          Icons.close,
                                          size: 12,
                                          color: Colors.white70,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),

                            // Кнопка play/pause — всегда поверх всего
                            if (!isPreviewStarting)
                              Positioned(
                                right: 8,
                                bottom: 8,
                                child: GestureDetector(
                                  onTap: () => _toggleLivePreview(recorder),
                                  behavior: HitTestBehavior.opaque,
                                  child: Material(
                                    color: Colors.black.withValues(alpha: 0.65),
                                    shape: const CircleBorder(),
                                    child: Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Icon(
                                        isPreviewPlaying
                                            ? Icons.pause
                                            : Icons.play_arrow,
                                        color: Colors.white,
                                        size: 18,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

                // Информация о камере (скрывается в cinema mode)
                if (!isPreviewPlaying)
                  InkWell(
                    onTap: () async {
                      await _stopAllLivePreviews();
                      if (!mounted) return;
                      await context.push(
                        '/camera/${recorder.camera.id}',
                        extra: CameraRouteArgs(
                          recorder: recorder,
                          allRecorders: _recorders!.values.toList(),
                        ),
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        recorder.camera.name,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 16,
                                          fontWeight: FontWeight.bold,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (recorder.camera.ptz) ...[
                                      const SizedBox(width: 8),
                                      _buildPtzBadge(iconSize: 12, fontSize: 9),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(width: 4),
                              GestureDetector(
                                onTap: () => showDialog(
                                  context: context,
                                  builder: (context) => AlertDialog(
                                    backgroundColor: const Color(0xFF222222),
                                    title: Text(
                                      recorder.camera.name,
                                      style: const TextStyle(
                                        color: Colors.white,
                                      ),
                                    ),
                                    content: SingleChildScrollView(
                                      child: Text(
                                        recorder.tooltip,
                                        style: const TextStyle(
                                          color: Colors.white70,
                                        ),
                                      ),
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed: () =>
                                            Navigator.of(context).pop(),
                                        child: const Text('Закрыть'),
                                      ),
                                    ],
                                  ),
                                ),
                                child: const Icon(
                                  Icons.info_outline,
                                  size: 16,
                                  color: Colors.white54,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            recorder.camera.ip,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${recorder.status?.emoji ?? '❔'} ${recorder.status?.status ?? 'unknown'}',
                                  style: const TextStyle(
                                    color: Colors.white60,
                                    fontSize: 11,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '${recorder.statusOnvif?.emoji ?? '❔'} ${recorder.statusOnvif?.status ?? 'unknown'}',
                                style: const TextStyle(
                                  color: Colors.white60,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ); // LongPressDraggable
      }, // LayoutBuilder.builder
    ); // LayoutBuilder

    // Обёртка с градиентной рамкой если камера в нескольких группах
    Widget framedCard;
    if (groupColors.length > 1) {
      // Дублируем цвета для плавного градиента
      final gradientColors = [...groupColors, groupColors.first];
      framedCard = Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          gradient: LinearGradient(
            colors: gradientColors,
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        padding: const EdgeInsets.all(2),
        child: card,
      );
    } else if (groupColors.length == 1) {
      // Одна группа - простая рамка
      framedCard = Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: groupColors.first,
        ),
        padding: const EdgeInsets.all(2),
        child: card,
      );
    } else {
      framedCard = card;
    }

    if (!isPreviewPlaying) return framedCard;

    return AnimatedBuilder(
      animation: _livePulseController,
      builder: (context, child) {
        final wave =
            0.5 + 0.5 * math.sin(_livePulseController.value * 2 * math.pi);
        final alpha = 0.4 + (0.6 * wave);
        return Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: const Color(0xFF22C55E).withValues(alpha: alpha),
              width: 3,
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF22C55E).withValues(alpha: alpha * 0.5),
                blurRadius: 8 + (8 * wave),
                spreadRadius: 1,
              ),
            ],
          ),
          padding: const EdgeInsets.all(2),
          child: child,
        );
      },
      child: framedCard,
    );
  }

  Widget _buildPtzBadge({double iconSize = 14, double fontSize = 10}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFF0F766E).withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.control_camera, size: iconSize, color: Colors.white),
          const SizedBox(width: 4),
          Text(
            'PTZ',
            style: TextStyle(
              color: Colors.white,
              fontSize: fontSize,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlaceholder(Recorder recorder) {
    // Определяем цвет фона по статусу
    Color backgroundColor;
    IconData icon;

    final status = recorder.status?.status ?? 'unknown';

    if (status == 'recording') {
      backgroundColor = const Color(0xFF1B5E20); // Тёмно-зелёный
      icon = Icons.videocam;
    } else if (status == 'online' || status == 'idle') {
      backgroundColor = const Color(0xFF1565C0); // Синий
      icon = Icons.videocam_outlined;
    } else if (status == 'offline' || status == 'error') {
      backgroundColor = const Color(0xFF5D4037); // Коричневый/серый
      icon = Icons.videocam_off;
    } else {
      backgroundColor = const Color(0xFF424242); // Серый
      icon = Icons.help_outline;
    }

    return Container(
      color: backgroundColor,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 64, color: Colors.white.withOpacity(0.5)),
          const SizedBox(height: 8),
          Text(
            'Превью скоро появится',
            style: TextStyle(
              color: Colors.white.withOpacity(0.7),
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }
}

class _LivePreviewSession {
  final RTCVideoRenderer renderer;
  WhepClient? client;
  bool isPlaying = false;
  bool isStarting = false;
  String? error;
  bool errorDismissed = false;
  int requestId = 0;

  _LivePreviewSession({required this.renderer});
}

class _HeaderActionItem {
  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  const _HeaderActionItem({
    required this.icon,
    required this.label,
    required this.onPressed,
  });
}

class _GroupsBarDelegate extends SliverPersistentHeaderDelegate {
  final Widget child;
  final double height;

  const _GroupsBarDelegate({required this.child, required this.height});

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => child;

  @override
  bool shouldRebuild(_GroupsBarDelegate oldDelegate) =>
      oldDelegate.child != child || oldDelegate.height != height;
}
