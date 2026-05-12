/// Короткая модель камеры для публичной карты
class PublicMapCamera {
  final int id;
  final String name;
  final double lat;
  final double lon;

  const PublicMapCamera({
    required this.id,
    required this.name,
    required this.lat,
    required this.lon,
  });

  factory PublicMapCamera.fromJson(Map<String, dynamic> json) {
    return PublicMapCamera(
      id: json['id'] as int,
      name: json['name'] as String? ?? '',
      lat: (json['lat'] as num).toDouble(),
      lon: (json['lon'] as num).toDouble(),
    );
  }
}

/// Публичная карта (ответ /api/cameras/public_map/{uuid})
class PublicMap {
  final String id;
  final String? name;
  final List<PublicMapCamera> cameras;

  const PublicMap({required this.id, this.name, required this.cameras});

  /// Парсит ответ вида {"recorders": {"33": {"camera": {...}}}, "public_map": {"id": ..., "name": ...}}
  factory PublicMap.fromJson(String mapId, Map<String, dynamic> json) {
    final cameras = <PublicMapCamera>[];

    final recorders = json['recorders'];
    if (recorders is Map) {
      for (final entry in recorders.values) {
        if (entry is Map<String, dynamic>) {
          final cameraJson = entry['camera'];
          if (cameraJson is Map<String, dynamic>) {
            final lat = cameraJson['lat'];
            final lon = cameraJson['lon'];
            if (lat != null && lon != null) {
              try {
                cameras.add(PublicMapCamera.fromJson(cameraJson));
              } catch (_) {}
            }
          }
        }
      }
    }

    final publicMapMeta = json['public_map'];
    final name = publicMapMeta is Map ? publicMapMeta['name'] as String? : null;

    return PublicMap(id: mapId, name: name, cameras: cameras);
  }
}
