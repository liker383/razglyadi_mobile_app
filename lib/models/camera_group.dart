import 'package:flutter/material.dart';

class CameraGroup {
  final String id;
  final String name;
  final Color color;
  final List<int> cameraIds;

  CameraGroup({
    required this.id,
    required this.name,
    required this.color,
    required this.cameraIds,
  });

  /// Парсинг из серверного JSON формата
  factory CameraGroup.fromServerJson(Map<String, dynamic> json) {
    // Цвет приходит как hex строка "#FF6B6B"
    final colorHex = json['color'] as String? ?? '#808080';
    final colorValue = int.parse(colorHex.replaceFirst('#', 'FF'), radix: 16);

    // ID может быть как 'id' так и 'new_group_id' (при создании)
    final id = json['id'] ?? json['new_group_id'];

    // Парсим список камер из поля 'cameras'
    final camerasList = json['cameras'] as List?;
    final cameraIds = camerasList
            ?.map((c) => c['id'] as int)
            .toList() ??
        [];

    return CameraGroup(
      id: (id as int).toString(),
      name: json['name'] as String? ?? 'Без названия',
      color: Color(colorValue),
      cameraIds: cameraIds,
    );
  }

  /// Парсинг из локального JSON формата (для обратной совместимости)
  factory CameraGroup.fromJson(Map<String, dynamic> json) {
    // Поддержка обоих форматов
    if (json['color'] is String) {
      return CameraGroup.fromServerJson(json);
    }
    return CameraGroup(
      id: json['id'] as String,
      name: json['name'] as String,
      color: Color(json['color'] as int),
      cameraIds: List<int>.from(json['cameraIds'] as List? ?? []),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'color': color.toARGB32(),
      'cameraIds': cameraIds,
    };
  }

  /// Конвертация цвета в hex строку для сервера
  String get colorHex {
    // В новом Flutter API color.r/g/b возвращают double от 0.0 до 1.0
    // Нужно умножить на 255 чтобы получить значения 0-255
    final r = (color.r * 255).round().toRadixString(16).padLeft(2, '0');
    final g = (color.g * 255).round().toRadixString(16).padLeft(2, '0');
    final b = (color.b * 255).round().toRadixString(16).padLeft(2, '0');
    return '#$r$g$b'.toUpperCase();
  }

  CameraGroup copyWith({
    String? id,
    String? name,
    Color? color,
    List<int>? cameraIds,
  }) {
    return CameraGroup(
      id: id ?? this.id,
      name: name ?? this.name,
      color: color ?? this.color,
      cameraIds: cameraIds ?? this.cameraIds,
    );
  }

  // Предустановленные цвета для групп
  static const List<Color> predefinedColors = [
    Colors.red,
    Colors.blue,
    Colors.green,
    Colors.orange,
    Colors.purple,
    Colors.teal,
    Colors.pink,
    Colors.indigo,
    Colors.amber,
    Colors.cyan,
    Colors.lime,
    Colors.brown,
  ];

  // Создание новой группы с уникальным ID
  static CameraGroup createNew({
    required String name,
    required Color color,
    List<int> cameraIds = const [],
  }) {
    return CameraGroup(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      name: name,
      color: color,
      cameraIds: cameraIds,
    );
  }
}