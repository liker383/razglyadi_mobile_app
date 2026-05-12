import '../models/timeline_segment.dart';

/// Уровень детализации (Level of Detail)
enum LODLevel {
  veryLow, // Максимально упрощённый рендеринг
  low, // Упрощённый
  medium, // Средний
  high, // Полная детализация
  veryHigh, // Максимальная детализация
}

/// Конфигурация LOD
class LODConfig {
  // Пороговые значения pixelsPerSecond для уровней
  final double veryLowThreshold;
  final double lowThreshold;
  final double mediumThreshold;
  final double highThreshold;

  // Минимальная ширина сегмента в пикселях для отрисовки
  final double minSegmentWidth;

  // Порог для объединения близких сегментов (секунды)
  final double clusterGapThreshold;

  const LODConfig({
    this.veryLowThreshold =
        0.01, // < 0.01 px/sec (экстремально далеко - несколько дней на экране)
    this.lowThreshold = 0.015, // < 0.015 px/sec (далеко - больше суток) x1.5
    this.mediumThreshold = 0.022, // < 0.022 px/sec (средне - сутки) x1.47
    this.highThreshold = 0.03, // < 0.03 px/sec (близко - полдня) x1.36
    // veryHigh >= 0.03 px/sec (очень близко - около 3-4 часов и меньше на экране)
    this.minSegmentWidth = 2.0, // Минимум 2px
    this.clusterGapThreshold = 120.0, // 2 минуты
  });
}

/// Калькулятор Level of Detail
class LODCalculator {
  final LODConfig config;

  const LODCalculator({this.config = const LODConfig()});

  /// Определить текущий уровень детализации
  LODLevel calculateLOD(double pixelsPerSecond) {
    if (pixelsPerSecond < config.veryLowThreshold) {
      return LODLevel.veryLow;
    } else if (pixelsPerSecond < config.lowThreshold) {
      return LODLevel.low;
    } else if (pixelsPerSecond < config.mediumThreshold) {
      return LODLevel.medium;
    } else if (pixelsPerSecond < config.highThreshold) {
      return LODLevel.high;
    } else {
      return LODLevel.veryHigh;
    }
  }

  /// Нужно ли рисовать сегмент при текущем LOD
  bool shouldRenderSegment({
    required TimelineSegment segment,
    required double pixelsPerSecond,
    required LODLevel lodLevel,
  }) {
    final widthInPixels = segment.getPixelWidth(pixelsPerSecond);

    // Очень мелкие сегменты не рисуем
    if (widthInPixels < config.minSegmentWidth) {
      return false;
    }

    // На очень низком LOD показываем только кластеры
    if (lodLevel == LODLevel.veryLow) {
      return segment.isClustered || widthInPixels > 10;
    }

    return true;
  }

  /// Нужно ли показывать градиент
  bool shouldUseGradient(LODLevel lodLevel) {
    return lodLevel.index >= LODLevel.medium.index;
  }

  /// Нужно ли показывать тени
  bool shouldUseShadows(LODLevel lodLevel) {
    return lodLevel.index >= LODLevel.high.index;
  }

  /// Нужно ли показывать границы
  bool shouldUseBorders(LODLevel lodLevel) {
    return lodLevel.index >= LODLevel.medium.index;
  }

  /// Нужно ли показывать текст
  bool shouldShowText({
    required LODLevel lodLevel,
    required double segmentWidthPx,
  }) {
    if (lodLevel.index < LODLevel.medium.index) return false;
    return segmentWidthPx > 50; // Минимум 50px для текста
  }

  /// Радиус скругления углов в зависимости от LOD
  double getBorderRadius(LODLevel lodLevel) {
    switch (lodLevel) {
      case LODLevel.veryLow:
        return 2.0;
      case LODLevel.low:
        return 3.0;
      case LODLevel.medium:
        return 4.0;
      case LODLevel.high:
      case LODLevel.veryHigh:
        return 6.0;
    }
  }

  /// Ширина границы
  double getBorderWidth(LODLevel lodLevel) {
    if (!shouldUseBorders(lodLevel)) return 0;

    switch (lodLevel) {
      case LODLevel.medium:
        return 0.5;
      case LODLevel.high:
      case LODLevel.veryHigh:
        return 1.0;
      default:
        return 0;
    }
  }

  /// Blur радиус для теней
  double getShadowBlur(LODLevel lodLevel) {
    if (!shouldUseShadows(lodLevel)) return 0;

    switch (lodLevel) {
      case LODLevel.high:
        return 3.0;
      case LODLevel.veryHigh:
        return 4.0;
      default:
        return 0;
    }
  }

  /// Нужно ли применять clustering для данного типа сегментов
  bool shouldCluster({
    required SegmentType segmentType,
    required LODLevel lodLevel,
  }) {
    if (segmentType == SegmentType.detection) {
      return false;
    }

    // На низких LOD кластеризуем всё
    if (lodLevel.index <= LODLevel.low.index) {
      return true;
    }

    // На средних LOD кластеризуем только мелкие события
    if (lodLevel == LODLevel.medium) {
      return segmentType == SegmentType.motion;
    }

    // На высоких LOD не кластеризуем
    return false;
  }

  /// Вычислить оптимальное количество видимых сегментов
  int getOptimalSegmentCount(LODLevel lodLevel) {
    switch (lodLevel) {
      case LODLevel.veryLow:
        return 20;
      case LODLevel.low:
        return 50;
      case LODLevel.medium:
        return 200;
      case LODLevel.high:
        return 500;
      case LODLevel.veryHigh:
        return 1000;
    }
  }
}
