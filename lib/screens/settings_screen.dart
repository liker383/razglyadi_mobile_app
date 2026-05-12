import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import '../logging/app_talker.dart';
import '../services/settings_service.dart';
import '../models/video_player_type.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  VideoPlayerType _playerType = VideoPlayerType.webrtc;
  HttpPlayerEngine _httpEngine = HttpPlayerEngine.mediaKit;
  bool _devMode = false;
  bool _useNewTimeline = false;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final results = await Future.wait([
      SettingsService.getVideoPlayerType(),
      SettingsService.getDevMode(),
      SettingsService.getHttpPlayerEngine(),
      SettingsService.getUseNewTimeline(),
    ]);
    if (mounted) {
      setState(() {
        _playerType = results[0] as VideoPlayerType;
        _devMode = results[1] as bool;
        _httpEngine = results[2] as HttpPlayerEngine;
        _useNewTimeline = results[3] as bool;
        _isLoading = false;
      });
    }
  }

  Future<void> _changePlayerType(VideoPlayerType? newType) async {
    if (newType == null) return;
    await SettingsService.setVideoPlayerType(newType);
    if (mounted) {
      setState(() => _playerType = newType);
    }
  }

  Future<void> _openPublicMapById(BuildContext context) async {
    final controller = TextEditingController();
    final mapId = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF222222),
        title: const Text('Публичная карта', style: TextStyle(color: Colors.white)),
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
            child: const Text('Отмена', style: TextStyle(color: Colors.white54)),
          ),
          TextButton(
            onPressed: () {
              final id = controller.text.trim();
              Navigator.of(ctx).pop(id.isEmpty ? null : id);
            },
            child: const Text('Открыть', style: TextStyle(color: Colors.orange)),
          ),
        ],
      ),
    );
    if (mapId != null && context.mounted) {
      context.push('/public-map/$mapId');
    }
  }

  Future<void> _changeHttpEngine(HttpPlayerEngine? engine) async {
    if (engine == null) return;
    await SettingsService.setHttpPlayerEngine(engine);
    if (mounted) setState(() => _httpEngine = engine);
  }

  Future<void> _toggleUseNewTimeline(bool value) async {
    await SettingsService.setUseNewTimeline(value);
    if (mounted) setState(() => _useNewTimeline = value);
  }

  Future<void> _toggleDevMode(bool value) async {
    await SettingsService.setDevMode(value);
    if (mounted) {
      setState(() => _devMode = value);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            value
                ? 'Режим разработчика включён'
                : 'Режим разработчика выключен — онлайн: WHEP, архив: MP4',
          ),
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  Future<void> _openLogs() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => TalkerScreen(talker: talker, appBarTitle: 'Логи'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF111111),
      appBar: AppBar(
        title: const Text('Настройки', style: TextStyle(color: Colors.white)),
        backgroundColor: const Color(0xFF1E1E1E),
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // Секция: Режим разработчика
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Видеоплеер',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                Card(
                  color: const Color(0xFF2A2A2A),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.code, color: Colors.orange, size: 20),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Режим разработчика',
                                style: TextStyle(color: Colors.white),
                              ),
                              Text(
                                'Позволяет вручную выбрать тип плеера',
                                style: TextStyle(
                                  color: Colors.white38,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          value: _devMode,
                          onChanged: _toggleDevMode,
                          activeColor: Colors.orange,
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 8),

                // Новый таймлайн (feature flag)
                Card(
                  color: const Color(0xFF1A2A1A),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Новый таймлайн (бета)',
                                style: TextStyle(color: Colors.white),
                              ),
                              Text(
                                'Единый запрос событий с сервера. Может быть нестабильным.',
                                style: TextStyle(
                                  color: Colors.white38,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          value: _useNewTimeline,
                          onChanged: _toggleUseNewTimeline,
                          activeColor: Colors.green,
                        ),
                      ],
                    ),
                  ),
                ),

                // Текущий режим (информация)
                if (!_devMode) ...[
                  const SizedBox(height: 8),
                  Card(
                    color: const Color(0xFF1E2A1E),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.check_circle,
                            color: Colors.green.shade400,
                            size: 18,
                          ),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Оптимальные настройки активны',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                  ),
                                ),
                                SizedBox(height: 4),
                                Text(
                                  '• Онлайн — WHEP (минимальная задержка)\n'
                                  '• Архив — MP4 HTTP (стабильное воспроизведение)',
                                  style: TextStyle(
                                    color: Colors.white60,
                                    fontSize: 12,
                                    height: 1.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],

                // Ручной выбор плеера — только в dev mode
                if (_devMode) ...[
                  const SizedBox(height: 12),
                  Card(
                    color: const Color(0xFF2A2A2A),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                          child: Text(
                            'Тип плеера (для обоих режимов)',
                            style: TextStyle(
                              color: Colors.white54,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        RadioListTile<VideoPlayerType>(
                          title: const Text(
                            'WebRTC (WHEP)',
                            style: TextStyle(color: Colors.white),
                          ),
                          subtitle: const Text(
                            'Низкая задержка, требует медиасервер',
                            style: TextStyle(
                              color: Colors.white54,
                              fontSize: 12,
                            ),
                          ),
                          value: VideoPlayerType.webrtc,
                          groupValue: _playerType,
                          onChanged: _changePlayerType,
                          activeColor: Colors.orange,
                        ),
                        const Divider(color: Colors.white12, height: 1),
                        RadioListTile<VideoPlayerType>(
                          title: const Text(
                            'MP4 HTTP',
                            style: TextStyle(color: Colors.white),
                          ),
                          subtitle: const Text(
                            'Стандартный HTTP поток, больше задержка',
                            style: TextStyle(
                              color: Colors.white54,
                              fontSize: 12,
                            ),
                          ),
                          value: VideoPlayerType.http,
                          groupValue: _playerType,
                          onChanged: _changePlayerType,
                          activeColor: Colors.orange,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text(
                      'Движок HTTP-плеера (мобилка)',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  Card(
                    color: const Color(0xFF2A2A2A),
                    child: Column(
                      children: [
                        const Padding(
                          padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                          child: Text(
                            'Используется для live и архива при режиме MP4 HTTP',
                            style: TextStyle(color: Colors.white54, fontSize: 12),
                          ),
                        ),
                        RadioListTile<HttpPlayerEngine>(
                          title: const Text(
                            'Media Kit (mpv)',
                            style: TextStyle(color: Colors.white),
                          ),
                          subtitle: const Text(
                            'По умолчанию, поддержка растущих потоков',
                            style: TextStyle(color: Colors.white54, fontSize: 12),
                          ),
                          value: HttpPlayerEngine.mediaKit,
                          groupValue: _httpEngine,
                          onChanged: _changeHttpEngine,
                          activeColor: Colors.orange,
                        ),
                        const Divider(color: Colors.white12, height: 1),
                        RadioListTile<HttpPlayerEngine>(
                          title: const Text(
                            'Flutter video_player',
                            style: TextStyle(color: Colors.white),
                          ),
                          subtitle: const Text(
                            'Нативный плеер платформы (альтернатива)',
                            style: TextStyle(color: Colors.white54, fontSize: 12),
                          ),
                          value: HttpPlayerEngine.videoPlayer,
                          groupValue: _httpEngine,
                          onChanged: _changeHttpEngine,
                          activeColor: Colors.orange,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text(
                      'Публичная карта',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  Card(
                    color: const Color(0xFF2A2A2A),
                    child: ListTile(
                      leading: const Icon(Icons.map, color: Colors.white70),
                      title: const Text(
                        'Открыть по ID',
                        style: TextStyle(color: Colors.white),
                      ),
                      subtitle: const Text(
                        'Тест публичной карты /public-map/:id',
                        style: TextStyle(color: Colors.white54, fontSize: 12),
                      ),
                      trailing: const Icon(Icons.chevron_right, color: Colors.white38),
                      onTap: () => _openPublicMapById(context),
                    ),
                  ),
                ],

                const SizedBox(height: 24),
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Отладка',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                Card(
                  color: const Color(0xFF2A2A2A),
                  child: ListTile(
                    leading: const Icon(
                      Icons.bug_report_outlined,
                      color: Colors.lightBlueAccent,
                    ),
                    title: const Text(
                      'Логи приложения',
                      style: TextStyle(color: Colors.white),
                    ),
                    subtitle: const Text(
                      'История событий, ошибок и настройки отображения логов',
                      style: TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                    trailing: const Icon(
                      Icons.chevron_right,
                      color: Colors.white54,
                    ),
                    onTap: _openLogs,
                  ),
                ),
              ],
            ),
    );
  }
}
