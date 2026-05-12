import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../logging/app_talker.dart';
import '../services/app_state.dart';
import 'app_error.dart';

Future<void> handleAppError(
  BuildContext context,
  Object error, {
  String? fallbackMessage,
  String? logMessage,
  bool redirectToLogin = true,
}) async {
  final appError = AppErrorMapper.map(error, fallbackMessage: fallbackMessage);

  if (appError.shouldLog) {
    appHandle(
      error,
      message: logMessage ?? appError.technicalMessage ?? appError.userMessage,
    );
  }

  if (appError.requiresLogin && redirectToLogin) {
    await context.read<AppState>().logout();
    if (context.mounted) {
      context.go('/login');
    }
    return;
  }

  if (!context.mounted) return;

  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(appError.userMessage),
      backgroundColor: _snackBarColor(appError.type),
    ),
  );
}

Color _snackBarColor(AppErrorType type) {
  switch (type) {
    case AppErrorType.server:
    case AppErrorType.auth:
    case AppErrorType.forbidden:
    case AppErrorType.network:
    case AppErrorType.timeout:
    case AppErrorType.unknown:
      return Colors.red;
    case AppErrorType.validation:
      return Colors.orange;
    case AppErrorType.notFound:
    case AppErrorType.unsupported:
      return Colors.blueGrey;
  }
}
