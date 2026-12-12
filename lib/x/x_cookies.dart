import 'package:webview_flutter/webview_flutter.dart';

/// Helps move the X session between the login WebView, secure storage and the
/// import WebView. Android's cookie store persists normally, but applying the
/// saved jar again makes the import work after the app was closed or its
/// WebView data was cleared.
class XCookies {
  const XCookies._();

  static const loginUrl = 'https://x.com/i/flow/login';

  static Map<String, String> parse(String jar) {
    final out = <String, String>{};
    for (final part in jar.split(';')) {
      final raw = part.trim();
      if (raw.isEmpty) continue;
      final eq = raw.indexOf('=');
      if (eq <= 0) continue;
      final name = raw.substring(0, eq).trim();
      final value = raw.substring(eq + 1).trim();
      if (name.isEmpty) continue;
      out[name] = value;
    }
    return out;
  }

  /// Reads the cookies the login WebView has for X. Both domains are included
  /// because X sometimes finishes the login flow on twitter.com.
  static Future<Map<String, String>> readFromWebView() async {
    final manager = WebViewCookieManager();
    final out = <String, String>{};
    for (final domain in const ['https://twitter.com', 'https://x.com']) {
      try {
        final cookies = await manager.getCookies(domain: Uri.parse(domain));
        for (final cookie in cookies) {
          out[cookie.name] = cookie.value;
        }
      } catch (_) {
        // A domain without cookies is normal.
      }
    }
    return out;
  }

  /// True when the WebView cookie store already has an X session. The login
  /// WebView persists its cookies, so the saved jar is only re-applied when the
  /// store has been cleared (for example by Android storage management).
  static Future<bool> hasSession() async {
    final cookies = await readFromWebView();
    return (cookies['auth_token'] ?? '').isNotEmpty;
  }

  static String encode(Map<String, String> cookies) =>
      cookies.entries.map((entry) => '${entry.key}=${entry.value}').join('; ');

  /// Pushes the saved jar back into WebView's cookie store before loading a
  /// media, likes or bookmarks page.
  static Future<void> apply(String jar) async {
    final cookies = parse(jar);
    if (cookies.isEmpty) return;
    final manager = WebViewCookieManager();
    for (final entry in cookies.entries) {
      for (final domain in const ['.x.com', '.twitter.com']) {
        final cookie = WebViewCookie(
          name: entry.key,
          value: entry.value,
          domain: domain,
          path: '/',
        );
        try {
          await manager.setCookie(cookie);
        } catch (_) {
          // Some devices reject a leading dot; try the bare domain once.
          try {
            await manager.setCookie(
              WebViewCookie(
                name: entry.key,
                value: entry.value,
                domain: domain.replaceFirst('.', ''),
                path: '/',
              ),
            );
          } catch (_) {}
        }
      }
    }
  }

  /// Removes all WebView cookies. Reddit's own API session lives in secure
  /// storage, so it is not affected by this.
  static Future<void> clearWebView() async {
    try {
      await WebViewCookieManager().clearCookies();
    } catch (_) {}
  }
}
