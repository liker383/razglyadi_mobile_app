import 'package:flutter/material.dart';

/// Закладка на таймлайне
class TimelineBookmark {
  final String id;
  final DateTime timestamp;
  final String label;
  final String? description;
  final Color color;
  final IconData icon;

  const TimelineBookmark({
    required this.id,
    required this.timestamp,
    required this.label,
    this.description,
    this.color = Colors.orange,
    this.icon = Icons.bookmark,
  });

  TimelineBookmark copyWith({
    String? id,
    DateTime? timestamp,
    String? label,
    String? description,
    Color? color,
    IconData? icon,
  }) {
    return TimelineBookmark(
      id: id ?? this.id,
      timestamp: timestamp ?? this.timestamp,
      label: label ?? this.label,
      description: description ?? this.description,
      color: color ?? this.color,
      icon: icon ?? this.icon,
    );
  }

  /// Предустановленные типы закладок
  factory TimelineBookmark.important({
    required String id,
    required DateTime timestamp,
    required String label,
    String? description,
  }) {
    return TimelineBookmark(
      id: id,
      timestamp: timestamp,
      label: label,
      description: description,
      color: Colors.red,
      icon: Icons.priority_high,
    );
  }

  factory TimelineBookmark.note({
    required String id,
    required DateTime timestamp,
    required String label,
    String? description,
  }) {
    return TimelineBookmark(
      id: id,
      timestamp: timestamp,
      label: label,
      description: description,
      color: Colors.blue,
      icon: Icons.note,
    );
  }

  factory TimelineBookmark.event({
    required String id,
    required DateTime timestamp,
    required String label,
    String? description,
  }) {
    return TimelineBookmark(
      id: id,
      timestamp: timestamp,
      label: label,
      description: description,
      color: Colors.green,
      icon: Icons.event,
    );
  }

  /// Сериализация в JSON
  Map<String, dynamic> toJson() {
    // Сохраняем название иконки вместо codePoint для tree shaking
    String iconName = 'bookmark';
    if (icon == Icons.priority_high) iconName = 'priority_high';
    if (icon == Icons.note) iconName = 'note';
    if (icon == Icons.event) iconName = 'event';

    return {
      'id': id,
      'timestamp': timestamp.millisecondsSinceEpoch,
      'label': label,
      'description': description,
      'color': color.value,
      'iconName': iconName,
    };
  }

  /// Десериализация из JSON
  factory TimelineBookmark.fromJson(Map<String, dynamic> json) {
    // Восстанавливаем иконку по названию
    IconData icon = Icons.bookmark;
    final iconName = json['iconName'] as String? ?? 'bookmark';

    switch (iconName) {
      case 'priority_high':
        icon = Icons.priority_high;
        break;
      case 'note':
        icon = Icons.note;
        break;
      case 'event':
        icon = Icons.event;
        break;
      default:
        icon = Icons.bookmark;
    }

    return TimelineBookmark(
      id: json['id'] as String,
      timestamp: DateTime.fromMillisecondsSinceEpoch(json['timestamp'] as int),
      label: json['label'] as String,
      description: json['description'] as String?,
      color: Color(json['color'] as int),
      icon: icon,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TimelineBookmark &&
          runtimeType == other.runtimeType &&
          id == other.id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'TimelineBookmark($label at $timestamp)';
}
