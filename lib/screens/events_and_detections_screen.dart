import 'package:flutter/material.dart';
import 'package:smart_datetime_input/smart_datetime_input.dart';
import 'package:go_router/go_router.dart';
import '../errors/app_error.dart';
import '../services/api_service.dart';
import '../models/motion_event.dart';
import '../models/detection.dart';
import '../models/recorder.dart';
import '../utils/responsive_helper.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/authenticated_image.dart';
import 'package:intl/intl.dart';

enum _DetectionDatePreset {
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

/// Экран с табами "Движения" и "Аналитика" для конкретной камеры
class EventsAndDetectionsScreen extends StatefulWidget {
  final ApiService apiService;
  final Recorder? recorder;
  final int initialTab;
  final List<Detection>? initialDetections;
  final Set<int>? detectionCameraIds;
  final Map<int, String>? detectionCameraNames;
  final DateTimeRange? initialDetectionDateRange;
  final String? title;
  final bool showEventsTab;

  const EventsAndDetectionsScreen({
    super.key,
    required this.apiService,
    this.recorder,
    this.initialTab = 0,
    this.initialDetections,
    this.detectionCameraIds,
    this.detectionCameraNames,
    this.initialDetectionDateRange,
    this.title,
    this.showEventsTab = true,
  });

  @override
  State<EventsAndDetectionsScreen> createState() =>
      _EventsAndDetectionsScreenState();
}

class _EventsAndDetectionsScreenState extends State<EventsAndDetectionsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  // События движения
  List<MotionEvent> _events = [];
  bool _isLoadingEvents = true;
  String? _eventsError;
  bool _eventsSortNewestFirst = true;
  DateTimeRange? _eventsDateRange;
  _DetectionDatePreset _eventsDatePreset = _DetectionDatePreset.last24h;

  // Детекции (результаты аналитики)
  List<Detection> _detections = [];
  bool _isLoadingDetections = true;
  String? _detectionsError;

  // Фильтры и сортировка детекций
  Set<int> _cameraIdFilter = {}; // пусто = все камеры
  String? _detectionTypeFilter;
  bool _detectionsSortNewestFirst = true;
  double _detectionMinConfidence = 0.65;
  DateTimeRange? _detectionDateRange;
  _DetectionDatePreset _detectionDatePreset = _DetectionDatePreset.last24h;
  final _confidenceController = TextEditingController(text: '65');

  @override
  void initState() {
    super.initState();
    if (widget.initialDetectionDateRange != null) {
      _detectionDatePreset = _DetectionDatePreset.custom;
      _detectionDateRange = widget.initialDetectionDateRange;
    } else {
      _applyDetectionDatePreset(
        _DetectionDatePreset.last24h,
        triggerSetState: false,
      );
    }
    _applyEventsDatePreset(
      _DetectionDatePreset.last24h,
      triggerSetState: false,
    );
    _tabController = TabController(
      length: widget.showEventsTab ? 2 : 1,
      vsync: this,
      initialIndex: widget.showEventsTab ? widget.initialTab : 0,
    );
    if (widget.showEventsTab) {
      _loadEvents();
    } else {
      _isLoadingEvents = false;
    }
    if (widget.initialDetections != null) {
      final detections = List<Detection>.from(widget.initialDetections!);
      detections.sort((a, b) => b.timestamp.compareTo(a.timestamp));
      _detections = detections;
      _isLoadingDetections = false;
    } else {
      _loadDetections();
    }
  }

  @override
  void dispose() {
    _confidenceController.dispose();
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadEvents() async {
    final recorder = widget.recorder;
    if (recorder == null) {
      setState(() {
        _events = [];
        _eventsError = 'Камера не указана';
        _isLoadingEvents = false;
      });
      return;
    }

    final hasCachedEvents = _events.isNotEmpty;
    setState(() {
      _isLoadingEvents = !hasCachedEvents;
      if (_eventsError != null) _eventsError = null;
    });

    try {
      final response = await widget.apiService.getMotionEvents(
        recorder.camera.id,
      );

      final events = response.motionEvents;
      events.sort((a, b) => b.start.compareTo(a.start));

      if (mounted) {
        setState(() {
          _events = events;
          _isLoadingEvents = false;
        });
      }
    } catch (e) {
      if (mounted) {
        final message = AppErrorMapper.map(
          e,
          fallbackMessage: 'Не удалось загрузить события.',
        ).userMessage;
        setState(() {
          if (!hasCachedEvents) _eventsError = message;
          _isLoadingEvents = false;
        });
        if (hasCachedEvents) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(message)));
        }
      }
    }
  }

  Future<void> _loadDetections() async {
    final hasCachedDetections = _detections.isNotEmpty;
    setState(() {
      _isLoadingDetections = !hasCachedDetections;
      if (_detectionsError != null) _detectionsError = null;
    });

    try {
      final cameraIds = widget.detectionCameraIds
          ?.where((cameraId) => cameraId > 0)
          .toList(growable: false);

      List<Detection> detections;
      if (cameraIds != null && cameraIds.isNotEmpty) {
        final responses = await Future.wait(
          cameraIds.map(
            (cameraId) => widget.apiService.getDetections(cameraId),
          ),
        );
        detections = responses
            .expand((response) => response.detections)
            .toList(growable: false);
      } else {
        final recorder = widget.recorder;
        if (recorder == null) {
          throw Exception('Камера не указана');
        }
        final response = await widget.apiService.getDetections(
          recorder.camera.id,
        );
        detections = response.detections;
      }

      // Сортируем по времени (новые сначала)
      detections.sort((a, b) => b.timestamp.compareTo(a.timestamp));

      if (mounted) {
        setState(() {
          _detections = detections;
          _isLoadingDetections = false;
        });
      }
    } catch (e) {
      if (mounted) {
        final message = AppErrorMapper.map(
          e,
          fallbackMessage: 'Не удалось загрузить детекции.',
        ).userMessage;
        setState(() {
          if (!hasCachedDetections) _detectionsError = message;
          _isLoadingDetections = false;
        });
        if (hasCachedDetections) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(message)));
        }
      }
    }
  }

  void _refresh() {
    if (!widget.showEventsTab) {
      _loadDetections();
      return;
    }
    if (_tabController.index == 0) {
      _loadEvents();
    } else {
      _loadDetections();
    }
  }

  String _screenTitle() => widget.title ?? 'Движения и детекции';

  String _screenSubtitle() {
    if (widget.title != null && widget.detectionCameraIds != null) {
      final count = widget.detectionCameraIds!.length;
      return count == 1 ? '1 камера' : '$count камер';
    }
    final recorder = widget.recorder;
    if (recorder != null) {
      return recorder.camera.name;
    }
    if (widget.detectionCameraIds != null) {
      final count = widget.detectionCameraIds!.length;
      return count == 1 ? '1 камера' : '$count камер';
    }
    return '';
  }

  String _getCameraName(Detection detection) {
    final mappedName = widget.detectionCameraNames?[detection.cameraId];
    if (mappedName != null && mappedName.isNotEmpty) {
      return mappedName;
    }
    if (detection.cameraName != null && detection.cameraName!.isNotEmpty) {
      return detection.cameraName!;
    }
    final recorder = widget.recorder;
    if (recorder != null && recorder.camera.id == detection.cameraId) {
      return recorder.camera.name;
    }
    return 'Камера ${detection.cameraId}';
  }

  String _formatDateTime(DateTime dateTime) {
    return DateFormat('dd.MM.yyyy HH:mm:ss').format(dateTime);
  }

  String _formatDuration(int start, int end) {
    final duration = end - start;
    if (duration < 60) {
      return '$duration сек';
    } else if (duration < 3600) {
      return '${(duration / 60).floor()} мин ${duration % 60} сек';
    } else {
      final hours = (duration / 3600).floor();
      final minutes = ((duration % 3600) / 60).floor();
      return '$hours ч $minutes мин';
    }
  }

  void _openEvent(MotionEvent event) {
    Navigator.of(context).pop(event.start);
  }

  Future<void> _openDetection(Detection detection) async {
    // В мобильной/вертикальной верстке открываем камеру поверх списка, чтобы
    // back возвращал пользователя в ту же позицию детекций, а не уничтожал экран.
    if (ResponsiveHelper.isVerticalLayout(context)) {
      await context.push(
        '/camera/${detection.cameraId}?t=${detection.timestamp}',
      );
      return;
    }

    // На десктопе сохраняем прежнее поведение: возврат timestamp в экран камеры.
    if (!mounted) return;
    Navigator.of(context).pop(detection.timestamp);
  }

  // Уникальные типы детекций для фильтра
  List<String> _getDetectionTypes() {
    final types = _detections
        .map((d) => d.type)
        .where((t) => t != null && t.isNotEmpty)
        .cast<String>()
        .toSet()
        .toList();
    types.sort();
    return types;
  }

  // Отфильтрованные и отсортированные детекции
  List<Detection> _getFilteredDetections() {
    var filtered = _detections.toList();

    // Фильтр по дате
    if (_detectionDateRange != null) {
      final startTs = _detectionDateRange!.start.millisecondsSinceEpoch ~/ 1000;
      final endTs = _detectionDateRange!.end.millisecondsSinceEpoch ~/ 1000;
      filtered = filtered
          .where((d) => d.timestamp >= startTs && d.timestamp <= endTs)
          .toList();
    }

    // Фильтр по камере
    if (_cameraIdFilter.isNotEmpty) {
      filtered = filtered
          .where((d) => _cameraIdFilter.contains(d.cameraId))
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

    // Сортировка
    filtered.sort(
      (a, b) => _detectionsSortNewestFirst
          ? b.timestamp.compareTo(a.timestamp)
          : a.timestamp.compareTo(b.timestamp),
    );

    return filtered;
  }

  void _applyDetectionDatePreset(
    _DetectionDatePreset preset, {
    bool triggerSetState = true,
  }) {
    final now = DateTime.now();
    DateTimeRange? range;
    final duration = _detectionPresetDuration(preset);
    range = duration == null
        ? (preset == _DetectionDatePreset.custom ? _detectionDateRange : null)
        : DateTimeRange(start: now.subtract(duration), end: now);

    if (triggerSetState) {
      setState(() {
        _detectionDatePreset = preset;
        _detectionDateRange = range;
      });
    } else {
      _detectionDatePreset = preset;
      _detectionDateRange = range;
    }
  }

  List<_DetectionDatePreset> get _detectionPresetOptions => const [
    _DetectionDatePreset.all,
    _DetectionDatePreset.last1h,
    _DetectionDatePreset.last3h,
    _DetectionDatePreset.last6h,
    _DetectionDatePreset.last12h,
    _DetectionDatePreset.last24h,
    _DetectionDatePreset.last3d,
    _DetectionDatePreset.last5d,
    _DetectionDatePreset.last7d,
  ];

  List<MotionEvent> _getFilteredEvents() {
    var filtered = _events.toList();

    if (_eventsDateRange != null) {
      final startTs = _eventsDateRange!.start.millisecondsSinceEpoch ~/ 1000;
      final endTs = _eventsDateRange!.end.millisecondsSinceEpoch ~/ 1000;
      filtered = filtered
          .where((event) => event.start >= startTs && event.start <= endTs)
          .toList();
    }

    filtered.sort(
      (a, b) => _eventsSortNewestFirst
          ? b.start.compareTo(a.start)
          : a.start.compareTo(b.start),
    );

    return filtered;
  }

  void _applyEventsDatePreset(
    _DetectionDatePreset preset, {
    bool triggerSetState = true,
  }) {
    final now = DateTime.now();
    final duration = _detectionPresetDuration(preset);
    final range = duration == null
        ? (preset == _DetectionDatePreset.custom ? _eventsDateRange : null)
        : DateTimeRange(start: now.subtract(duration), end: now);

    if (triggerSetState) {
      setState(() {
        _eventsDatePreset = preset;
        _eventsDateRange = range;
      });
    } else {
      _eventsDatePreset = preset;
      _eventsDateRange = range;
    }
  }

  String _eventsDateLabel() {
    if (_eventsDatePreset != _DetectionDatePreset.custom) {
      return _detectionPresetLabel(_eventsDatePreset);
    }
    if (_eventsDateRange == null) return 'Все';
    final start = DateFormat(
      'dd.MM.yyyy HH:mm',
    ).format(_eventsDateRange!.start);
    final end = DateFormat('dd.MM.yyyy HH:mm').format(_eventsDateRange!.end);
    return '$start - $end';
  }

  void _setEventsDateRange({DateTime? start, DateTime? end}) {
    final now = DateTime.now();
    final initialRange =
        _eventsDateRange ??
        DateTimeRange(start: now.subtract(const Duration(hours: 24)), end: now);
    var nextStart = start ?? initialRange.start;
    var nextEnd = end ?? initialRange.end;

    if (nextEnd.isBefore(nextStart)) {
      if (start != null) {
        nextEnd = nextStart;
      } else if (end != null) {
        nextStart = nextEnd;
      }
    }

    setState(() {
      _eventsDatePreset = _DetectionDatePreset.custom;
      _eventsDateRange = DateTimeRange(start: nextStart, end: nextEnd);
    });
  }

  Future<void> _openEventsCustomRangeDialog() async {
    final now = DateTime.now();
    final initialRange =
        _eventsDateRange ??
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
                    _buildDetectionDateTimeFilterField(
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
                    _buildDetectionDateTimeFilterField(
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
                if (_eventsDateRange != null)
                  TextButton(
                    onPressed: () {
                      Navigator.of(context).pop();
                      setState(() {
                        _eventsDateRange = null;
                        _eventsDatePreset = _DetectionDatePreset.all;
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
                    _setEventsDateRange(start: draftStart, end: draftEnd);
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

  Future<void> _openEventsPresetDialog() async {
    await showDialog<void>(
      context: context,
      builder: (context) {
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
                _buildDetectionPresetDialogSectionLabel('Период'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _detectionPresetOptions.map((preset) {
                    final isActive = _eventsDatePreset == preset;
                    return _buildDetectionPresetChoiceChip(
                      label: _detectionPresetLabel(preset),
                      active: isActive,
                      onTap: () {
                        Navigator.of(context).pop();
                        _applyEventsDatePreset(preset);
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
  }

  Duration? _detectionPresetDuration(_DetectionDatePreset preset) {
    switch (preset) {
      case _DetectionDatePreset.all:
      case _DetectionDatePreset.custom:
        return null;
      case _DetectionDatePreset.last1h:
        return const Duration(hours: 1);
      case _DetectionDatePreset.last3h:
        return const Duration(hours: 3);
      case _DetectionDatePreset.last6h:
        return const Duration(hours: 6);
      case _DetectionDatePreset.last12h:
        return const Duration(hours: 12);
      case _DetectionDatePreset.last24h:
        return const Duration(hours: 24);
      case _DetectionDatePreset.last3d:
        return const Duration(days: 3);
      case _DetectionDatePreset.last5d:
        return const Duration(days: 5);
      case _DetectionDatePreset.last7d:
        return const Duration(days: 7);
    }
  }

  String _detectionPresetLabel(_DetectionDatePreset preset) {
    switch (preset) {
      case _DetectionDatePreset.all:
        return 'Все';
      case _DetectionDatePreset.last1h:
        return 'Последний час';
      case _DetectionDatePreset.last3h:
        return 'Последние 3 часа';
      case _DetectionDatePreset.last6h:
        return 'Последние 6 часов';
      case _DetectionDatePreset.last12h:
        return 'Последние 12 часов';
      case _DetectionDatePreset.last24h:
        return 'Последние 24 часа';
      case _DetectionDatePreset.last3d:
        return 'Последние 3 дня';
      case _DetectionDatePreset.last5d:
        return 'Последние 5 дней';
      case _DetectionDatePreset.last7d:
        return 'Последние 7 дней';
      case _DetectionDatePreset.custom:
        return 'Свой интервал';
    }
  }

  String _detectionDateLabel() {
    if (_detectionDatePreset != _DetectionDatePreset.custom) {
      return _detectionPresetLabel(_detectionDatePreset);
    }
    if (_detectionDateRange == null) return 'Все';
    final start = DateFormat(
      'dd.MM.yyyy HH:mm',
    ).format(_detectionDateRange!.start);
    final end = DateFormat('dd.MM.yyyy HH:mm').format(_detectionDateRange!.end);
    return '$start - $end';
  }

  void _setDetectionDateRange({DateTime? start, DateTime? end}) {
    final now = DateTime.now();
    final initialRange =
        _detectionDateRange ??
        DateTimeRange(start: now.subtract(const Duration(hours: 24)), end: now);
    var nextStart = start ?? initialRange.start;
    var nextEnd = end ?? initialRange.end;

    if (nextEnd.isBefore(nextStart)) {
      if (start != null) {
        nextEnd = nextStart;
      } else if (end != null) {
        nextStart = nextEnd;
      }
    }

    setState(() {
      _detectionDatePreset = _DetectionDatePreset.custom;
      _detectionDateRange = DateTimeRange(start: nextStart, end: nextEnd);
    });
  }

  Future<void> _openDetectionCustomRangeDialog() async {
    final now = DateTime.now();
    final initialRange =
        _detectionDateRange ??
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
                    _buildDetectionDateTimeFilterField(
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
                    _buildDetectionDateTimeFilterField(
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
                if (_detectionDateRange != null)
                  TextButton(
                    onPressed: () {
                      Navigator.of(context).pop();
                      setState(() {
                        _detectionDateRange = null;
                        _detectionDatePreset = _DetectionDatePreset.all;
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
                    _setDetectionDateRange(start: draftStart, end: draftEnd);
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

  Future<void> _openDetectionPresetDialog() async {
    await showDialog<void>(
      context: context,
      builder: (context) {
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
                _buildDetectionPresetDialogSectionLabel('Период'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _detectionPresetOptions.map((preset) {
                    final isActive = _detectionDatePreset == preset;
                    return _buildDetectionPresetChoiceChip(
                      label: _detectionPresetLabel(preset),
                      active: isActive,
                      onTap: () {
                        Navigator.of(context).pop();
                        _applyDetectionDatePreset(preset);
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
  }

  Color _parseHexColor(String? hex, {Color fallback = Colors.purple}) {
    if (hex == null || hex.isEmpty) return fallback;
    try {
      final hexCode = hex.replaceFirst('#', '');
      return Color(int.parse('FF$hexCode', radix: 16));
    } catch (_) {
      return fallback;
    }
  }

  String _getDetectionTypeText(Detection detection) {
    switch (detection.className?.toLowerCase()) {
      case 'person':
        return 'Человек';
      case 'car':
        return 'Машина';
      case 'truck':
        return 'Грузовик';
      case 'bus':
        return 'Автобус';
      case 'motorcycle':
        return 'Мотоцикл';
      case 'bicycle':
        return 'Велосипед';
      case 'dog':
        return 'Собака';
      case 'cat':
        return 'Кошка';
      case 'bird':
        return 'Птица';
      default:
        return detection.className ?? 'Объект';
    }
  }

  IconData _getDetectionIcon(Detection detection) {
    switch (detection.className?.toLowerCase()) {
      case 'person':
        return Icons.person;
      case 'car':
        return Icons.directions_car;
      case 'truck':
        return Icons.local_shipping;
      case 'bus':
        return Icons.directions_bus;
      case 'motorcycle':
        return Icons.two_wheeler;
      case 'bicycle':
        return Icons.pedal_bike;
      case 'dog':
      case 'cat':
      case 'bird':
      case 'animal':
        return Icons.pets;
      default:
        return Icons.category;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF1a1a1a),
      appBar: AppBar(
        backgroundColor: const Color(0xFF111111),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _screenTitle(),
              style: const TextStyle(color: Colors.white, fontSize: 18),
            ),
            if (_screenSubtitle().isNotEmpty)
              Text(
                _screenSubtitle(),
                style: const TextStyle(color: Colors.white70, fontSize: 14),
              ),
          ],
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.of(context).pop(),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: Colors.white),
            onPressed: _refresh,
          ),
        ],
        bottom: widget.showEventsTab
            ? TabBar(
                controller: _tabController,
                indicatorColor: Colors.blue,
                labelColor: Colors.white,
                unselectedLabelColor: Colors.white54,
                tabs: [
                  Tab(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.motion_photos_on, size: 18),
                        const SizedBox(width: 8),
                        const Text('Движения'),
                        if (_events.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.green.withValues(alpha: 0.3),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '${_events.length}',
                              style: const TextStyle(fontSize: 11),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Tab(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.analytics, size: 18),
                        const SizedBox(width: 8),
                        const Text('Детекции'),
                        if (_detections.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.blue.withValues(alpha: 0.3),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '${_detections.length}',
                              style: const TextStyle(fontSize: 11),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              )
            : null,
      ),
      body: widget.showEventsTab
          ? TabBarView(
              controller: _tabController,
              children: [_buildEventsTab(), _buildDetectionsTab()],
            )
          : _buildDetectionsTab(),
    );
  }

  Widget _buildEventsTab() {
    if (_isLoadingEvents) {
      return const LoadingIndicator.fullScreen(message: 'Загрузка событий...');
    }

    if (_eventsError != null) {
      return _buildErrorState(_eventsError!, _loadEvents);
    }

    if (_events.isEmpty) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.event_busy, color: Colors.white70, size: 64),
            SizedBox(height: 16),
            Text(
              'Нет событий движения',
              style: TextStyle(color: Colors.white70, fontSize: 16),
            ),
          ],
        ),
      );
    }

    final filteredEvents = _getFilteredEvents();
    final activeTotal = _events.length;
    final filteredTotal = filteredEvents.length;
    final isCustomMode = _eventsDatePreset == _DetectionDatePreset.custom;

    return Column(
      children: [
        if (_events.length > 1)
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            decoration: const BoxDecoration(
              color: Color(0xFF141414),
              border: Border(bottom: BorderSide(color: Colors.white12)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Фильтры',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (_eventsDateRange != null)
                      TextButton(
                        onPressed: () => setState(() {
                          _eventsDateRange = null;
                          _eventsDatePreset = _DetectionDatePreset.all;
                        }),
                        child: const Text(
                          'Сбросить период',
                          style: TextStyle(fontSize: 11),
                        ),
                      ),
                    IconButton(
                      onPressed: () {
                        setState(() {
                          _eventsSortNewestFirst = !_eventsSortNewestFirst;
                        });
                      },
                      tooltip: 'Сортировка',
                      icon: Icon(
                        _eventsSortNewestFirst
                            ? Icons.arrow_downward
                            : Icons.arrow_upward,
                        color: Colors.white70,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Container(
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
                            ? _buildDetectionDateActionButton(
                                value: _eventsDateLabel(),
                                accentColor: Colors.blue,
                                onTap: _openEventsCustomRangeDialog,
                              )
                            : _buildDetectionDateActionButton(
                                value: _eventsDateLabel(),
                                accentColor: Colors.orange,
                                onTap: _openEventsPresetDialog,
                              ),
                      ),
                      const SizedBox(width: 6),
                      _buildDetectionDateModeIconButton(
                        tooltip: 'Готовый пресет',
                        icon: Icons.schedule_outlined,
                        active: !isCustomMode,
                        accentColor: Colors.orange,
                        onTap: () {
                          if (_eventsDatePreset ==
                              _DetectionDatePreset.custom) {
                            _applyEventsDatePreset(_DetectionDatePreset.all);
                          }
                        },
                      ),
                      const SizedBox(width: 4),
                      _buildDetectionDateModeIconButton(
                        tooltip: 'Свой интервал',
                        icon: Icons.edit_calendar_outlined,
                        active: isCustomMode,
                        accentColor: Colors.blue,
                        onTap: _openEventsCustomRangeDialog,
                      ),
                    ],
                  ),
                ),
                if (activeTotal != filteredTotal || _eventsDateRange != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Показано: $filteredTotal из $activeTotal',
                      style: const TextStyle(
                        color: Colors.white38,
                        fontSize: 11,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        Expanded(
          child: filteredEvents.isEmpty
              ? const Center(
                  child: Text(
                    'Нет событий по фильтру',
                    style: TextStyle(color: Colors.white38, fontSize: 14),
                  ),
                )
              : _buildEventsGrid(filteredEvents),
        ),
      ],
    );
  }

  Widget _buildDetectionsTab() {
    if (_isLoadingDetections) {
      return const LoadingIndicator.fullScreen(message: 'Загрузка детекций...');
    }

    if (_detectionsError != null) {
      return _buildErrorState(_detectionsError!, _loadDetections);
    }

    if (_detections.isEmpty) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.analytics_outlined, color: Colors.white70, size: 64),
            SizedBox(height: 16),
            Text(
              'Нет детекций',
              style: TextStyle(color: Colors.white70, fontSize: 16),
            ),
            SizedBox(height: 8),
            Text(
              'Создайте запрос аналитики',
              style: TextStyle(color: Colors.white54, fontSize: 14),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    final detectionTypes = _getDetectionTypes();
    final filteredDetections = _getFilteredDetections();
    final showCameraFilter = (widget.detectionCameraIds?.length ?? 0) > 1;
    final activeTotal = _detections.length;
    final filteredTotal = filteredDetections.length;
    final isCustomMode = _detectionDatePreset == _DetectionDatePreset.custom;

    return Column(
      children: [
        if (showCameraFilter)
          Container(
            height: 44,
            decoration: const BoxDecoration(
              color: Color(0xFF111111),
              border: Border(bottom: BorderSide(color: Colors.white12)),
            ),
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              children: [
                _buildCameraChip(null, 'Все'),
                ...?widget.detectionCameraIds?.map((id) {
                  final name = widget.detectionCameraNames?[id] ?? 'Камера $id';
                  return Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: _buildCameraChip(id, name),
                  );
                }),
              ],
            ),
          ),
        if (detectionTypes.isNotEmpty || _detections.length > 1)
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            decoration: const BoxDecoration(
              color: Color(0xFF141414),
              border: Border(bottom: BorderSide(color: Colors.white12)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Фильтры',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (_detectionDateRange != null)
                      TextButton(
                        onPressed: () => setState(() {
                          _detectionDateRange = null;
                          _detectionDatePreset = _DetectionDatePreset.all;
                        }),
                        child: const Text(
                          'Сбросить период',
                          style: TextStyle(fontSize: 11),
                        ),
                      ),
                    IconButton(
                      onPressed: () {
                        setState(() {
                          _detectionsSortNewestFirst =
                              !_detectionsSortNewestFirst;
                        });
                      },
                      tooltip: 'Сортировка',
                      icon: Icon(
                        _detectionsSortNewestFirst
                            ? Icons.arrow_downward
                            : Icons.arrow_upward,
                        color: Colors.white70,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Container(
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
                            ? _buildDetectionDateActionButton(
                                value: _detectionDateLabel(),
                                accentColor: Colors.blue,
                                onTap: _openDetectionCustomRangeDialog,
                              )
                            : _buildDetectionDateActionButton(
                                value: _detectionDateLabel(),
                                accentColor: Colors.orange,
                                onTap: _openDetectionPresetDialog,
                              ),
                      ),
                      const SizedBox(width: 6),
                      _buildDetectionDateModeIconButton(
                        tooltip: 'Готовый пресет',
                        icon: Icons.schedule_outlined,
                        active: !isCustomMode,
                        accentColor: Colors.orange,
                        onTap: () {
                          if (_detectionDatePreset ==
                              _DetectionDatePreset.custom) {
                            _applyDetectionDatePreset(_DetectionDatePreset.all);
                          }
                        },
                      ),
                      const SizedBox(width: 4),
                      _buildDetectionDateModeIconButton(
                        tooltip: 'Свой интервал',
                        icon: Icons.edit_calendar_outlined,
                        active: isCustomMode,
                        accentColor: Colors.blue,
                        onTap: _openDetectionCustomRangeDialog,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    if (detectionTypes.isNotEmpty)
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
                    if (detectionTypes.isNotEmpty) const SizedBox(width: 8),
                    Row(
                      children: [
                        const Icon(
                          Icons.verified,
                          color: Colors.white38,
                          size: 16,
                        ),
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
                if (activeTotal != filteredTotal ||
                    _detectionTypeFilter != null ||
                    _cameraIdFilter.isNotEmpty ||
                    _detectionDateRange != null ||
                    _detectionMinConfidence > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Показано: $filteredTotal из $activeTotal',
                      style: const TextStyle(
                        color: Colors.white38,
                        fontSize: 11,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        Expanded(
          child: filteredDetections.isEmpty
              ? const Center(
                  child: Text(
                    'Нет детекций по фильтру',
                    style: TextStyle(color: Colors.white38, fontSize: 14),
                  ),
                )
              : _buildDetectionsGrid(filteredDetections),
        ),
      ],
    );
  }

  Widget _buildCameraChip(int? cameraId, String label) {
    // cameraId == null означает "Все"
    final isAllChip = cameraId == null;
    final isActive = isAllChip
        ? _cameraIdFilter.isEmpty
        : _cameraIdFilter.contains(cameraId);
    return InkWell(
      onTap: () => setState(() {
        if (isAllChip) {
          _cameraIdFilter = {};
        } else {
          final updated = Set<int>.from(_cameraIdFilter);
          if (updated.contains(cameraId)) {
            updated.remove(cameraId);
          } else {
            updated.add(cameraId);
          }
          _cameraIdFilter = updated;
        }
      }),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          color: isActive ? Colors.blue.withValues(alpha: 0.3) : Colors.white10,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isActive ? Colors.blue : Colors.transparent,
            width: 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isActive ? Colors.blue : Colors.white54,
            fontSize: 12,
            fontWeight: isActive ? FontWeight.w600 : FontWeight.normal,
          ),
        ),
      ),
    );
  }

  Widget _buildDetectionDateActionButton({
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

  Widget _buildDetectionPresetDialogSectionLabel(String label) {
    return Text(
      label,
      style: const TextStyle(
        color: Colors.white54,
        fontSize: 11,
        fontWeight: FontWeight.w600,
      ),
    );
  }

  Widget _buildDetectionPresetChoiceChip({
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

  Widget _buildDetectionDateModeIconButton({
    required String tooltip,
    required IconData icon,
    required bool active,
    required Color accentColor,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: active
            ? accentColor.withValues(alpha: 0.16)
            : Colors.white.withValues(alpha: 0.04),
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
              color: active ? accentColor : Colors.white70,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDetectionDateTimeFilterField({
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

  Widget _buildErrorState(String error, VoidCallback onRetry) {
    return Center(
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
            error,
            style: const TextStyle(color: Colors.white70, fontSize: 14),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          ElevatedButton(onPressed: onRetry, child: const Text('Повторить')),
        ],
      ),
    );
  }

  Widget _buildEventsGrid(List<MotionEvent> events) {
    return Scrollbar(
      thumbVisibility: true,
      thickness: 8,
      radius: const Radius.circular(4),
      child: GridView.builder(
        padding: const EdgeInsets.all(16),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: MediaQuery.of(context).size.width > 1200
              ? 4
              : MediaQuery.of(context).size.width > 800
              ? 3
              : MediaQuery.of(context).size.width > 600
              ? 2
              : 1,
          crossAxisSpacing: 16,
          mainAxisSpacing: 16,
          childAspectRatio: 1.5,
        ),
        itemCount: events.length,
        itemBuilder: (context, index) => _buildEventCard(events[index]),
      ),
    );
  }

  Widget _buildDetectionsGrid(List<Detection> detections) {
    return Scrollbar(
      thumbVisibility: true,
      thickness: 8,
      radius: const Radius.circular(4),
      child: GridView.builder(
        padding: const EdgeInsets.all(16),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: MediaQuery.of(context).size.width > 1200
              ? 4
              : MediaQuery.of(context).size.width > 800
              ? 3
              : MediaQuery.of(context).size.width > 600
              ? 2
              : 1,
          crossAxisSpacing: 16,
          mainAxisSpacing: 16,
          childAspectRatio: 1.8,
        ),
        itemCount: detections.length,
        itemBuilder: (context, index) => _buildDetectionCard(detections[index]),
      ),
    );
  }

  Widget _buildEventCard(MotionEvent event) {
    return Card(
      key: ValueKey(event.id),
      color: const Color(0xFF222222),
      child: InkWell(
        onTap: () => _openEvent(event),
        borderRadius: BorderRadius.circular(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Container(
                width: double.infinity,
                decoration: const BoxDecoration(
                  color: Color(0xFF1a1a1a),
                  borderRadius: BorderRadius.only(
                    topLeft: Radius.circular(12),
                    topRight: Radius.circular(12),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: event.id != null
                    ? AuthenticatedImage(
                        cameraId: widget.recorder!.camera.id,
                        fit: BoxFit.cover,
                        eventId: event.id,
                      )
                    : Center(
                        child: Icon(
                          Icons.motion_photos_on,
                          color: Colors.green.withValues(alpha: 0.5),
                          size: 48,
                        ),
                      ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.access_time,
                        color: Colors.white70,
                        size: 14,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          _formatDateTime(event.startTime),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Icon(Icons.timer, color: Colors.white60, size: 14),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          _formatDuration(event.start, event.end),
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 11,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const Icon(
                        Icons.play_circle_outline,
                        color: Colors.green,
                        size: 20,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDetectionCard(Detection detection) {
    final typeColor = _parseHexColor(detection.colorHex);

    return Card(
      key: ValueKey(detection.id),
      color: const Color(0xFF222222),
      child: InkWell(
        onTap: () => _openDetection(detection),
        borderRadius: BorderRadius.circular(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Container(
                width: double.infinity,
                decoration: const BoxDecoration(
                  color: Color(0xFF1a1a1a),
                  borderRadius: BorderRadius.only(
                    topLeft: Radius.circular(12),
                    topRight: Radius.circular(12),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  children: [
                    // Скриншот детекции
                    AuthenticatedImage(
                      cameraId: detection.cameraId,
                      detectionId: detection.id,
                      fit: BoxFit.cover,
                    ),
                    // Тип объекта
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: typeColor.withValues(alpha: 0.8),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _getDetectionIcon(detection),
                              color: Colors.white,
                              size: 12,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              _getDetectionTypeText(detection),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    // Уверенность детекции
                    if (detection.confidence != null)
                      Positioned(
                        top: 8,
                        left: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '${(detection.confidence! * 100).toStringAsFixed(0)}%',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if ((widget.detectionCameraIds?.length ?? 0) > 1) ...[
                    Row(
                      children: [
                        const Icon(
                          Icons.videocam,
                          color: Colors.white54,
                          size: 14,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            _getCameraName(detection),
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 11,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                  ],
                  Row(
                    children: [
                      const Icon(
                        Icons.access_time,
                        color: Colors.white70,
                        size: 14,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          detection.time != null
                              ? _formatDateTime(detection.time!)
                              : '—',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const Icon(
                        Icons.play_circle_outline,
                        color: Colors.blue,
                        size: 20,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
