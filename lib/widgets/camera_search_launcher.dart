import 'package:flutter/material.dart';

import '../models/camera_group.dart';

class CameraSearchEntry {
  final String id;
  final String title;
  final String? subtitle;
  final List<String> keywords;
  final List<String> groupIds;

  const CameraSearchEntry({
    required this.id,
    required this.title,
    this.subtitle,
    this.keywords = const [],
    this.groupIds = const [],
  });
}

class CameraSearchLauncher extends StatelessWidget {
  final String tooltip;
  final String hintText;
  final IconData icon;
  final List<CameraSearchEntry> entries;
  final ValueChanged<CameraSearchEntry> onSelected;
  final Set<String> selectedIds;
  final ValueChanged<CameraSearchEntry>? onToggleSelected;
  final ValueChanged<CameraSearchEntry>? onOpenEntry;
  final bool multiSelect;
  final int? maxSelectedCount;
  final List<CameraGroup> groups;

  const CameraSearchLauncher({
    super.key,
    required this.entries,
    required this.onSelected,
    this.tooltip = 'Поиск камер',
    this.hintText = 'Поиск по имени, ID, логину...',
    this.icon = Icons.search,
    this.selectedIds = const {},
    this.onToggleSelected,
    this.onOpenEntry,
    this.multiSelect = false,
    this.maxSelectedCount,
    this.groups = const [],
  });

  static Future<CameraSearchEntry?> show(
    BuildContext context, {
    required List<CameraSearchEntry> entries,
    String hintText = 'Поиск по имени, ID, логину...',
    Set<String> selectedIds = const {},
    ValueChanged<CameraSearchEntry>? onToggleSelected,
    ValueChanged<CameraSearchEntry>? onOpenEntry,
    bool multiSelect = false,
    int? maxSelectedCount,
    List<CameraGroup> groups = const [],
  }) {
    return showDialog<CameraSearchEntry>(
      context: context,
      builder: (context) => _CameraSearchDialog(
        entries: entries,
        hintText: hintText,
        selectedIds: selectedIds,
        onToggleSelected: onToggleSelected,
        onOpenEntry: onOpenEntry,
        multiSelect: multiSelect,
        maxSelectedCount: maxSelectedCount,
        groups: groups,
      ),
    );
  }

  Future<void> _openSearch(BuildContext context) async {
    final selected = await CameraSearchLauncher.show(
      context,
      entries: entries,
      hintText: hintText,
      selectedIds: selectedIds,
      onToggleSelected: onToggleSelected,
      onOpenEntry: onOpenEntry,
      multiSelect: multiSelect,
      maxSelectedCount: maxSelectedCount,
      groups: groups,
    );
    if (selected != null && context.mounted) {
      onSelected(selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: entries.isEmpty ? null : () => _openSearch(context),
      icon: Icon(icon),
    );
  }
}

class _CameraSearchDialog extends StatefulWidget {
  final List<CameraSearchEntry> entries;
  final String hintText;
  final Set<String> selectedIds;
  final ValueChanged<CameraSearchEntry>? onToggleSelected;
  final ValueChanged<CameraSearchEntry>? onOpenEntry;
  final bool multiSelect;
  final int? maxSelectedCount;
  final List<CameraGroup> groups;

  const _CameraSearchDialog({
    required this.entries,
    required this.hintText,
    required this.selectedIds,
    required this.onToggleSelected,
    required this.onOpenEntry,
    required this.multiSelect,
    required this.maxSelectedCount,
    required this.groups,
  });

  @override
  State<_CameraSearchDialog> createState() => _CameraSearchDialogState();
}

class _CameraSearchDialogState extends State<_CameraSearchDialog> {
  final TextEditingController _controller = TextEditingController();
  late Set<String> _selectedIds;
  String _query = '';
  String? _selectedGroupId;

  @override
  void initState() {
    super.initState();
    _selectedIds = {...widget.selectedIds};
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<CameraSearchEntry> get _filteredEntries {
    final query = _query.trim().toLowerCase();
    final groupId = _selectedGroupId;
    final groupFiltered = groupId == null
        ? widget.entries
        : widget.entries
              .where((entry) => entry.groupIds.contains(groupId))
              .toList(growable: false);
    if (query.isEmpty) return groupFiltered;

    return groupFiltered
        .where((entry) {
          final haystack = <String>[
            entry.id,
            entry.title,
            entry.subtitle ?? '',
            ...entry.keywords,
          ].join(' ').toLowerCase();
          return haystack.contains(query);
        })
        .toList(growable: false);
  }

  List<CameraGroup> get _availableGroups {
    if (widget.groups.isEmpty) return const [];
    final entryGroupIds = widget.entries
        .expand((entry) => entry.groupIds)
        .toSet();
    return widget.groups
        .where((group) => entryGroupIds.contains(group.id))
        .toList(growable: false);
  }

  bool _canSelectEntry(CameraSearchEntry entry) {
    if (_selectedIds.contains(entry.id)) {
      return true;
    }
    final maxSelectedCount = widget.maxSelectedCount;
    if (maxSelectedCount == null) {
      return true;
    }
    return _selectedIds.length < maxSelectedCount;
  }

  void _toggleEntry(CameraSearchEntry entry) {
    if (_selectedIds.contains(entry.id)) {
      setState(() {
        _selectedIds.remove(entry.id);
      });
      widget.onToggleSelected?.call(entry);
      return;
    }
    if (!_canSelectEntry(entry)) {
      return;
    }
    setState(() {
      _selectedIds.add(entry.id);
    });
    widget.onToggleSelected?.call(entry);
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredEntries;
    final groups = _availableGroups;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      backgroundColor: Colors.transparent,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
        decoration: BoxDecoration(
          color: const Color(0xFF181818),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white10),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.45),
              blurRadius: 28,
              offset: const Offset(0, 14),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
              child: TextField(
                controller: _controller,
                autofocus: true,
                style: const TextStyle(color: Colors.white),
                onChanged: (value) => setState(() => _query = value),
                decoration: InputDecoration(
                  hintText: widget.hintText,
                  hintStyle: const TextStyle(color: Colors.white38),
                  prefixIcon: const Icon(Icons.search, color: Colors.white54),
                  suffixIcon: _query.trim().isEmpty
                      ? null
                      : IconButton(
                          onPressed: () {
                            _controller.clear();
                            setState(() => _query = '');
                          },
                          icon: const Icon(
                            Icons.close_rounded,
                            color: Colors.white54,
                          ),
                        ),
                  filled: true,
                  fillColor: const Color(0xFF242424),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: Colors.white12),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: Colors.blueAccent),
                  ),
                ),
              ),
            ),
            if (groups.isNotEmpty)
              SizedBox(
                height: 50,
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  scrollDirection: Axis.horizontal,
                  itemCount: groups.length + 1,
                  itemBuilder: (context, index) {
                    final isAll = index == 0;
                    final group = isAll ? null : groups[index - 1];
                    final groupId = group?.id;
                    final isSelected = _selectedGroupId == groupId;
                    return Padding(
                      padding: EdgeInsets.symmetric(horizontal: isAll ? 4 : 2),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: () {
                            setState(() {
                              _selectedGroupId = groupId;
                            });
                          },
                          borderRadius: BorderRadius.circular(20),
                          hoverColor: Colors.white.withValues(alpha: 0.1),
                          child: Container(
                            padding: EdgeInsets.only(
                              left: isAll ? 16 : 12,
                              right: isAll ? 16 : 12,
                              top: 8,
                              bottom: 8,
                            ),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? const Color(0xFF333333)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: isSelected
                                    ? Colors.white30
                                    : Colors.transparent,
                                width: 1,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (group != null) ...[
                                  Container(
                                    width: 12,
                                    height: 12,
                                    decoration: BoxDecoration(
                                      color: group.color,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                ],
                                Text(
                                  isAll ? 'Все' : group!.name,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 14,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Row(
                children: [
                  Text(
                    'Найдено: ${filtered.length}',
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                ],
              ),
            ),
            Flexible(
              child: filtered.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'Ничего не найдено',
                          style: TextStyle(color: Colors.white70, fontSize: 15),
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      itemCount: filtered.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 6),
                      itemBuilder: (context, index) {
                        final entry = filtered[index];
                        final isSelected = _selectedIds.contains(entry.id);
                        final canSelect = _canSelectEntry(entry);
                        return Material(
                          color: const Color(0xFF222222),
                          borderRadius: BorderRadius.circular(14),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            child: Row(
                              children: [
                                if (widget.multiSelect)
                                  Checkbox(
                                    value: isSelected,
                                    onChanged: canSelect || isSelected
                                        ? (_) => _toggleEntry(entry)
                                        : null,
                                    side: const BorderSide(
                                      color: Colors.white24,
                                    ),
                                    activeColor: Colors.blueAccent,
                                    checkColor: Colors.white,
                                  )
                                else
                                  Container(
                                    width: 36,
                                    height: 36,
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF2E2E2E),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: const Icon(
                                      Icons.videocam,
                                      color: Colors.white70,
                                      size: 18,
                                    ),
                                  ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: InkWell(
                                    onTap: widget.multiSelect
                                        ? (canSelect || isSelected)
                                              ? () => _toggleEntry(entry)
                                              : null
                                        : () =>
                                              Navigator.of(context).pop(entry),
                                    borderRadius: BorderRadius.circular(10),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          entry.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        if ((entry.subtitle ?? '').isNotEmpty)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              top: 3,
                                            ),
                                            child: Text(
                                              entry.subtitle!,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                color: Colors.white60,
                                                fontSize: 12,
                                                height: 1.3,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (widget.multiSelect &&
                                    !isSelected &&
                                    !canSelect)
                                  const Padding(
                                    padding: EdgeInsets.only(left: 8),
                                    child: Tooltip(
                                      message: 'Максимум 8 камер',
                                      child: Icon(
                                        Icons.block,
                                        color: Colors.white24,
                                        size: 16,
                                      ),
                                    ),
                                  ),
                                if (widget.multiSelect) ...[
                                  const SizedBox(width: 8),
                                  TextButton.icon(
                                    onPressed: () =>
                                        widget.onOpenEntry?.call(entry),
                                    icon: const Icon(
                                      Icons.open_in_new,
                                      size: 14,
                                    ),
                                    label: const Text('Открыть'),
                                    style: TextButton.styleFrom(
                                      foregroundColor: Colors.white70,
                                    ),
                                  ),
                                ] else ...[
                                  const SizedBox(width: 8),
                                  const Icon(
                                    Icons.arrow_forward_ios,
                                    color: Colors.white30,
                                    size: 14,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
