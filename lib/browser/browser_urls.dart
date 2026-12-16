/// Pure URL helpers for the in-app browser.
///
/// These live apart from the page so they can be unit tested without a
/// WebView or a device: address-bar parsing, pop-up/ad detection and direct
/// media links that should go to the download queue instead of the page.
library;

const String searchUrl = 'https://duckduckgo.com/?q=';

final RegExp _hostLike = RegExp(r'^[\w-]+(\.[\w-]+)+([/?#].*)?$');

/// Turns whatever the user typed into a URL.
///
/// A full link is kept as is, a bare domain gets `https://`, and anything else
/// becomes a DuckDuckGo search.
String normalizeAddress(String input) {
  final text = input.trim();
  if (text.isEmpty) return '';
  final lower = text.toLowerCase();
  if (lower.startsWith('http://') || lower.startsWith('https://')) return text;
  if (_hostLike.hasMatch(text)) return 'https://$text';
  return '$searchUrl${Uri.encodeQueryComponent(text)}';
}

bool isHttpUrl(String url) {
  final lower = url.trim().toLowerCase();
  return lower.startsWith('http://') || lower.startsWith('https://');
}

/// Media files that Android cannot show inside the WebView. Tapping such a
/// link in a page hands it to the download queue instead of opening a blank
/// page.
const Set<String> directMediaExtensions = {
  'mp4',
  'm4v',
  'webm',
  'mov',
  'mkv',
  'avi',
  'mp3',
  'm4a',
  'aac',
  'ogg',
  'opus',
  'wav',
  'flac',
  'm3u8',
};

bool isDirectMediaUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  final path = uri.path.toLowerCase();
  final dot = path.lastIndexOf('.');
  if (dot < 0 || dot == path.length - 1) return false;
  return directMediaExtensions.contains(path.substring(dot + 1));
}

/// Kind of media in a direct link, for thumbnails and the library.
String mediaKindOf(String url) {
  final uri = Uri.tryParse(url);
  final path = (uri?.path ?? '').toLowerCase();
  if (path.endsWith('.m3u8')) return 'video';
  if (RegExp(r'\.(mp3|m4a|aac|ogg|opus|wav|flac)$').hasMatch(path)) {
    return 'audio';
  }
  return 'video';
}

/// Hosts that exist to serve ads or trackers. A top-level navigation to one of
/// them is blocked while the ad blocker is on; subresources are left to the
/// page, because the WebView does not expose request interception.
const Set<String> adHosts = {
  'doubleclick.net',
  'googlesyndication.com',
  'googleadservices.com',
  'adservice.google.com',
  'adnxs.com',
  'adsrvr.org',
  'amazon-adsystem.com',
  'criteo.com',
  'criteo.net',
  'taboola.com',
  'outbrain.com',
  'popads.net',
  'propellerads.com',
  'popcash.net',
  'adsterra.com',
  'exoclick.com',
  'trafficjunky.net',
  'revcontent.com',
  'mgid.com',
  'zergnet.com',
  'adroll.com',
  'quantserve.com',
  'scorecardresearch.com',
  'moatads.com',
  'serving-sys.com',
  '2mdn.net',
  'smartadserver.com',
  'pubmatic.com',
  'rubiconproject.com',
  'openx.net',
  'casalemedia.com',
  'yieldmo.com',
  'applovin.com',
  'unityads.unity3d.com',
  'inmobi.com',
  'vungle.com',
  'chartboost.com',
  'adcolony.com',
  'onesignal.com',
  'pushwoosh.com',
};

bool isAdUrl(String url) {
  final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
  if (host.isEmpty) return false;
  final bare = host.startsWith('www.') ? host.substring(4) : host;
  for (final ad in adHosts) {
    if (bare == ad || bare.endsWith('.$ad')) return true;
  }
  return false;
}

/// A short, display-friendly form of [url] for history rows.
String prettyUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return url;
  final host = uri.host.startsWith('www.') ? uri.host.substring(4) : uri.host;
  final path = uri.path == '/' ? '' : uri.path;
  final text = '$host$path';
  return text.isEmpty ? url : text;
}
