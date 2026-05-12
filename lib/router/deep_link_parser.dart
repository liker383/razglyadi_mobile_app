class DeepLinkParser {
  const DeepLinkParser._();

  static String? normalizeToRoute(String link) {
    if (link.isEmpty) return null;

    final uri = Uri.tryParse(link);
    if (uri == null) return null;

    if (!uri.hasScheme) {
      final path = uri.path.isEmpty ? '/' : uri.path;
      if (uri.query.isEmpty) return path;
      return Uri(path: path, query: uri.query).toString();
    }

    final path = uri.path.isEmpty ? '/' : uri.path;
    final normalized = Uri(path: path, query: uri.query).toString();
    return normalized;
  }
}
