import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../controllers/timeline_controller.dart';
import '../models/timeline_segment.dart';
import '../models/timeline_track.dart';
import '../models/timeline_bookmark.dart';
import '../logic/lod_calculator.dart';
import 'segment_preview_tooltip.dart';
import 'bookmark_dialog.dart';

double _getDetectionBaseRadius(double trackHeight) {
  // Базовая высота как раньше: диаметр ~= (trackHeight - 10).
  return (trackHeight - 10.0) / 2;
}

/// Главный viewport таймлайна
class TimelineViewport extends StatefulWidget {
  final TimelineController controller;
  final double height;
  final ValueChanged<TimelineSegment>? onSegmentClick;
  final ValueChanged<DateTime>? onTimeClick;
  final bool enableMouseSupport;
  final int? cameraId; // Для загрузки скриншотов детекций

  const TimelineViewport({
    super.key,
    required this.controller,
    this.height = 300.0,
    this.onSegmentClick,
    this.onTimeClick,
    this.enableMouseSupport = true,
    this.cameraId,
  });

  @override
  State<TimelineViewport> createState() => _TimelineViewportState();
}

class _TimelineViewportState extends State<TimelineViewport>
    with SingleTickerProviderStateMixin {
  // Для жестов
  double? _lastScrollX;
  double? _lastScale;
  Offset? _lastFocalPoint;
  Offset? _lastHoverPosition;
  bool _hasMoved = false; // Флаг движения для различения tap/drag
  Offset? _tapStartPosition; // Позиция начала tap
  bool _isPinchZoom = false; // Флаг что идёт pinch-zoom
  DateTime?
  _gestureStartTime; // Время начала жеста для фильтрации коротких касаний
  DateTime? _lastPinchZoomEndTime; // Время завершения последнего pinch-zoom

  // Для превью
  OverlayEntry? _previewOverlayEntry;
  Offset? _previewPosition; // Глобальная позиция курсора
  TimelineSegment? _previewSegment;

  // Для анимации курсора
  late AnimationController _cursorAnimationController;
  late Animation<double> _cursorAnimation;

  @override
  void initState() {
    super.initState();

    // Анимация пульсации курсора
    _cursorAnimationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..repeat(reverse: true);

    _cursorAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _cursorAnimationController,
        curve: Curves.easeInOut,
      ),
    );

    widget.controller.addListener(_onControllerUpdate);
  }

  @override
  void dispose() {
    _hidePreviewOverlay();
    _cursorAnimationController.dispose();
    widget.controller.removeListener(_onControllerUpdate);
    super.dispose();
  }

  void _onControllerUpdate() {
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // Обновляем размер viewport в контроллере
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (widget.controller.viewportWidthPx != constraints.maxWidth) {
            widget.controller.updateViewportSize(constraints.maxWidth);
          }
        });

        return GestureDetector(
          // Используем только onScale для обработки и зума и скролла
          behavior: HitTestBehavior.opaque,
          onScaleStart: _onScaleStart,
          onScaleUpdate: _onScaleUpdate,
          onScaleEnd: _onScaleEnd,
          child: MouseRegion(
            onHover: widget.enableMouseSupport ? _onHover : null,
            onExit: widget.enableMouseSupport ? _onHoverExit : null,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerSignal: widget.enableMouseSupport
                  ? _onPointerSignal
                  : null,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // Слушаем изменения контроллера для перерисовки
                  ListenableBuilder(
                    listenable: widget.controller,
                    builder: (context, child) {
                      return Container(
                        width: constraints.maxWidth,
                        height: widget.height,
                        color: const Color(0xFF1E1E1E),
                        child: CustomPaint(
                          painter: TimelinePainter(
                            controller: widget.controller,
                            cursorAnimation: _cursorAnimation,
                          ),
                          size: Size(constraints.maxWidth, widget.height),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // Обработка жестов (Scale объединяет и скролл и зум)
  void _onScaleStart(ScaleStartDetails details) {
    _gestureStartTime = DateTime.now();
    _lastScale =
        null; // Не устанавливаем 1.0, чтобы избежать скачков при асинхронном касании пальцами
    _lastFocalPoint = details.focalPoint;
    _tapStartPosition = details.localFocalPoint; // Запоминаем позицию
    _hasMoved = false; // Сбрасываем флаг движения
    _isPinchZoom = false; // Сбрасываем флаг pinch-zoom
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    // Проверяем изменение scale (pinch-zoom) - это надёжнее чем pointerCount
    // Если scale != 1.0, значит идёт зум
    if ((details.scale - 1.0).abs() > 0.01) {
      // Pinch-zoom обнаружен - полностью блокируем tap
      if (!_isPinchZoom) {
        _isPinchZoom = true;
        _tapStartPosition = null; // Отменяем tap
      }
      _hasMoved = true;
    }

    // Проверяем количество пальцев
    if (details.pointerCount == 1) {
      // Один палец = скролл (только если есть реальное движение)
      if (_lastFocalPoint != null) {
        final delta = _lastFocalPoint!.dx - details.focalPoint.dx;
        // Игнорируем только очень микро-движения (меньше 1 пикселя)
        if (delta.abs() > 1.0) {
          _hasMoved = true; // Отмечаем что было реальное движение
          widget.controller.scroll(delta);
        }
      }
      // Всегда обновляем позицию, даже если не двигались
      _lastFocalPoint = details.focalPoint;
    } else if (details.pointerCount >= 2) {
      // Два пальца = pinch-zoom
      // Переход от 1 пальца к 2 - сразу отменяем любой tap/scroll
      if (!_isPinchZoom) {
        _isPinchZoom = true;
        _tapStartPosition = null; // Отменяем tap
        _hasMoved = true; // Блокируем tap в onScaleEnd
      }

      if (_lastScale == null) {
        // Первое измерение с двумя пальцами - запоминаем базовое значение
        _lastScale = details.scale;
        return; // Пропускаем первый кадр чтобы избежать скачка
      }

      // Вычисляем изменение масштаба
      var scaleDelta = details.scale / _lastScale!;

      // Демпфирование - делаем зум плавнее
      // Чем дальше от 1.0, тем больше демпфируем
      final deviation = (scaleDelta - 1.0).abs();
      if (deviation > 0.02) {
        // Применяем логарифмическое сглаживание
        final sign = scaleDelta > 1.0 ? 1.0 : -1.0;
        scaleDelta = 1.0 + (sign * deviation * 0.3);
      }

      // Применяем зум с фокусной точкой
      widget.controller.zoom(
        scaleDelta,
        focalPointPx: details.localFocalPoint.dx,
      );

      _lastScale = details.scale;
    }
  }

  void _onScaleEnd(ScaleEndDetails details) {
    final gestureDuration = _gestureStartTime != null
        ? DateTime.now().difference(_gestureStartTime!)
        : Duration.zero;

    final timeSinceLastPinchZoom = _lastPinchZoomEndTime != null
        ? DateTime.now().difference(_lastPinchZoomEndTime!)
        : Duration(seconds: 999);

    // Запоминаем время завершения pinch-zoom
    if (_isPinchZoom) {
      _lastPinchZoomEndTime = DateTime.now();
    }

    // ВСЕГДА игнорируем очень короткие касания (< 50ms) - это технические/случайные касания
    if (gestureDuration.inMilliseconds < 50) {
      _lastScale = null;
      _lastFocalPoint = null;
      _tapStartPosition = null;
      _hasMoved = false;
      _isPinchZoom = false;
      _gestureStartTime = null;
      return;
    }

    // Игнорируем короткие жесты (< 150ms) если они идут сразу после pinch-zoom (< 300ms)
    final isShortGesture = gestureDuration.inMilliseconds < 150;
    final isRightAfterPinchZoom = timeSinceLastPinchZoom.inMilliseconds < 300;

    if (isShortGesture && isRightAfterPinchZoom) {
      _lastScale = null;
      _lastFocalPoint = null;
      _tapStartPosition = null;
      _hasMoved = false;
      _isPinchZoom = false;
      _gestureStartTime = null;
      return;
    }

    // Если не было движения и не было pinch-zoom - это tap
    if (!_hasMoved && _tapStartPosition != null && !_isPinchZoom) {
      _handleTap(_tapStartPosition!);
    }

    _lastScale = null;
    _lastFocalPoint = null;
    _tapStartPosition = null;
    _hasMoved = false;
    _isPinchZoom = false; // Сбрасываем сразу для следующего жеста
    _gestureStartTime = null;
  }

  void _handleTap(Offset position) {
    final localX = position.dx;
    final localY = position.dy;

    // Проверяем, попали ли в закладку
    final clickedBookmark = _findBookmarkAtPosition(localX);
    if (clickedBookmark != null) {
      _showBookmarkMenu(clickedBookmark, position);
      return;
    }

    // Блокируем повторные клики пока идёт загрузка
    if (widget.controller.pendingPlaybackTime != null) {
      return;
    }

    // Конвертируем координату X во время
    final clickedTime = widget.controller.xToTime(localX);

    // Запрещаем клики в будущее
    if (clickedTime.isAfter(DateTime.now())) {
      return;
    }

    // Проверяем, попали ли в какой-то сегмент в соответствующей дорожке
    TimelineSegment? clickedSegment = _findSegmentAtPosition(localX, y: localY);

    if (clickedSegment == null) {
      // Нет сегмента в этой точке данной дорожки - пустое место, игнорируем
      return;
    }

    // Определяем время для перехода в зависимости от типа сегмента
    DateTime targetTime;
    if (clickedSegment.type == SegmentType.detection) {
      // Для детекций:
      if (clickedSegment.isClustered &&
          clickedSegment.originalSegments != null &&
          clickedSegment.originalSegments!.isNotEmpty) {
        // Кластер — переход на самую раннюю детекцию
        targetTime = clickedSegment.originalSegments!.first.range.start;
      } else {
        // Одиночная детекция — на её время (центр кружка)
        targetTime = clickedSegment.range.start;
      }
    } else {
      // Для Recordings и Motion — переход на точку клика
      targetTime = clickedTime;
    }

    // Сразу показываем pending курсор в точке перехода
    widget.controller.setPendingPlaybackPosition(targetTime);

    // Вызываем оба callback'а
    widget.onSegmentClick?.call(clickedSegment);
    widget.onTimeClick?.call(targetTime);
  }

  void _showBookmarkMenu(TimelineBookmark bookmark, Offset position) {
    // Форматируем дату вручную без intl чтобы избежать конфликтов
    final dt = bookmark.timestamp;
    final dateStr =
        '${dt.day.toString().padLeft(2, '0')}.${dt.month.toString().padLeft(2, '0')}.${dt.year} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}:${dt.second.toString().padLeft(2, '0')}';

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(bookmark.label),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (bookmark.description != null) Text(bookmark.description!),
            const SizedBox(height: 8),
            Text(
              dateStr,
              style: TextStyle(fontSize: 12, color: Colors.grey[600]),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              widget.controller.goToBookmark(bookmark);
            },
            child: const Text('Перейти'),
          ),
          TextButton(
            onPressed: () {
              widget.controller.removeBookmark(bookmark.id);
              Navigator.of(context).pop();
            },
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Удалить'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Отмена'),
          ),
        ],
      ),
    );
  }

  void _onHover(PointerHoverEvent event) {
    _lastHoverPosition = event.localPosition;

    // Ищем только маркеры (детекции и motion events) для показа превью
    final marker = _findMarkerAtPosition(
      event.localPosition.dx,
      event.localPosition.dy,
    );
    widget.controller.onSegmentHover(marker);

    final canShow =
        marker != null &&
        (marker.type == SegmentType.detection ||
            marker.type == SegmentType.motion);

    if (canShow) {
      _previewSegment = marker;
      _previewPosition = event.position; // global
      _showPreviewOverlay();
    } else {
      _hidePreviewOverlay();
    }
  }

  void _onHoverExit(PointerExitEvent event) {
    _lastHoverPosition = null;
    widget.controller.onSegmentHover(null);
    _hidePreviewOverlay();
  }

  void _showPreviewOverlay() {
    if (_previewOverlayEntry == null) {
      _previewOverlayEntry = OverlayEntry(
        builder: (context) {
          final segment = _previewSegment;
          final position = _previewPosition;
          if (segment == null || position == null) {
            return const SizedBox.shrink();
          }

          return SegmentPreviewTooltip(
            segment: segment,
            position: position,
            screenSize: MediaQuery.of(context).size,
            cameraId: widget.cameraId,
            showAbove: true,
          );
        },
      );
      Overlay.of(context).insert(_previewOverlayEntry!);
    } else {
      _previewOverlayEntry!.markNeedsBuild();
    }
  }

  void _hidePreviewOverlay() {
    _previewOverlayEntry?.remove();
    _previewOverlayEntry = null;
    _previewSegment = null;
    _previewPosition = null;
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      final isShiftPressed = HardwareKeyboard.instance.isShiftPressed;

      if (isShiftPressed) {
        // Shift + скролл = горизонтальный скролл
        widget.controller.scroll(event.scrollDelta.dy);
      } else {
        // Обычный скролл = зум
        final zoomDelta = event.scrollDelta.dy > 0 ? 0.9 : 1.1;
        widget.controller.zoom(zoomDelta, focalPointPx: _lastHoverPosition?.dx);
      }
    }
  }

  /// Находит дорожку по Y-координате
  TimelineTrack? _findTrackAtPosition(double y) {
    double currentY = 24.0; // Отступ сверху для header

    for (final track in widget.controller.tracks) {
      if (!track.isVisible) continue;

      final trackBottom = currentY + track.height;
      if (y >= currentY && y <= trackBottom) {
        return track;
      }
      currentY += track.height + 5.0; // Отступ между дорожками
    }

    return null;
  }

  /// Находит сегмент по X и Y координатам (только в соответствующей дорожке)
  TimelineSegment? _findSegmentAtPosition(double x, {double? y}) {
    final time = widget.controller.xToTime(x);

    // Если передана Y-координата, ищем только в соответствующей дорожке
    if (y != null) {
      final track = _findTrackAtPosition(y);
      if (track == null) return null;

      // Для детекций проверяем попадание в видимый маркер/диапазон.
      if (track.segmentType == SegmentType.detection) {
        return _findDetectionSegmentAtPosition(x, y, track);
      }

      final segments = widget.controller.getVisibleSegments(track);
      for (final segment in segments) {
        if (segment.range.contains(time)) {
          return segment;
        }
      }
      return null;
    }

    // Fallback: ищем во всех дорожках (для совместимости)
    for (final track in widget.controller.tracks) {
      if (!track.isVisible) continue;

      final segments = widget.controller.getVisibleSegments(track);
      for (final segment in segments) {
        if (segment.range.contains(time)) {
          return segment;
        }
      }
    }

    return null;
  }

  /// Находит детекцию по попаданию в её видимый диапазон.
  TimelineSegment? _findDetectionSegmentAtPosition(
    double x,
    double y,
    TimelineTrack track,
  ) {
    // Вычисляем Y-центр трека
    double trackY = 24.0;
    for (final t in widget.controller.tracks) {
      if (!t.isVisible) continue;
      if (t.id == track.id) break;
      trackY += t.height + 5.0;
    }

    final segments = widget.controller.getVisibleSegments(track);
    TimelineSegment? nearestSegment;
    double? nearestDistance;

    for (int i = segments.length - 1; i >= 0; i--) {
      final segment = segments[i];
      final pos = widget.controller.getSegmentPosition(segment);
      final centerX = pos.x + pos.width / 2;
      final baseRadius = _getDetectionBaseRadius(track.height);
      final radius = baseRadius;
      final centerY = trackY + track.height / 2;
      final minHitWidth = radius * 1.55;
      final markerWidth = pos.width < 1.0 ? 1.0 : pos.width;
      final markerHeight = radius * 2.0;
      final hitWidth = markerWidth < minHitWidth ? minHitWidth : markerWidth;
      final left = markerWidth < minHitWidth ? centerX - hitWidth / 2 : pos.x;
      final hitRect = Rect.fromLTWH(
        left,
        centerY - markerHeight / 2,
        hitWidth,
        markerHeight,
      ).inflate(3.0);

      if (hitRect.contains(Offset(x, y))) {
        final distance = (centerX - x).abs();
        if (nearestDistance == null || distance < nearestDistance) {
          nearestDistance = distance;
          nearestSegment = segment;
        }
      }
    }

    return nearestSegment;
  }

  /// Поиск детекции или motion event в позиции (для hover превью)
  TimelineSegment? _findMarkerAtPosition(double x, double y) {
    final track = _findTrackAtPosition(y);
    if (track == null) return null;

    // Только для детекций и motion events
    if (track.segmentType != SegmentType.detection &&
        track.segmentType != SegmentType.motion) {
      return null;
    }

    // Детекции и motion events — по видимой геометрии/диапазону.
    if (track.segmentType == SegmentType.detection) {
      return _findDetectionSegmentAtPosition(x, y, track);
    }

    // Motion events — по времени
    final time = widget.controller.xToTime(x);
    final segments = widget.controller.getVisibleSegments(track);
    for (final segment in segments) {
      if (segment.range.contains(time)) {
        return segment;
      }
    }
    return null;
  }

  void _showBookmarkCreationMenu(Offset position) {
    final time = widget.controller.xToTime(position.dx);

    showDialog<TimelineBookmark>(
      context: context,
      builder: (context) => BookmarkDialog(initialTimestamp: time),
    ).then((bookmark) {
      if (bookmark != null) {
        widget.controller.addBookmark(bookmark);
        HapticFeedback.lightImpact(); // Подтверждение создания
      }
    });
  }

  TimelineBookmark? _findBookmarkAtPosition(double x) {
    final visibleBookmarks = widget.controller.getVisibleBookmarks();

    for (final bookmark in visibleBookmarks) {
      final bookmarkX = widget.controller.timeToX(bookmark.timestamp);
      // Проверяем попадание в область ±10px от закладки
      if ((x - bookmarkX).abs() < 10) {
        return bookmark;
      }
    }

    return null;
  }
}

/// Painter для отрисовки таймлайна
class TimelinePainter extends CustomPainter {
  final TimelineController controller;
  final Animation<double> cursorAnimation;

  TimelinePainter({required this.controller, required this.cursorAnimation})
    : super(repaint: Listenable.merge([controller, cursorAnimation]));

  @override
  void paint(Canvas canvas, Size size) {
    final lodCalculator = LODCalculator();
    final lodLevel = controller.currentLOD;

    // Рисуем временную шкалу (сетку)
    _drawTimeGrid(canvas, size, lodLevel);

    // Рисуем дорожки
    double currentY = 24.0; // Отступ сверху для header (компактный)

    for (final track in controller.tracks) {
      if (!track.isVisible) continue;

      _drawTrack(canvas, size, track, currentY, lodLevel, lodCalculator);
      currentY += track.height + 5.0; // Отступ между дорожками
    }

    // Рисуем pending курсор (ожидание загрузки)
    if (controller.pendingPlaybackTime != null) {
      _drawPendingCursor(canvas, size);
    }

    // Рисуем курсор воспроизведения
    if (controller.playbackPosition != null) {
      _drawPlaybackCursor(canvas, size);
    }

    // Рисуем закладки
    _drawBookmarks(canvas, size);
  }

  void _drawTimeGrid(Canvas canvas, Size size, LODLevel lodLevel) {
    final paint = Paint()
      ..color = Colors.white.withOpacity(0.1)
      ..strokeWidth = 1.0;

    final textPainter = TextPainter(textDirection: TextDirection.ltr);

    // Определяем интервал сетки в зависимости от зума
    final gridInterval = _getGridInterval(lodLevel);
    final visibleRange = controller.visibleRange;

    // Находим первую линию сетки
    var currentTime = DateTime.fromMillisecondsSinceEpoch(
      (visibleRange.start.millisecondsSinceEpoch / gridInterval).floor() *
          gridInterval,
    );

    while (currentTime.isBefore(visibleRange.end)) {
      final x = controller.timeToX(currentTime);

      if (x >= 0 && x <= size.width) {
        // Вертикальная линия
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);

        // Метка времени - компактная и полупрозрачная
        textPainter.text = TextSpan(
          text: _formatTime(currentTime, lodLevel, gridInterval),
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 9,
            fontWeight: FontWeight.w500,
          ),
        );

        textPainter.layout();

        // Компактный полупрозрачный фон
        final labelRect = RRect.fromRectAndRadius(
          Rect.fromLTWH(
            x + 3,
            2,
            textPainter.width + 6,
            textPainter.height + 4,
          ),
          const Radius.circular(2),
        );
        canvas.drawRRect(
          labelRect,
          Paint()..color = const Color(0xFF1E1E1E).withOpacity(0.6),
        );

        textPainter.paint(canvas, Offset(x + 6, 4));
      }

      currentTime = currentTime.add(Duration(milliseconds: gridInterval));
    }
  }

  void _drawTrack(
    Canvas canvas,
    Size size,
    TimelineTrack track,
    double y,
    LODLevel lodLevel,
    LODCalculator lodCalculator,
  ) {
    // Фон дорожки
    final trackBg = Paint()..color = const Color(0xFF2A2A2A);
    canvas.drawRect(Rect.fromLTWH(0, y, size.width, track.height), trackBg);

    // Лейбл дорожки
    final textPainter = TextPainter(
      text: TextSpan(
        text: track.label,
        style: const TextStyle(
          color: Colors.white70,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
    );
    textPainter.layout();
    textPainter.paint(canvas, Offset(10, y + 5));

    // Получаем видимые сегменты
    final segments = controller.getVisibleSegments(track);

    // Рисуем сегменты
    for (final segment in segments) {
      _drawSegment(
        canvas,
        size,
        segment,
        y,
        track.height,
        lodLevel,
        lodCalculator,
      );
    }
  }

  void _drawSegment(
    Canvas canvas,
    Size size,
    TimelineSegment segment,
    double trackY,
    double trackHeight,
    LODLevel lodLevel,
    LODCalculator lodCalculator,
  ) {
    final pos = controller.getSegmentPosition(segment);

    if (pos.x + pos.width < 0 || pos.x > size.width) return;

    final paint = Paint()..color = segment.getColor(lowDetail: true);

    // Детекции рисуем по реальному диапазону: 1 секунда становится шире
    // только при увеличении масштаба, а не из-за фиксированного marker width.
    if (segment.type == SegmentType.detection) {
      final hoveredSegment = controller.hoveredSegment;
      final isHovered =
          hoveredSegment != null &&
          hoveredSegment.type == SegmentType.detection &&
          hoveredSegment.id == segment.id;
      final centerX = pos.x + pos.width / 2;
      final baseRadius = _getDetectionBaseRadius(trackHeight);
      final radius = baseRadius;
      final centerY = trackY + trackHeight / 2;
      final markerWidth = pos.width < 1.0 ? 1.0 : pos.width;
      final markerHeight = radius * 2.0;
      final markerRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          pos.width < 1.0 ? centerX - markerWidth / 2 : pos.x,
          centerY - markerHeight / 2,
          markerWidth,
          markerHeight,
        ),
        Radius.circular(radius * 0.75),
      );

      canvas.drawRRect(markerRect, paint);

      if (isHovered) {
        canvas.drawRRect(
          markerRect,
          Paint()
            ..color = segment.getColor(lowDetail: false).withValues(alpha: 0.35)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 5.0,
        );
        canvas.drawRRect(
          markerRect,
          Paint()
            ..color = Colors.white.withValues(alpha: 0.95)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0,
        );
      }

      // Граница
      if (!isHovered && lodCalculator.shouldUseBorders(lodLevel)) {
        canvas.drawRRect(
          markerRect,
          Paint()
            ..color = Colors.black.withOpacity(0.3)
            ..style = PaintingStyle.stroke
            ..strokeWidth = lodCalculator.getBorderWidth(lodLevel),
        );
      }

      // Текст для кластеров детекций
      if (segment.isClustered &&
          lodCalculator.shouldShowText(
            lodLevel: lodLevel,
            segmentWidthPx: markerWidth,
          )) {
        final textPainter = TextPainter(
          text: TextSpan(
            text: '${segment.clusterSize}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10,
              fontWeight: FontWeight.bold,
            ),
          ),
          textDirection: TextDirection.ltr,
        );

        textPainter.layout();
        textPainter.paint(
          canvas,
          Offset(
            centerX - textPainter.width / 2,
            centerY - textPainter.height / 2,
          ),
        );
      }
      return;
    }

    // Остальные сегменты - прямоугольники
    final minWidth = lodLevel.index <= 1 ? 2.0 : 1.0;
    final actualWidth = pos.width < minWidth ? minWidth : pos.width;

    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(pos.x, trackY + 5, actualWidth, trackHeight - 10),
      Radius.circular(lodCalculator.getBorderRadius(lodLevel)),
    );

    // Основной прямоугольник без теней
    canvas.drawRRect(rect, paint);

    // Граница
    if (lodCalculator.shouldUseBorders(lodLevel)) {
      canvas.drawRRect(
        rect,
        Paint()
          ..color = Colors.black.withOpacity(0.3)
          ..style = PaintingStyle.stroke
          ..strokeWidth = lodCalculator.getBorderWidth(lodLevel),
      );
    }

    // Индикатор "проанализировано" — тонкая зелёная линия сверху
    final isAnalyzed = segment.metadata['analyzed'] == true;
    if (isAnalyzed && segment.type == SegmentType.recording) {
      canvas.drawLine(
        Offset(pos.x, trackY + 2),
        Offset(pos.x + actualWidth, trackY + 2),
        Paint()
          ..color = const Color(0xFF4CAF50).withValues(alpha: 0.85)
          ..strokeWidth = 1.5
          ..strokeCap = StrokeCap.round,
      );
    }

    // Текст (для кластеров)
    if (segment.isClustered &&
        lodCalculator.shouldShowText(
          lodLevel: lodLevel,
          segmentWidthPx: pos.width,
        )) {
      final textPainter = TextPainter(
        text: TextSpan(
          text: '${segment.clusterSize}',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 11,
            fontWeight: FontWeight.bold,
          ),
        ),
        textDirection: TextDirection.ltr,
      );

      textPainter.layout();
      textPainter.paint(
        canvas,
        Offset(
          pos.x + (pos.width - textPainter.width) / 2,
          trackY + (trackHeight - textPainter.height) / 2,
        ),
      );
    }
  }

  void _drawPendingCursor(Canvas canvas, Size size) {
    final x = controller.timeToX(controller.pendingPlaybackTime!);

    if (x < 0 || x > size.width) return;

    // Пульсирующий эффект для индикации ожидания
    final opacity = 0.6 + (cursorAnimation.value * 0.4);

    // Линия курсора (оранжевый/жёлтый цвет)
    final paint = Paint()
      ..color = Colors.orange.withOpacity(opacity)
      ..strokeWidth = 3.0;

    canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);

    // Треугольник сверху
    final path = Path()
      ..moveTo(x, 0)
      ..lineTo(x - 7, 12)
      ..lineTo(x + 7, 12)
      ..close();

    canvas.drawPath(path, Paint()..color = Colors.orange.withOpacity(opacity));

    // Добавляем "пульсирующее" свечение для индикации загрузки
    final glowPaint = Paint()
      ..color = Colors.orange.withOpacity(0.3 * cursorAnimation.value)
      ..strokeWidth = 8.0
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6.0);

    canvas.drawLine(Offset(x, 0), Offset(x, size.height), glowPaint);
  }

  void _drawPlaybackCursor(Canvas canvas, Size size) {
    final x = controller.timeToX(controller.playbackPosition!);

    if (x < 0 || x > size.width) return;

    // Пульсирующий эффект
    final opacity = 0.7 + (cursorAnimation.value * 0.3);

    // Линия курсора
    final paint = Paint()
      ..color = Colors.red.withOpacity(opacity)
      ..strokeWidth = 2.0;

    canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);

    // Треугольник сверху
    final path = Path()
      ..moveTo(x, 0)
      ..lineTo(x - 6, 10)
      ..lineTo(x + 6, 10)
      ..close();

    canvas.drawPath(path, Paint()..color = Colors.red.withOpacity(opacity));
  }

  void _drawBookmarks(Canvas canvas, Size size) {
    final visibleBookmarks = controller.getVisibleBookmarks();

    for (final bookmark in visibleBookmarks) {
      final x = controller.timeToX(bookmark.timestamp);

      if (x < 0 || x > size.width) continue;

      // Вертикальная линия закладки
      final linePaint = Paint()
        ..color = bookmark.color.withValues(alpha: 0.6)
        ..strokeWidth = 2.0
        ..style = PaintingStyle.stroke;

      canvas.drawLine(Offset(x, 0), Offset(x, size.height), linePaint);

      // Иконка закладки вверху
      final iconSize = 20.0;
      final iconRect = Rect.fromLTWH(x - iconSize / 2, 5, iconSize, iconSize);

      // Фон иконки
      final bgPaint = Paint()
        ..color = bookmark.color
        ..style = PaintingStyle.fill;

      canvas.drawRRect(
        RRect.fromRectAndRadius(iconRect, const Radius.circular(4)),
        bgPaint,
      );

      // Рисуем иконку (упрощённо - как белый прямоугольник)
      final iconPaint = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.fill;

      canvas.drawRect(Rect.fromLTWH(x - 4, 10, 8, 10), iconPaint);

      // Текст метки (если достаточно места)
      final textPainter = TextPainter(
        text: TextSpan(
          text: bookmark.label,
          style: TextStyle(
            color: bookmark.color,
            fontSize: 10,
            fontWeight: FontWeight.bold,
          ),
        ),
        textDirection: TextDirection.ltr,
      );

      textPainter.layout();

      if (textPainter.width < 100) {
        // Фон для текста
        final textBgRect = RRect.fromRectAndRadius(
          Rect.fromLTWH(
            x - textPainter.width / 2 - 4,
            30,
            textPainter.width + 8,
            textPainter.height + 4,
          ),
          const Radius.circular(4),
        );

        canvas.drawRRect(
          textBgRect,
          Paint()..color = const Color(0xFF2A2A2A).withValues(alpha: 0.9),
        );

        // Текст
        textPainter.paint(canvas, Offset(x - textPainter.width / 2, 32));
      }
    }
  }

  /// Вычисляет интервал сетки динамически на основе pixelsPerSecond
  /// Цель: ~6-10 меток на экране для комфортного восприятия
  int _getGridInterval(LODLevel lodLevel) {
    final pps = controller.pixelsPerSecond;

    // Определяем интервал так, чтобы между метками было ~80-150 пикселей
    // Это даёт примерно 6-10 меток на экране шириной 600-800 px
    final targetPixelsBetweenTicks = 100.0;
    final idealIntervalSeconds = targetPixelsBetweenTicks / pps;

    // Список "красивых" интервалов в миллисекундах
    // От 15 секунд до 1 дня
    final intervals = [
      15000, // 15 секунд
      30000, // 30 секунд
      60000, // 1 минута
      120000, // 2 минуты
      300000, // 5 минут
      600000, // 10 минут
      900000, // 15 минут
      1800000, // 30 минут
      3600000, // 1 час
      7200000, // 2 часа
      14400000, // 4 часа
      21600000, // 6 часов
      43200000, // 12 часов
      86400000, // 1 день
    ];

    final idealIntervalMs = idealIntervalSeconds * 1000;

    // Находим ближайший "красивый" интервал
    for (final interval in intervals) {
      if (interval >= idealIntervalMs * 0.7) {
        return interval;
      }
    }

    return intervals.last;
  }

  String _formatTime(DateTime time, LODLevel lodLevel, int gridIntervalMs) {
    // Формат зависит от интервала сетки
    final isSecondInterval = gridIntervalMs < 60000; // Меньше минуты
    final isMinuteInterval =
        gridIntervalMs >= 60000 &&
        gridIntervalMs < 3600000; // От минуты до часа
    final isHourInterval =
        gridIntervalMs >= 3600000 && gridIntervalMs < 86400000;
    final isDayInterval = gridIntervalMs >= 86400000;

    if (isDayInterval) {
      // Показываем дату
      return '${time.day} ${_getMonthName(time.month)}';
    } else if (isHourInterval) {
      // Показываем часы, при полуночи добавляем дату
      if (time.hour == 0 && time.minute == 0) {
        return '${time.day} ${_getMonthName(time.month)}';
      }
      return '${time.hour.toString().padLeft(2, '0')}:00';
    } else if (isMinuteInterval) {
      // Показываем часы и минуты
      // При полуночи показываем дату
      if (time.hour == 0 && time.minute == 0) {
        return '${time.day} ${_getMonthName(time.month)}';
      }
      return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    } else if (isSecondInterval) {
      // Показываем часы, минуты и секунды
      return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}:${time.second.toString().padLeft(2, '0')}';
    }

    // Fallback
    return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
  }

  String _getMonthName(int month) {
    const months = [
      'янв',
      'фев',
      'мар',
      'апр',
      'май',
      'июн',
      'июл',
      'авг',
      'сен',
      'окт',
      'ноя',
      'дек',
    ];
    return months[month - 1];
  }

  @override
  bool shouldRepaint(TimelinePainter oldDelegate) {
    return oldDelegate.controller != controller;
  }
}
