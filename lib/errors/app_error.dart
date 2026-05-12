import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';

import '../services/api_service.dart';

enum AppErrorType {
  auth,
  forbidden,
  notFound,
  network,
  timeout,
  validation,
  server,
  unsupported,
  unknown,
}

class AppError {
  final AppErrorType type;
  final String userMessage;
  final String? technicalMessage;
  final int? statusCode;
  final bool shouldLog;

  const AppError({
    required this.type,
    required this.userMessage,
    this.technicalMessage,
    this.statusCode,
    this.shouldLog = true,
  });

  bool get requiresLogin => type == AppErrorType.auth;
}

class AppErrorMapper {
  static AppError map(Object error, {String? fallbackMessage}) {
    if (error is String) {
      final textError = _mapText(error, fallbackMessage: fallbackMessage);
      if (textError != null) return textError;
    }

    if (error is AppErrorException) {
      return error.error;
    }

    if (error is SessionExpiredException) {
      return const AppError(
        type: AppErrorType.auth,
        userMessage: 'Сессия истекла. Войдите снова.',
        technicalMessage: 'Session expired',
      );
    }

    if (error is StreamUrlException) {
      return AppError(
        type: switch (error.statusCode) {
          401 || 403 => AppErrorType.forbidden,
          404 => AppErrorType.notFound,
          _ => AppErrorType.unknown,
        },
        userMessage: error.message,
        technicalMessage:
            'StreamUrlException(${error.statusCode}): ${error.message}',
        statusCode: error.statusCode,
      );
    }

    if (error is PublicMapNotFoundException) {
      return const AppError(
        type: AppErrorType.notFound,
        userMessage: 'Публичная карта не найдена.',
        technicalMessage: 'Public map not found',
        shouldLog: false,
      );
    }

    if (error is DioException) {
      return _mapDio(error, fallbackMessage: fallbackMessage);
    }

    if (error is SocketException) {
      return const AppError(
        type: AppErrorType.network,
        userMessage:
            'Нет соединения с интернетом. Проверьте сеть и попробуйте снова.',
        technicalMessage: 'SocketException',
      );
    }

    if (error is TimeoutException) {
      return const AppError(
        type: AppErrorType.timeout,
        userMessage: 'Сервер долго не отвечает. Попробуйте ещё раз.',
        technicalMessage: 'TimeoutException',
      );
    }

    if (error is FileSystemException) {
      return AppError(
        type: AppErrorType.unknown,
        userMessage:
            fallbackMessage ?? 'Не удалось выполнить операцию с файлом.',
        technicalMessage: error.toString(),
      );
    }

    if (error is UnsupportedError) {
      return AppError(
        type: AppErrorType.unsupported,
        userMessage:
            fallbackMessage ?? 'Эта функция недоступна на текущей платформе.',
        technicalMessage: error.toString(),
        shouldLog: false,
      );
    }

    if (error is FormatException) {
      return AppError(
        type: AppErrorType.server,
        userMessage:
            fallbackMessage ?? 'Получены некорректные данные от сервера.',
        technicalMessage: error.toString(),
      );
    }

    final textError = _mapText(
      error.toString(),
      fallbackMessage: fallbackMessage,
    );
    if (textError != null) {
      return textError;
    }

    return AppError(
      type: AppErrorType.unknown,
      userMessage:
          fallbackMessage ?? 'Что-то пошло не так. Попробуйте ещё раз.',
      technicalMessage: error.toString(),
    );
  }

  static AppError _mapDio(DioException error, {String? fallbackMessage}) {
    final statusCode = error.response?.statusCode;

    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.sendTimeout ||
        error.type == DioExceptionType.receiveTimeout) {
      return AppError(
        type: AppErrorType.timeout,
        userMessage: 'Сервер долго не отвечает. Попробуйте ещё раз.',
        technicalMessage: error.message,
        statusCode: statusCode,
      );
    }

    if (error.type == DioExceptionType.connectionError) {
      return AppError(
        type: AppErrorType.network,
        userMessage:
            'Нет соединения с сервером. Проверьте интернет и попробуйте снова.',
        technicalMessage: error.message,
        statusCode: statusCode,
      );
    }

    if (error.type == DioExceptionType.badResponse) {
      if (statusCode == 401) {
        return AppError(
          type: AppErrorType.auth,
          userMessage: 'Сессия истекла. Войдите снова.',
          technicalMessage: error.message,
          statusCode: statusCode,
        );
      }
      if (statusCode == 403) {
        return AppError(
          type: AppErrorType.forbidden,
          userMessage: 'Недостаточно прав для выполнения этого действия.',
          technicalMessage: error.message,
          statusCode: statusCode,
        );
      }
      if (statusCode == 404) {
        return AppError(
          type: AppErrorType.notFound,
          userMessage: 'Запрошенные данные не найдены.',
          technicalMessage: error.message,
          statusCode: statusCode,
          shouldLog: false,
        );
      }
      if (statusCode != null && statusCode >= 500) {
        return AppError(
          type: AppErrorType.server,
          userMessage: 'Сервис временно недоступен. Попробуйте позже.',
          technicalMessage: error.message,
          statusCode: statusCode,
        );
      }
    }

    return AppError(
      type: AppErrorType.unknown,
      userMessage:
          fallbackMessage ?? 'Не удалось выполнить запрос. Попробуйте ещё раз.',
      technicalMessage: error.message,
      statusCode: statusCode,
    );
  }

  static AppError? _mapText(String rawText, {String? fallbackMessage}) {
    final text = rawText.trim();
    if (text.isEmpty) return null;

    final normalized = text.toLowerCase();

    if (normalized.contains('session expired')) {
      return const AppError(
        type: AppErrorType.auth,
        userMessage: 'Сессия истекла. Войдите снова.',
        technicalMessage: 'Session expired',
      );
    }

    if (normalized.contains('403') ||
        normalized.contains('forbidden') ||
        normalized.contains('нет доступа') ||
        normalized.contains('недостаточно прав')) {
      return AppError(
        type: AppErrorType.forbidden,
        userMessage: 'Нет прав для выполнения этого действия.',
        technicalMessage: text,
      );
    }

    if (normalized.contains('ice connection failed')) {
      return const AppError(
        type: AppErrorType.network,
        userMessage: 'Не удалось установить соединение с камерой.',
        technicalMessage: 'ICE connection failed',
      );
    }

    if (normalized.contains('track timeout') ||
        normalized.contains('playback timeout') ||
        normalized.contains('preview timeout')) {
      return const AppError(
        type: AppErrorType.timeout,
        userMessage: 'Камера не ответила вовремя. Попробуйте ещё раз.',
        technicalMessage: 'Stream timeout',
      );
    }

    if (normalized.contains('whep request failed') ||
        normalized.contains('path not configured') ||
        normalized.contains('connection error:')) {
      if (normalized.contains('401')) {
        return AppError(
          type: AppErrorType.auth,
          userMessage: 'Сессия истекла. Войдите снова.',
          technicalMessage: text,
        );
      }

      if (normalized.contains('403')) {
        return AppError(
          type: AppErrorType.forbidden,
          userMessage: 'Нет доступа к этому потоку камеры.',
          technicalMessage: text,
        );
      }

      if (normalized.contains('404') ||
          normalized.contains('not found') ||
          normalized.contains('path not configured')) {
        return AppError(
          type: AppErrorType.notFound,
          userMessage: 'Вторичный поток камеры сейчас недоступен.',
          technicalMessage: text,
          shouldLog: false,
        );
      }

      if (normalized.contains('500') ||
          normalized.contains('502') ||
          normalized.contains('503') ||
          normalized.contains('504')) {
        return AppError(
          type: AppErrorType.server,
          userMessage: 'Сервер потока временно недоступен.',
          technicalMessage: text,
        );
      }

      return AppError(
        type: AppErrorType.network,
        userMessage:
            fallbackMessage ?? 'Не удалось подключиться к потоку камеры.',
        technicalMessage: text,
      );
    }

    return null;
  }
}

class AppErrorException implements Exception {
  final AppError error;

  const AppErrorException(this.error);

  @override
  String toString() => error.technicalMessage ?? error.userMessage;
}
