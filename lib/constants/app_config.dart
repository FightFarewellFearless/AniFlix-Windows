class AppConfig {
  AppConfig._();

  static const String webhookReportError =
      String.fromEnvironment('WEBHOOK_REPORT_ERROR');
  static const String comics1Auth = String.fromEnvironment('COMICS1_AUTH');

  static Map<String, dynamic>? buildComics1AuthCookieParams(
    String baseUrl, {
    String auth = comics1Auth,
  }) {
    final trimmed = auth.trim();
    if (trimmed.isEmpty) return null;
    return {
      'name': 'tokkey',
      'value': Uri.encodeComponent(trimmed),
      'url': baseUrl,
      'path': '/',
      'secure': true,
    };
  }
}
