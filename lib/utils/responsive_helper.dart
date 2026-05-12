import 'package:flutter/material.dart';

/// Типы устройств для адаптивной верстки
enum DeviceType { mobile, desktop }

/// Направление layout для адаптивной компоновки
enum LayoutDirection { vertical, horizontal }

/// Helper класс для адаптивной верстки
class ResponsiveHelper {
  // Breakpoints
  static const double mobileMaxWidth = 900;

  /// Определяет тип устройства по ширине экрана
  static DeviceType getDeviceType(BuildContext context) {
    final width = MediaQuery.of(context).size.width;

    if (width < mobileMaxWidth) {
      return DeviceType.mobile;
    } else {
      return DeviceType.desktop;
    }
  }

  /// Проверки типа устройства
  static bool isMobile(BuildContext context) =>
      getDeviceType(context) == DeviceType.mobile;

  static bool isDesktop(BuildContext context) =>
      getDeviceType(context) == DeviceType.desktop;

  /// Возвращает значение в зависимости от типа устройства
  static T responsiveValue<T>(
    BuildContext context, {
    required T mobile,
    required T desktop,
  }) {
    final deviceType = getDeviceType(context);

    switch (deviceType) {
      case DeviceType.mobile:
        return mobile;
      case DeviceType.desktop:
        return desktop;
    }
  }

  /// Адаптивные размеры
  static double getWidth(BuildContext context) =>
      MediaQuery.of(context).size.width;

  static double getHeight(BuildContext context) =>
      MediaQuery.of(context).size.height;

  /// Адаптивные отступы
  static EdgeInsets getScreenPadding(BuildContext context) {
    return responsiveValue(
      context,
      mobile: const EdgeInsets.all(8),
      desktop: const EdgeInsets.all(16),
    );
  }

  /// Адаптивные размеры шрифтов
  static double getBodyFontSize(BuildContext context) {
    return responsiveValue(context, mobile: 14.0, desktop: 16.0);
  }

  static double getTitleFontSize(BuildContext context) {
    return responsiveValue(context, mobile: 18.0, desktop: 22.0);
  }

  /// Адаптивные размеры иконок
  static double getIconSize(BuildContext context) {
    return responsiveValue(context, mobile: 20.0, desktop: 24.0);
  }

  /// Адаптивные размеры кнопок
  static double getButtonHeight(BuildContext context) {
    return responsiveValue(context, mobile: 40.0, desktop: 48.0);
  }

  /// Пропорции видео к таймлайну

  static int getVideoFlex(BuildContext context) {
    return responsiveValue(context, mobile: 8, desktop: 7);
  }

  static int getTimelineFlex(BuildContext context) {
    return responsiveValue(context, mobile: 5, desktop: 2);
  }

  /// Определяет ориентацию устройства
  static Orientation getOrientation(BuildContext context) {
    return MediaQuery.of(context).orientation;
  }

  /// Проверка на портретную ориентацию
  static bool isPortrait(BuildContext context) =>
      getOrientation(context) == Orientation.portrait;

  /// Проверка на ландшафтную ориентацию
  static bool isLandscape(BuildContext context) =>
      getOrientation(context) == Orientation.landscape;

  /// Проверка на мобильный портрет
  static bool isMobilePortrait(BuildContext context) =>
      isMobile(context) && isPortrait(context);

  /// Проверка на мобильный ландшафт
  static bool isMobileLandscape(BuildContext context) =>
      isMobile(context) && isLandscape(context);

  /// Определяет направление layout для экрана камеры
  /// Desktop: всегда горизонтальный (Row)
  /// Mobile Portrait: вертикальный (Column)
  /// Mobile Landscape: горизонтальный (Row)
  static LayoutDirection getCameraLayoutDirection(BuildContext context) {
    if (isDesktop(context)) {
      return LayoutDirection.horizontal;
    } else if (isMobilePortrait(context)) {
      return LayoutDirection.vertical;
    } else {
      // Mobile Landscape
      return LayoutDirection.horizontal;
    }
  }

  /// Проверка на горизонтальный layout
  static bool isHorizontalLayout(BuildContext context) =>
      getCameraLayoutDirection(context) == LayoutDirection.horizontal;

  /// Проверка на вертикальный layout
  static bool isVerticalLayout(BuildContext context) =>
      getCameraLayoutDirection(context) == LayoutDirection.vertical;
}
