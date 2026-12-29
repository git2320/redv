/// Build-time and product configuration for redv.
class AppConfig {
  const AppConfig._();

  static const String appName = 'redv';
  static const String packageId = 'com.redv';
  static const String version = '1.14.0';
  static const String tagline = 'Your Reddit, X and Pinterest media library';

  /// Optional Reddit "installed app" client id. When empty, post resolution
  /// falls back to public JSON and direct media links keep working.
  static const String redditClientId = String.fromEnvironment(
    'REDDIT_CLIENT_ID',
    defaultValue: '',
  );

  /// Custom scheme used for the OAuth redirect (registered in the manifest).
  static const String redditRedirect = 'com.redv://oauth';

  static const String userAgent =
      'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/122.0.0.0 Mobile Safari/537.36';

  static const String privacyUrl =
      'https://github.com/git2320/redv/blob/main/PRIVACY.md';
  static const String termsUrl =
      'https://github.com/git2320/redv/blob/main/TERMS.md';

  static bool get hasRedditAuth => redditClientId.isNotEmpty;
}
