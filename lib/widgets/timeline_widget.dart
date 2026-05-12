import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:intl/date_symbol_data_local.dart';
import '../models/recording.dart';
import '../models/motion_event.dart';

class TimelineWidget extends StatefulWidget {
  final List<Recording> recordings;
  final List<MotionEvent> motionEvents;
  final Function(int timestamp) onTimeSelected;
  final int? currentPlaybackTimestamp; // Текущее время воспроизведения
  final bool isLive; // Режим онлайн или архив

  const TimelineWidget({
    super.key,
    required this.recordings,
    required this.motionEvents,
    required this.onTimeSelected,
    this.currentPlaybackTimestamp,
    this.isLive = false,
  });

  @override
  State<TimelineWidget> createState() => _TimelineWidgetState();
}

class _TimelineWidgetState extends State<TimelineWidget> {
  final ScrollController _scrollController = ScrollController();

  // Временной диапазон (последние 24 часа)
  late DateTime _startTime;
  late DateTime _endTime;

  // Масштаб (пикселей на час)
  double _pixelsPerHour = 100.0;

  @override
  void initState() {
    super.initState();
    initializeDateFormatting('ru', null);
    _setToday();
  }

  void _setToday() {
    final now = DateTime.now();
    _endTime = DateTime(now.year, now.month, now.day, 23, 59, 59);
    _startTime = DateTime(now.year, now.month, now.day, 0, 0, 0);

    // Прокручиваем в конец (к текущему времени)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
      }
    });
  }

  void _goToPreviousDay() {
    setState(() {
      _startTime = _startTime.subtract(const Duration(days: 1));
      _endTime = _endTime.subtract(const Duration(days: 1));
    });
  }

  void _goToNextDay() {
    setState(() {
      _startTime = _startTime.add(const Duration(days: 1));
      _endTime = _endTime.add(const Duration(days: 1));
    });
  }

  void _goToToday() {
    setState(() {
      _setToday();
    });
  }

  Future<void> _selectDate() async {
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: _startTime,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.dark(
              primary: Color(0xFF1976d2),
              onPrimary: Colors.white,
              surface: Color(0xFF222222),
              onSurface: Colors.white,
            ),
          ),
          child: child!,
        );
      },
    );

    if (pickedDate != null) {
      setState(() {
        _startTime = DateTime(
          pickedDate.year,
          pickedDate.month,
          pickedDate.day,
          0,
          0,
          0,
        );
        _endTime = DateTime(
          pickedDate.year,
          pickedDate.month,
          pickedDate.day,
          23,
          59,
          59,
        );
      });
    }
  }

  bool _isToday() {
    final now = DateTime.now();
    return _startTime.year == now.year &&
        _startTime.month == now.month &&
        _startTime.day == now.day;
  }

  @override
  void didUpdateWidget(TimelineWidget oldWidget) {
    super.didUpdateWidget(oldWidget);

    // Автоматически прокручиваем к текущему времени воспроизведения
    if (widget.currentPlaybackTimestamp != null &&
        widget.currentPlaybackTimestamp != oldWidget.currentPlaybackTimestamp) {
      _scrollToTimestamp(widget.currentPlaybackTimestamp!);
    }
  }

  void _scrollToTimestamp(int timestamp) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;

      final time = DateTime.fromMillisecondsSinceEpoch(timestamp * 1000);

      // Проверяем что время в пределах видимого диапазона
      if (time.isBefore(_startTime) || time.isAfter(_endTime)) return;

      final position = _timestampToPosition(time);
      final viewportWidth = _scrollController.position.viewportDimension;
      final targetScroll = (position - viewportWidth / 2).clamp(
        0.0,
        _scrollController.position.maxScrollExtent,
      );

      // Плавная прокрутка к позиции
      _scrollController.animateTo(
        targetScroll,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  double _timestampToPosition(DateTime time) {
    final diff = time.difference(_startTime).inMinutes;
    return diff * (_pixelsPerHour / 60.0);
  }

  DateTime _positionToTimestamp(double position) {
    final minutes = position / (_pixelsPerHour / 60.0);
    return _startTime.add(Duration(minutes: minutes.round()));
  }

  @override
  Widget build(BuildContext context) {
    final totalWidth = _timestampToPosition(_endTime);

    return Container(
      color: const Color(0xFF222222),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Заголовок с навигацией по датам
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Временная шкала',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Row(
                children: [
                  // Масштаб
                  IconButton(
                    icon: const Icon(
                      Icons.remove,
                      color: Colors.white70,
                      size: 20,
                    ),
                    onPressed: () {
                      setState(() {
                        _pixelsPerHour = (_pixelsPerHour / 1.5).clamp(
                          30.0,
                          500.0,
                        );
                      });
                    },
                    tooltip: 'Уменьшить масштаб',
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.add,
                      color: Colors.white70,
                      size: 20,
                    ),
                    onPressed: () {
                      setState(() {
                        _pixelsPerHour = (_pixelsPerHour * 1.5).clamp(
                          30.0,
                          500.0,
                        );
                      });
                    },
                    tooltip: 'Увеличить масштаб',
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Навигация по датам
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left, color: Colors.white70),
                    onPressed: _goToPreviousDay,
                    tooltip: 'Предыдущий день',
                  ),
                  TextButton.icon(
                    onPressed: _selectDate,
                    icon: const Icon(
                      Icons.calendar_today,
                      color: Colors.white,
                      size: 16,
                    ),
                    label: Text(
                      DateFormat('d MMMM yyyy', 'ru').format(_startTime),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.chevron_right,
                      color: Colors.white70,
                    ),
                    onPressed: _isToday() ? null : _goToNextDay,
                    tooltip: 'Следующий день',
                  ),
                ],
              ),
              TextButton(
                onPressed: _isToday() ? null : _goToToday,
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white70,
                  disabledForegroundColor: Colors.white30,
                ),
                child: const Text('Сегодня'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Легенда
          Row(
            children: [
              _buildLegendItem(Colors.blue.withOpacity(0.5), 'Записи'),
              const SizedBox(width: 16),
              _buildLegendItem(Colors.green.withOpacity(0.3), 'Движение'),
            ],
          ),
          const SizedBox(height: 12),
          // Таймлайн
          Expanded(
            child: GestureDetector(
              onTapDown: (details) {
                final renderBox = context.findRenderObject() as RenderBox;
                final localPosition = renderBox.globalToLocal(
                  details.globalPosition,
                );
                final scrollOffset = _scrollController.offset;
                final clickPosition = scrollOffset + localPosition.dx;
                final timestamp = _positionToTimestamp(clickPosition);

                // Находим ближайшую запись
                Recording? closestRecording;
                int? closestTimestamp;

                for (final recording in widget.recordings) {
                  if (timestamp.isAfter(recording.startTime) &&
                      timestamp.isBefore(recording.endTime)) {
                    closestRecording = recording;
                    closestTimestamp = timestamp.millisecondsSinceEpoch ~/ 1000;
                    break;
                  }
                }

                if (closestRecording != null && closestTimestamp != null) {
                  widget.onTimeSelected(closestTimestamp);
                }
              },
              // Свайп вверх/вниз для масштабирования
              onVerticalDragUpdate: (details) {
                setState(() {
                  // Свайп вверх = приближение, вниз = отдаление
                  final delta = -details.delta.dy;
                  if (delta > 0) {
                    // Увеличиваем масштаб
                    _pixelsPerHour = (_pixelsPerHour * 1.05).clamp(30.0, 500.0);
                  } else if (delta < 0) {
                    // Уменьшаем масштаб
                    _pixelsPerHour = (_pixelsPerHour / 1.05).clamp(30.0, 500.0);
                  }
                });
              },
              child: SingleChildScrollView(
                controller: _scrollController,
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: totalWidth,
                  child: Stack(
                    children: [
                      // Временные метки
                      ..._buildTimeMarkers(),
                      // События движения
                      ..._buildMotionEvents(),
                      // Записи
                      ..._buildRecordings(),
                      // Текущее время
                      _buildCurrentTimeMarker(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLegendItem(Color color, String label) {
    return Row(
      children: [
        Container(
          width: 20,
          height: 18,
          decoration: BoxDecoration(
            color: color,
            border: Border.all(color: color.withOpacity(0.8)),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: const TextStyle(color: Colors.white70, fontSize: 12),
        ),
      ],
    );
  }

  List<Widget> _buildTimeMarkers() {
    final markers = <Widget>[];
    var currentTime = DateTime(
      _startTime.year,
      _startTime.month,
      _startTime.day,
      _startTime.hour,
    );

    while (currentTime.isBefore(_endTime)) {
      final position = _timestampToPosition(currentTime);

      markers.add(
        Positioned(
          left: position,
          top: 0,
          bottom: 0,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                DateFormat('HH:mm').format(currentTime),
                style: const TextStyle(color: Colors.white70, fontSize: 10),
              ),
              Expanded(child: Container(width: 1, color: Colors.white24)),
            ],
          ),
        ),
      );

      currentTime = currentTime.add(const Duration(hours: 1));
    }

    return markers;
  }

  List<Widget> _buildRecordings() {
    return widget.recordings.map((recording) {
      final startPos = _timestampToPosition(recording.startTime);
      final endPos = _timestampToPosition(recording.endTime);
      final width = endPos - startPos;

      return Positioned(
        left: startPos,
        top: 30,
        width: width.clamp(2.0, double.infinity),
        height: 50,
        child: Container(
          decoration: BoxDecoration(
            color: Colors.blue.withOpacity(0.5),
            border: Border.all(color: Colors.blue.withOpacity(0.8)),
            borderRadius: BorderRadius.circular(4),
          ),
          child: width > 30
              ? Center(
                  child: Text(
                    DateFormat('HH:mm').format(recording.startTime),
                    style: const TextStyle(color: Colors.white, fontSize: 10),
                  ),
                )
              : null,
        ),
      );
    }).toList();
  }

  List<Widget> _buildMotionEvents() {
    return widget.motionEvents.map((event) {
      final startPos = _timestampToPosition(event.startTime);
      final endPos = _timestampToPosition(event.endTime);
      final width = endPos - startPos;

      return Positioned(
        left: startPos,
        top: 90,
        width: width.clamp(2.0, double.infinity),
        height: 25,
        child: Container(
          decoration: BoxDecoration(
            color: Colors.green.withOpacity(0.3),
            border: Border.all(color: Colors.green.withOpacity(0.4)),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      );
    }).toList();
  }

  Widget _buildCurrentTimeMarker() {
    DateTime markerTime;

    // Если в режиме архива и есть текущее время воспроизведения
    if (!widget.isLive && widget.currentPlaybackTimestamp != null) {
      markerTime = DateTime.fromMillisecondsSinceEpoch(
        widget.currentPlaybackTimestamp! * 1000,
      );
    }
    // Если в режиме онлайн и смотрим сегодняшний день
    else if (widget.isLive && _isToday()) {
      markerTime = DateTime.now();
    }
    // Иначе не показываем маркер
    else {
      return const SizedBox.shrink();
    }

    // Проверяем что маркер в пределах видимого диапазона
    if (markerTime.isBefore(_startTime) || markerTime.isAfter(_endTime)) {
      return const SizedBox.shrink();
    }

    final position = _timestampToPosition(markerTime);

    return Positioned(
      left: position,
      top: 0,
      bottom: 0,
      child: Container(
        width: 2,
        color: Colors.red,
        child: Align(
          alignment: Alignment.topCenter,
          child: Container(
            width: 8,
            height: 8,
            decoration: const BoxDecoration(
              color: Colors.red,
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
    );
  }
}
