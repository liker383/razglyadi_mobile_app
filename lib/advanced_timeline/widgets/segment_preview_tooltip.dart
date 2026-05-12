import 'package:flutter/material.dart';
import '../models/timeline_segment.dart';
import 'package:intl/intl.dart';
import '../../widgets/authenticated_image.dart';

/// Tooltip с превью сегмента
class SegmentPreviewTooltip extends StatelessWidget {
  final TimelineSegment segment;
  final Offset position;
  final String? thumbnailUrl;
  final bool isLoading;
  final Size screenSize;
  final int? cameraId;
  final bool showAbove;

  static const double _margin = 8.0;
  static const double _tooltipWidth = 864.0;
  static const double _thumbnailHeight = 480.0;

  const SegmentPreviewTooltip({
    super.key,
    required this.segment,
    required this.position,
    required this.screenSize,
    this.thumbnailUrl,
    this.isLoading = false,
    this.cameraId,
    this.showAbove = false,
  });

  @override
  Widget build(BuildContext context) {
    // Центрируем тултип по горизонтали относительно курсора
    double left = position.dx - _tooltipWidth / 2;

    // Ограничиваем по краям
    if (left + _tooltipWidth > screenSize.width - _margin) {
      left = screenSize.width - _tooltipWidth - _margin;
    }
    if (left < _margin) {
      left = _margin;
    }

    // Всегда показываем над курсором/таймлайном
    // position.dy — это localPosition внутри Stack таймлайна
    // Тултип рисуем выше точки наведения
    final double top = position.dy - _thumbnailHeight - 100 - _margin;

    return Positioned(
      left: left,
      top: top,
      child: IgnorePointer(
        child: Material(
          type: MaterialType.transparency,
          child: DefaultTextStyle.merge(
            style: const TextStyle(decoration: TextDecoration.none),
            child: Container(
              width: _tooltipWidth,
              decoration: BoxDecoration(
                color: const Color(0xFF2A2A2A),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: segment
                      .getColor(lowDetail: false)
                      .withValues(alpha: 0.8),
                  width: 1.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.4),
                    blurRadius: 12,
                    spreadRadius: 2,
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Превью изображения
                  ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(6),
                    ),
                    child: SizedBox(
                      width: _tooltipWidth,
                      height: _thumbnailHeight,
                      child: _buildThumbnail(),
                    ),
                  ),

                  // Информация о сегменте
                  Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Тип сегмента
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _getSegmentIcon(),
                              size: 14,
                              color: segment.getColor(lowDetail: false),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              _getSegmentTypeName(),
                              style: TextStyle(
                                color: segment.getColor(lowDetail: false),
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 6),

                        // Время начала
                        _buildInfoRow(
                          Icons.play_arrow,
                          _formatTime(segment.range.start),
                        ),

                        // Длительность (не показываем для детекций — там всегда 1 сек)
                        if (segment.type != SegmentType.detection)
                          _buildInfoRow(
                            Icons.timer,
                            _formatDuration(segment.range.duration),
                          ),

                        // Если кластер - показываем количество
                        if (segment.isClustered) ...[
                          const SizedBox(height: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.orange.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.layers,
                                  size: 10,
                                  color: Colors.orange,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  '${segment.clusterSize} событий',
                                  style: const TextStyle(
                                    color: Colors.orange,
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildThumbnail() {
    // Для детекций
    if (segment.type == SegmentType.detection && cameraId != null) {
      final detectionId = segment.metadata['detectionId'] as int?;
      if (detectionId != null) {
        return AuthenticatedImage(
          key: ValueKey('detection_preview_${cameraId}_$detectionId'),
          cameraId: cameraId!,
          detectionId: detectionId,
          fit: BoxFit.cover,
        );
      }
    }

    // Для motion events
    if (segment.type == SegmentType.motion && cameraId != null) {
      final eventId = segment.metadata['eventId'] as int?;
      if (eventId != null) {
        return AuthenticatedImage(
          key: ValueKey('event_preview_${cameraId}_$eventId'),
          cameraId: cameraId!,
          eventId: eventId,
          fit: BoxFit.cover,
        );
      }
    }

    if (thumbnailUrl != null) {
      return Image.network(thumbnailUrl!, fit: BoxFit.cover);
    }

    return const Center(
      child: Icon(Icons.image_not_supported, color: Colors.white38, size: 32),
    );
  }

  Widget _buildInfoRow(IconData icon, String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.0),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: Colors.white70),
          const SizedBox(width: 6),
          Text(
            text,
            style: const TextStyle(color: Colors.white70, fontSize: 11),
          ),
        ],
      ),
    );
  }

  IconData _getSegmentIcon() {
    switch (segment.type) {
      case SegmentType.recording:
        return Icons.videocam;
      case SegmentType.motion:
        return Icons.directions_run;
      case SegmentType.detection:
        return Icons.visibility;
      case SegmentType.bookmark:
        return Icons.bookmark;
      case SegmentType.alert:
        return Icons.warning;
    }
  }

  String _getSegmentTypeName() {
    switch (segment.type) {
      case SegmentType.recording:
        return 'Запись';
      case SegmentType.motion:
        return 'Движение';
      case SegmentType.detection:
        return 'Детекция';
      case SegmentType.bookmark:
        return 'Закладка';
      case SegmentType.alert:
        return 'Тревога';
    }
  }

  String _formatTime(DateTime time) {
    return DateFormat('HH:mm:ss dd.MM.yyyy').format(time);
  }

  String _formatDuration(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60);
    final seconds = duration.inSeconds.remainder(60);

    if (hours > 0) {
      return '${hours}ч ${minutes}м ${seconds}с';
    } else if (minutes > 0) {
      return '${minutes}м ${seconds}с';
    } else {
      return '${seconds}с';
    }
  }
}
