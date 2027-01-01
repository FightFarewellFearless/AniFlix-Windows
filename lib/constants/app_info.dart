class AppInfo {
  AppInfo._();

  static const String appName = 'AniFlix';
  // Keep in sync with pubspec.yaml (0.2.4+11)
  static const String version = '0.2.4+11';
  static const int buildNumber = 11;
  static const String displayVersion = 'v0.2.4 Desktop Beta';

  static const String githubOwner = 'FightFarewellFearless';
  static const String githubRepo = 'Aniflix-Windows';
  static const String githubRepoUrl =
      'https://github.com/$githubOwner/$githubRepo';
  static const String latestReleaseApiUrl =
      'https://api.github.com/repos/$githubOwner/$githubRepo/releases/latest';
  static const String releasesApiUrl =
      'https://api.github.com/repos/$githubOwner/$githubRepo/releases?per_page=5';
  static const String latestReleasePageUrl =
      '$githubRepoUrl/releases/latest';
}
