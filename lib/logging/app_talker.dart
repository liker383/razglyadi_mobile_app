import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:talker_flutter/talker_flutter.dart';

bool _debugLogsEnabled = kDebugMode;

void configureAppLogging({required bool enableDebugLogs}) {
  _debugLogsEnabled = enableDebugLogs;
}

bool get areDebugLogsEnabled => _debugLogsEnabled;

final Talker talker = TalkerFlutter.init(
  settings: TalkerSettings(
    useConsoleLogs: true,
    useHistory: true,
    maxHistoryItems: 1000,
  ),
);

void appLog(
  dynamic message, {
  LogLevel level = LogLevel.debug,
  Object? exception,
  StackTrace? stackTrace,
}) {
  if (level == LogLevel.debug && !_debugLogsEnabled) {
    return;
  }
  talker.log(
    message,
    logLevel: level,
    exception: exception,
    stackTrace: stackTrace,
  );
}

void appLogError(dynamic message, {Object? exception, StackTrace? stackTrace}) {
  talker.error(message, exception, stackTrace);
}

void appHandle(Object error, {StackTrace? stackTrace, String? message}) {
  talker.handle(error, stackTrace, message);
}
