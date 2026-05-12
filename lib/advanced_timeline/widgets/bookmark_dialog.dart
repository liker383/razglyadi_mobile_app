import 'package:flutter/material.dart';
import '../models/timeline_bookmark.dart';

/// Диалог создания/редактирования закладки
class BookmarkDialog extends StatefulWidget {
  final TimelineBookmark? existingBookmark;
  final DateTime? initialTimestamp;

  const BookmarkDialog({
    super.key,
    this.existingBookmark,
    this.initialTimestamp,
  });

  @override
  State<BookmarkDialog> createState() => _BookmarkDialogState();
}

class _BookmarkDialogState extends State<BookmarkDialog> {
  late TextEditingController _labelController;
  late TextEditingController _descriptionController;
  Color _selectedColor = Colors.orange;
  IconData _selectedIcon = Icons.bookmark;

  final List<({Color color, String label})> _colorOptions = [
    (color: Colors.orange, label: 'Оранжевый'),
    (color: Colors.red, label: 'Красный'),
    (color: Colors.blue, label: 'Синий'),
    (color: Colors.green, label: 'Зелёный'),
    (color: Colors.purple, label: 'Фиолетовый'),
    (color: Colors.pink, label: 'Розовый'),
  ];

  final List<({IconData icon, String label})> _iconOptions = [
    (icon: Icons.bookmark, label: 'Закладка'),
    (icon: Icons.priority_high, label: 'Важно'),
    (icon: Icons.note, label: 'Заметка'),
    (icon: Icons.event, label: 'Событие'),
    (icon: Icons.star, label: 'Избранное'),
    (icon: Icons.flag, label: 'Флаг'),
  ];

  @override
  void initState() {
    super.initState();

    if (widget.existingBookmark != null) {
      _labelController =
          TextEditingController(text: widget.existingBookmark!.label);
      _descriptionController =
          TextEditingController(text: widget.existingBookmark!.description);
      _selectedColor = widget.existingBookmark!.color;
      _selectedIcon = widget.existingBookmark!.icon;
    } else {
      _labelController = TextEditingController();
      _descriptionController = TextEditingController();
    }
  }

  @override
  void dispose() {
    _labelController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF2A2A2A),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Container(
        width: 400,
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Заголовок
            Row(
              children: [
                Icon(_selectedIcon, color: _selectedColor),
                const SizedBox(width: 12),
                Text(
                  widget.existingBookmark != null
                      ? 'Редактировать закладку'
                      : 'Новая закладка',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),

            const SizedBox(height: 24),

            // Название
            TextField(
              controller: _labelController,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: 'Название',
                labelStyle: const TextStyle(color: Colors.white70),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: Colors.white24),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: Colors.white24),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: _selectedColor),
                ),
              ),
            ),

            const SizedBox(height: 16),

            // Описание
            TextField(
              controller: _descriptionController,
              style: const TextStyle(color: Colors.white),
              maxLines: 3,
              decoration: InputDecoration(
                labelText: 'Описание (опционально)',
                labelStyle: const TextStyle(color: Colors.white70),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: Colors.white24),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: Colors.white24),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: _selectedColor),
                ),
              ),
            ),

            const SizedBox(height: 16),

            // Выбор цвета
            const Text(
              'Цвет:',
              style: TextStyle(color: Colors.white70, fontSize: 14),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: _colorOptions.map((option) {
                final isSelected = _selectedColor == option.color;
                return GestureDetector(
                  onTap: () {
                    setState(() {
                      _selectedColor = option.color;
                    });
                  },
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: option.color,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: isSelected ? Colors.white : Colors.transparent,
                        width: 3,
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),

            const SizedBox(height: 16),

            // Выбор иконки
            const Text(
              'Иконка:',
              style: TextStyle(color: Colors.white70, fontSize: 14),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _iconOptions.map((option) {
                final isSelected = _selectedIcon == option.icon;
                return GestureDetector(
                  onTap: () {
                    setState(() {
                      _selectedIcon = option.icon;
                    });
                  },
                  child: Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: isSelected
                          ? _selectedColor.withValues(alpha: 0.2)
                          : Colors.white.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: isSelected ? _selectedColor : Colors.transparent,
                        width: 2,
                      ),
                    ),
                    child: Icon(
                      option.icon,
                      color: isSelected ? _selectedColor : Colors.white70,
                    ),
                  ),
                );
              }).toList(),
            ),

            const SizedBox(height: 24),

            // Кнопки
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text(
                    'Отмена',
                    style: TextStyle(color: Colors.white70),
                  ),
                ),
                const SizedBox(width: 12),
                ElevatedButton(
                  onPressed: _labelController.text.isEmpty
                      ? null
                      : () {
                          final bookmark = TimelineBookmark(
                            id: widget.existingBookmark?.id ??
                                'bookmark_${DateTime.now().millisecondsSinceEpoch}',
                            timestamp: widget.existingBookmark?.timestamp ??
                                widget.initialTimestamp ??
                                DateTime.now(),
                            label: _labelController.text,
                            description: _descriptionController.text.isEmpty
                                ? null
                                : _descriptionController.text,
                            color: _selectedColor,
                            icon: _selectedIcon,
                          );
                          Navigator.pop(context, bookmark);
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _selectedColor,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  child: Text(
                    widget.existingBookmark != null ? 'Сохранить' : 'Создать',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
