class NotificationPayload {
  final String? deepLink;

  const NotificationPayload({this.deepLink});

  factory NotificationPayload.fromRaw(String raw) {
    if (raw.isEmpty) return const NotificationPayload();
    return NotificationPayload(deepLink: raw);
  }

  String? toRaw() {
    return deepLink?.trim().isEmpty ?? true ? null : deepLink!.trim();
  }
}
