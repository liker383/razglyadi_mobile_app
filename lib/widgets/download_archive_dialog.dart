import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../errors/app_error.dart';
import '../errors/app_error_ui.dart';
import '../services/api_service.dart';
import 'package:dio/dio.dart';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:open_filex/open_filex.dart';
import 'package:share_plus/share_plus.dart';
import '../services/notifications/notification_service.dart';
import 'period_selector_widget.dart';

// Условный импорт веб-хелпера
import 'download_web_helper_stub.dart'
    if (dart.library.html) 'download_web_helper.dart';

/// Тип действия диалога
enum DialogActionType { download, analytics }

/// Универсальный диалог для скачивания архива и запроса аналитики
class ActionPeriodDialog extends StatefulWidget {
  final ApiService apiService;
  final int cameraId;
  final String cameraName;
  final DateTime currentCursorPosition;
  final DialogActionType actionType;

  const ActionPeriodDialog({
    super.key,
    required this.apiService,
    required this.cameraId,
    required this.cameraName,
    required this.currentCursorPosition,
    required this.actionType,
  });

  @override
  State<ActionPeriodDialog> createState() => _ActionPeriodDialogState();
}

class _ActionPeriodDialogState extends State<ActionPeriodDialog> {
  late DateTime _cursorPosition;
  int _selectedMinutes = 30;
  bool _isProcessing = false;
  double _downloadProgress = 0.0;
  String? _errorMessage;
  String? _downloadedFilePath;
  bool _isAnalyticsSuccess = false;

  bool get _isDownload => widget.actionType == DialogActionType.download;

  @override
  void initState() {
    super.initState();
    _cursorPosition = widget.currentCursorPosition;
  }

  /// Вычисляемые start/end из курсора + длительности
  DateTime get _startDate => _cursorPosition;

  DateTime get _endDate =>
      _cursorPosition.add(Duration(minutes: _selectedMinutes));

  bool get _isPeriodValid {
    if (_isDownload) {
      return _selectedMinutes <= 60;
    }
    return _selectedMinutes <= 1440;
  }

  String? get _validationErrorMessage {
    if (_isDownload && _selectedMinutes > 60) {
      return 'Максимальная длительность скачивания - 1 час';
    }
    if (!_isDownload && _selectedMinutes > 1440) {
      return 'Максимальная длительность аналитики - 24 часа';
    }
    return null;
  }

  bool get _isCompleted =>
      _isDownload ? _downloadedFilePath != null : _isAnalyticsSuccess;

  /// Интервалы для скачивания (до 1 часа)
  static const _downloadIntervals = [
    QuickInterval('5 мин', 5),
    QuickInterval('10 мин', 10),
    QuickInterval('15 мин', 15),
    QuickInterval('30 мин', 30),
    QuickInterval('45 мин', 45),
    QuickInterval('1 час', 60),
  ];

  /// Интервалы для аналитики (до 24 часов)
  static const _analyticsIntervals = [
    QuickInterval('15 мин', 15),
    QuickInterval('30 мин', 30),
    QuickInterval('1 час', 60),
    QuickInterval('2 часа', 120),
    QuickInterval('6 часов', 360),
    QuickInterval('12 часов', 720),
    QuickInterval('24 часа', 1440),
  ];

  // --- Общая кнопка действия ---

  Future<void> _execute() async {
    if (!_isPeriodValid) {
      setState(() {
        _errorMessage = _validationErrorMessage ?? 'Неверный период';
      });
      return;
    }

    if (_isDownload) {
      await _download();
    } else {
      await _submitAnalytics();
    }
  }

  // --- Логика скачивания ---

  Future<void> _download() async {
    setState(() {
      _isProcessing = true;
      _downloadProgress = 0.0;
      _errorMessage = null;
    });

    try {
      final startDate = _startDate;
      final endDate = _endDate;
      final startStr = DateFormat('yyyyMMdd_HHmmss').format(startDate);
      final endStr = DateFormat('yyyyMMdd_HHmmss').format(endDate);
      final fileName =
          '${widget.cameraId}_${widget.cameraName}_${startStr}_$endStr.mp4';

      String actualFileName;
      if (kIsWeb) {
        actualFileName = await _downloadWeb(fileName, startDate, endDate);
      } else {
        actualFileName = await _downloadMobile(fileName, startDate, endDate);
      }

      if (mounted) {
        setState(() {
          _isProcessing = false;
          _downloadedFilePath = actualFileName;
        });
      }

      if (!kIsWeb) {
        final fileNameForNotification = actualFileName.split('/').last;
        NotificationService.instance.showDownloadCompletedNotification(
          fileName: fileNameForNotification,
          deepLink: '/downloads',
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _errorMessage = 'Ошибка: $e';
        });
      }
    }
  }

  Future<String> _downloadWeb(
      String fileName, DateTime start, DateTime end) async {
    if (!kIsWeb) {
      throw UnsupportedError('This method is only for web platform');
    }

    final url = widget.apiService.getArchiveDownloadUrl(
      widget.cameraId,
      start.millisecondsSinceEpoch ~/ 1000,
      end.millisecondsSinceEpoch ~/ 1000,
    );

    final dio = Dio(
      BaseOptions(extra: {'withCredentials': true}),
    );

    try {
      final response = await dio.get<List<int>>(
        url,
        options: Options(responseType: ResponseType.bytes),
        onReceiveProgress: (received, total) {
          if (total > 0 && mounted) {
            setState(() {
              _downloadProgress = received / total;
            });
          }
        },
      );

      if (response.data != null) {
        downloadFileWeb(response.data!, fileName);
      }

      return fileName;
    } catch (e) {
      rethrow;
    }
  }

  Future<String> _downloadMobile(
      String fileName, DateTime start, DateTime end) async {
    final Directory directory;
    if (Platform.isAndroid) {
      directory = Directory('/storage/emulated/0/Download');
    } else {
      directory = await getApplicationDocumentsDirectory();
    }

    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }

    final filePath = await widget.apiService.downloadArchiveVideo(
      cameraId: widget.cameraId,
      start: start.millisecondsSinceEpoch ~/ 1000,
      end: end.millisecondsSinceEpoch ~/ 1000,
      saveDirectory: directory.path,
      fileName: fileName,
      onReceiveProgress: (received, total) {
        if (total > 0 && mounted) {
          setState(() {
            _downloadProgress = received / total;
          });
        }
      },
    );

    return filePath;
  }

  Future<void> _openFile(String path) async {
    if (kIsWeb) {
      Navigator.of(context).pop();
      return;
    }

    try {
      if (Platform.isIOS || Platform.isMacOS) {
        await Share.shareXFiles([XFile(path)], text: 'Архив видео');
      } else {
        final result = await OpenFilex.open(path);
        if (result.type != ResultType.done && mounted) {
          await handleAppError(
            context,
            AppErrorException(
              AppError(
                type: AppErrorType.unknown,
                userMessage: 'Не удалось открыть файл архива.',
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
          fallbackMessage: 'Не удалось открыть файл архива.',
          logMessage: 'Open archive file error',
          redirectToLogin: false,
        );
      }
    }
  }

  String _getDownloadLocationText() {
    if (kIsWeb) {
      return 'Папка "Загрузки" браузера';
    } else if (Platform.isAndroid) {
      return 'Папка "Загрузки"';
    } else if (Platform.isIOS) {
      return 'Папка "Файлы" приложения';
    } else {
      return 'Папка "Документы" приложения';
    }
  }

  String _getActionButtonText() {
    if (kIsWeb) {
      return 'Готово';
    } else if (Platform.isIOS || Platform.isMacOS) {
      return 'Поделиться';
    } else {
      return 'Открыть';
    }
  }

  IconData _getActionButtonIcon() {
    if (kIsWeb) {
      return Icons.check;
    } else if (Platform.isIOS || Platform.isMacOS) {
      return Icons.ios_share;
    } else {
      return Icons.open_in_new;
    }
  }

  // --- Логика аналитики ---

  Future<void> _submitAnalytics() async {
    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });

    try {
      final success = await widget.apiService.createAnalyticsRequest(
        cameraId: widget.cameraId,
        start: _startDate,
        end: _endDate,
      );

      if (mounted) {
        if (success) {
          setState(() {
            _isProcessing = false;
            _isAnalyticsSuccess = true;
          });
        } else {
          setState(() {
            _isProcessing = false;
            _errorMessage = 'Не удалось создать запрос';
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _errorMessage = 'Ошибка: $e';
        });
      }
    }
  }

  // --- UI ---

  String get _title => _isDownload ? 'Скачать архив' : 'Запрос аналитики';

  String get _executeButtonText => _isDownload ? 'Скачать' : 'Запросить';

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF222222),
      title: Text(
        _title,
        style: const TextStyle(color: Colors.white),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.cameraName,
              style: const TextStyle(color: Colors.white70, fontSize: 14),
            ),
            const SizedBox(height: 16),

            // Выбор периода
            PeriodSelectorWidget(
              cursorPosition: _cursorPosition,
              selectedMinutes: _selectedMinutes,
              onDurationChanged: (minutes) {
                setState(() {
                  _selectedMinutes = minutes;
                  _errorMessage = null;
                });
              },
              onCursorChanged: (newCursor) {
                setState(() {
                  _cursorPosition = newCursor;
                  _errorMessage = null;
                });
              },
              readOnly: _isProcessing || _isCompleted,
              intervals: _isDownload ? _downloadIntervals : _analyticsIntervals,
              allowCustomDuration: true,
              maxCustomMinutes: _isDownload ? 60 : 1440,
            ),

            // Прогресс загрузки (только для download)
            if (_isProcessing && _isDownload) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(
                value: _downloadProgress,
                backgroundColor: Colors.white24,
                valueColor: const AlwaysStoppedAnimation<Color>(Colors.blue),
              ),
              const SizedBox(height: 8),
              Text(
                'Загрузка: ${(_downloadProgress * 100).toStringAsFixed(0)}%',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
                textAlign: TextAlign.center,
              ),
            ],

            // Успешное скачивание
            if (_downloadedFilePath != null) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.green.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: Colors.green.withValues(alpha: 0.5),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.check_circle, color: Colors.green, size: 20),
                        SizedBox(width: 8),
                        Text(
                          'Архив успешно скачан',
                          style: TextStyle(
                            color: Colors.green,
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Расположение: ${_getDownloadLocationText()}',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _downloadedFilePath!.split('/').last,
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 11,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],

            // Успешный запрос аналитики
            if (_isAnalyticsSuccess) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.green.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: Colors.green.withValues(alpha: 0.5),
                  ),
                ),
                child: const Column(
                  children: [
                    Row(
                      children: [
                        Icon(Icons.check_circle, color: Colors.green, size: 20),
                        SizedBox(width: 8),
                        Text(
                          'Запрос поставлен в очередь',
                          style: TextStyle(
                            color: Colors.green,
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: 8),
                    Text(
                      'Статус можно отслеживать в разделе "Аналитика"',
                      style: TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],

            // Ошибка
            if (_errorMessage != null || _validationErrorMessage != null) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.red.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.red.withValues(alpha: 0.5)),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.error_outline,
                      color: Colors.red,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _errorMessage ?? _validationErrorMessage ?? 'Ошибка',
                        style: const TextStyle(color: Colors.red, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
      actions: _buildActions(),
    );
  }

  List<Widget> _buildActions() {
    if (_isCompleted) {
      if (_isDownload) {
        return [
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              context.push('/downloads');
            },
            child: const Text('К загрузкам'),
          ),
          TextButton.icon(
            onPressed: () {
              Navigator.of(context)
                  .pop(_startDate.millisecondsSinceEpoch ~/ 1000);
            },
            icon: const Icon(Icons.play_arrow, size: 18),
            label: const Text('Воспроизвести'),
          ),
          ElevatedButton.icon(
            onPressed: () => _openFile(_downloadedFilePath!),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1976d2),
            ),
            icon: Icon(_getActionButtonIcon(), size: 18, color: Colors.white),
            label: Text(
              _getActionButtonText(),
              style: const TextStyle(color: Colors.white),
            ),
          ),
        ];
      } else {
        return [
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1976d2),
            ),
            child: const Text('Готово', style: TextStyle(color: Colors.white)),
          ),
        ];
      }
    }

    return [
      TextButton(
        onPressed: _isProcessing ? null : () => Navigator.of(context).pop(),
        child: const Text('Отмена'),
      ),
      ElevatedButton(
        onPressed: (_isProcessing || !_isPeriodValid) ? null : _execute,
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF1976d2),
        ),
        child: _isProcessing
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              )
            : Text(_executeButtonText,
                style: const TextStyle(color: Colors.white)),
      ),
    ];
  }
}
