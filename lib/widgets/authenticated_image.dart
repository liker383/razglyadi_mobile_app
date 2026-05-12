import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../logging/app_talker.dart';
import '../services/api_service.dart';

/// Простой in-memory кеш для скриншотов
class _ImageCache {
  static final Map<String, Uint8List> _cache = {};
  static final Map<String, Future<Uint8List>> _inFlight = {};
  static const int _maxCacheSize = 100; // Максимум 100 изображений

  static String _key(int cameraId, int? eventId, int? detectionId) {
    if (detectionId != null) return 'detection_$detectionId';
    if (eventId != null) return 'event_$eventId';
    return 'camera_$cameraId';
  }

  static Uint8List? get(int cameraId, int? eventId, int? detectionId) {
    return _cache[_key(cameraId, eventId, detectionId)];
  }

  static Future<Uint8List>? getInFlight(
    int cameraId,
    int? eventId,
    int? detectionId,
  ) {
    return _inFlight[_key(cameraId, eventId, detectionId)];
  }

  static void putInFlight(
    int cameraId,
    int? eventId,
    int? detectionId,
    Future<Uint8List> future,
  ) {
    _inFlight[_key(cameraId, eventId, detectionId)] = future;
  }

  static void removeInFlight(int cameraId, int? eventId, int? detectionId) {
    _inFlight.remove(_key(cameraId, eventId, detectionId));
  }

  static void put(
    int cameraId,
    int? eventId,
    int? detectionId,
    Uint8List data,
  ) {
    // Очищаем кеш если превышен лимит
    if (_cache.length >= _maxCacheSize) {
      // Удаляем первую половину записей
      final keysToRemove = _cache.keys.take(_maxCacheSize ~/ 2).toList();
      for (final key in keysToRemove) {
        _cache.remove(key);
      }
    }
    _cache[_key(cameraId, eventId, detectionId)] = data;
  }

  static void clear() {
    _cache.clear();
    _inFlight.clear();
  }
}

/// Виджет для отображения изображений с авторизацией через ApiService
class AuthenticatedImage extends StatefulWidget {
  final int cameraId;
  final int? eventId;
  final int? detectionId;
  final BoxFit fit;
  final Widget Function(BuildContext)? placeholder;
  final Widget Function(BuildContext, Object)? errorBuilder;
  final VoidCallback? onLoaded;

  const AuthenticatedImage({
    super.key,
    required this.cameraId,
    this.eventId,
    this.detectionId,
    this.fit = BoxFit.cover,
    this.placeholder,
    this.errorBuilder,
    this.onLoaded,
  });

  /// Очистить кеш изображений
  static void clearCache() => _ImageCache.clear();

  @override
  State<AuthenticatedImage> createState() => _AuthenticatedImageState();
}

class _AuthenticatedImageState extends State<AuthenticatedImage>
    with AutomaticKeepAliveClientMixin {
  static final Set<int> _loggedDetectionImageSizes = {};
  late Future<Uint8List> _imageFuture;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _imageFuture = _loadImage();
  }

  @override
  void didUpdateWidget(AuthenticatedImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Перезагружаем изображение если изменились параметры
    if (oldWidget.cameraId != widget.cameraId ||
        oldWidget.eventId != widget.eventId ||
        oldWidget.detectionId != widget.detectionId) {
      _imageFuture = _loadImage();
    }
  }

  Future<Uint8List> _loadImage() async {
    // Проверяем кеш
    final cached = _ImageCache.get(
      widget.cameraId,
      widget.eventId,
      widget.detectionId,
    );
    if (cached != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => widget.onLoaded?.call(),
      );
      return cached;
    }

    final inFlight = _ImageCache.getInFlight(
      widget.cameraId,
      widget.eventId,
      widget.detectionId,
    );
    if (inFlight != null) {
      final data = await inFlight;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => widget.onLoaded?.call(),
      );
      return data;
    }

    final future = _loadImageUncached();
    _ImageCache.putInFlight(
      widget.cameraId,
      widget.eventId,
      widget.detectionId,
      future,
    );

    try {
      final data = await future;
      widget.onLoaded?.call();
      return data;
    } catch (e) {
      widget.onLoaded?.call();
      rethrow;
    } finally {
      _ImageCache.removeInFlight(
        widget.cameraId,
        widget.eventId,
        widget.detectionId,
      );
    }
  }

  Future<Uint8List> _loadImageUncached() async {
    final apiService = await ApiService.create();
    final List<int> bytes;
    if (widget.detectionId != null) {
      bytes = await apiService.fetchDetectionScreenshotBytes(
        widget.detectionId!,
      );
    } else if (widget.eventId != null) {
      bytes = await apiService.fetchMotionEventScreenshotBytes(widget.eventId!);
    } else {
      bytes = await apiService.fetchCameraScreenshotBytes(widget.cameraId);
    }

    final data = Uint8List.fromList(bytes);
    await _logDetectionImageSize(data);

    if (data.isNotEmpty) {
      _ImageCache.put(
        widget.cameraId,
        widget.eventId,
        widget.detectionId,
        data,
      );
    }

    if (data.isEmpty) throw Exception('Empty image data');

    return data;
  }

  Future<void> _logDetectionImageSize(Uint8List data) async {
    final detectionId = widget.detectionId;
    if (detectionId == null ||
        data.isEmpty ||
        _loggedDetectionImageSizes.contains(detectionId)) {
      return;
    }

    try {
      final codec = await ui.instantiateImageCodec(data);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      appLog(
        '[DETECTION_IMAGE_SIZE] detection=$detectionId '
        'camera=${widget.cameraId} size=${image.width}x${image.height} '
        'bytes=${data.length}',
      );
      image.dispose();
      _loggedDetectionImageSizes.add(detectionId);
    } catch (e) {
      appLog('[DETECTION_IMAGE_SIZE] detection=$detectionId decode_error=$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context); // Required for AutomaticKeepAliveClientMixin

    return FutureBuilder<Uint8List>(
      future: _imageFuture,
      builder: (context, snapshot) {
        if (snapshot.hasData) {
          return Image.memory(
            snapshot.data!,
            fit: widget.fit,
            errorBuilder: widget.errorBuilder != null
                ? (context, error, stackTrace) =>
                      widget.errorBuilder!(context, error)
                : null,
          );
        } else if (snapshot.hasError) {
          if (widget.errorBuilder != null) {
            return widget.errorBuilder!(context, snapshot.error!);
          }
          return const Icon(Icons.error);
        } else {
          if (widget.placeholder != null) {
            return widget.placeholder!(context);
          }
          return const Center(
            child: CircularProgressIndicator(color: Colors.white70),
          );
        }
      },
    );
  }
}
