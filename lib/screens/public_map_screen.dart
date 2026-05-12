import 'dart:async';
import 'dart:math' as math;
import 'dart:math' show Point;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_animations/flutter_map_animations.dart';
import 'package:flutter_map_marker_cluster/flutter_map_marker_cluster.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:proj4dart/proj4dart.dart' as proj4;
import 'package:provider/provider.dart';
import '../errors/app_error.dart';
import '../models/recorder.dart';
import '../logging/app_talker.dart';
import '../router/app_router.dart';
import '../services/api_service.dart';
import '../services/app_state.dart';
import '../services/settings_service.dart';
import '../services/whep_client.dart';
import '../utils/browser_fullscreen_stub.dart'
    if (dart.library.html) '../utils/browser_fullscreen_web.dart';
import '../widgets/authenticated_image.dart';
import '../widgets/camera_search_launcher.dart';
import '../widgets/map_area_analytics_dialog.dart';

/// Единая модель камеры на карте
class PublicCamera {
  final int cameraId;
  final String title;
  final LatLng location;

  /// true = использовать публичные URL потока (без авторизации)
  final bool usePublicStream;

  const PublicCamera({
    required this.cameraId,
    required this.title,
    required this.location,
    required this.usePublicStream,
  });
}

enum _BaseMapProvider { yandex, yandexSat, twoGis, openStreetMap }

enum _AreaSelectionMode { none, radius, polygon }

class PublicMapScreen extends StatefulWidget {
  /// Если задан — загружаем публичную карту по UUID через /api/cameras/public_map/{mapId}
  final String? mapId;

  /// Если задан (без mapId) — загружаем только камеры этой группы (deep-link)
  final String? groupId;

  const PublicMapScreen({super.key, this.mapId, this.groupId});

  @override
  State<PublicMapScreen> createState() => _PublicMapScreenState();
}

class _PublicMapScreenState extends State<PublicMapScreen>
    with TickerProviderStateMixin {
  static const String _mapAnimationId = 'public_map_camera';
  static const String _yandexTilesApiKey = String.fromEnvironment(
    'YANDEX_TILES_API_KEY',
    defaultValue: 'e4fb0a9e-9ab6-497f-bad7-3d76692f791e',
  );
  static const String _yandexTilesUrlTemplate =
      'https://tiles.api-maps.yandex.ru/v1/tiles?x={x}&y={y}&z={z}&lang=ru_RU&l=map&apikey=$_yandexTilesApiKey';
  static const String _yandexSatTilesUrlTemplate =
      'https://core-sat.maps.yandex.net/tiles?l=sat&v=3.1025.0&x={x}&y={y}&z={z}&scale=1&lang=ru_RU';
  static const String _twoGisTilesUrlTemplate =
      'https://tile2.maps.2gis.com/tiles?x={x}&y={y}&z={z}';
  static const String _openStreetMapTilesUrlTemplate =
      'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
  static const String _markerAssetPath = 'assets/icons/map_marker.svg';
  static const double _minMapZoom = 1.0;
  static const double _maxMapZoom = 21.0;
  static const double _smoothWheelZoomVelocity = 0.0035;

  late final AnimatedMapController _animatedMapController;
  StreamSubscription<MapEvent>? _mapEventSub;
  Timer? _smoothWheelZoomTimer;
  double _mapZoom = 12.0;
  double? _smoothWheelZoomTarget;
  String? _hoveredCameraId;
  PublicCamera? _searchFocusedCamera;
  final List<PublicCamera> _cameras = [];
  bool _isLoading = true;
  String? _loadError;
  bool _mapNotFound = false;
  bool _isDataRequested = false;
  String? _publicMapName;
  _BaseMapProvider _baseMapProvider = _BaseMapProvider.yandex;
  late final Crs _yandexCrs = _buildYandexCrs();
  int _yandex429Count = 0;
  bool _yandexAutoFallbackShown = false;
  _AreaSelectionMode _selectionMode = _AreaSelectionMode.none;
  LatLng? _selectionCenter;
  final double _selectionRadiusMeters = 1000;
  final List<LatLng> _selectionPolygon = [];
  final List<PublicCamera> _selectedAreaCameras = [];

  static const LatLng _defaultMapCenter = LatLng(52.2869, 104.3050);

  /// true = режим публичной карты по mapId (без авторизации)
  bool get _isPublicMapMode => widget.mapId != null;
  bool get _isAreaSelectionEnabled => !_isPublicMapMode;
  bool get _isAreaSelectionActive => _selectionMode != _AreaSelectionMode.none;
  bool get _isWidePanelLayout => MediaQuery.of(context).size.width >= 1100;

  String get _effectiveTilesUrlTemplate {
    switch (_baseMapProvider) {
      case _BaseMapProvider.yandex:
        return _yandexTilesUrlTemplate;
      case _BaseMapProvider.yandexSat:
        return _yandexSatTilesUrlTemplate;
      case _BaseMapProvider.twoGis:
        return _twoGisTilesUrlTemplate;
      case _BaseMapProvider.openStreetMap:
        return _openStreetMapTilesUrlTemplate;
    }
  }

  String get _baseMapLabel {
    switch (_baseMapProvider) {
      case _BaseMapProvider.yandex:
        return 'Яндекс';
      case _BaseMapProvider.yandexSat:
        return 'Яндекс Спутник';
      case _BaseMapProvider.twoGis:
        return '2GIS';
      case _BaseMapProvider.openStreetMap:
        return 'OSM';
    }
  }

  bool get _isYandexProvider =>
      _baseMapProvider == _BaseMapProvider.yandex ||
      _baseMapProvider == _BaseMapProvider.yandexSat;

  Crs get _effectiveCrs => _isYandexProvider ? _yandexCrs : const Epsg3857();
  MapController get _mapController => _animatedMapController.mapController;

  Crs _buildYandexCrs() {
    final projection = proj4.Projection.add(
      'EPSG:3395',
      '+proj=merc +lon_0=0 +k=1 +x_0=0 +y_0=0 +datum=WGS84 +units=m +no_defs',
    );
    final resolutions = List<double>.generate(
      30,
      (z) => 156543.03392804097 / math.pow(2, z),
      growable: false,
    );
    return Proj4Crs.fromFactory(
      code: 'EPSG:3395',
      proj4Projection: projection,
      resolutions: resolutions,
      origins: const [Point(-20037508.342789244, 20037508.342789244)],
    );
  }

  void _setBaseMapProvider(_BaseMapProvider provider) {
    if (_baseMapProvider == provider) return;
    setState(() {
      _baseMapProvider = provider;
      if (provider != _BaseMapProvider.yandex) {
        _yandex429Count = 0;
      }
    });
    unawaited(SettingsService.setMapBaseLayer(provider.name));
  }

  void _onTileError(TileImage tile, Object error, StackTrace? stackTrace) {
    if (!_isYandexProvider) return;
    final text = error.toString();
    if (!text.contains('statusCode: 429')) return;

    _yandex429Count += 1;
    if (_yandex429Count < 10 || _yandexAutoFallbackShown || !mounted) return;

    _yandexAutoFallbackShown = true;
    setState(() {
      _baseMapProvider = _BaseMapProvider.twoGis;
      _yandex429Count = 0;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Яндекс ограничил запросы (429). Переключено на 2GIS.'),
        duration: Duration(seconds: 4),
      ),
    );
  }

  Future<void> _showBaseMapPicker() async {
    final selected = await showDialog<_BaseMapProvider>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF222222),
        title: const Text(
          'Подложка карты',
          style: TextStyle(color: Colors.white),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: _BaseMapProvider.values
              .map(
                (provider) => ListTile(
                  dense: true,
                  onTap: () => Navigator.of(ctx).pop(provider),
                  leading: Icon(
                    _baseMapProvider == provider
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    color: _baseMapProvider == provider
                        ? const Color(0xFF1976d2)
                        : Colors.white54,
                  ),
                  title: Text(switch (provider) {
                    _BaseMapProvider.yandex => 'Яндекс',
                    _BaseMapProvider.yandexSat => 'Яндекс Спутник',
                    _BaseMapProvider.twoGis => '2GIS',
                    _BaseMapProvider.openStreetMap => 'OpenStreetMap',
                  }, style: const TextStyle(color: Colors.white)),
                ),
              )
              .toList(),
        ),
      ),
    );
    if (selected != null) {
      _setBaseMapProvider(selected);
    }
  }

  @override
  void initState() {
    super.initState();
    _animatedMapController = AnimatedMapController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      cancelPreviousAnimations: true,
    );
    _mapEventSub = _mapController.mapEventStream.listen((event) {
      final zoom = event.camera.zoom;
      if ((zoom - _mapZoom).abs() > 0.01) {
        setState(() => _mapZoom = zoom);
      }
    });
  }

  @override
  void dispose() {
    _smoothWheelZoomTimer?.cancel();
    _mapEventSub?.cancel();
    _animatedMapController.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_isDataRequested) return;
    final appState = context.read<AppState>();
    final apiService = appState.apiService;
    if (apiService == null) return;
    _isDataRequested = true;
    unawaited(_initializeMapScreen(apiService));
  }

  Future<void> _initializeMapScreen(ApiService apiService) async {
    final savedProvider = await SettingsService.getMapBaseLayer();
    _BaseMapProvider? resolvedProvider;
    for (final provider in _BaseMapProvider.values) {
      if (provider.name == savedProvider) {
        resolvedProvider = provider;
        break;
      }
    }

    if (mounted && resolvedProvider != null) {
      setState(() => _baseMapProvider = resolvedProvider!);
    } else if (resolvedProvider != null) {
      _baseMapProvider = resolvedProvider;
    }

    appLog(
      'PublicMap tiles source: $_baseMapLabel, mapId=${widget.mapId}, groupId=${widget.groupId}',
    );
    await _reloadCameras(apiService);
  }

  Future<void> _reloadCameras(ApiService apiService) async {
    if (_isPublicMapMode) {
      await _loadPublicMapCameras(apiService, widget.mapId!);
    } else {
      await _loadMyCameras(apiService);
    }
  }

  /// Загрузка через новый эндпоинт /api/cameras/public_map/{mapId}
  Future<void> _loadPublicMapCameras(
    ApiService apiService,
    String mapId,
  ) async {
    final hasCachedCameras = _cameras.isNotEmpty;
    if (mounted) {
      setState(() {
        _isLoading = !hasCachedCameras;
        if (_loadError != null) _loadError = null;
      });
    }

    try {
      final publicMap = await apiService.getPublicMap(mapId);
      appLog(
        'PublicMap: loaded map $mapId, cameras=${publicMap.cameras.length}',
      );

      final cameras = publicMap.cameras
          .map(
            (c) => PublicCamera(
              cameraId: c.id,
              title: c.name,
              location: LatLng(c.lat, c.lon),
              usePublicStream: true,
            ),
          )
          .toList();

      if (!mounted) return;
      setState(() {
        _cameras
          ..clear()
          ..addAll(cameras);
        _isLoading = false;
        _mapNotFound = false;
        _publicMapName = publicMap.name;
      });
      _centerMapOnCameras(cameras);
    } on PublicMapNotFoundException {
      appLog('PublicMap: map $mapId not found (404)');
      if (!mounted) return;
      setState(() {
        if (!hasCachedCameras) _mapNotFound = true;
        _isLoading = false;
      });
      if (hasCachedCameras) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Карта не найдена. Показаны старые данные.'),
          ),
        );
      }
    } catch (e) {
      appLog('PublicMap: failed to load public map $mapId: $e');
      if (!mounted) return;
      final message = AppErrorMapper.map(
        e,
        fallbackMessage: 'Не удалось загрузить карту.',
      ).userMessage;
      setState(() {
        if (!hasCachedCameras) _loadError = message;
        _isLoading = false;
      });
      if (hasCachedCameras) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    }
  }

  /// Загрузка "моей карты" — камеры авторизованного пользователя
  Future<void> _loadMyCameras(ApiService apiService) async {
    final hasCachedCameras = _cameras.isNotEmpty;
    if (mounted) {
      setState(() {
        _isLoading = !hasCachedCameras;
        if (_loadError != null) _loadError = null;
      });
    }

    try {
      final recordersMap = await apiService.getRecorders();
      final recorders = recordersMap.values.toList();
      appLog('MyMap: raw recorder items=${recorders.length}');
      final cameras = recorders
          .map((r) => _mapCameraFromRecorder(r))
          .whereType<PublicCamera>()
          .toList();
      appLog('MyMap: mapped cameras with coordinates=${cameras.length}');
      if (!mounted) return;
      setState(() {
        _cameras
          ..clear()
          ..addAll(cameras);
        _isLoading = false;
      });
      _centerMapOnCameras(cameras);
    } catch (e) {
      appLog('MyMap: failed to load cameras: $e');
      if (!mounted) return;
      final message = AppErrorMapper.map(
        e,
        fallbackMessage: 'Не удалось загрузить камеры.',
      ).userMessage;
      setState(() {
        if (!hasCachedCameras) _loadError = message;
        _isLoading = false;
      });
      if (hasCachedCameras) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    }
  }

  PublicCamera? _mapCameraFromRecorder(Recorder recorder) {
    final camera = recorder.camera;
    final lat = camera.lat;
    final lon = camera.lon;
    if (lat == null || lon == null) return null;

    return PublicCamera(
      cameraId: camera.id,
      title: camera.name,
      location: LatLng(lat, lon),
      usePublicStream: false,
    );
  }

  Future<void> _animateMapTo(LatLng center, double zoom, {Duration? duration}) {
    return _animatedMapController.animateTo(
      dest: center,
      zoom: zoom,
      duration: duration,
      customId: _mapAnimationId,
    );
  }

  Future<void> _animateFitBounds(
    LatLngBounds bounds, {
    EdgeInsets padding = const EdgeInsets.all(48),
    Duration? duration,
  }) {
    return _animatedMapController.animatedFitCamera(
      cameraFit: CameraFit.bounds(bounds: bounds, padding: padding),
      duration: duration,
      customId: _mapAnimationId,
    );
  }

  void _handleSmoothWheelZoom(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;

    GestureBinding.instance.pointerSignalResolver.register(event, (
      pointerSignal,
    ) {
      final scrollEvent = pointerSignal as PointerScrollEvent;
      final camera = _mapController.camera;
      final baseZoom = _smoothWheelZoomTarget ?? camera.zoom;
      final targetZoom =
          (baseZoom - scrollEvent.scrollDelta.dy * _smoothWheelZoomVelocity)
              .clamp(_minMapZoom, _maxMapZoom)
              .toDouble();
      final targetCenter = camera.focusedZoomCenter(
        scrollEvent.localPosition,
        targetZoom,
      );

      _smoothWheelZoomTarget = targetZoom;
      _smoothWheelZoomTimer?.cancel();
      _smoothWheelZoomTimer = Timer(const Duration(milliseconds: 180), () {
        _smoothWheelZoomTarget = null;
      });

      unawaited(
        _animateMapTo(
          targetCenter,
          targetZoom,
          duration: const Duration(milliseconds: 180),
        ),
      );
    });
  }

  void _centerMapOnCameras(List<PublicCamera> cameras) {
    if (cameras.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (cameras.length == 1) {
        unawaited(
          _animateMapTo(
            cameras.first.location,
            12,
            duration: const Duration(milliseconds: 520),
          ),
        );
        return;
      }
      final bounds = LatLngBounds.fromPoints(
        cameras.map((camera) => camera.location).toList(),
      );
      unawaited(
        _animateFitBounds(bounds, duration: const Duration(milliseconds: 560)),
      );
    });
  }

  void _setSelectionMode(_AreaSelectionMode mode) {
    if (!_isAreaSelectionEnabled) return;
    setState(() {
      _selectionMode = mode;
      _hoveredCameraId = null;
      _searchFocusedCamera = null;
      if (mode == _AreaSelectionMode.none) {
        _selectionCenter = null;
        _selectionPolygon.clear();
        _selectedAreaCameras.clear();
      } else if (mode == _AreaSelectionMode.radius) {
        _selectionPolygon.clear();
        _selectedAreaCameras.clear();
      } else {
        _selectionCenter = null;
        _selectedAreaCameras.clear();
      }
    });
  }

  void _togglePolygonSelection() {
    if (_selectionMode == _AreaSelectionMode.polygon) {
      _clearAreaSelection();
      return;
    }
    _setSelectionMode(_AreaSelectionMode.polygon);
  }

  void _clearAreaSelection() {
    if (!_isAreaSelectionEnabled) return;
    setState(() {
      _selectionCenter = null;
      _selectionPolygon.clear();
      _selectedAreaCameras.clear();
      _selectionMode = _AreaSelectionMode.none;
    });
  }

  void _handleMapTap(LatLng point) {
    if (_selectionMode == _AreaSelectionMode.radius) {
      setState(() {
        _selectionCenter = point;
      });
      _recomputeAreaSelection();
      return;
    }

    if (_selectionMode == _AreaSelectionMode.polygon) {
      setState(() {
        _selectionPolygon.add(point);
      });
      _recomputeAreaSelection();
      return;
    }

    _hoveredCameraId = null;
    _searchFocusedCamera = null;
  }

  void _updateSelectionCenter(LatLng center) {
    setState(() {
      _selectionCenter = center;
    });
    _recomputeAreaSelection();
  }

  void _updatePolygonPoint(int index, LatLng point) {
    if (index < 0 || index >= _selectionPolygon.length) return;
    setState(() {
      _selectionPolygon[index] = point;
    });
    _recomputeAreaSelection();
  }

  void _removeLastPolygonPoint() {
    if (_selectionPolygon.isEmpty) return;
    setState(() {
      _selectionPolygon.removeLast();
    });
    _recomputeAreaSelection();
  }

  void _recomputeAreaSelection() {
    final selected = switch (_selectionMode) {
      _AreaSelectionMode.radius => _selectByRadius(),
      _AreaSelectionMode.polygon => _selectByPolygon(),
      _AreaSelectionMode.none => const <PublicCamera>[],
    };
    setState(() {
      _selectedAreaCameras
        ..clear()
        ..addAll(selected);
    });
  }

  List<PublicCamera> _selectByRadius() {
    final center = _selectionCenter;
    if (center == null) return const [];
    const distance = Distance();
    return _cameras
        .where((camera) {
          final meters = distance.as(LengthUnit.Meter, center, camera.location);
          return meters <= _selectionRadiusMeters;
        })
        .toList(growable: false);
  }

  List<PublicCamera> _selectByPolygon() {
    if (_selectionPolygon.length < 3) return const [];
    return _cameras
        .where(
          (camera) => _isPointInsidePolygon(camera.location, _selectionPolygon),
        )
        .toList(growable: false);
  }

  bool _isPointInsidePolygon(LatLng point, List<LatLng> polygon) {
    var inside = false;
    for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
      final xi = polygon[i].longitude;
      final yi = polygon[i].latitude;
      final xj = polygon[j].longitude;
      final yj = polygon[j].latitude;

      final intersects =
          ((yi > point.latitude) != (yj > point.latitude)) &&
          (point.longitude <
              (xj - xi) *
                      (point.latitude - yi) /
                      ((yj - yi) == 0 ? 1e-12 : (yj - yi)) +
                  xi);
      if (intersects) {
        inside = !inside;
      }
    }
    return inside;
  }

  Future<void> _requestAnalyticsForSelection(ApiService apiService) async {
    if (_selectedAreaCameras.isEmpty) return;
    await showDialog<void>(
      context: context,
      builder: (context) => MapAreaAnalyticsDialog(
        apiService: apiService,
        mode: MapAreaAnalyticsDialogMode.request,
        cameras: _selectedAreaCameras
            .map(
              (camera) => MapAreaCameraItem(
                cameraId: camera.cameraId,
                cameraName: camera.title,
              ),
            )
            .toList(growable: false),
      ),
    );
  }

  void _closeScreen() {
    if (context.canPop()) {
      context.pop();
      return;
    }
    final isLoggedIn = context.read<AppState>().isLoggedIn;
    context.go(isLoggedIn ? '/home' : '/login');
  }

  Future<void> _openPublicMapById() async {
    final controller = TextEditingController();
    final mapId = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF222222),
        title: const Text(
          'Публичная карта',
          style: TextStyle(color: Colors.white),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'UUID карты',
            hintStyle: TextStyle(color: Colors.white38),
            enabledBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: Colors.white24),
            ),
            focusedBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: Colors.orange),
            ),
          ),
          onSubmitted: (_) {
            final id = controller.text.trim();
            Navigator.of(ctx).pop(id.isEmpty ? null : id);
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text(
              'Отмена',
              style: TextStyle(color: Colors.white54),
            ),
          ),
          TextButton(
            onPressed: () {
              final id = controller.text.trim();
              Navigator.of(ctx).pop(id.isEmpty ? null : id);
            },
            child: const Text(
              'Открыть',
              style: TextStyle(color: Colors.orange),
            ),
          ),
        ],
      ),
    );
    if (mapId != null && mounted) {
      context.push('/public-map/$mapId');
    }
  }

  void _openStream(PublicCamera camera, ApiService apiService) {
    _MarkerHoverPreview.closeActive();
    showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (context) =>
          _PublicStreamDialog(camera: camera, apiService: apiService),
    );
  }

  Future<void> _openSelectionInCameraScreen(ApiService apiService) async {
    if (_selectedAreaCameras.isEmpty || !mounted) return;

    final selectedIds = _selectedAreaCameras
        .map((camera) => camera.cameraId)
        .toList(growable: false);
    final activeCameraId = selectedIds.first;

    try {
      final recorders = await apiService.getRecorders();
      if (!mounted) return;

      final sortedRecorders = recorders.values.toList()
        ..sort((a, b) => a.camera.id.compareTo(b.camera.id));
      final target = sortedRecorders
          .where((recorder) => recorder.camera.id == activeCameraId)
          .firstOrNull;
      if (target == null) {
        throw Exception('Камера $activeCameraId не найдена');
      }

      final selectedParam = selectedIds.join(',');
      context.push(
        '/camera/$activeCameraId?selected=$selectedParam',
        extra: CameraRouteArgs(
          recorder: target,
          allRecorders: sortedRecorders,
          selectedCameraIds: selectedIds,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final appError = AppErrorMapper.map(
        e,
        fallbackMessage: 'Не удалось открыть выбранные камеры.',
      );
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(appError.userMessage)));
    }
  }

  List<CameraSearchEntry> _buildCameraSearchEntries() {
    return _cameras
        .map(
          (camera) => CameraSearchEntry(
            id: camera.cameraId.toString(),
            title: camera.title,
            subtitle:
                'ID ${camera.cameraId} • ${camera.location.latitude.toStringAsFixed(5)}, ${camera.location.longitude.toStringAsFixed(5)}',
            keywords: [
              camera.cameraId.toString(),
              camera.title,
              camera.location.latitude.toString(),
              camera.location.longitude.toString(),
            ],
          ),
        )
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final appState = context.watch<AppState>();
    final apiService = appState.apiService;
    final showBackButton = !_isPublicMapMode || context.canPop();

    final title = _isPublicMapMode
        ? (_publicMapName ?? 'Публичная карта')
        : 'Моя карта';

    return Scaffold(
      appBar: AppBar(
        leading: showBackButton
            ? IconButton(
                onPressed: _closeScreen,
                icon: const Icon(Icons.arrow_back),
              )
            : null,
        title: Text(title),
        automaticallyImplyLeading: false,
        actions: [
          if (!_isPublicMapMode)
            IconButton(
              tooltip: 'Открыть карту по UUID',
              onPressed: _openPublicMapById,
              icon: const Icon(Icons.open_in_new),
            ),
          CameraSearchLauncher(
            entries: _buildCameraSearchEntries(),
            onSelected: (entry) {
              final camera = _cameras
                  .where((item) => item.cameraId.toString() == entry.id)
                  .firstOrNull;
              if (camera == null) return;

              unawaited(
                _animateMapTo(
                  camera.location,
                  math.max(_mapController.camera.zoom, 17),
                  duration: const Duration(milliseconds: 420),
                ),
              );
              setState(() {
                _hoveredCameraId = camera.cameraId.toString();
                _searchFocusedCamera = camera;
              });
            },
          ),
          IconButton(
            tooltip: 'Обновить',
            onPressed: apiService == null
                ? null
                : () => _reloadCameras(apiService),
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: 'Подложка',
            onPressed: _showBaseMapPicker,
            icon: const Icon(Icons.layers),
          ),
          if (_isAreaSelectionEnabled)
            IconButton(
              tooltip: _isAreaSelectionActive
                  ? 'Сбросить выделение'
                  : 'Выделение области',
              onPressed: _togglePolygonSelection,
              icon: Icon(
                _isAreaSelectionActive
                    ? Icons.filter_alt
                    : Icons.filter_alt_outlined,
              ),
            ),
        ],
        backgroundColor: theme.appBarTheme.backgroundColor,
      ),
      body: Stack(
        children: [
          Listener(
            onPointerSignal: _handleSmoothWheelZoom,
            child: FlutterMap(
              key: ValueKey(_baseMapProvider),
              mapController: _mapController,
              options: MapOptions(
                crs: _effectiveCrs,
                initialCenter: _cameras.isNotEmpty
                    ? _cameras.first.location
                    : _defaultMapCenter,
                initialZoom: 12,
                interactionOptions: const InteractionOptions(
                  flags:
                      InteractiveFlag.all &
                      ~InteractiveFlag.rotate &
                      ~InteractiveFlag.scrollWheelZoom,
                ),
                onTap: (_, point) => _handleMapTap(point),
              ),
              children: [
                TileLayer(
                  urlTemplate: _effectiveTilesUrlTemplate,
                  userAgentPackageName: 'razglyadi_mobile_app',
                  keepBuffer: _isYandexProvider ? 0 : 2,
                  panBuffer: _isYandexProvider ? 0 : 1,
                  tileUpdateTransformer: _isYandexProvider
                      ? TileUpdateTransformers.debounce(
                          const Duration(milliseconds: 250),
                        )
                      : TileUpdateTransformers.ignoreTapEvents,
                  evictErrorTileStrategy:
                      EvictErrorTileStrategy.notVisibleRespectMargin,
                  errorTileCallback: _onTileError,
                ),
                MarkerClusterLayerWidget(
                  options: MarkerClusterLayerOptions(
                    markers: _buildMarkers(apiService: apiService),
                    maxClusterRadius: 46,
                    size: const Size(40, 40),
                    disableClusteringAtZoom: 15,
                    zoomToBoundsOnClick: true,
                    spiderfyCluster: true,
                    markerChildBehavior: true,
                    builder: (context, markers) =>
                        _ClusterPin(count: markers.length),
                  ),
                ),
                if (_selectionMode == _AreaSelectionMode.radius &&
                    _selectionCenter != null)
                  CircleLayer(
                    circles: [
                      CircleMarker(
                        point: _selectionCenter!,
                        radius: _selectionRadiusMeters,
                        useRadiusInMeter: true,
                        color: const Color(0xFF1976D2).withValues(alpha: 0.16),
                        borderColor: const Color(0xFF64B5F6),
                        borderStrokeWidth: 2,
                      ),
                    ],
                  ),
                if (_selectionMode == _AreaSelectionMode.radius &&
                    _selectionCenter != null)
                  MarkerLayer(
                    markers: [
                      Marker(
                        point: _selectionCenter!,
                        width: 44,
                        height: 44,
                        child: _SelectionHandle(
                          icon: Icons.open_with_rounded,
                          color: const Color(0xFF64B5F6),
                          onMoved: _updateSelectionCenter,
                          point: _selectionCenter!,
                        ),
                      ),
                    ],
                  ),
                if (_selectionMode == _AreaSelectionMode.polygon &&
                    _selectionPolygon.isNotEmpty) ...[
                  PolygonLayer(
                    polygons: [
                      Polygon(
                        points: _selectionPolygon,
                        color: const Color(0xFF1976D2).withValues(alpha: 0.18),
                        borderColor: const Color(0xFF64B5F6),
                        borderStrokeWidth: 2,
                      ),
                    ],
                  ),
                  MarkerLayer(
                    markers: _selectionPolygon.indexed
                        .map(
                          (entry) => Marker(
                            point: entry.$2,
                            width: 36,
                            height: 36,
                            child: _SelectionHandle(
                              icon: Icons.circle,
                              color: const Color(0xFF64B5F6),
                              point: entry.$2,
                              onMoved: (point) =>
                                  _updatePolygonPoint(entry.$1, point),
                            ),
                          ),
                        )
                        .toList(growable: false),
                  ),
                ],
              ],
            ),
          ),
          if (_isLoading)
            const Center(child: CircularProgressIndicator())
          else if (_mapNotFound)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.map_outlined,
                      size: 48,
                      color: Colors.white24,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Карта #${widget.mapId} не найдена',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Проверьте ссылку или обратитесь к администратору',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white38, fontSize: 13),
                    ),
                    const SizedBox(height: 20),
                    TextButton.icon(
                      onPressed: _closeScreen,
                      icon: const Icon(Icons.arrow_back),
                      label: const Text('Назад'),
                    ),
                  ],
                ),
              ),
            )
          else if (_loadError != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 420),
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: const Color(0xFF161616).withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.08),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.35),
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.error_outline,
                        color: Color(0xFFFF8A65),
                        size: 30,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        _loadError!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          height: 1.35,
                        ),
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        onPressed: apiService == null
                            ? null
                            : () => _reloadCameras(apiService),
                        child: const Text('Повторить'),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else if (_cameras.isEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  _isPublicMapMode
                      ? 'На карте нет камер'
                      : 'Нет камер с координатами',
                  style: const TextStyle(color: Colors.white70),
                ),
              ),
            ),
          if (_baseMapProvider == _BaseMapProvider.yandex ||
              _baseMapProvider == _BaseMapProvider.yandexSat)
            Positioned(
              left: -4,
              bottom: -4,
              child: GestureDetector(
                onTap: () => launchUrl(
                  Uri.parse('https://yandex.ru/maps'),
                  mode: LaunchMode.externalApplication,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Image.asset(
                    'assets/icons/logo-yandex.png',
                    height: 28,
                  ),
                ),
              ),
            ),
          // Кнопки зума
          Positioned(
            right: 10,
            bottom: 52,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _MapZoomButton(
                  icon: Icons.add,
                  onTap: () => _animateMapTo(
                    _mapController.camera.center,
                    (_mapController.camera.zoom + 1).clamp(
                      _minMapZoom,
                      _maxMapZoom,
                    ),
                    duration: const Duration(milliseconds: 240),
                  ),
                ),
                const SizedBox(height: 4),
                _MapZoomButton(
                  icon: Icons.remove,
                  onTap: () => _animateMapTo(
                    _mapController.camera.center,
                    (_mapController.camera.zoom - 1).clamp(
                      _minMapZoom,
                      _maxMapZoom,
                    ),
                    duration: const Duration(milliseconds: 240),
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            right: 10,
            bottom: 8,
            child: IgnorePointer(
              ignoring: false,
              child: _MapAttribution(provider: _baseMapProvider),
            ),
          ),
          if (_searchFocusedCamera != null && apiService != null)
            Positioned(
              left: 16,
              right: _isWidePanelLayout && _isAreaSelectionActive ? 392 : 16,
              bottom: 48,
              child: _MapSearchFocusCard(
                camera: _searchFocusedCamera!,
                onClose: () => setState(() => _searchFocusedCamera = null),
                onOpen: () => _openStream(_searchFocusedCamera!, apiService),
              ),
            ),
          if (_isAreaSelectionActive && apiService != null)
            Positioned(
              top: 16,
              right: 16,
              bottom: 16,
              width: _isWidePanelLayout
                  ? 360
                  : math.min(360, MediaQuery.of(context).size.width - 32),
              child: _AreaSelectionPanel(
                mode: _selectionMode,
                cameras: _selectedAreaCameras,
                polygonPointCount: _selectionPolygon.length,
                onClose: _clearAreaSelection,
                onRemoveLastPoint: _removeLastPolygonPoint,
                onRequestAnalytics: () =>
                    _requestAnalyticsForSelection(apiService),
                onWatchSelection: () =>
                    _openSelectionInCameraScreen(apiService),
                onOpenCamera: (camera) => _openStream(camera, apiService),
              ),
            ),
          if (_isAreaSelectionActive &&
              !_isWidePanelLayout &&
              apiService != null)
            Positioned(
              right: 16,
              left: 16,
              bottom: 16,
              child: _AreaSelectionHint(mode: _selectionMode),
            ),
        ],
      ),
    );
  }

  /// Размер маркера в зависимости от зума
  double _markerSize() {
    const baseZoom = 12.0;
    const baseSize = 50.0;
    const scaleFactor = 2.0;
    return math.max(16.0, baseSize + (_mapZoom - baseZoom) * scaleFactor);
  }

  Marker _buildMarker(PublicCamera camera, {ApiService? apiService}) {
    final allowHover =
        !_isAreaSelectionActive &&
        (kIsWeb ||
            defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux);
    final showPreview =
        allowHover && _hoveredCameraId == camera.cameraId.toString();
    final isSelected = _selectedAreaCameras.any(
      (selected) => selected.cameraId == camera.cameraId,
    );
    final size = _markerSize();

    return Marker(
      width: size,
      height: size,
      point: camera.location,
      child: GestureDetector(
        onTap: () {
          if (_isAreaSelectionActive) return;
          appLog(
            'Marker tap: cameraId=${camera.cameraId}, apiService=${apiService != null ? 'ok' : 'null'}',
          );
          if (apiService == null) return;
          _openStream(camera, apiService);
        },
        child: _MarkerHoverPreview(
          enabled: allowHover,
          overlayBuilder: (context) =>
              _PreviewCard(camera: camera, apiService: apiService),
          onEnter: () {
            appLog('Marker onEnter: cameraId=${camera.cameraId}');
            _hoveredCameraId = camera.cameraId.toString();
          },
          onExit: () {
            appLog('Marker onExit: cameraId=${camera.cameraId}');
            _hoveredCameraId = null;
          },
          child: _MapPin(isActive: showPreview || isSelected, size: size),
        ),
      ),
    );
  }

  List<Marker> _buildMarkers({ApiService? apiService}) {
    return _cameras
        .map((camera) => _buildMarker(camera, apiService: apiService))
        .toList();
  }
}

class _PreviewCard extends StatefulWidget {
  final PublicCamera camera;
  final ApiService? apiService;

  const _PreviewCard({required this.camera, required this.apiService});

  @override
  State<_PreviewCard> createState() => _PreviewCardState();
}

class _PreviewCardState extends State<_PreviewCard> {
  final RTCVideoRenderer _renderer = RTCVideoRenderer();
  WhepClient? _client;
  bool _videoReady = false;
  bool _streamLoading = false;
  Timer? _streamTimer;
  Timer? _screenshotTimeoutTimer;
  double _videoAspectRatio = 16 / 9;

  @override
  void initState() {
    super.initState();
    // Таймаут 5 сек — если скриншот не загрузился, всё равно запускаем стрим
    _screenshotTimeoutTimer = Timer(
      const Duration(seconds: 5),
      _scheduleStream,
    );
  }

  void _scheduleStream() {
    _screenshotTimeoutTimer?.cancel();
    _screenshotTimeoutTimer = null;
    if (_streamTimer != null) return;
    _streamTimer = Timer(const Duration(seconds: 1), () {
      if (mounted) unawaited(_tryStartSecondaryStream());
    });
  }

  Future<void> _tryStartSecondaryStream() async {
    final api = widget.apiService;
    if (api == null) return;

    try {
      await _renderer.initialize();
      if (!mounted) return;

      final StreamUrlResult streamResult;
      if (widget.camera.usePublicStream) {
        streamResult = await api.getPublicSecondaryUrl(widget.camera.cameraId);
      } else {
        streamResult = await api.getMediamtxSecondaryUrl(
          widget.camera.cameraId,
        );
      }
      if (!mounted) return;

      setState(() => _streamLoading = true);

      final cookieHeader = await api.getCookieHeader();
      final headers = <String, String>{
        'Authorization': 'Bearer ${streamResult.token}',
        if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
      };

      _renderer.onResize = () {
        if (!mounted) return;
        final w = _renderer.videoWidth;
        final h = _renderer.videoHeight;
        if (w > 0 && h > 0) {
          setState(() {
            _videoAspectRatio = w / h;
            _videoReady = true;
          });
        }
      };

      _client = WhepClient(
        onTrack: (stream) {
          if (!mounted) return;
          _renderer.srcObject = stream;
          setState(() => _streamLoading = false);
        },
        onError: (_) {
          if (!mounted) return;
          setState(() => _streamLoading = false);
        },
      );

      await Future.any([
        _client!.connect(
          streamResult.url,
          headers: headers,
          maxRetries: 1,
          retryOnPathNotConfigured: false,
        ),
        Future<void>.delayed(const Duration(seconds: 5), () {
          throw TimeoutException('preview timeout');
        }),
      ]);
    } catch (_) {
      if (mounted) setState(() => _streamLoading = false);
    }
  }

  @override
  void dispose() {
    _screenshotTimeoutTimer?.cancel();
    _streamTimer?.cancel();
    _client?.close();
    _renderer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const maxW = 800.0;
    const maxH = 520.0;
    double videoW = maxW;
    double videoH = videoW / _videoAspectRatio;
    if (videoH > maxH) {
      videoH = maxH;
      videoW = videoH * _videoAspectRatio;
    }

    return Container(
      width: videoW,
      height: videoH,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.5),
            blurRadius: 24,
            spreadRadius: 4,
            offset: const Offset(0, 8),
          ),
          BoxShadow(
            color: const Color(0xFF1976D2).withValues(alpha: 0.15),
            blurRadius: 32,
            spreadRadius: -4,
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Фоновый цвет
            Container(color: const Color(0xFF0D0D0D)),
            // Скриншот или видео
            if (widget.apiService != null && !_videoReady)
              AuthenticatedImage(
                key: ValueKey('public_preview_${widget.camera.cameraId}'),
                cameraId: widget.camera.cameraId,
                fit: BoxFit.cover,
                errorBuilder: (context, _) => const SizedBox.shrink(),
                onLoaded: _scheduleStream,
              ),
            if (_videoReady)
              Positioned.fill(
                child: RTCVideoView(
                  _renderer,
                  objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
                ),
              ),
            // Название камеры
            Positioned(
              left: 12,
              right: 12,
              top: 12,
              child: Center(
                child: Material(
                  color: Colors.black.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(10),
                  elevation: 4,
                  shadowColor: Colors.black.withValues(alpha: 0.5),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.12),
                      ),
                    ),
                    child: Text(
                      widget.camera.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // Индикатор загрузки
            if (_streamLoading)
              Center(
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const SizedBox(
                    width: 28,
                    height: 28,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  ),
                ),
              ),
            // Рамка
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.08),
                    width: 1,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AreaSelectionPanel extends StatelessWidget {
  final _AreaSelectionMode mode;
  final List<PublicCamera> cameras;
  final int polygonPointCount;
  final VoidCallback onClose;
  final VoidCallback onRemoveLastPoint;
  final VoidCallback onRequestAnalytics;
  final VoidCallback onWatchSelection;
  final ValueChanged<PublicCamera> onOpenCamera;

  const _AreaSelectionPanel({
    required this.mode,
    required this.cameras,
    required this.polygonPointCount,
    required this.onClose,
    required this.onRemoveLastPoint,
    required this.onRequestAnalytics,
    required this.onWatchSelection,
    required this.onOpenCamera,
  });

  @override
  Widget build(BuildContext context) {
    final title = switch (mode) {
      _AreaSelectionMode.polygon => 'Выделение полигоном',
      _AreaSelectionMode.none => 'Выделение области',
      _AreaSelectionMode.radius => 'Выделение области',
    };
    final canUseSelection = cameras.isNotEmpty;
    final hint = switch (mode) {
      _AreaSelectionMode.polygon =>
        polygonPointCount >= 3
            ? 'Добавляйте точки полигона, перетаскивайте вершины или удалите последнюю.'
            : 'Поставьте минимум 3 точки на карте.',
      _AreaSelectionMode.none => 'Выберите режим выделения области.',
      _AreaSelectionMode.radius => 'Выберите режим выделения области.',
    };

    return Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFF121212).withValues(alpha: 0.96),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.35),
              blurRadius: 24,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.filter_alt, color: Colors.white70),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Сбросить выделение',
                  onPressed: onClose,
                  icon: const Icon(Icons.close, color: Colors.white54),
                ),
              ],
            ),
            Text(
              hint,
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
            if (mode == _AreaSelectionMode.polygon) ...[
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: polygonPointCount > 0 ? onRemoveLastPoint : null,
                icon: const Icon(Icons.undo),
                label: const Text('Убрать последнюю точку'),
              ),
            ],
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF1A1A1A),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Icon(Icons.videocam, color: Colors.white70, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Камер в области: ${cameras.length}',
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: canUseSelection ? onWatchSelection : null,
                    icon: const Icon(Icons.play_circle_outline),
                    label: const Text('Смотреть'),
                  ),
                ),
                // Временно скрыто по правкам: запрос аналитики по области.
                // const SizedBox(width: 8),
                // Expanded(
                //   child: ElevatedButton.icon(
                //     onPressed: canUseSelection ? onRequestAnalytics : null,
                //     icon: const Icon(Icons.analytics),
                //     label: const Text('Запросить'),
                //   ),
                // ),
              ],
            ),
            const SizedBox(height: 16),
            Expanded(
              child: cameras.isEmpty
                  ? const Center(
                      child: Text(
                        'Камеры появятся здесь после выбора области',
                        style: TextStyle(color: Colors.white38, fontSize: 13),
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView.separated(
                      itemCount: cameras.length,
                      separatorBuilder: (_, __) =>
                          const Divider(color: Colors.white12, height: 1),
                      itemBuilder: (context, index) {
                        final camera = cameras[index];
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(
                            Icons.videocam_rounded,
                            color: Colors.white54,
                            size: 18,
                          ),
                          title: Text(
                            camera.title,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            'ID ${camera.cameraId}',
                            style: const TextStyle(
                              color: Colors.white38,
                              fontSize: 11,
                            ),
                          ),
                          trailing: TextButton(
                            onPressed: () => onOpenCamera(camera),
                            child: const Text('Открыть'),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AreaSelectionHint extends StatelessWidget {
  final _AreaSelectionMode mode;

  const _AreaSelectionHint({required this.mode});

  @override
  Widget build(BuildContext context) {
    final text = switch (mode) {
      _AreaSelectionMode.radius =>
        'Режим радиуса: кликните по карте или перетащите ручку центра.',
      _AreaSelectionMode.polygon =>
        'Режим полигона: ставьте точки и перетаскивайте вершины.',
      _AreaSelectionMode.none => 'Выберите режим выделения области.',
    };
    return Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          text,
          style: const TextStyle(color: Colors.white70, fontSize: 12),
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}

class _SelectionHandle extends StatefulWidget {
  final IconData icon;
  final Color color;
  final LatLng point;
  final ValueChanged<LatLng> onMoved;

  const _SelectionHandle({
    required this.icon,
    required this.color,
    required this.point,
    required this.onMoved,
  });

  @override
  State<_SelectionHandle> createState() => _SelectionHandleState();
}

class _SelectionHandleState extends State<_SelectionHandle> {
  Offset? _dragScreenOffset;

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) {
        _dragScreenOffset = camera.latLngToScreenOffset(widget.point);
      },
      onPanUpdate: (details) {
        final current = _dragScreenOffset;
        if (current == null) return;
        final nextScreenOffset = current + details.delta;
        _dragScreenOffset = nextScreenOffset;
        final nextPoint = camera.screenOffsetToLatLng(nextScreenOffset);
        widget.onMoved(nextPoint);
      },
      onPanEnd: (_) {
        _dragScreenOffset = null;
      },
      onPanCancel: () {
        _dragScreenOffset = null;
      },
      child: Center(
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: widget.color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.28),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Icon(widget.icon, color: Colors.white, size: 16),
        ),
      ),
    );
  }
}

class _MapPin extends StatelessWidget {
  final bool isActive;
  final double size;

  const _MapPin({required this.isActive, required this.size});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          boxShadow: isActive
              ? [
                  BoxShadow(
                    color: const Color(0xFF64B5F6).withValues(alpha: 0.45),
                    blurRadius: 18,
                    spreadRadius: 2,
                  ),
                ]
              : const [],
        ),
        child: Transform.scale(
          scale: isActive ? 1.08 : 1,
          child: SvgPicture.asset(
            _PublicMapScreenState._markerAssetPath,
            fit: BoxFit.contain,
          ),
        ),
      ),
    );
  }
}

class _MapSearchFocusCard extends StatelessWidget {
  final PublicCamera camera;
  final VoidCallback onOpen;
  final VoidCallback onClose;

  const _MapSearchFocusCard({
    required this.camera,
    required this.onOpen,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.bottomCenter,
      child: Material(
        color: Colors.transparent,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 560),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF161616).withValues(alpha: 0.96),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white10),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 24,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: const Color(0xFF242424),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.location_searching,
                  color: Colors.white70,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      camera.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Камера найдена на карте. Можно открыть поток.',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.65),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              TextButton(
                onPressed: onOpen,
                child: const Text('Открыть камеру'),
              ),
              IconButton(
                tooltip: 'Скрыть',
                onPressed: onClose,
                icon: const Icon(Icons.close_rounded, color: Colors.white54),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ClusterPin extends StatelessWidget {
  final int count;

  const _ClusterPin({required this.count});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xFFE65100),
        border: Border.all(color: Colors.white, width: 2),
      ),
      alignment: Alignment.center,
      child: Text(
        '$count',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 13,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _MapZoomButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _MapZoomButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(6),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.2),
              blurRadius: 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Icon(icon, size: 20, color: const Color(0xFF333333)),
      ),
    );
  }
}

class _MapAttribution extends StatelessWidget {
  final _BaseMapProvider provider;

  const _MapAttribution({required this.provider});

  @override
  Widget build(BuildContext context) {
    final (text, url) = switch (provider) {
      _BaseMapProvider.yandex || _BaseMapProvider.yandexSat => (
        'Yandex Tiles API',
        'https://yandex.ru/maps-api/docs/tiles-api/index.html',
      ),
      _BaseMapProvider.twoGis => (
        '© 2GIS',
        'https://dev.2gis.com/2gis-maps/tiles',
      ),
      _BaseMapProvider.openStreetMap => (
        '© OpenStreetMap contributors',
        'https://www.openstreetmap.org/copyright',
      ),
    };

    return GestureDetector(
      onTap: () =>
          launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              style: const TextStyle(
                color: Color(0xFF0066CC),
                fontSize: 10,
                height: 1.2,
                fontWeight: FontWeight.w500,
                decoration: TextDecoration.underline,
                decorationColor: Color(0xFF0066CC),
              ),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.open_in_new, size: 10, color: Color(0xFF0066CC)),
          ],
        ),
      ),
    );
  }
}

class _PublicStreamDialog extends StatefulWidget {
  final PublicCamera camera;
  final ApiService apiService;

  const _PublicStreamDialog({required this.camera, required this.apiService});

  @override
  State<_PublicStreamDialog> createState() => _PublicStreamDialogState();
}

class _PublicStreamDialogState extends State<_PublicStreamDialog>
    with SingleTickerProviderStateMixin {
  final RTCVideoRenderer _renderer = RTCVideoRenderer();
  WhepClient? _client;
  bool _isLoading = true;
  String? _error;
  double? _videoAspectRatio;
  bool _isFullscreen = false;
  bool _isEmbeddedFullscreen = false;
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);
    _initStream();
  }

  Future<void> _initStream() async {
    await _renderer.initialize();
    _renderer.onResize = () {
      if (!mounted) return;
      final w = _renderer.videoWidth;
      final h = _renderer.videoHeight;
      if (w > 0 && h > 0) {
        setState(() => _videoAspectRatio = w / h);
      }
    };
    _client = WhepClient(
      onTrack: (stream) {
        if (!mounted) return;
        setState(() {
          _renderer.srcObject = stream;
          _isLoading = false;
        });
      },
      onError: (error) {
        if (!mounted) return;
        setState(() {
          _error = AppErrorMapper.map(
            error,
            fallbackMessage: 'Не удалось открыть трансляцию.',
          ).userMessage;
          _isLoading = false;
        });
      },
    );

    try {
      final streamResult = widget.camera.usePublicStream
          ? await widget.apiService.getPublicMainUrl(widget.camera.cameraId)
          : await widget.apiService.getWebRTCUrl(widget.camera.cameraId);
      final cookieHeader = await widget.apiService.getCookieHeader();
      final headers = <String, String>{
        'Authorization': 'Bearer ${streamResult.token}',
        if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
      };
      await _client!.connect(streamResult.url, headers: headers);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = AppErrorMapper.map(
          e,
          fallbackMessage: 'Не удалось открыть трансляцию.',
        ).userMessage;
        _isLoading = false;
      });
    }
  }

  @override
  void dispose() {
    if (kIsWeb && isBrowserFullscreen()) {
      unawaited(exitBrowserFullscreen());
    }
    _pulseController.dispose();
    _client?.close();
    _renderer.dispose();
    super.dispose();
  }

  bool get _effectiveFullscreen =>
      kIsWeb ? (isBrowserFullscreen() || _isEmbeddedFullscreen) : _isFullscreen;

  Future<void> _toggleFullscreen() async {
    if (kIsWeb) {
      if (isBrowserFullscreen()) {
        await exitBrowserFullscreen();
        if (!mounted) return;
        setState(() => _isEmbeddedFullscreen = false);
        return;
      }
      if (_isEmbeddedFullscreen) {
        setState(() => _isEmbeddedFullscreen = false);
        return;
      }

      final enteredFullscreen = await requestBrowserFullscreen();
      if (!mounted) return;
      if (enteredFullscreen) {
        setState(() => _isEmbeddedFullscreen = false);
        return;
      }

      setState(() => _isEmbeddedFullscreen = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Браузер не разрешил fullscreen. Открыт режим на весь контейнер.',
          ),
          duration: Duration(seconds: 4),
        ),
      );
      return;
    }

    setState(() {
      _isFullscreen = !_isFullscreen;
    });
  }

  @override
  Widget build(BuildContext context) {
    const headerHeight = 64.0;
    final fullscreen = _effectiveFullscreen;
    return Dialog(
      insetPadding: fullscreen ? EdgeInsets.zero : const EdgeInsets.all(24),
      backgroundColor: Colors.transparent,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxWidth = fullscreen
              ? constraints.maxWidth
              : constraints.maxWidth.clamp(320.0, 960.0);
          final maxHeight = fullscreen
              ? constraints.maxHeight
              : constraints.maxHeight.clamp(240.0, 600.0);
          final ar = _videoAspectRatio ?? (16 / 9);
          final videoMaxHeight = maxHeight - headerHeight;
          double videoWidth = maxWidth;
          double videoHeight = videoWidth / ar;
          if (videoHeight > videoMaxHeight) {
            videoHeight = videoMaxHeight;
            videoWidth = videoHeight * ar;
          }
          final width = fullscreen
              ? maxWidth
              : videoWidth.clamp(320.0, maxWidth);
          final height = fullscreen ? maxHeight : videoHeight + headerHeight;

          return Container(
            width: width,
            height: height,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(fullscreen ? 0 : 20),
              boxShadow: [
                if (!fullscreen)
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.6),
                    blurRadius: 40,
                    spreadRadius: 8,
                    offset: const Offset(0, 12),
                  ),
                if (!fullscreen)
                  BoxShadow(
                    color: const Color(0xFF1976D2).withValues(alpha: 0.1),
                    blurRadius: 60,
                    spreadRadius: -10,
                  ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(fullscreen ? 0 : 20),
              child: Column(
                children: [
                  // Заголовок
                  Container(
                    height: headerHeight,
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFF1A1A1A), Color(0xFF0F0F0F)],
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 12, 0),
                      child: Row(
                        children: [
                          // Иконка камеры
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: const Color(0xFF2A2A2A),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.1),
                              ),
                            ),
                            child: const Icon(
                              Icons.videocam_rounded,
                              color: Colors.white70,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 14),
                          // Название и статус
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.camera.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Row(
                                  children: [
                                    AnimatedBuilder(
                                      animation: _pulseController,
                                      builder: (context, child) {
                                        return Container(
                                          width: 6,
                                          height: 6,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: _error != null
                                                ? Colors.red
                                                : Color.lerp(
                                                    const Color(0xFF4CAF50),
                                                    const Color(0xFF69F0AE),
                                                    _pulseController.value,
                                                  ),
                                            boxShadow: _error != null
                                                ? null
                                                : [
                                                    BoxShadow(
                                                      color: const Color(
                                                        0xFF69F0AE,
                                                      ).withValues(alpha: 0.4),
                                                      blurRadius: 4,
                                                    ),
                                                  ],
                                          ),
                                        );
                                      },
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      _error != null
                                          ? 'Ошибка'
                                          : _isLoading
                                          ? 'Подключение...'
                                          : 'В эфире',
                                      style: TextStyle(
                                        color: _error != null
                                            ? Colors.red.shade300
                                            : Colors.white54,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: fullscreen
                                ? 'Обычный размер'
                                : 'На весь экран',
                            onPressed: _toggleFullscreen,
                            icon: Icon(
                              fullscreen
                                  ? Icons.fullscreen_exit
                                  : Icons.fullscreen,
                              color: Colors.white70,
                            ),
                          ),
                          // Кнопка закрытия
                          _DialogCloseButton(
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                        ],
                      ),
                    ),
                  ),
                  // Разделитель
                  Container(
                    height: 1,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Colors.transparent,
                          Colors.white.withValues(alpha: 0.1),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                  // Видео
                  Expanded(
                    child: Container(
                      color: const Color(0xFF0A0A0A),
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: RTCVideoView(
                              _renderer,
                              objectFit: RTCVideoViewObjectFit
                                  .RTCVideoViewObjectFitContain,
                            ),
                          ),
                          if (_isLoading) Center(child: _LoadingIndicator()),
                          if (_error != null)
                            Center(child: _ErrorDisplay(error: _error!)),
                        ],
                      ),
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

class _DialogCloseButton extends StatelessWidget {
  final VoidCallback onPressed;

  const _DialogCloseButton({required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            color: Colors.white.withValues(alpha: 0.05),
          ),
          child: const Icon(
            Icons.close_rounded,
            color: Colors.white60,
            size: 22,
          ),
        ),
      ),
    );
  }
}

class _LoadingIndicator extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 40,
            height: 40,
            child: CircularProgressIndicator(
              strokeWidth: 3,
              valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
              backgroundColor: Colors.white.withValues(alpha: 0.1),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Подключение к камере...',
            style: TextStyle(color: Colors.white70, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

class _ErrorDisplay extends StatelessWidget {
  final String error;

  const _ErrorDisplay({required this.error});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.all(24),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.red.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.red.withValues(alpha: 0.3)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: Colors.red.withValues(alpha: 0.2),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.videocam_off_rounded,
              color: Colors.red,
              size: 26,
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Не удалось подключиться',
            style: TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            error,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.6),
              fontSize: 13,
            ),
          ),
        ],
      ),
    );
  }
}

class _MarkerHoverPreview extends StatefulWidget {
  final Widget child;
  final WidgetBuilder overlayBuilder;
  final bool enabled;
  final VoidCallback? onEnter;
  final VoidCallback? onExit;

  const _MarkerHoverPreview({
    required this.child,
    required this.overlayBuilder,
    this.enabled = true,
    this.onEnter,
    this.onExit,
  });

  /// Закрыть активный оверлей (и остановить поток) из любого места
  static void closeActive() {
    _MarkerHoverPreviewState._activeState?._hideOverlay();
  }

  @override
  State<_MarkerHoverPreview> createState() => _MarkerHoverPreviewState();
}

class _MarkerHoverPreviewState extends State<_MarkerHoverPreview>
    with SingleTickerProviderStateMixin {
  static _MarkerHoverPreviewState? _activeState;
  OverlayEntry? _overlayEntry;
  final GlobalKey _key = GlobalKey();
  Offset? _lastCursorPosition;
  late final AnimationController _scaleController;
  late final Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    _scaleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    _scaleAnimation = Tween<double>(begin: 1.0, end: 1.45).animate(
      CurvedAnimation(parent: _scaleController, curve: Curves.easeOutCubic),
    );
  }

  void _showOverlay() {
    if (!widget.enabled) return;
    if (_overlayEntry != null) {
      _overlayEntry!.markNeedsBuild();
      return;
    }
    if (_activeState != null && _activeState != this) {
      _activeState!._hideOverlay();
    }

    final renderBox = _key.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return;

    const overlayWidth = 864.0;
    const overlayHeight = 560.0;
    const margin = 8.0;

    _overlayEntry = OverlayEntry(
      builder: (context) {
        final renderBox = _key.currentContext?.findRenderObject() as RenderBox?;
        if (renderBox == null) {
          return const SizedBox.shrink();
        }

        final position = renderBox.localToGlobal(Offset.zero);
        final screenSize = MediaQuery.of(context).size;

        final cursorX =
            _lastCursorPosition?.dx ?? (position.dx + renderBox.size.width / 2);
        double left = cursorX - overlayWidth / 2;
        if (left < margin) left = margin;
        if (left + overlayWidth > screenSize.width - margin) {
          left = screenSize.width - overlayWidth - margin;
        }

        final spaceAbove = position.dy - margin;
        final spaceBelow =
            screenSize.height - position.dy - renderBox.size.height - margin;
        double top;
        if (spaceAbove >= overlayHeight || spaceAbove >= spaceBelow) {
          top = position.dy - overlayHeight - margin;
        } else {
          top = position.dy + renderBox.size.height + margin;
        }
        if (top + overlayHeight > screenSize.height - margin) {
          top = screenSize.height - overlayHeight - margin;
        }
        if (top < margin) top = margin;

        return Positioned(
          left: left,
          top: top,
          child: IgnorePointer(child: widget.overlayBuilder(context)),
        );
      },
    );
    Overlay.of(context).insert(_overlayEntry!);
    _activeState = this;
  }

  void _hideOverlay() {
    _overlayEntry?.remove();
    _overlayEntry = null;
    if (_activeState == this) {
      _activeState = null;
    }
  }

  @override
  void dispose() {
    _scaleController.dispose();
    _hideOverlay();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      key: _key,
      cursor: SystemMouseCursors.click,
      onEnter: (event) {
        appLog('_MarkerHoverPreview onEnter');
        _lastCursorPosition = event.position;
        widget.onEnter?.call();
        _scaleController.forward();
        _showOverlay();
      },
      onHover: (event) {
        _lastCursorPosition = event.position;
        if (_overlayEntry != null) {
          _overlayEntry!.markNeedsBuild();
        }
      },
      onExit: (_) {
        _scaleController.reverse();
        _hideOverlay();
        widget.onExit?.call();
      },
      child: ScaleTransition(scale: _scaleAnimation, child: widget.child),
    );
  }
}
