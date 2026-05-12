/// Модель конфигурации приложения от /api/cameras/app_config/
class AppConfig {
  final AppVersionConfig? version;
  final ServiceStatus? serviceStatus;
  final List<AuthMethod> authMethods;
  final List<AppNotice> notices;
  final List<AppLink> links;
  final AppContacts? contacts;

  const AppConfig({
    this.version,
    this.serviceStatus,
    this.authMethods = const [],
    this.notices = const [],
    this.links = const [],
    this.contacts,
  });

  factory AppConfig.fromJson(Map<String, dynamic> json) {
    return AppConfig(
      version: json['app_version'] != null
          ? AppVersionConfig.fromJson(json['app_version'] as Map<String, dynamic>)
          : null,
      serviceStatus: json['service_status'] != null
          ? ServiceStatus.fromJson(json['service_status'] as Map<String, dynamic>)
          : null,
      authMethods: (json['auth_methods'] as List?)
              ?.map((e) => AuthMethod.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      notices: (json['notices'] as List?)
              ?.map((e) => AppNotice.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      links: (json['links'] as List?)
              ?.map((e) => AppLink.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      contacts: json['contacts'] != null
          ? AppContacts.fromJson(json['contacts'] as Map<String, dynamic>)
          : null,
    );
  }

  /// Ссылка по code (например 'privacy_policy', 'android_store', 'ios_store')
  String? linkByCode(String code) {
    try {
      return links.firstWhere((l) => l.code == code).url;
    } catch (_) {
      return null;
    }
  }
}

class AppVersionConfig {
  final PlatformVersionInfo? android;
  final PlatformVersionInfo? ios;

  const AppVersionConfig({this.android, this.ios});

  factory AppVersionConfig.fromJson(Map<String, dynamic> json) {
    return AppVersionConfig(
      android: json['android'] != null
          ? PlatformVersionInfo.fromJson(json['android'] as Map<String, dynamic>)
          : null,
      ios: json['ios'] != null
          ? PlatformVersionInfo.fromJson(json['ios'] as Map<String, dynamic>)
          : null,
    );
  }
}

class PlatformVersionInfo {
  final String? latestVersion;
  final String? minimumVersion;
  final bool forceUpdate;

  const PlatformVersionInfo({
    this.latestVersion,
    this.minimumVersion,
    this.forceUpdate = false,
  });

  factory PlatformVersionInfo.fromJson(Map<String, dynamic> json) {
    return PlatformVersionInfo(
      latestVersion: json['latest'] as String?,
      minimumVersion: json['minimum'] as String?,
      forceUpdate: json['force_update'] as bool? ?? false,
    );
  }
}

class ServiceStatus {
  /// true если сервис работает нормально (mode == 'ok' и is_blocking == false)
  final bool operational;
  final bool isBlocking;
  final String? message;
  final String mode; // 'ok', 'maintenance', 'degraded', etc.

  const ServiceStatus({
    required this.operational,
    this.isBlocking = false,
    this.message,
    this.mode = 'ok',
  });

  factory ServiceStatus.fromJson(Map<String, dynamic> json) {
    final mode = json['mode'] as String? ?? 'ok';
    final isBlocking = json['is_blocking'] as bool? ?? false;
    return ServiceStatus(
      operational: mode == 'ok' && !isBlocking,
      isBlocking: isBlocking,
      message: json['message'] as String?,
      mode: mode,
    );
  }
}

class AuthMethod {
  final int id;
  final String code;
  final String title;
  final bool isEnabled;
  final int priority;

  const AuthMethod({
    required this.id,
    required this.code,
    required this.title,
    required this.isEnabled,
    required this.priority,
  });

  factory AuthMethod.fromJson(Map<String, dynamic> json) {
    return AuthMethod(
      id: json['id'] as int,
      code: json['code'] as String,
      title: json['title'] as String,
      isEnabled: json['is_enabled'] as bool? ?? false,
      priority: json['priority'] as int? ?? 0,
    );
  }
}

class AppNotice {
  final String id;
  final String type; // 'info', 'warning', 'error'
  final String message;
  final String? title;
  final bool dismissible;

  const AppNotice({
    required this.id,
    required this.type,
    required this.message,
    this.title,
    this.dismissible = true,
  });

  factory AppNotice.fromJson(Map<String, dynamic> json) {
    return AppNotice(
      id: (json['id'] ?? '').toString(),
      type: json['type'] as String? ?? 'info',
      message: json['message'] as String? ?? '',
      title: json['title'] as String?,
      dismissible: json['dismissible'] as bool? ?? true,
    );
  }
}

class AppLink {
  final int id;
  final String code;
  final String url;
  final String? title;

  const AppLink({
    required this.id,
    required this.code,
    required this.url,
    this.title,
  });

  factory AppLink.fromJson(Map<String, dynamic> json) {
    return AppLink(
      id: json['id'] as int,
      code: json['code'] as String,
      url: json['url'] as String,
      title: json['title'] as String?,
    );
  }
}

class AppContacts {
  final String? email;
  final String? phone;
  final String? telegram;

  const AppContacts({this.email, this.phone, this.telegram});

  factory AppContacts.fromJson(Map<String, dynamic> json) {
    return AppContacts(
      email: json['support_email'] as String?,
      phone: json['support_phone'] as String?,
      telegram: json['telegram'] as String?,
    );
  }
}
