import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:intl/intl.dart';
import 'package:open_filex/open_filex.dart';
import 'package:share_plus/share_plus.dart';
import '../errors/app_error.dart';
import '../errors/app_error_ui.dart';
import '../widgets/loading_indicator.dart';
import '../router/app_router.dart';

class DownloadedFile {
  final String name;
  final String path;
  final int size;
  final DateTime modified;

  DownloadedFile({
    required this.name,
    required this.path,
    required this.size,
    required this.modified,
  });

  // Парсим camera ID из имени файла вида "{cameraId}_{cameraName}_{start}_{end}.mp4"
  int? get cameraId {
    try {
      final regex = RegExp(r'^(\d+)_');
      final match = regex.firstMatch(name);
      if (match != null) {
        return int.parse(match.group(1)!);
      }
    } catch (e) {
      // Игнорируем ошибки парсинга
    }
    return null;
  }

  // Парсим дату начала из имени файла вида "{cameraId}_{cameraName}_{start}_{end}.mp4"
  DateTime? get fileDate {
    try {
      // Формат: {cameraId}_{cameraName}_{yyyyMMdd_HHmmss}_{yyyyMMdd_HHmmss}.mp4
      final parts = name.split('_');
      if (parts.length >= 4) {
        final dateStr = parts[parts.length - 4]; // yyyyMMdd
        final timeStr = parts[parts.length - 3]; // HHmmss

        final year = int.parse(dateStr.substring(0, 4));
        final month = int.parse(dateStr.substring(4, 6));
        final day = int.parse(dateStr.substring(6, 8));

        final hour = int.parse(timeStr.substring(0, 2));
        final minute = int.parse(timeStr.substring(2, 4));
        final second = int.parse(timeStr.substring(4, 6));

        return DateTime(year, month, day, hour, minute, second);
      }
    } catch (e) {
      // Игнорируем ошибки парсинга
    }
    return null;
  }

  // Unix timestamp начала записи
  int? get startTimestamp {
    final date = fileDate;
    return date != null ? date.millisecondsSinceEpoch ~/ 1000 : null;
  }

  String get formattedSize {
    if (size < 1024) {
      return '$size Б';
    } else if (size < 1024 * 1024) {
      return '${(size / 1024).toStringAsFixed(1)} КБ';
    } else if (size < 1024 * 1024 * 1024) {
      return '${(size / (1024 * 1024)).toStringAsFixed(1)} МБ';
    } else {
      return '${(size / (1024 * 1024 * 1024)).toStringAsFixed(1)} ГБ';
    }
  }
}

class DownloadsScreen extends StatefulWidget {
  const DownloadsScreen({super.key});

  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen> {
  List<DownloadedFile> _files = [];
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadFiles();
  }

  Future<void> _loadFiles() async {
    if (kIsWeb) {
      // На веб нет доступа к файловой системе
      setState(() {
        _error = 'Просмотр загрузок недоступен в веб-версии';
        _isLoading = false;
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final Directory directory;
      if (Platform.isAndroid) {
        directory = Directory('/storage/emulated/0/Download');
      } else {
        directory = await getApplicationDocumentsDirectory();
      }

      if (!await directory.exists()) {
        setState(() {
          _files = [];
          _isLoading = false;
        });
        return;
      }

      // Сканируем директорию
      final List<DownloadedFile> files = [];
      await for (final entity in directory.list()) {
        if (entity is File && entity.path.endsWith('.mp4')) {
          final fileName = entity.path.split('/').last;
          final stat = await entity.stat();
          files.add(DownloadedFile(
            name: fileName,
            path: entity.path,
            size: stat.size,
            modified: stat.modified,
          ));
        }
      }

      // Сортируем по дате изменения (новые сначала)
      files.sort((a, b) => b.modified.compareTo(a.modified));

      if (mounted) {
        setState(() {
          _files = files;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = AppErrorMapper.map(
            e,
            fallbackMessage: 'Не удалось загрузить список файлов.',
          ).userMessage;
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _openFile(DownloadedFile file) async {
    try {
      if (Platform.isIOS || Platform.isMacOS) {
        // На iOS/macOS используем Share Sheet
        await Share.shareXFiles([XFile(file.path)]);
      } else {
        // На Android открываем файл
        final result = await OpenFilex.open(file.path);
        if (result.type != ResultType.done && mounted) {
          await handleAppError(
            context,
            AppErrorException(
              AppError(
                type: AppErrorType.unknown,
                userMessage: 'Не удалось открыть файл.',
                technicalMessage: result.message,
                shouldLog: false,
              ),
            ),
            redirectToLogin: false,
          );
        }
      }
    } catch (e) {
      if (mounted) {
        await handleAppError(
          context,
          e,
          fallbackMessage: 'Не удалось открыть файл.',
          logMessage: 'Open downloaded file error',
          redirectToLogin: false,
        );
      }
    }
  }

  Future<void> _deleteFile(DownloadedFile file) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF222222),
        title: const Text(
          'Удалить файл?',
          style: TextStyle(color: Colors.white),
        ),
        content: Text(
          'Вы уверены, что хотите удалить файл "${file.name}"?',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      try {
        await File(file.path).delete();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Файл удалён'),
              backgroundColor: Colors.green,
            ),
          );
        }
        _loadFiles(); // Перезагружаем список
      } catch (e) {
        if (mounted) {
          await handleAppError(
            context,
            e,
            fallbackMessage: 'Не удалось удалить файл.',
            logMessage: 'Delete downloaded file error',
            redirectToLogin: false,
          );
        }
      }
    }
  }

  String _formatDateTime(DateTime dateTime) {
    return DateFormat('dd.MM.yyyy HH:mm:ss').format(dateTime);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF1a1a1a),
      appBar: AppBar(
        backgroundColor: const Color(0xFF111111),
        title: const Text(
          'Загрузки',
          style: TextStyle(color: Colors.white, fontSize: 18),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.of(context).pop(),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: Colors.white),
            onPressed: _loadFiles,
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const LoadingIndicator.fullScreen(message: 'Загрузка файлов...');
    }

    if (_error != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, color: Colors.red, size: 48),
            const SizedBox(height: 16),
            const Text(
              'Ошибка',
              style: TextStyle(color: Colors.white, fontSize: 18),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                _error!,
                style: const TextStyle(color: Colors.white70, fontSize: 14),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: _loadFiles,
              child: const Text('Повторить'),
            ),
          ],
        ),
      );
    }

    if (_files.isEmpty) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.download_done, color: Colors.white70, size: 64),
            SizedBox(height: 16),
            Text(
              'Нет загруженных файлов',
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
      child: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: _files.length,
        itemBuilder: (context, index) {
          final file = _files[index];
          final fileDate = file.fileDate;

          return Card(
            color: const Color(0xFF222222),
            margin: const EdgeInsets.only(bottom: 12),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  // Иконка видео
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: const Color(0xFF1a1a1a),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.video_library,
                      color: Colors.blue,
                      size: 32,
                    ),
                  ),
                  const SizedBox(width: 12),

                  // Информация о файле
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (fileDate != null) ...[
                          Text(
                            _formatDateTime(fileDate),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 4),
                        ],
                        Text(
                          file.name,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Icon(
                              Icons.storage,
                              size: 12,
                              color: Colors.white60,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              file.formattedSize,
                              style: const TextStyle(
                                color: Colors.white60,
                                fontSize: 11,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Icon(
                              Icons.access_time,
                              size: 12,
                              color: Colors.white60,
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                _formatDateTime(file.modified),
                                style: const TextStyle(
                                  color: Colors.white60,
                                  fontSize: 11,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  // Кнопки действий
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Кнопка воспроизвести
                      IconButton(
                        icon: const Icon(
                          Icons.play_circle_outline,
                          color: Colors.green,
                        ),
                        onPressed: () {
                          // Открываем локальный видеоплеер
                          context.push(
                            '/local-video',
                            extra: LocalVideoRouteArgs(
                              videoPath: file.path,
                              videoName: file.name,
                            ),
                          );
                        },
                        tooltip: 'Воспроизвести',
                      ),
                      IconButton(
                        icon: Icon(
                          Platform.isIOS || Platform.isMacOS
                              ? Icons.ios_share
                              : Icons.open_in_new,
                          color: Colors.blue,
                        ),
                        onPressed: () => _openFile(file),
                        tooltip: Platform.isIOS || Platform.isMacOS
                            ? 'Поделиться'
                            : 'Открыть',
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.delete_outline,
                          color: Colors.red,
                        ),
                        onPressed: () => _deleteFile(file),
                        tooltip: 'Удалить',
                      ),
                    ],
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
