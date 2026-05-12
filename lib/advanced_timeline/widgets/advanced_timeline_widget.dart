import 'package:flutter/material.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

import '../../utils/responsive_helper.dart';
import '../controllers/timeline_controller.dart';
import '../models/timeline_event.dart';
import '../models/timeline_range.dart';
import '../models/timeline_segment.dart';
import '../models/timeline_track.dart';
import 'timeline_minimap.dart';
import 'timeline_viewport.dart';

/// Полный виджет продвинутого таймлайна
class AdvancedTimelineWidget extends StatefulWidget {
  final List<TimelineTrack> tracks;
  final DateTime? initialCenter;
  final double initialZoom;
  final DateTime? currentPlaybackTime;
  final ValueChanged<TimelineSegment>? onSegmentClick;
  final ValueChanged<DateTime>? onTimeClick;
  final TimelineRange? overviewRange;
  final double height;

  // Навигация по событиям
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final bool canGoPrevious;
  final bool canGoNext;
  final bool showControls;

  // Управление таймлайном (для внешних кнопок)
  final VoidCallback? onScrollLeft;
  final VoidCallback? onScrollRight;
  final VoidCallback? onZoomIn;
  final VoidCallback? onZoomOut;

  // Кнопки управления (Онлайн, События, PiP, Скорость, Скачать, Аналитика)
  final VoidCallback? onLive;
  final VoidCallback? onEvents;
  final VoidCallback? onPip;
  final ValueChanged<BuildContext>? onSpeed;
  final VoidCallback? onDownload;
  final VoidCallback? onAnalytics;
  final bool isLive;
  final bool isEventsOpen;
  final int? eventsCount;
  final String? speedLabel;

  // Показ/скрытие миникарты
  final VoidCallback? onToggleMinimap;
  final bool isMiniMapVisible;

  // Сворачивание таймлайна
  final VoidCallback? onToggleCollapsed;
  final bool isCollapsed;

  // Для загрузки скриншотов детекций
  final int? cameraId;

  const AdvancedTimelineWidget({
    super.key,
    required this.tracks,
    this.initialCenter,
    this.initialZoom = 5.0,
    this.currentPlaybackTime,
    this.onSegmentClick,
    this.onTimeClick,
    this.overviewRange,
    this.height = 400.0,
    this.onPrevious,
    this.onNext,
    this.canGoPrevious = false,
    this.canGoNext = false,
    this.showControls = true,
    this.onScrollLeft,
    this.onScrollRight,
    this.onZoomIn,
    this.onZoomOut,
    this.onLive,
    this.onEvents,
    this.onPip,
    this.onSpeed,
    this.onDownload,
    this.onAnalytics,
    this.isLive = false,
    this.isEventsOpen = false,
    this.eventsCount,
    this.speedLabel,
    this.onToggleMinimap,
    this.isMiniMapVisible = false,
    this.onToggleCollapsed,
    this.isCollapsed = false,
    this.cameraId,
  });

  @override
  State<AdvancedTimelineWidget> createState() => _AdvancedTimelineWidgetState();
}

class _AdvancedTimelineWidgetState extends State<AdvancedTimelineWidget> {
  late TimelineController _controller;
  late TimelineRange _overviewRange;
  bool _localeInitialized = false;

  // Публичный доступ к контроллеру для внешнего управления
  TimelineController get controller => _controller;

  @override
  void initState() {
    super.initState();

    // Инициализируем русскую локаль для форматирования дат
    _initializeLocale();

    // Создаём контроллер
    _controller = TimelineController(
      tracks: widget.tracks,
      initialCenter: widget.initialCenter ?? DateTime.now(),
      initialZoom: widget.initialZoom,
    );

    // Загружаем сохранённые закладки
    _controller.loadBookmarks();

    // Вычисляем overview range если не задан
    _overviewRange = widget.overviewRange ?? _calculateOverviewRange();

    // Подписываемся на события
    _controller.events.listen(_handleTimelineEvent);

    // Подписываемся на изменения для автообновления overview range
    _controller.addListener(_adjustOverviewRangeForViewport);
  }

  Future<void> _initializeLocale() async {
    await initializeDateFormatting('ru', null);
    if (mounted) {
      setState(() {
        _localeInitialized = true;
      });
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_adjustOverviewRangeForViewport);
    _controller.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(AdvancedTimelineWidget oldWidget) {
    super.didUpdateWidget(oldWidget);

    // Обновляем треки если изменились
    if (widget.tracks != oldWidget.tracks) {
      _controller.updateTracks(widget.tracks);
      _overviewRange = widget.overviewRange ?? _calculateOverviewRange();
    }

    // Обновляем позицию воспроизведения
    if (widget.currentPlaybackTime != oldWidget.currentPlaybackTime &&
        widget.currentPlaybackTime != null) {
      _controller.setPlaybackPosition(widget.currentPlaybackTime!);
    }

    // Расширяем overviewRange если viewport стал больше
    _adjustOverviewRangeForViewport();
  }

  void _adjustOverviewRangeForViewport() {
    final visibleRange = _controller.visibleRange;

    // Если viewport вышел за пределы overview - расширяем overview
    if (visibleRange.start.isBefore(_overviewRange.start) ||
        visibleRange.end.isAfter(_overviewRange.end)) {
      final newStart = visibleRange.start.isBefore(_overviewRange.start)
          ? visibleRange.start
          : _overviewRange.start;

      final newEnd = visibleRange.end.isAfter(_overviewRange.end)
          ? visibleRange.end
          : _overviewRange.end;

      // Добавляем 10% padding для удобства
      final totalDuration = newEnd.difference(newStart);
      final padding = Duration(
        milliseconds: (totalDuration.inMilliseconds * 0.1).round(),
      );

      setState(() {
        _overviewRange = TimelineRange(
          start: newStart.subtract(padding),
          end: newEnd.add(padding),
        );
      });
    }
  }

  TimelineRange _calculateOverviewRange() {
    if (widget.tracks.isEmpty) {
      final now = DateTime.now();
      return TimelineRange(
        start: now.subtract(const Duration(hours: 12)),
        end: now.add(const Duration(hours: 12)),
      );
    }

    DateTime? earliest;
    DateTime? latest;

    for (final track in widget.tracks) {
      for (final segment in track.segments) {
        if (earliest == null || segment.range.start.isBefore(earliest)) {
          earliest = segment.range.start;
        }
        if (latest == null || segment.range.end.isAfter(latest)) {
          latest = segment.range.end;
        }
      }
    }

    if (earliest == null || latest == null) {
      final now = DateTime.now();
      return TimelineRange(
        start: now.subtract(const Duration(hours: 12)),
        end: now.add(const Duration(hours: 12)),
      );
    }

    // Добавляем padding 10% по краям
    final totalDuration = latest.difference(earliest);
    final padding = Duration(
      milliseconds: (totalDuration.inMilliseconds * 0.1).round(),
    );

    return TimelineRange(
      start: earliest.subtract(padding),
      end: latest.add(padding),
    );
  }

  void _handleTimelineEvent(event) {
    if (event is SegmentClickedEvent) {
      widget.onSegmentClick?.call(event.segment);
    } else if (event is TimelineClickedEvent) {
      widget.onTimeClick?.call(event.timestamp);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E1E),
        borderRadius: BorderRadius.circular(8),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.3),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          // Header с контролами (включая кнопку разворачивания)
          _buildHeader(),

          if (!widget.isCollapsed) ...[
            // Строка с текущим временем
            _buildTimeDisplay(),

            // Главный viewport (занимает всё оставшееся пространство)
            Expanded(
              child: TimelineViewport(
                controller: _controller,
                onSegmentClick: widget.onSegmentClick,
                onTimeClick: widget.onTimeClick,
                cameraId: widget.cameraId,
                enableMouseSupport: !ResponsiveHelper.isMobile(context),
              ),
            ),

            // Мини-карта
            if (widget.isMiniMapVisible) ...[
              SizedBox(
                height: 48,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8.0, 0, 8.0, 8.0),
                  child: TimelineMiniMap(
                    controller: _controller,
                    overviewRange: _overviewRange,
                    height: 40,
                  ),
                ),
              ),
            ],

            // Панель управления (только для мобильных)
            if (widget.showControls && ResponsiveHelper.isMobile(context)) ...[
              _buildControlPanel(),
              const SizedBox(height: 4),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildControlPanel() {
    final isDesktop = !ResponsiveHelper.isMobile(context);

    return Container(
      height: 60,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: const BoxDecoration(
        color: Color(0xFF1E1E1E),
        border: Border(top: BorderSide(color: Color(0xFF333333))),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          // Навигация по событиям
          _buildTimelineButton(
            icon: Icons.skip_previous,
            label: 'Событие',
            onPressed: widget.canGoPrevious ? widget.onPrevious : null,
          ),

          // Навигация по таймлайну (влево, отдалить, приблизить, вправо)
          // Показываем только на мобилке, на десктопе они в header
          if (!isDesktop) ...[
            _buildTimelineButton(
              icon: Icons.arrow_back,
              label: 'Влево',
              onPressed: () => scrollTimelineLeft(),
            ),
            _buildTimelineButton(
              icon: Icons.remove,
              label: 'Отдалить',
              onPressed: () => zoomOut(),
            ),
            _buildTimelineButton(
              icon: Icons.add,
              label: 'Приблизи',
              onPressed: () => zoomIn(),
            ),
            _buildTimelineButton(
              icon: Icons.arrow_forward,
              label: 'Вправо',
              onPressed: () => scrollTimelineRight(),
            ),
          ],

          // Навигация по событиям
          _buildTimelineButton(
            icon: Icons.skip_next,
            label: 'Событие',
            onPressed: widget.canGoNext ? widget.onNext : null,
          ),
        ],
      ),
    );
  }

  Widget _buildTimelineButton({
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
  }) {
    final isEnabled = onPressed != null;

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
              child: IconButton(
                icon: Icon(icon, size: 20),
                color: isEnabled ? Colors.white70 : Colors.white24,
                onPressed: onPressed,
                padding: EdgeInsets.zero,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                color: isEnabled ? Colors.white60 : Colors.white24,
                fontSize: 10,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTimeDisplay() {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final visibleRange = _controller.visibleRange;
        final timeText = _formatVisibleRange(visibleRange);

        return Container(
          height: 20,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
          decoration: BoxDecoration(
            color: const Color(0xFF252525),
            border: Border(
              top: BorderSide(color: Colors.white.withOpacity(0.05)),
              bottom: BorderSide(color: Colors.white.withOpacity(0.05)),
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.calendar_today,
                size: 11,
                color: Colors.blue.withOpacity(0.7),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  timeText,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0.2,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeader() {
    final isDesktop = !ResponsiveHelper.isMobile(context);
    final isMobilePortrait = ResponsiveHelper.isMobilePortrait(context);

    return Container(
      height: isMobilePortrait ? 90 : 40,
      padding: EdgeInsets.symmetric(
        horizontal: isMobilePortrait ? 4 : 12,
        vertical: isMobilePortrait ? 12 : 0,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFF2A2A2A),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
      ),
      child: Row(
        crossAxisAlignment: isMobilePortrait
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          // Навигация по таймлайну (только для десктопа)
          if (isDesktop) ...[
            _buildHeaderButton(
              icon: Icons.arrow_back,
              tooltip: 'Прокрутить влево',
              onPressed: () => scrollTimelineLeft(),
            ),
            const SizedBox(width: 4),
            _buildHeaderButton(
              icon: Icons.remove,
              tooltip: 'Отдалить',
              onPressed: () => zoomOut(),
            ),
            const SizedBox(width: 4),
            _buildHeaderButton(
              icon: Icons.add,
              tooltip: 'Приблизить',
              onPressed: () => zoomIn(),
            ),
            const SizedBox(width: 4),
            _buildHeaderButton(
              icon: Icons.arrow_forward,
              tooltip: 'Прокрутить вправо',
              onPressed: () => scrollTimelineRight(),
            ),

            // Разделитель
            Container(
              width: 1,
              height: 24,
              margin: const EdgeInsets.symmetric(horizontal: 12),
              color: Colors.white.withOpacity(0.2),
            ),

            _buildHeaderButton(
              icon: Icons.skip_previous,
              tooltip: 'Событие назад',
              onPressed: widget.canGoPrevious ? widget.onPrevious : null,
            ),
            const SizedBox(width: 4),
            _buildHeaderButton(
              icon: Icons.skip_next,
              tooltip: 'Событие вперёд',
              onPressed: widget.canGoNext ? widget.onNext : null,
            ),

            // Разделитель
            Container(
              width: 1,
              height: 24,
              margin: const EdgeInsets.symmetric(horizontal: 12),
              color: Colors.white.withOpacity(0.2),
            ),
          ],

          // Основные действия
          _buildHeaderButton(
            icon: Icons.fit_screen,
            tooltip: 'Всё',
            onPressed: () => _controller.fitToRange(_overviewRange),
            showLabel: isMobilePortrait,
          ),
          if (!isMobilePortrait) const SizedBox(width: 8),
          _buildHeaderButton(
            icon: Icons.refresh,
            tooltip: 'Сброс',
            onPressed: () => _controller.reset(),
            showLabel: isMobilePortrait,
          ),

          // Разделитель (только для десктопа)
          if (isDesktop)
            Container(
              width: 1,
              height: 24,
              margin: const EdgeInsets.symmetric(horizontal: 12),
              color: Colors.white.withOpacity(0.2),
            ),

          // // Настройки
          // ListenableBuilder(
          //   listenable: _controller,
          //   builder: (context, _) {
          //     return _buildHeaderButton(
          //       icon: _controller.snapEnabled ? Icons.grid_on : Icons.grid_off,
          //       tooltip: _controller.snapEnabled ? 'Прилип.' : 'Прилип.',
          //       onPressed: () =>
          //           _controller.setSnapEnabled(!_controller.snapEnabled),
          //       isActive: _controller.snapEnabled,
          //       showLabel: isMobilePortrait,
          //     );
          //   },
          // ),
          if (!isMobilePortrait) const SizedBox(width: 8),
          ListenableBuilder(
            listenable: _controller,
            builder: (context, _) {
              return _buildHeaderButton(
                icon: _controller.zoomLimitsEnabled
                    ? Icons.zoom_out_map
                    : Icons.zoom_in_map,
                tooltip: _controller.zoomLimitsEnabled ? 'Границы' : 'Границы',
                onPressed: () => _controller.setZoomLimitsEnabled(
                  !_controller.zoomLimitsEnabled,
                ),
                isActive: _controller.zoomLimitsEnabled,
                activeColor: Colors.orange,
                showLabel: isMobilePortrait,
              );
            },
          ),

          const Spacer(),

          // Кнопка Скорость
          if (widget.onSpeed != null) ...[
            if (isMobilePortrait)
              Builder(
                builder: (buttonContext) => _buildHeaderButton(
                  icon: Icons.speed,
                  tooltip: widget.speedLabel ?? '1x',
                  onPressed: () => widget.onSpeed!(buttonContext),
                  showLabel: true,
                ),
              )
            else
              Builder(
                builder: (buttonContext) => InkWell(
                  onTap: () => widget.onSpeed!(buttonContext),
                  borderRadius: BorderRadius.circular(4),
                  child: Text(
                    widget.speedLabel ?? '1x',
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
            if (!isMobilePortrait) const SizedBox(width: 8),
          ],

          // Кнопка Скачать
          if (widget.onDownload != null) ...[
            _buildHeaderButton(
              icon: Icons.download,
              tooltip: 'Скачать',
              onPressed: widget.onDownload,
              showLabel: isMobilePortrait,
            ),
            if (!isMobilePortrait) const SizedBox(width: 8),
          ],

          // Кнопка Аналитика
          if (widget.onAnalytics != null) ...[
            _buildHeaderButton(
              icon: Icons.visibility,
              tooltip: 'Запрос аналитики',
              onPressed: widget.onAnalytics,
              showLabel: isMobilePortrait,
            ),
            if (!isMobilePortrait) const SizedBox(width: 12),
          ],

          // Кнопка детекций
          if (widget.onEvents != null) ...[
            _buildHeaderButton(
              icon: Icons.visibility,
              tooltip: 'Детекции',
              onPressed: widget.onEvents,
              isActive: widget.isEventsOpen,
              activeColor: isMobilePortrait ? null : Colors.blue,
              badgeCount: widget.eventsCount,
              showLabel: isMobilePortrait,
            ),
            if (!isMobilePortrait) const SizedBox(width: 8),
          ],

          // Кнопка миникарты
          if (!widget.isCollapsed)
            _buildMinimapButtonInHeader(isMobilePortrait),

          if (!isMobilePortrait && !widget.isCollapsed)
            const SizedBox(width: 8),

          // Кнопка сворачивания таймлайна
          _buildCollapseButtonInHeader(isMobilePortrait),

          // // LOD indicator
          // ListenableBuilder(
          //   listenable: _controller,
          //   builder: (context, _) {
          //     return Container(
          //       padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          //       decoration: BoxDecoration(
          //         color: _getLODColor(_controller.currentLOD.index),
          //         borderRadius: BorderRadius.circular(4),
          //       ),
          //       child: Text(
          //         _getLODText(_controller.currentLOD.index),
          //         style: const TextStyle(
          //           color: Colors.white,
          //           fontSize: 10,
          //           fontWeight: FontWeight.bold,
          //         ),
          //       ),
          //     );
          //   },
          // ),
        ],
      ),
    );
  }

  Widget _buildMinimapButtonInHeader(bool isMobilePortrait) {
    if (widget.onToggleMinimap == null) {
      return const SizedBox.shrink();
    }

    if (isMobilePortrait) {
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                height: 36,
                decoration: BoxDecoration(
                  color: widget.isMiniMapVisible
                      ? const Color(0xFF3A3A3A)
                      : const Color(0xFF2A2A2A),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: widget.isMiniMapVisible
                        ? Colors.white.withValues(alpha: 0.2)
                        : Colors.white.withValues(alpha: 0.1),
                  ),
                ),
                child: IconButton(
                  icon: Icon(
                    Icons.map_outlined,
                    size: 20,
                    color: widget.isMiniMapVisible
                        ? Colors.white
                        : Colors.white70,
                  ),
                  onPressed: widget.onToggleMinimap,
                  padding: EdgeInsets.zero,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Миникарта',
                style: TextStyle(
                  color: widget.isMiniMapVisible
                      ? Colors.white70
                      : Colors.white60,
                  fontSize: 10,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    // Десктоп версия - компактная кнопка
    return IconButton(
      icon: Icon(
        Icons.map_outlined,
        size: 18,
        color: widget.isMiniMapVisible ? Colors.white : Colors.white70,
      ),
      onPressed: widget.onToggleMinimap,
      tooltip: widget.isMiniMapVisible
          ? 'Скрыть миникарту'
          : 'Показать миникарту',
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(),
    );
  }

  Widget _buildCollapseButtonInHeader(bool isMobilePortrait) {
    if (widget.onToggleCollapsed == null) {
      return const SizedBox.shrink();
    }

    final icon = widget.isCollapsed
        ? Icons.keyboard_arrow_up
        : Icons.keyboard_arrow_down;
    final tooltip = widget.isCollapsed
        ? 'Развернуть таймлайн'
        : 'Свернуть таймлайн';

    return _buildHeaderButton(
      icon: icon,
      tooltip: tooltip,
      onPressed: widget.onToggleCollapsed,
      showLabel: isMobilePortrait,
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

    // Если нужна вертикальная кнопка (мобильная версия с подписью)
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

    // Обычная горизонтальная кнопка (десктоп)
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

  Color _getLODColor(int lod) {
    switch (lod) {
      case 0:
        return Colors.red.withOpacity(0.3);
      case 1:
        return Colors.orange.withOpacity(0.3);
      case 2:
        return Colors.yellow.withOpacity(0.3);
      case 3:
        return Colors.lightGreen.withOpacity(0.3);
      case 4:
        return Colors.green.withOpacity(0.3);
      case 5:
        return Colors.blue.withOpacity(0.3);
      default:
        return Colors.grey.withOpacity(0.3);
    }
  }

  String _getLODText(int lod) {
    switch (lod) {
      case 0:
        return 'Очень низкая';
      case 1:
        return 'Низкая';
      case 2:
        return 'Средняя';
      case 3:
        return 'Высокая';
      case 4:
        return 'Очень высокая';
      case 5:
        return 'Максимальная';
      default:
        return 'Неизвестно';
    }
  }

  // Публичные методы управления таймлайном
  // Используются в _buildControlPanel для мобильных
  // И вызываются динамически из camera_screen.dart для десктопа
  void scrollTimelineLeft() {
    final scrollAmount = _controller.viewportWidthPx * 0.3;
    _controller.scroll(-scrollAmount);
  }

  void scrollTimelineRight() {
    final scrollAmount = _controller.viewportWidthPx * 0.3;
    _controller.scroll(scrollAmount);
  }

  void zoomIn() {
    _controller.animateZoom(1.5);
  }

  void zoomOut() {
    _controller.animateZoom(0.5);
  }

  String _formatVisibleRange(TimelineRange range) {
    final duration = range.duration;
    final start = range.start;
    final end = range.end;

    // Если локаль не готова - используем простой формат
    if (!_localeInitialized) {
      return '${start.year}-${start.month.toString().padLeft(2, '0')}-${start.day.toString().padLeft(2, '0')} ${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')} - ${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}';
    }

    // Если диапазон больше недели - показываем только даты
    if (duration.inDays >= 7) {
      final startDate = DateFormat('d MMM', 'ru').format(start);
      final endDate = DateFormat('d MMM yyyy', 'ru').format(end);
      final days = duration.inDays;
      return '$startDate - $endDate ($days дн.)';
    }
    // Если диапазон больше суток - показываем даты с количеством часов
    else if (duration.inHours >= 24) {
      final startDate = DateFormat('d MMM', 'ru').format(start);
      final endDate = DateFormat('d MMM', 'ru').format(end);
      final hours = duration.inHours;
      return '$startDate - $endDate ($hours ч.)';
    }
    // Если диапазон больше часа - показываем время
    else if (duration.inMinutes >= 60) {
      final isSameDay = start.day == end.day && start.month == end.month;
      if (isSameDay) {
        final date = DateFormat('d MMMM', 'ru').format(start);
        final startTime = DateFormat('HH:mm', 'ru').format(start);
        final endTime = DateFormat('HH:mm', 'ru').format(end);
        return '$date • $startTime - $endTime';
      } else {
        final startFull = DateFormat('d MMM HH:mm', 'ru').format(start);
        final endFull = DateFormat('d MMM HH:mm', 'ru').format(end);
        return '$startFull - $endFull';
      }
    }
    // Если диапазон меньше часа - показываем с секундами
    else {
      final date = DateFormat('d MMMM', 'ru').format(start);
      final startTime = DateFormat('HH:mm:ss', 'ru').format(start);
      final endTime = DateFormat('HH:mm:ss', 'ru').format(end);
      return '$date • $startTime - $endTime';
    }
  }
}
