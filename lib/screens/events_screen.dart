import 'package:flutter/material.dart';
import 'package:razglyadi_mobile_app/widgets/authenticated_image.dart';
import '../errors/app_error.dart';
import '../services/api_service.dart';
import '../models/motion_event.dart';
import '../models/recorder.dart';
import '../widgets/loading_indicator.dart';
import 'package:intl/intl.dart';

class EventsScreen extends StatefulWidget {
  final ApiService apiService;
  final Recorder recorder;

  const EventsScreen({
    super.key,
    required this.apiService,
    required this.recorder,
  });

  @override
  State<EventsScreen> createState() => _EventsScreenState();
}

class _EventsScreenState extends State<EventsScreen> {
  List<MotionEvent> _events = [];
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadEvents();
  }

  Future<void> _loadEvents() async {
    final hasCachedEvents = _events.isNotEmpty;
    setState(() {
      _isLoading = !hasCachedEvents;
      if (_error != null) _error = null;
    });

    try {
      // Загружаем события для конкретной камеры
      final response = await widget.apiService.getMotionEvents(
        widget.recorder.camera.id,
      );

      // Сортируем события по времени (новые сначала)
      final events = response.motionEvents;
      events.sort((a, b) => b.start.compareTo(a.start));

      if (mounted) {
        setState(() {
          _events = events;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        final message = AppErrorMapper.map(
          e,
          fallbackMessage: 'Не удалось загрузить события.',
        ).userMessage;
        setState(() {
          if (!hasCachedEvents) _error = message;
          _isLoading = false;
        });
        if (hasCachedEvents) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(message)));
        }
      }
    }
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
    // Закрываем экран событий и возвращаемся к камере с нужной временной меткой
    Navigator.of(context).pop(event.start);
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
            const Text(
              'События движения',
              style: TextStyle(color: Colors.white, fontSize: 18),
            ),
            Text(
              widget.recorder.camera.name,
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
            onPressed: _loadEvents,
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const LoadingIndicator.fullScreen(message: 'Загрузка событий...');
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
              onPressed: _loadEvents,
              child: const Text('Повторить'),
            ),
          ],
        ),
      );
    }

    if (_events.isEmpty) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.event_busy, color: Colors.white70, size: 64),
            SizedBox(height: 16),
            Text(
              'Нет событий',
              style: TextStyle(color: Colors.white70, fontSize: 16),
            ),
          ],
        ),
      );
    }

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
        itemCount: _events.length,
        itemBuilder: (context, index) {
          final event = _events[index];

          return Card(
            color: const Color(0xFF222222),
            child: InkWell(
              onTap: () => _openEvent(event),
              borderRadius: BorderRadius.circular(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Превью изображения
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
                              cameraId: widget.recorder.camera.id,
                              fit: BoxFit.cover,
                              eventId: event.id,
                            )
                          : Center(
                              child: Icon(
                                Icons.motion_photos_on,
                                color: Colors.green.withOpacity(0.5),
                                size: 48,
                              ),
                            ),
                    ),
                  ),
                  // Информация о событии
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
                            const Icon(
                              Icons.timer,
                              color: Colors.white60,
                              size: 14,
                            ),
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
        },
      ),
    );
  }
}
