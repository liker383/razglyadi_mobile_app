import 'package:go_router/go_router.dart';
import '../../router/deep_link_parser.dart';
import 'notification_payload.dart';

class NotificationRouter {
  const NotificationRouter._();

  static void handlePayload(GoRouter? router, NotificationPayload payload) {
    if (router == null) return;
    final deepLink = payload.deepLink;
    if (deepLink == null || deepLink.trim().isEmpty) return;

    final route = DeepLinkParser.normalizeToRoute(deepLink);
    if (route == null || route.isEmpty) return;

    router.go(route);
  }
}
