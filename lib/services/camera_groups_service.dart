import '../models/camera_group.dart';
import 'api_service.dart';

/// Сервис для работы с группами камер (серверное API)
class CameraGroupsService {
  static ApiService? _apiService;

  static Future<ApiService> _getApi() async {
    _apiService ??= await ApiService.create();
    return _apiService!;
  }

  /// Получить все группы камер с сервера
  static Future<List<CameraGroup>> getCameraGroups() async {
    final api = await _getApi();
    final groupsJson = await api.getGroups();
    return groupsJson.map((json) => CameraGroup.fromServerJson(json)).toList();
  }

  /// Добавить новую группу
  static Future<CameraGroup?> addCameraGroup(CameraGroup group) async {
    final api = await _getApi();
    final result = await api.addGroup(
      name: group.name,
      colorHex: group.colorHex,
    );
    if (result != null) {
      return CameraGroup.fromServerJson(result);
    }
    return null;
  }

  /// Обновить существующую группу
  static Future<bool> updateCameraGroup(CameraGroup updatedGroup) async {
    final api = await _getApi();
    final groupId = int.tryParse(updatedGroup.id);
    if (groupId == null) return false;

    return api.updateGroup(
      groupId: groupId,
      name: updatedGroup.name,
      colorHex: updatedGroup.colorHex,
    );
  }

  /// Удалить группу
  static Future<bool> removeCameraGroup(String groupId) async {
    final api = await _getApi();
    final id = int.tryParse(groupId);
    if (id == null) return false;
    return api.deleteGroup(id);
  }

  /// Добавить камеру в группу
  static Future<bool> addCameraToGroup(String groupId, int cameraId) async {
    final api = await _getApi();
    final id = int.tryParse(groupId);
    if (id == null) return false;
    return api.addCameraToGroup(id, cameraId);
  }

  /// Убрать камеру из группы
  /// Камера может быть в нескольких группах
  static Future<bool> removeCameraFromGroup(
    String groupId,
    int cameraId,
  ) async {
    final api = await _getApi();
    final id = int.tryParse(groupId);
    if (id == null) return false;
    return api.deleteCameraFromGroup(groupId: id, cameraId: cameraId);
  }

  // ==================== Вспомогательные методы ====================
  // Эти методы теперь не нужны, т.к. данные о группах камер
  // приходят внутри объекта Camera из /manager

  /// @deprecated Используйте camera.groupIds
  static Future<CameraGroup?> getCameraGroupByCameraId(int cameraId) async {
    // Данные о группах камеры теперь в camera.cameraGroups
    return null;
  }

  /// @deprecated Не используется с серверным API
  static Future<void> saveCameraGroups(List<CameraGroup> groups) async {
    // Не нужно - группы хранятся на сервере
  }

  /// @deprecated Используйте getCameraGroups
  static Future<CameraGroup?> getCameraGroup(String groupId) async {
    final groups = await getCameraGroups();
    return groups.where((g) => g.id == groupId).firstOrNull;
  }
}
