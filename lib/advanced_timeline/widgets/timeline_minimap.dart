import 'package:flutter/material.dart';
import '../controllers/timeline_controller.dart';
import '../models/timeline_range.dart';
import '../models/timeline_segment.dart';

/// Мини-карта обзора таймлайна
class TimelineMiniMap extends StatefulWidget {
  final TimelineController controller;
  final TimelineRange overviewRange; // Полный диапазон для отображения
  final double height;

  const TimelineMiniMap({
    super.key,
    required this.controller,
    required this.overviewRange,
    this.height = 60.0,
  });

  @override
  State<TimelineMiniMap> createState() => _TimelineMiniMapState();
}

enum DragMode {
  none,
  moveViewport, // Двигаем весь viewport
  resizeLeft, // Тянем за левый handle
  resizeRight, // Тянем за правый handle
}

class _TimelineMiniMapState extends State<TimelineMiniMap> {
  DragMode _dragMode = DragMode.none;
  double? _dragStartX;
  DateTime? _dragStartCenter;
  double? _dragStartZoom;
  TimelineRange? _dragStartRange; // Сохраняем начальный range при resize

  static const double _handleHitArea = 20.0; // Область клика на handle

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerUpdate);
  }

  @override
  void dispose() {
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
        return GestureDetector(
          onPanStart: _onPanStart,
          onPanUpdate: (details) => _onPanUpdate(details, constraints.maxWidth),
          onPanEnd: _onPanEnd,
          onTapUp: (details) => _onTapUp(details, constraints.maxWidth),
          child: Container(
            height: widget.height,
            width: constraints.maxWidth,
            decoration: BoxDecoration(
              color: const Color(0xFF1A1A1A),
              border: Border.all(color: Colors.white.withOpacity(0.1)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: CustomPaint(
              painter: MiniMapPainter(
                controller: widget.controller,
                overviewRange: widget.overviewRange,
                dragMode: _dragMode,
              ),
              size: Size(constraints.maxWidth, widget.height),
            ),
          ),
        );
      },
    );
  }

  void _onPanStart(DragStartDetails details) {
    final width = context.size?.width ?? 0;
    final clickX = details.localPosition.dx;

    // Вычисляем позицию viewport
    final visibleRange = widget.controller.visibleRange;
    final totalSeconds = widget.overviewRange.durationSeconds;
    final startSeconds =
        visibleRange.start
            .difference(widget.overviewRange.start)
            .inMilliseconds /
        1000.0;
    final durationSeconds = visibleRange.durationSeconds;

    final viewportStartX = (startSeconds / totalSeconds) * width;
    final viewportWidth = (durationSeconds / totalSeconds) * width;
    final viewportEndX = viewportStartX + viewportWidth;

    // Определяем режим драга
    setState(() {
      _dragStartX = clickX;
      _dragStartCenter = widget.controller.centerTime;
      _dragStartZoom = widget.controller.pixelsPerSecond;
      _dragStartRange = visibleRange; // Сохраняем начальный range

      // Проверяем клик на левый handle
      if ((clickX - viewportStartX).abs() < _handleHitArea) {
        _dragMode = DragMode.resizeLeft;
      }
      // Проверяем клик на правый handle
      else if ((clickX - viewportEndX).abs() < _handleHitArea) {
        _dragMode = DragMode.resizeRight;
      }
      // Иначе - двигаем весь viewport
      else if (clickX >= viewportStartX && clickX <= viewportEndX) {
        _dragMode = DragMode.moveViewport;
      } else {
        _dragMode = DragMode.none;
      }
    });
  }

  void _onPanUpdate(DragUpdateDetails details, double width) {
    if (_dragStartX == null || _dragMode == DragMode.none) return;

    final currentX = details.localPosition.dx;
    final totalDeltaPx = currentX - _dragStartX!; // Общая дельта от начала

    switch (_dragMode) {
      case DragMode.moveViewport:
        _handleMoveViewport(totalDeltaPx, width);
        break;

      case DragMode.resizeLeft:
        _handleResizeLeft(totalDeltaPx, width);
        break;

      case DragMode.resizeRight:
        _handleResizeRight(totalDeltaPx, width);
        break;

      case DragMode.none:
        break;
    }

    // НЕ обновляем _dragStartX - работаем с общей дельтой
  }

  void _onPanEnd(DragEndDetails details) {
    setState(() {
      _dragMode = DragMode.none;
      _dragStartX = null;
      _dragStartCenter = null;
      _dragStartZoom = null;
      _dragStartRange = null;
    });
  }

  void _handleMoveViewport(double totalDeltaPx, double width) {
    if (_dragStartCenter == null) return;

    final miniMapRange = widget.overviewRange.durationSeconds;
    final deltaSeconds = (totalDeltaPx / width) * miniMapRange;

    final newCenter = _dragStartCenter!.add(
      Duration(milliseconds: (deltaSeconds * 1000).round()),
    );

    // Ограничиваем движение в пределах overview range
    if (newCenter.isAfter(widget.overviewRange.start) &&
        newCenter.isBefore(widget.overviewRange.end)) {
      widget.controller.animateToTime(newCenter, duration: Duration.zero);
    }
  }

  void _handleResizeLeft(double totalDeltaPx, double width) {
    if (_dragStartRange == null) return;

    // Изменение левого края = изменение начала + зума
    final miniMapRange = widget.overviewRange.durationSeconds;

    // Конвертируем пиксели в секунды от начального состояния
    final deltaSeconds = (totalDeltaPx / width) * miniMapRange;

    // Новое начало относительно начального range
    final newStart = _dragStartRange!.start.add(
      Duration(milliseconds: (deltaSeconds * 1000).round()),
    );

    // Не даём сжать viewport слишком сильно (минимум 5 секунд)
    if (newStart.isBefore(
      _dragStartRange!.end.subtract(const Duration(seconds: 5)),
    )) {
      final newRange = TimelineRange(
        start: newStart,
        end: _dragStartRange!.end,
      );
      _applyNewRange(newRange, width);
    }
  }

  void _handleResizeRight(double totalDeltaPx, double width) {
    if (_dragStartRange == null) return;

    // Изменение правого края = изменение конца + зума
    final miniMapRange = widget.overviewRange.durationSeconds;

    // Конвертируем пиксели в секунды от начального состояния
    final deltaSeconds = (totalDeltaPx / width) * miniMapRange;

    // Новый конец относительно начального range
    final newEnd = _dragStartRange!.end.add(
      Duration(milliseconds: (deltaSeconds * 1000).round()),
    );

    // Не даём сжать viewport слишком сильно (минимум 5 секунд)
    if (newEnd.isAfter(
      _dragStartRange!.start.add(const Duration(seconds: 5)),
    )) {
      final newRange = TimelineRange(
        start: _dragStartRange!.start,
        end: newEnd,
      );
      _applyNewRange(newRange, width);
    }
  }

  void _applyNewRange(TimelineRange newRange, double width) {
    // Вычисляем новый центр и зум
    final newCenter = DateTime.fromMillisecondsSinceEpoch(
      (newRange.start.millisecondsSinceEpoch +
              newRange.end.millisecondsSinceEpoch) ~/
          2,
    );

    final newZoom = width / newRange.durationSeconds;

    // Применяем
    widget.controller.animateToTime(newCenter, duration: Duration.zero);
    widget.controller.zoom(
      newZoom / widget.controller.pixelsPerSecond,
      focalPointPx: width / 2,
    );
  }

  void _onTapUp(TapUpDetails details, double width) {
    final miniMapRange = widget.overviewRange.durationSeconds;
    final clickRatio = details.localPosition.dx / width;
    final clickSeconds = clickRatio * miniMapRange;

    final clickedTime = widget.overviewRange.start.add(
      Duration(milliseconds: (clickSeconds * 1000).round()),
    );

    widget.controller.animateToTime(clickedTime);
  }
}

/// Painter для мини-карты
class MiniMapPainter extends CustomPainter {
  final TimelineController controller;
  final TimelineRange overviewRange;
  final DragMode dragMode;

  MiniMapPainter({
    required this.controller,
    required this.overviewRange,
    required this.dragMode,
  }) : super(repaint: controller);

  @override
  void paint(Canvas canvas, Size size) {
    // Фон
    final bgPaint = Paint()..color = const Color(0xFF2A2A2A);
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), bgPaint);

    // Рисуем все сегменты упрощённо
    _drawAllSegments(canvas, size);

    // Рисуем viewport индикатор
    _drawViewportIndicator(canvas, size);
  }

  void _drawAllSegments(Canvas canvas, Size size) {
    final totalSeconds = overviewRange.durationSeconds;
    final pixelsPerSecond = size.width / totalSeconds;

    // Высота для каждой дорожки
    final trackCount = controller.tracks.where((t) => t.isVisible).length;
    final trackHeight = trackCount > 0 ? size.height / trackCount : size.height;

    int trackIndex = 0;

    for (final track in controller.tracks) {
      if (!track.isVisible) continue;

      final trackY = trackIndex * trackHeight;

      // Рисуем все сегменты дорожки (без кластеризации для обзора)
      for (final segment in track.segments) {
        if (!segment.isVisibleIn(overviewRange)) continue;

        final startSeconds =
            segment.range.start.difference(overviewRange.start).inMilliseconds /
            1000.0;
        final durationSeconds = segment.range.durationSeconds;

        final x = startSeconds * pixelsPerSecond;
        final width = durationSeconds * pixelsPerSecond;

        // Минимальная ширина 1px для видимости
        final actualWidth = width < 1 ? 1.0 : width;

        final rect = Rect.fromLTWH(x, trackY + 2, actualWidth, trackHeight - 4);

        final paint = Paint()
          ..color = segment.getColor(lowDetail: true).withOpacity(0.7);

        canvas.drawRect(rect, paint);
      }

      trackIndex++;
    }
  }

  void _drawViewportIndicator(Canvas canvas, Size size) {
    final visibleRange = controller.visibleRange;
    final totalSeconds = overviewRange.durationSeconds;

    // Вычисляем позицию и ширину индикатора
    final startSeconds =
        visibleRange.start.difference(overviewRange.start).inMilliseconds /
        1000.0;
    final durationSeconds = visibleRange.durationSeconds;

    final x = (startSeconds / totalSeconds) * size.width;
    final width = (durationSeconds / totalSeconds) * size.width;

    // Затемняем области вне viewport
    final dimPaint = Paint()..color = Colors.black.withOpacity(0.5);

    // Левая часть
    if (x > 0) {
      canvas.drawRect(Rect.fromLTWH(0, 0, x, size.height), dimPaint);
    }

    // Правая часть
    if (x + width < size.width) {
      canvas.drawRect(
        Rect.fromLTWH(x + width, 0, size.width - (x + width), size.height),
        dimPaint,
      );
    }

    // Рамка viewport с эффектом драга
    final isDragging = dragMode != DragMode.none;
    final borderPaint = Paint()
      ..color = isDragging
          ? Colors.blue.withValues(alpha: 0.8)
          : Colors.white.withValues(alpha: 0.6)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    canvas.drawRect(Rect.fromLTWH(x, 0, width, size.height), borderPaint);

    // Handles для изменения размера (подсвечиваем активный)
    _drawHandle(
      canvas,
      x,
      size.height,
      dragMode == DragMode.resizeLeft,
      isLeft: true,
    );
    _drawHandle(
      canvas,
      x + width,
      size.height,
      dragMode == DragMode.resizeRight,
      isLeft: false,
    );

    // LOD индикатор в углу viewport
    _drawLODIndicator(canvas, x, width, size.height);
  }

  void _drawLODIndicator(Canvas canvas, double x, double width, double height) {
    final lodLevel = controller.currentLOD;

    // Цвет в зависимости от LOD (как в header)
    Color lodColor;
    String lodText;

    switch (lodLevel.index) {
      case 0: // veryLow
        lodColor = const Color(0xFFF44336); // Красный
        lodText = '1';
        break;
      case 1: // low
        lodColor = const Color(0xFFFF9800); // Оранжевый
        lodText = '2';
        break;
      case 2: // medium
        lodColor = const Color(0xFFFFEB3B); // Жёлтый
        lodText = '3';
        break;
      case 3: // high
        lodColor = const Color(0xFF8BC34A); // Светло-зелёный
        lodText = '4';
        break;
      case 4: // veryHigh
        lodColor = const Color(0xFF4CAF50); // Зелёный
        lodText = '5';
        break;
      default:
        lodColor = Colors.grey;
        lodText = '?';
    }

    // Рисуем небольшой badge в правом верхнем углу viewport
    final badgeSize = 14.0;
    final badgeX = x + width - badgeSize - 2;
    final badgeY = 2.0;

    // Фон badge
    final badgeRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(badgeX, badgeY, badgeSize, badgeSize),
      const Radius.circular(3),
    );

    canvas.drawRRect(
      badgeRect,
      Paint()..color = lodColor.withValues(alpha: 0.9),
    );

    // Текст LOD
    final textPainter = TextPainter(
      text: TextSpan(
        text: lodText,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 9,
          fontWeight: FontWeight.bold,
        ),
      ),
      textDirection: TextDirection.ltr,
    );

    textPainter.layout();
    textPainter.paint(
      canvas,
      Offset(
        badgeX + (badgeSize - textPainter.width) / 2,
        badgeY + (badgeSize - textPainter.height) / 2,
      ),
    );
  }

  void _drawHandle(
    Canvas canvas,
    double x,
    double height,
    bool isActive, {
    required bool isLeft,
  }) {
    // Цвет - синий если активен, белый если нет
    final handlePaint = Paint()
      ..color = isActive
          ? Colors.blue.withValues(alpha: 0.9)
          : Colors.white.withValues(alpha: 0.7)
      ..style = PaintingStyle.fill;

    // Прямоугольник handle (вертикальная полоска)
    final handleRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(x, height / 2),
        width: 10,
        height: height * 0.5,
      ),
      const Radius.circular(5),
    );

    canvas.drawRRect(handleRect, handlePaint);

    // Добавляем визуальные "линии захвата" на handle
    final linePaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.3)
      ..strokeWidth = 1.0;

    for (var i = -1; i <= 1; i++) {
      canvas.drawLine(
        Offset(x + i * 2.5, height * 0.25),
        Offset(x + i * 2.5, height * 0.75),
        linePaint,
      );
    }

    // Если активен - добавляем свечение
    if (isActive) {
      final glowPaint = Paint()
        ..color = Colors.blue.withValues(alpha: 0.3)
        ..style = PaintingStyle.fill
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);

      canvas.drawRRect(handleRect, glowPaint);
    }
  }

  @override
  bool shouldRepaint(MiniMapPainter oldDelegate) {
    return oldDelegate.controller != controller ||
        oldDelegate.dragMode != dragMode ||
        oldDelegate.overviewRange != overviewRange;
  }
}
