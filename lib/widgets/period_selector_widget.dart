import 'package:flutter/material.dart';
import 'package:smart_datetime_input/smart_datetime_input.dart';
import 'package:intl/intl.dart';

/// Конфигурация для быстрых интервалов
class QuickInterval {
  final String label;
  final int minutes;

  const QuickInterval(this.label, this.minutes);
}

/// Виджет выбора периода с ручным сегментным вводом даты
class PeriodSelectorWidget extends StatefulWidget {
  final DateTime cursorPosition;
  final int selectedMinutes;
  final ValueChanged<int> onDurationChanged;
  final ValueChanged<DateTime>? onCursorChanged;
  final List<QuickInterval>? intervals;
  final bool readOnly;
  final bool allowCustomDuration;
  final int? maxCustomMinutes;

  static const defaultIntervals = [
    QuickInterval('5 мин', 5),
    QuickInterval('10 мин', 10),
    QuickInterval('15 мин', 15),
    QuickInterval('30 мин', 30),
    QuickInterval('1 час', 60),
    QuickInterval('2 часа', 120),
  ];

  const PeriodSelectorWidget({
    super.key,
    required this.cursorPosition,
    required this.selectedMinutes,
    required this.onDurationChanged,
    this.onCursorChanged,
    this.intervals,
    this.readOnly = false,
    this.allowCustomDuration = false,
    this.maxCustomMinutes,
  });

  @override
  State<PeriodSelectorWidget> createState() => _PeriodSelectorWidgetState();
}

class _PeriodSelectorWidgetState extends State<PeriodSelectorWidget> {
  bool _isCustomMode = false;
  late TextEditingController _customController;

  List<QuickInterval> get _intervals =>
      widget.intervals ?? PeriodSelectorWidget.defaultIntervals;

  bool get _isCustomValue =>
      !_intervals.any((e) => e.minutes == widget.selectedMinutes);

  @override
  void initState() {
    super.initState();
    _customController = TextEditingController(
      text: _isCustomValue ? widget.selectedMinutes.toString() : '',
    );
    _isCustomMode = _isCustomValue;
  }

  @override
  void dispose() {
    _customController.dispose();
    super.dispose();
  }

  void _applyCustomDuration() {
    final value = int.tryParse(_customController.text);
    if (value != null && value > 0) {
      final maxMinutes = widget.maxCustomMinutes;
      final nextValue = maxMinutes != null && value > maxMinutes
          ? maxMinutes
          : value;
      if (nextValue != value) {
        _customController.text = nextValue.toString();
      }
      widget.onDurationChanged(nextValue);
    }
  }

  @override
  Widget build(BuildContext context) {
    final durationText = widget.selectedMinutes >= 60
        ? '${widget.selectedMinutes ~/ 60} ч'
              '${widget.selectedMinutes % 60 > 0 ? ' ${widget.selectedMinutes % 60} мин' : ''}'
        : '${widget.selectedMinutes} мин';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _CursorField(
          value: widget.cursorPosition,
          readOnly: widget.readOnly,
          onChanged: widget.onCursorChanged,
        ),

        if (!widget.readOnly) ...[
          const SizedBox(height: 16),
          const Text(
            'Продолжительность:',
            style: TextStyle(color: Colors.white70, fontSize: 12),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ..._intervals.map((e) {
                final isSelected =
                    !_isCustomMode && widget.selectedMinutes == e.minutes;

                return OutlinedButton(
                  onPressed: () {
                    setState(() => _isCustomMode = false);
                    widget.onDurationChanged(e.minutes);
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: isSelected ? Colors.white : Colors.white70,
                    backgroundColor: isSelected
                        ? const Color(0xFF1976d2)
                        : null,
                    side: BorderSide(
                      color: isSelected
                          ? const Color(0xFF1976d2)
                          : Colors.white30,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    minimumSize: const Size(0, 32),
                  ),
                  child: Text(e.label, style: const TextStyle(fontSize: 12)),
                );
              }),
              if (widget.allowCustomDuration)
                OutlinedButton(
                  onPressed: () {
                    setState(() => _isCustomMode = true);
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _isCustomMode
                        ? Colors.white
                        : Colors.white70,
                    backgroundColor: _isCustomMode
                        ? const Color(0xFF1976d2)
                        : null,
                    side: BorderSide(
                      color: _isCustomMode
                          ? const Color(0xFF1976d2)
                          : Colors.white30,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    minimumSize: const Size(0, 32),
                  ),
                  child: const Text('Своя', style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
          if (_isCustomMode && widget.allowCustomDuration) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _customController,
                    keyboardType: TextInputType.number,
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'Введите минуты',
                      hintStyle: const TextStyle(color: Colors.white38),
                      filled: true,
                      fillColor: const Color(0xFF2A2A2A),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide.none,
                      ),
                      suffixText: 'мин',
                      suffixStyle: const TextStyle(color: Colors.white54),
                    ),
                    onSubmitted: (_) => _applyCustomDuration(),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: _applyCustomDuration,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1976d2),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                  ),
                  child: const Text(
                    'OK',
                    style: TextStyle(color: Colors.white),
                  ),
                ),
              ],
            ),
          ],
        ],

        const SizedBox(height: 12),

        /// Инфо о длительности
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFF1a1a1a),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              const Icon(Icons.timer, color: Colors.white70, size: 20),
              const SizedBox(width: 8),
              Text(
                'Длительность: $durationText',
                style: const TextStyle(color: Colors.white70),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Отдельный виджет поля даты — чтобы не пересоздавался весь Column
class _CursorField extends StatelessWidget {
  final DateTime value;
  final bool readOnly;
  final ValueChanged<DateTime>? onChanged;

  const _CursorField({
    required this.value,
    required this.readOnly,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF1a1a1a),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.blue.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.location_on, color: Colors.blue, size: 16),
              SizedBox(width: 8),
              Text(
                'Позиция курсора',
                style: TextStyle(
                  color: Colors.blue,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          if (!readOnly)
            SmartDateTimeField(
              mode: DateTimeMode.dateTime,
              initialValue: value,
              showPickerIcon: true,
              clearable: false,
              dateOrder: DateFieldOrder.dmy,
              dateSeparator: '/',
              timeSeparator: ':',
              onChanged: (newValue) {
                if (newValue != null) {
                  onChanged?.call(newValue);
                }
              },
              decoration: const InputDecoration(
                //isDense: true,
                //filled: true,
                //fillColor: Color(0xFF2A2A2A),
                border: InputBorder.none,
                hintText: 'дд.мм.гггг чч:мм',
              ),
            )
          else
            Text(
              DateFormat('dd.MM.yyyy HH:mm:ss').format(value),
              style: const TextStyle(color: Colors.white, fontSize: 14),
            ),
        ],
      ),
    );
  }
}
