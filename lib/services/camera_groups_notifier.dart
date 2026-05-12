import 'package:flutter/foundation.dart';
import '../logging/app_talker.dart';
import 'camera_groups_service.dart';
import '../models/camera_group.dart';
import '../models/camera.dart';

/// Notifier для реактивного управления группами камер
/// Теперь работает с серверным API
class CameraGroupsNotifier extends ChangeNotifier {
  List<CameraGroup> _groups = [];
  bool _isLoading = false;
  bool _isOperationInProgress =
      false; // Флаг для операций (добавление, удаление, обновление)

  List<CameraGroup> get groups => _groups;
  bool get isLoading => _isLoading;
  bool get isOperationInProgress => _isOperationInProgress;

  /// Загрузить группы с сервера
  Future<void> loadGroups() async {
    _isLoading = true;
    notifyListeners();

    try {
      _groups = await CameraGroupsService.getCameraGroups();
    } catch (e) {
      // Ошибка загрузки групп - оставляем текущий список
      appLog('CameraGroupsNotifier.loadGroups error: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Добавить новую группу
  Future<bool> addGroup(CameraGroup group) async {
    _isOperationInProgress = true;
    notifyListeners();

    try {
      final createdGroup = await CameraGroupsService.addCameraGroup(group);
      if (createdGroup != null) {
        _groups.add(createdGroup);
        notifyListeners();
        return true;
      }
      return false;
    } finally {
      _isOperationInProgress = false;
      notifyListeners();
    }
  }

  /// Обновить существующую группу
  Future<bool> updateGroup(CameraGroup updatedGroup) async {
    _isOperationInProgress = true;
    notifyListeners();

    try {
      final success = await CameraGroupsService.updateCameraGroup(updatedGroup);
      if (success) {
        final index = _groups.indexWhere((g) => g.id == updatedGroup.id);
        if (index != -1) {
          _groups[index] = updatedGroup;
          notifyListeners();
        }
      }
      return success;
    } finally {
      _isOperationInProgress = false;
      notifyListeners();
    }
  }

  /// Удалить группу
  Future<bool> removeGroup(String groupId) async {
    _isOperationInProgress = true;
    notifyListeners();

    try {
      final success = await CameraGroupsService.removeCameraGroup(groupId);
      if (success) {
        _groups.removeWhere((g) => g.id == groupId);
        notifyListeners();
      }
      return success;
    } finally {
      _isOperationInProgress = false;
      notifyListeners();
    }
  }

  /// Сбросить группы (при логауте)
  void clear() {
    _groups = [];
    notifyListeners();
  }

  /// Получить группу по ID
  CameraGroup? getGroup(String groupId) {
    return _groups.where((g) => g.id == groupId).firstOrNull;
  }

  /// Получить группы камеры по ID камеры
  /// Примечание: камера может быть в нескольких группах
  List<CameraGroup> getGroupsByCameraId(int cameraId, List<Camera> cameras) {
    final camera = cameras.where((c) => c.id == cameraId).firstOrNull;
    if (camera == null) return [];

    final groupIds = camera.groupIds.map((id) => id.toString()).toSet();
    return _groups.where((g) => groupIds.contains(g.id)).toList();
  }

  /// Получить первую группу камеры (для обратной совместимости)
  CameraGroup? getGroupByCameraId(int cameraId, List<Camera> cameras) {
    final groups = getGroupsByCameraId(cameraId, cameras);
    return groups.isNotEmpty ? groups.first : null;
  }

  /// Добавить камеру в группу
  Future<bool> addCameraToGroup(String groupId, int cameraId) async {
    _isOperationInProgress = true;
    notifyListeners();

    try {
      final success = await CameraGroupsService.addCameraToGroup(
        groupId,
        cameraId,
      );
      if (success) {
        // Перезагружаем группы с сервера для актуальных данных
        await loadGroups();
      }
      return success;
    } finally {
      _isOperationInProgress = false;
      notifyListeners();
    }
  }

  /// Убрать камеру из группы
  Future<bool> removeCameraFromGroup(String groupId, int cameraId) async {
    _isOperationInProgress = true;
    notifyListeners();

    try {
      final success = await CameraGroupsService.removeCameraFromGroup(
        groupId,
        cameraId,
      );
      if (success) {
        await loadGroups();
      }
      return success;
    } finally {
      _isOperationInProgress = false;
      notifyListeners();
    }
  }

  /// Получить ID камер, не входящих ни в одну группу
  List<int> getUngroupedCameraIds(List<Camera> cameras) {
    return cameras
        .where((camera) => camera.groupIds.isEmpty)
        .map((camera) => camera.id)
        .toList();
  }
}
