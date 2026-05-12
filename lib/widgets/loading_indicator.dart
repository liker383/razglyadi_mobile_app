import 'package:flutter/material.dart';
import 'splash_loader.dart';

/// Единый компонент загрузки для всего приложения
class LoadingIndicator extends StatelessWidget {
  final String? message;
  final double? size;
  final Color? color;
  final bool _isSplash;

  const LoadingIndicator({
    super.key,
    this.message,
    this.size,
    this.color,
  }) : _isSplash = false;

  /// Полноэкранный лоадер с сообщением
  const LoadingIndicator.fullScreen({
    super.key,
    this.message,
  })  : size = null,
        color = Colors.white,
        _isSplash = false;

  /// Полноэкранный лоадер с логотипом (без текста)
  const LoadingIndicator.splash({
    super.key,
  })  : message = null,
        size = null,
        color = Colors.white,
        _isSplash = true;

  /// Маленький лоадер (для кнопок)
  const LoadingIndicator.small({
    super.key,
  })  : message = null,
        size = 20,
        color = Colors.white,
        _isSplash = false;

  /// Инлайн лоадер без центрирования
  const LoadingIndicator.inline({
    super.key,
    this.size,
    this.color = Colors.white,
  }) : message = null,
       _isSplash = false;

  @override
  Widget build(BuildContext context) {
    // Если это splash - показываем красивый лоадер с логотипом
    if (_isSplash) {
      return const SplashLoader();
    }

    final indicator = SizedBox(
      width: size,
      height: size,
      child: CircularProgressIndicator(
        color: color ?? Colors.white,
        strokeWidth: size != null && size! < 30 ? 2 : 4,
      ),
    );

    // Если есть сообщение, показываем колонку с текстом
    if (message != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            indicator,
            const SizedBox(height: 16),
            Text(
              message!,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 16,
              ),
            ),
          ],
        ),
      );
    }

    // Без сообщения - просто индикатор
    return size != null ? indicator : Center(child: indicator);
  }
}
