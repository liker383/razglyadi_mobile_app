import 'package:flutter/material.dart';
import '../errors/app_error.dart';
import '../errors/app_error_ui.dart';
import '../services/api_service.dart';
import '../models/analytics_request.dart';
import '../widgets/loading_indicator.dart';
import 'events_and_detections_screen.dart';
import 'package:intl/intl.dart';

/// Результат выбора запроса аналитики
class AnalyticsRequestResult {
  final int cameraId;
  final int timestamp;
  const AnalyticsRequestResult({
    required this.cameraId,
    required this.timestamp,
  });
}

class AnalyticsRequestsScreen extends StatefulWidget {
  final ApiService apiService;
  final Set<int>? cameraIds;
  final DateTimeRange? dateRange;
  final String? title;
  final bool openDetectionsOnTap;

  const AnalyticsRequestsScreen({
    super.key,
    required this.apiService,
    this.cameraIds,
    this.dateRange,
    this.title,
    this.openDetectionsOnTap = false,
  });

  @override
  State<AnalyticsRequestsScreen> createState() =>
      _AnalyticsRequestsScreenState();
}

class _AnalyticsRequestsScreenState extends State<AnalyticsRequestsScreen> {
  List<AnalyticsRequest> _requests = [];
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadRequests();
  }

  Future<void> _loadRequests() async {
    final hasCachedRequests = _requests.isNotEmpty;
    setState(() {
      _isLoading = !hasCachedRequests;
      if (_error != null) _error = null;
    });

    try {
      final response = await widget.apiService.getAnalyticsRequests();

      // Сортируем запросы по времени создания (новые сначала)
      var requests = response.requests;
      requests.sort((a, b) {
        if (a.createdAt != null && b.createdAt != null) {
          return b.createdAt!.compareTo(a.createdAt!);
        }
        final aStart = a.startTime;
        final bStart = b.startTime;
        if (aStart != null && bStart != null) {
          return bStart.compareTo(aStart);
        }
        return 0;
      });

      final cameraIds = widget.cameraIds;
      final dateRange = widget.dateRange;
      if (cameraIds != null && cameraIds.isNotEmpty) {
        requests = requests
            .where((request) => cameraIds.contains(request.cameraId))
            .toList();
      }
      if (dateRange != null) {
        requests = requests
            .where((request) => _requestIntersectsRange(request, dateRange))
            .toList();
      }

      if (mounted) {
        setState(() {
          _requests = requests;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        final message = AppErrorMapper.map(
          e,
          fallbackMessage: 'Не удалось загрузить запросы аналитики.',
        ).userMessage;
        setState(() {
          if (!hasCachedRequests) _error = message;
          _isLoading = false;
        });
        if (hasCachedRequests) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(message)));
        }
      }
    }
  }

  String _formatDateTime(DateTime dateTime) {
    return DateFormat('dd.MM.yyyy HH:mm').format(dateTime);
  }

  String _formatDateTimeShort(DateTime dateTime) {
    return DateFormat('dd.MM HH:mm').format(dateTime);
  }

  String _formatSeconds(int seconds) {
    if (seconds < 60) {
      return '$seconds сек';
    } else if (seconds < 3600) {
      final mins = seconds ~/ 60;
      final secs = seconds % 60;
      return secs > 0 ? '$mins мин $secs сек' : '$mins мин';
    } else {
      final hours = seconds ~/ 3600;
      final mins = (seconds % 3600) ~/ 60;
      return mins > 0 ? '$hours ч $mins мин' : '$hours ч';
    }
  }

  bool _requestIntersectsRange(AnalyticsRequest request, DateTimeRange range) {
    final requestStart = request.startTime;
    final requestEnd = request.endTime;
    if (requestStart == null || requestEnd == null) {
      return false;
    }
    return !requestEnd.isBefore(range.start) &&
        !requestStart.isAfter(range.end);
  }

  Color _getStatusColor(AnalyticsRequest request) {
    if (request.isPending) return Colors.orange;
    if (request.isProcessing) return Colors.blue;
    if (request.isCompleted) return Colors.green;
    if (request.isFailed) return Colors.red;
    return Colors.grey;
  }

  String _getStatusText(AnalyticsRequest request) {
    if (request.isPending) return 'В очереди';
    if (request.isProcessing) return 'Обработка';
    if (request.isCompleted) return 'Завершено';
    if (request.isFailed) return 'Ошибка';
    return request.status;
  }

  Future<void> _onRequestTap(AnalyticsRequest request) async {
    if (request.isProcessing) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Запрос ещё обрабатывается'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }

    if (request.isPending) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Запрос в очереди на обработку'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }

    if (request.isFailed) {
      await handleAppError(
        context,
        AppErrorException(
          AppError(
            type: AppErrorType.server,
            userMessage: 'Запрос аналитики завершился с ошибкой.',
            technicalMessage: request.status,
            shouldLog: false,
          ),
        ),
        redirectToLogin: false,
      );
      return;
    }

    // Запрос завершён — либо открываем детекции, либо возвращаем результат
    if (request.isCompleted && request.startTime != null) {
      if (widget.openDetectionsOnTap) {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (context) => EventsAndDetectionsScreen(
              apiService: widget.apiService,
              initialTab: 0,
              showEventsTab: false,
              title: 'Детекции',
              detectionCameraIds: {request.cameraId},
              detectionCameraNames: {
                request.cameraId:
                    request.cameraName ?? 'Камера ${request.cameraId}',
              },
              initialDetectionDateRange: request.endTime != null
                  ? DateTimeRange(
                      start: request.startTime!,
                      end: request.endTime!,
                    )
                  : null,
            ),
          ),
        );
        return;
      }
      if (mounted) {
        Navigator.of(context).pop(
          AnalyticsRequestResult(
            cameraId: request.cameraId,
            timestamp: request.startTime!.millisecondsSinceEpoch ~/ 1000,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.title ?? 'Запросы аналитики';
    return Scaffold(
      backgroundColor: const Color(0xFF1a1a1a),
      appBar: AppBar(
        backgroundColor: const Color(0xFF111111),
        title: Text(title, style: TextStyle(color: Colors.white, fontSize: 18)),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.of(context).pop(),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: Colors.white),
            onPressed: _loadRequests,
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const LoadingIndicator.fullScreen(message: 'Загрузка запросов...');
    }

    if (_error != null) {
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
              _error!,
              style: const TextStyle(color: Colors.white70, fontSize: 14),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: _loadRequests,
              child: const Text('Повторить'),
            ),
          ],
        ),
      );
    }

    if (_requests.isEmpty) {
      final hasFilters =
          (widget.cameraIds?.isNotEmpty ?? false) || widget.dateRange != null;
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.analytics_outlined,
              color: Colors.white70,
              size: 64,
            ),
            const SizedBox(height: 16),
            Text(
              hasFilters
                  ? 'Нет запросов по выбранной области'
                  : 'Нет запросов аналитики',
              style: TextStyle(color: Colors.white70, fontSize: 16),
            ),
            const SizedBox(height: 8),
            Text(
              hasFilters
                  ? 'Измените период или выберите другие камеры'
                  : 'Создайте запрос через иконку глазика\nна экране камеры',
              style: TextStyle(color: Colors.white54, fontSize: 14),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: _requests.length,
      separatorBuilder: (context, index) =>
          const Divider(color: Colors.white12, height: 1),
      itemBuilder: (context, index) {
        final request = _requests[index];
        return _buildRequestRow(request);
      },
    );
  }

  Widget _buildRequestRow(AnalyticsRequest request) {
    final statusColor = _getStatusColor(request);

    return InkWell(
      onTap: () => _onRequestTap(request),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            // Иконка статуса
            SizedBox(
              width: 32,
              child: request.isProcessing
                  ? SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(statusColor),
                      ),
                    )
                  : Icon(
                      request.isCompleted
                          ? Icons.check_circle
                          : request.isFailed
                          ? Icons.error
                          : Icons.hourglass_empty,
                      color: statusColor,
                      size: 20,
                    ),
            ),
            const SizedBox(width: 12),
            // Основная информация
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Камера и статус
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          request.cameraName ?? 'Камера ${request.cameraId}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          _getStatusText(request),
                          style: TextStyle(
                            color: statusColor,
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  // Период анализа
                  Row(
                    children: [
                      const Icon(
                        Icons.date_range,
                        color: Colors.white54,
                        size: 14,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        request.startTime != null && request.endTime != null
                            ? '${_formatDateTimeShort(request.startTime!)} — ${_formatDateTimeShort(request.endTime!)}'
                            : '—',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                      if (request.analyzedDuration != null &&
                          request.analyzedDuration! > 0) ...[
                        const SizedBox(width: 12),
                        const Icon(
                          Icons.timelapse,
                          color: Colors.green,
                          size: 14,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _formatSeconds(request.analyzedDuration!),
                          style: const TextStyle(
                            color: Colors.green,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  // Автор и время создания
                  Row(
                    children: [
                      if (request.user != null) ...[
                        const Icon(
                          Icons.person_outline,
                          color: Colors.white38,
                          size: 14,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          request.userName!,
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(width: 12),
                      ],
                      if (request.createdAt != null) ...[
                        const Icon(
                          Icons.access_time,
                          color: Colors.white38,
                          size: 14,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _formatDateTime(request.createdAt!),
                          style: const TextStyle(
                            color: Colors.white38,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            // Стрелка для навигации (если завершён)
            if (request.isCompleted)
              const Padding(
                padding: EdgeInsets.only(left: 8),
                child: Icon(
                  Icons.chevron_right,
                  color: Colors.white38,
                  size: 24,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
