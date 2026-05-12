import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../services/api_service.dart';
import '../screens/analytics_requests_screen.dart' show AnalyticsRequestResult;

/// Общий AppBar для всех экранов приложения
class AppAppBar extends StatelessWidget implements PreferredSizeWidget {
  final Widget? title;
  final Widget? leading;
  final List<Widget>? actions;
  final List<Widget>? extraActions; // Дополнительные кнопки перед стандартными
  final PreferredSizeWidget? bottom;
  final bool automaticallyImplyLeading;
  final ApiService? apiService;
  final VoidCallback? onRefresh;
  final VoidCallback? onLogout;
  final bool showAnalyticsButton;
  final ValueChanged<AnalyticsRequestResult>?
  onAnalyticsResult; // Callback при выборе запроса аналитики

  const AppAppBar({
    super.key,
    this.title,
    this.leading,
    this.actions,
    this.extraActions,
    this.bottom,
    this.automaticallyImplyLeading = true,
    this.apiService,
    this.onRefresh,
    this.onLogout,
    this.showAnalyticsButton = true,
    this.onAnalyticsResult,
  });

  @override
  Widget build(BuildContext context) {
    // Если переданы кастомные actions — используем их
    // Иначе строим стандартные кнопки
    final effectiveActions = actions ?? _buildStandardActions(context);

    return AppBar(
      backgroundColor: const Color(0xFF111111),
      foregroundColor: Colors.white,
      elevation: 0,
      scrolledUnderElevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      leading: leading,
      title: title,
      actions: effectiveActions,
      bottom: bottom,
      automaticallyImplyLeading: automaticallyImplyLeading,
      iconTheme: const IconThemeData(color: Colors.white),
      titleTextStyle: const TextStyle(
        color: Colors.white,
        fontSize: 20,
        fontWeight: FontWeight.w500,
      ),
    );
  }

  List<Widget> _buildStandardActions(BuildContext context) {
    return [
      // Дополнительные кнопки (специфичные для экрана)
      if (extraActions != null) ...extraActions!,

      // Аналитика
      if (apiService != null && showAnalyticsButton)
        IconButton(
          icon: const Icon(Icons.visibility),
          onPressed: () async {
            final result = await context.push<AnalyticsRequestResult>(
              '/analytics',
            );
            if (result != null) {
              onAnalyticsResult?.call(result);
            }
          },
          tooltip: 'Запросы аналитики',
        ),

      // Загрузки
      IconButton(
        icon: const Icon(Icons.download),
        onPressed: () {
          context.push('/downloads');
        },
        tooltip: 'Загрузки',
      ),

      // Обновить (если передан callback)
      if (onRefresh != null)
        IconButton(
          icon: const Icon(Icons.refresh),
          onPressed: onRefresh,
          tooltip: 'Обновить',
        ),

      // Выход (если передан callback)
      if (onLogout != null)
        IconButton(
          icon: const Icon(Icons.logout),
          onPressed: onLogout,
          tooltip: 'Выход',
        ),
    ];
  }

  @override
  Size get preferredSize =>
      Size.fromHeight(kToolbarHeight + (bottom?.preferredSize.height ?? 0));
}
