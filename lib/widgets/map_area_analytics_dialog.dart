import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../services/api_service.dart';
import 'period_selector_widget.dart';

class MapAreaCameraItem {
  final int cameraId;
  final String cameraName;

  const MapAreaCameraItem({
    required this.cameraId,
    required this.cameraName,
  });
}

class MapAreaPeriodResult {
  final DateTime start;
  final DateTime end;

  const MapAreaPeriodResult({
    required this.start,
    required this.end,
  });
}

enum MapAreaAnalyticsDialogMode { request, view }

class MapAreaAnalyticsDialog extends StatefulWidget {
  final ApiService apiService;
  final List<MapAreaCameraItem> cameras;
  final MapAreaAnalyticsDialogMode mode;

  const MapAreaAnalyticsDialog({
    super.key,
    required this.apiService,
    required this.cameras,
    required this.mode,
  });

  @override
  State<MapAreaAnalyticsDialog> createState() => _MapAreaAnalyticsDialogState();
}

class _MapAreaAnalyticsDialogState extends State<MapAreaAnalyticsDialog> {
  static const _analyticsIntervals = [
    QuickInterval('15 мин', 15),
    QuickInterval('30 мин', 30),
    QuickInterval('1 час', 60),
    QuickInterval('2 часа', 120),
    QuickInterval('6 часов', 360),
    QuickInterval('12 часов', 720),
    QuickInterval('24 часа', 1440),
  ];

  late DateTime _cursorPosition;
  int _selectedMinutes = 60;
  bool _isProcessing = false;
  String? _errorMessage;
  int _successCount = 0;
  int _failureCount = 0;
  bool _completed = false;

  bool get _isRequestMode =>
      widget.mode == MapAreaAnalyticsDialogMode.request;

  DateTime get _startDate => _cursorPosition;
  DateTime get _endDate =>
      _cursorPosition.add(Duration(minutes: _selectedMinutes));

  @override
  void initState() {
    super.initState();
    _cursorPosition = DateTime.now().subtract(const Duration(hours: 1));
  }

  Future<void> _execute() async {
    if (_isRequestMode) {
      await _submitAnalytics();
      return;
    }

    if (!mounted) return;
    Navigator.of(context).pop(
      MapAreaPeriodResult(start: _startDate, end: _endDate),
    );
  }

  Future<void> _submitAnalytics() async {
    setState(() {
      _isProcessing = true;
      _errorMessage = null;
      _successCount = 0;
      _failureCount = 0;
    });

    try {
      var successCount = 0;
      var failureCount = 0;

      for (final camera in widget.cameras) {
        final success = await widget.apiService.createAnalyticsRequest(
          cameraId: camera.cameraId,
          start: _startDate,
          end: _endDate,
        );
        if (success) {
          successCount += 1;
        } else {
          failureCount += 1;
        }
        if (!mounted) return;
        setState(() {
          _successCount = successCount;
          _failureCount = failureCount;
        });
      }

      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _completed = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _errorMessage = 'Ошибка: $e';
      });
    }
  }

  String get _title => _isRequestMode
      ? 'Запрос аналитики по области'
      : 'Просмотр аналитики по области';

  String get _executeButtonText =>
      _isRequestMode ? 'Запросить' : 'Смотреть';

  @override
  Widget build(BuildContext context) {
    final cameraCount = widget.cameras.length;
    final cameraPreview = widget.cameras.take(5).toList(growable: false);

    return AlertDialog(
      backgroundColor: const Color(0xFF222222),
      title: Text(_title, style: const TextStyle(color: Colors.white)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Камер выбрано: $cameraCount',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: cameraPreview
                  .map(
                    (camera) => Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1A1A1A),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.08),
                        ),
                      ),
                      child: Text(
                        camera.cameraName,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
            if (cameraCount > cameraPreview.length) ...[
              const SizedBox(height: 8),
              Text(
                'И ещё ${cameraCount - cameraPreview.length} камер',
                style: const TextStyle(color: Colors.white38, fontSize: 12),
              ),
            ],
            const SizedBox(height: 16),
            PeriodSelectorWidget(
              cursorPosition: _cursorPosition,
              selectedMinutes: _selectedMinutes,
              onDurationChanged: (minutes) {
                setState(() {
                  _selectedMinutes = minutes;
                  _errorMessage = null;
                });
              },
              onCursorChanged: (cursor) {
                setState(() {
                  _cursorPosition = cursor;
                  _errorMessage = null;
                });
              },
              readOnly: _isProcessing || _completed,
              intervals: _analyticsIntervals,
              allowCustomDuration: true,
              maxCustomMinutes: 1440,
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF1A1A1A),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Выбранный период',
                    style: TextStyle(
                      color: Colors.white54,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${DateFormat('dd.MM.yyyy HH:mm').format(_startDate)} — ${DateFormat('dd.MM.yyyy HH:mm').format(_endDate)}',
                    style: const TextStyle(color: Colors.white70),
                  ),
                ],
              ),
            ),
            if (_isProcessing) ...[
              const SizedBox(height: 16),
              const LinearProgressIndicator(),
              const SizedBox(height: 10),
              Text(
                _isRequestMode
                    ? 'Создаю запросы: $_successCount успешно, $_failureCount с ошибкой'
                    : 'Подготовка...',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
                textAlign: TextAlign.center,
              ),
            ],
            if (_completed && _isRequestMode) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.green.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: Colors.green.withValues(alpha: 0.3),
                  ),
                ),
                child: Text(
                  _failureCount == 0
                      ? 'Запросы созданы для $_successCount камер'
                      : 'Созданы запросы для $_successCount камер. Ошибок: $_failureCount',
                  style: const TextStyle(color: Colors.white70),
                ),
              ),
            ],
            if (_errorMessage != null) ...[
              const SizedBox(height: 16),
              Text(
                _errorMessage!,
                style: const TextStyle(color: Colors.redAccent, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isProcessing ? null : () => Navigator.of(context).pop(),
          child: Text(
            _completed && _isRequestMode ? 'Закрыть' : 'Отмена',
            style: const TextStyle(color: Colors.white70),
          ),
        ),
        if (!_completed)
          ElevatedButton(
            onPressed:
                _isProcessing || widget.cameras.isEmpty ? null : _execute,
            child: Text(_executeButtonText),
          ),
      ],
    );
  }
}
