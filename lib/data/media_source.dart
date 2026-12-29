import 'models.dart';

/// Where a library item was downloaded from.
enum MediaSource { reddit, x, pinterest, other }

/// Works out the source platform from the post/page URL and media CDN hosts.
///
/// `sourceUrl` is the post/page that linked to the file, `mediaUrl` is the
/// canonical direct file, and Reddit items also carry their subreddit. Any of
/// them is enough, which keeps items imported before a field existed correct.
MediaSource mediaSourceOf(MediaItem item) {
  for (final raw in [item.sourceUrl, item.mediaUrl]) {
    if (raw == null || raw.trim().isEmpty) continue;
    final host = Uri.tryParse(raw.trim())?.host.toLowerCase() ?? '';
    if (host.isEmpty) continue;
    if (_isRedditHost(host)) return MediaSource.reddit;
    if (_isXHost(host)) return MediaSource.x;
    if (_isPinterestHost(host)) return MediaSource.pinterest;
  }
  if ((item.subreddit ?? '').trim().isNotEmpty) return MediaSource.reddit;
  return MediaSource.other;
}

bool _isRedditHost(String host) {
  const exact = {
    'reddit.com',
    'redd.it',
    'redditmedia.com',
    'redditstatic.com',
  };
  const suffixes = [
    '.reddit.com',
    '.redd.it',
    '.redditmedia.com',
    '.redditstatic.com',
    '.redditusercontent.com',
  ];
  if (exact.contains(host)) return true;
  return suffixes.any(host.endsWith);
}

bool _isXHost(String host) {
  const exact = {'x.com', 'twitter.com', 'twimg.com', 't.co'};
  const suffixes = [
    '.x.com',
    '.twitter.com',
    '.twimg.com',
    '.twitterusercontent.com',
  ];
  if (exact.contains(host)) return true;
  return suffixes.any(host.endsWith);
}

bool _isPinterestHost(String host) {
  const exact = {'pinterest.com', 'pin.it', 'pinimg.com'};
  if (exact.contains(host)) return true;
  if (host.endsWith('.pinterest.com')) return true;
  if (host.contains('pinterest.')) return true;
  return host.endsWith('.pinimg.com');
}

/// True when [filter] is an empty/"all" filter or matches the item's source.
bool matchesSourceFilter(MediaItem item, String filter) {
  return switch (filter) {
    'reddit' => mediaSourceOf(item) == MediaSource.reddit,
    'x' => mediaSourceOf(item) == MediaSource.x,
    'pinterest' => mediaSourceOf(item) == MediaSource.pinterest,
    _ => true,
  };
}

/// Matches one of the Library top tabs: `all`, `video`, `reddit`, `x` or
/// `pinterest`. The Video tab shows downloaded video files from any source.
bool matchesLibraryTab(MediaItem item, String tab) {
  return switch (tab) {
    'video' => item.kind == MediaKind.video,
    'reddit' || 'x' || 'pinterest' => matchesSourceFilter(item, tab),
    _ => true,
  };
}
