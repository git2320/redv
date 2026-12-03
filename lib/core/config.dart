/// Build-time and product configuration for redv.
class AppConfig {
  const AppConfig._();

  static const String appName = 'redv';
  static const String packageId = 'com.redv';
  static const String version = '1.0.0';
  static const String tagline = 'Your Reddit media library';

  /// Optional Reddit "installed app" client id. When empty, post resolution
  /// falls back to public JSON and direct media links keep working.
  static const String redditClientId =
      String.fromEnvironment('REDDIT_CLIENT_ID', defaultValue: '');

  /// Custom scheme used for the OAuth redirect (registered in the manifest).
  static const String redditRedirect = 'com.redv://oauth';

  /// Optional RevenueCat public SDK key for Play/Amazon billing.
  static const String revenueCatKey =
      String.fromEnvironment('REVENUECAT_KEY', defaultValue: '');

  /// Optional Google OAuth client id for Drive backup.
  static const String driveClientId =
      String.fromEnvironment('DRIVE_CLIENT_ID', defaultValue: '');

  static const String userAgent =
      'android:$packageId:$version (by /u/redv_app)';

  static const String privacyUrl = 'https://github.com/git2320/redv/blob/main/PRIVACY.md';
  static const String termsUrl = 'https://github.com/git2320/redv/blob/main/TERMS.md';

  static bool get hasRedditAuth => redditClientId.isNotEmpty;
  static bool get hasBilling => revenueCatKey.isNotEmpty;
  static bool get hasDrive => driveClientId.isNotEmpty;
}
