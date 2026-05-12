// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter

import 'dart:html' as html;

Future<bool> requestBrowserFullscreen() async {
  final element =
      html.document.querySelector('flt-glass-pane') ??
      html.document.body ??
      html.document.documentElement;
  if (element == null) return false;
  try {
    await element.requestFullscreen();
    return html.document.fullscreenElement != null;
  } catch (_) {
    return false;
  }
}

Future<bool> exitBrowserFullscreen() async {
  try {
    if (html.document.fullscreenElement == null) return true;
    html.document.exitFullscreen();
    await Future<void>.delayed(Duration.zero);
    return html.document.fullscreenElement == null;
  } catch (_) {
    return false;
  }
}

bool isBrowserFullscreen() => html.document.fullscreenElement != null;
