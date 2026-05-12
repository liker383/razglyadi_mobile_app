import 'package:flutter/material.dart';
import '../errors/app_error.dart';
import '../models/recorder.dart';
import '../services/api_service.dart';
import '../widgets/loading_indicator.dart';
import 'camera_screen.dart';
import 'events_and_detections_screen.dart';

class CameraScreenLoader extends StatefulWidget {
  final ApiService apiService;
  final int cameraId;
  final int? initialTimestamp;
  final List<int>? initialSelectedCameraIds;
  final double? initialEventsPanelWidth;
  final bool initialIsMosaicMode;

  const CameraScreenLoader({
    super.key,
    required this.apiService,
    required this.cameraId,
    this.initialTimestamp,
    this.initialSelectedCameraIds,
    this.initialEventsPanelWidth,
    this.initialIsMosaicMode = false,
  });

  @override
  State<CameraScreenLoader> createState() => _CameraScreenLoaderState();
}

class _CameraScreenLoaderState extends State<CameraScreenLoader> {
  Future<List<Recorder>>? _loadFuture;

  @override
  void initState() {
    super.initState();
    _loadFuture = _loadRecorders();
  }

  Future<List<Recorder>> _loadRecorders() async {
    final recorders = await widget.apiService.getRecorders();
    return recorders.values.toList()
      ..sort((a, b) => a.camera.id.compareTo(b.camera.id));
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Recorder>>(
      future: _loadFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const LoadingIndicator.fullScreen(
            message: 'Загрузка камеры...',
          );
        }

        if (snapshot.hasError) {
          final appError = AppErrorMapper.map(
            snapshot.error!,
            fallbackMessage: 'Не удалось загрузить камеру.',
          );
          return Scaffold(
            backgroundColor: const Color(0xFF1a1a1a),
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  appError.userMessage,
                  style: const TextStyle(color: Colors.white70),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          );
        }

        final recorders = snapshot.data ?? [];
        final recorder = recorders
            .where((r) => r.camera.id == widget.cameraId)
            .firstOrNull;

        if (recorder == null) {
          return const Scaffold(
            backgroundColor: Color(0xFF1a1a1a),
            body: Center(
              child: Text(
                'Камера не найдена',
                style: TextStyle(color: Colors.white70),
              ),
            ),
          );
        }

        return CameraScreen(
          apiService: widget.apiService,
          recorder: recorder,
          allRecorders: recorders,
          initialTimestamp: widget.initialTimestamp,
          initialSelectedCameraIds: widget.initialSelectedCameraIds,
          initialEventsPanelWidth: widget.initialEventsPanelWidth,
          initialIsMosaicMode: widget.initialIsMosaicMode,
        );
      },
    );
  }
}

class CameraEventsLoader extends StatefulWidget {
  final ApiService apiService;
  final int cameraId;
  final int initialTab;

  const CameraEventsLoader({
    super.key,
    required this.apiService,
    required this.cameraId,
    required this.initialTab,
  });

  @override
  State<CameraEventsLoader> createState() => _CameraEventsLoaderState();
}

class _CameraEventsLoaderState extends State<CameraEventsLoader> {
  Future<List<Recorder>>? _loadFuture;

  @override
  void initState() {
    super.initState();
    _loadFuture = _loadRecorders();
  }

  Future<List<Recorder>> _loadRecorders() async {
    final recorders = await widget.apiService.getRecorders();
    return recorders.values.toList()
      ..sort((a, b) => a.camera.id.compareTo(b.camera.id));
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Recorder>>(
      future: _loadFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const LoadingIndicator.fullScreen(
            message: 'Загрузка событий...',
          );
        }

        if (snapshot.hasError) {
          final appError = AppErrorMapper.map(
            snapshot.error!,
            fallbackMessage: 'Не удалось загрузить события камеры.',
          );
          return Scaffold(
            backgroundColor: const Color(0xFF1a1a1a),
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  appError.userMessage,
                  style: const TextStyle(color: Colors.white70),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          );
        }

        final recorders = snapshot.data ?? [];
        final recorder = recorders
            .where((r) => r.camera.id == widget.cameraId)
            .firstOrNull;

        if (recorder == null) {
          return const Scaffold(
            backgroundColor: Color(0xFF1a1a1a),
            body: Center(
              child: Text(
                'Камера не найдена',
                style: TextStyle(color: Colors.white70),
              ),
            ),
          );
        }

        return EventsAndDetectionsScreen(
          apiService: widget.apiService,
          recorder: recorder,
          initialTab: widget.initialTab,
        );
      },
    );
  }
}
