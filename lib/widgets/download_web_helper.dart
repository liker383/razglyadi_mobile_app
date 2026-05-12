// Helper для веб-платформы
// ignore: avoid_web_libraries_in_flutter
import 'dart:html' as html;

/// Скачивает файл через браузер (только для веб-платформы)
void downloadFileWeb(List<int> data, String fileName) {
  final blob = html.Blob([data], 'video/mp4');
  final url = html.Url.createObjectUrlFromBlob(blob);
  final anchor = html.AnchorElement(href: url)
    ..setAttribute('download', fileName)
    ..click();
  html.Url.revokeObjectUrl(url);
}
