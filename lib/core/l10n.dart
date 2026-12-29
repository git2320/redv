import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

/// Lightweight localization. English is the source of truth; every other
/// language falls back to it when a key is missing.
class L10n {
  const L10n(this.languageCode);
  final String languageCode;

  static L10n of(BuildContext context) =>
      Localizations.of<L10n>(context, L10n) ?? const L10n('en');

  String t(String key) => _tables[languageCode]?[key] ?? _en[key] ?? key;

  static const supportedLocales = <Locale>[
    Locale('en'),
    Locale('hi'),
    Locale('bn'),
    Locale('gu'),
    Locale('kn'),
    Locale('mr'),
    Locale('ta'),
    Locale('te'),
  ];

  static const languageNames = <String, String>{
    'en': 'English',
    'hi': 'हिन्दी',
    'bn': 'বাংলা',
    'gu': 'ગુજરાતી',
    'kn': 'ಕನ್ನಡ',
    'mr': 'मराठी',
    'ta': 'தமிழ்',
    'te': 'తెలుగు',
  };

  static const _en = <String, String>{
    'library': 'Library',
    'browser': 'Browser',
    'queue': 'Queue',
    'tools': 'Tools',
    'vault': 'Vault',
    'settings': 'Settings',
    'search': 'Search library',
    'clear_search': 'Clear search',
    'exit_selection': 'Exit selection',
    'delete_collection': 'Delete collection',
    'filters': 'Filters',
    'more_options': 'More options',
    'remove': 'Remove',
    'resolving': 'Resolving link',
    'retrying_automatically': 'Retrying automatically',
    'vault_settings': 'Vault settings',
    'lock': 'Lock',
    'add': 'Add link',
    'paste_link': 'Paste a Reddit, X or media link',
    'download': 'Download',
    'cancel': 'Cancel',
    'retry': 'Retry',
    'delete': 'Delete',
    'delete_forever': 'Delete forever',
    'delete_forever_confirm': 'Delete forever?',
    'restore': 'Restore',
    'empty_trash': 'Empty trash',
    'move': 'Move',
    'share': 'Share',
    'open': 'Open',
    'export': 'Export',
    'rename': 'Rename',
    'select': 'Select',
    'select_all': 'Select all',
    'done': 'Done',
    'empty_library': 'Your library is empty',
    'empty_library_hint':
        'Paste a Reddit, X or Pinterest post, or a direct media link, to save it here.',
    'empty_queue': 'Nothing in the queue',
    'empty_queue_hint': 'Downloads you start will show their progress here.',
    'empty_vault': 'Your vault is empty',
    'empty_vault_hint':
        'Move private media into the vault. It stays encrypted on this device.',
    'collections': 'Collections',
    'tags': 'Tags',
    'new_collection': 'New collection',
    'collection_name': 'Collection name',
    'no_collection': 'No collection',
    'all': 'All',
    'active': 'Active',
    'videos': 'Videos',
    'images': 'Images',
    'gifs': 'GIFs',
    'audio': 'Audio',
    'sort': 'Sort',
    'newest': 'Newest first',
    'oldest': 'Oldest first',
    'largest': 'Largest first',
    'name': 'Name',
    'downloading': 'Downloading',
    'processing': 'Processing',
    'queued': 'Queued',
    'failed': 'Failed',
    'unavailable': 'Unavailable',
    'retry_all_failed': 'Retry all failed',
    'clear_finished': 'Clear finished',
    'download_history': 'Download history',
    'clear_history': 'Clear history',
    'empty_history': 'No download history yet',
    'empty_history_hint':
        'Finished, failed and canceled downloads will be listed here.',
    'retry_download': 'Retry download',
    'remove_from_history': 'Remove from history',
    'clear_history_confirm': 'Clear download history?',
    'clear_history_body':
        'This removes the history list only. Your downloaded files stay in the library.',
    'canceled': 'Canceled',
    'saved_to_library': 'Saved to library',
    'saved_via_reddit_preview': 'Saved via Reddit preview',
    'completed': 'Completed',
    'download_failed': 'Download failed',
    'delete_confirm': 'Delete this item?',
    'delete_confirm_body':
        'The file will be moved to Trash. You can restore it later.',
    'trash': 'Trash',
    'trash_empty': 'Trash is empty',
    'settings_appearance': 'Appearance',
    'settings_downloads': 'Downloads',
    'settings_library': 'Library',
    'settings_privacy': 'Privacy & vault',
    'settings_backup': 'Backup',
    'settings_about': 'About',
    'theme': 'Theme',
    'theme_system': 'System',
    'theme_light': 'Light',
    'theme_dark': 'Dark',
    'language': 'App language',
    'download_folder': 'Download folder',
    'choose_folder': 'Choose folder',
    'wifi_only': 'Wi-Fi only',
    'wifi_only_sub': 'Pause downloads on mobile data',
    'highest_quality': 'Highest quality',
    'highest_quality_sub':
        'Pick the best video and audio stream for every download',
    'auto_backup': 'Automatic backup',
    'auto_backup_sub': 'Back up automatically after library changes',
    'backup_now': 'Back up now',
    'restore_backup': 'Restore backup',
    'vault_locked': 'Vault is locked',
    'vault_unlock': 'Unlock',
    'enter_pin': 'Enter your Vault PIN',
    'set_pin': 'Set your Vault PIN',
    'change_pin': 'Change PIN',
    'decoy_pin': 'Decoy PIN',
    'decoy_pin_sub':
        'A second PIN that opens an empty Vault instead of your real one.',
    'biometric': 'Biometric lock',
    'biometric_sub': 'Unlock the vault with your fingerprint or face',
    'breakin': 'Break-in capture',
    'breakin_sub': 'Take a front-camera photo after a failed unlock attempt',
    'move_to_vault': 'Move to Vault',
    'remove_from_vault': 'Remove from Vault',
    'vault_notes':
        'Vault files are encrypted with a key held in the Android Keystore.',
    'about': 'About redv',
    'version': 'Version',
    'privacy_policy': 'Privacy policy',
    'terms': 'Terms of use',
    'licenses': 'Open source licenses',
    'sunset_title': 'About the Reddit sunset',
    'sunset_body':
        'Paste a Reddit, X or Pinterest post, or any direct media link. Connect Reddit, X or Pinterest in Settings to import media from your account.',
    'tools_title': 'Convert, compress, trim',
    'tools_sub': 'Extract audio, convert, compress or trim',
    'tool_mp3': 'Extract audio (MP3)',
    'tool_mp3_sub': 'Save the soundtrack of a video as MP3',
    'tool_compress': 'Compress for sharing',
    'tool_compress_sub': 'Shrink a video without visible quality loss',
    'tool_trim': 'Trim video',
    'tool_trim_sub': 'Cut a clip to the exact seconds you want',
    'tool_gif': 'Convert GIF to MP4',
    'tool_gif_sub': 'Turn a GIF into a video you can share',
    'tool_convert': 'Convert video',
    'tool_convert_sub': 'Rewrap or re-encode a video to MP4',
    'pick_file': 'Pick a file',
    'quality': 'Quality',
    'start': 'Start',
    'working': 'Working…',
    'tool_done': 'Saved to your library',
    'tool_failed': 'Conversion failed',
    'add_link_title': 'Add media',
    'download_started': 'Added to queue',
    'already_saved': 'Already in your library or queue.',
    'not_a_link':
        'Paste a Reddit, X or Pinterest post, or a direct media link.',
    'reddit_failed':
        'Could not reach Reddit for this link. Check your connection and try again.',
    'settled': 'Finished',
    'items': 'items',
  };

  static const _hi = <String, String>{
    'library': 'लाइब्रेरी',
    'queue': 'कतार',
    'tools': 'टूल्स',
    'vault': 'वॉल्ट',
    'settings': 'सेटिंग्स',
    'search': 'लाइब्रेरी खोजें',
    'add': 'लिंक जोड़ें',
    'paste_link': 'Reddit, X, Pinterest या मीडिया लिंक चिपकाएँ',
    'download': 'डाउनलोड',
    'cancel': 'रद्द करें',
    'retry': 'दोबारा कोशिश',
    'delete': 'हटाएँ',
    'share': 'साझा करें',
    'open': 'खोलें',
    'select': 'चुनें',
    'done': 'हो गया',
    'empty_library': 'आपकी लाइब्रेरी खाली है',
    'empty_library_hint':
        'Reddit, X या Pinterest पोस्ट, या सीधा मीडिया लिंक चिपकाएँ।',
    'empty_queue': 'कतार खाली है',
    'videos': 'वीडियो',
    'images': 'तस्वीरें',
    'gifs': 'जीआईएफ',
    'audio': 'ऑडियो',
    'settings_appearance': 'रूप',
    'settings_downloads': 'डाउनलोड',
    'settings_library': 'लाइब्रेरी',
    'settings_privacy': 'गोपनीयता और वॉल्ट',
    'settings_backup': 'बैकअप',
    'settings_about': 'ऐप के बारे में',
    'theme': 'थीम',
    'language': 'ऐप भाषा',
    'download_folder': 'डाउनलोड फ़ोल्डर',
    'wifi_only': 'केवल Wi-Fi',
    'vault_locked': 'वॉल्ट लॉक है',
    'enter_pin': 'वॉल्ट PIN डालें',
    'about': 'redv के बारे में',
  };

  static const _tables = <String, Map<String, String>>{'en': _en, 'hi': _hi};
}

class L10nDelegate extends LocalizationsDelegate<L10n> {
  const L10nDelegate();

  @override
  bool isSupported(Locale locale) =>
      L10n.supportedLocales.any((l) => l.languageCode == locale.languageCode);

  @override
  Future<L10n> load(Locale locale) async => L10n(locale.languageCode);

  @override
  bool shouldReload(L10nDelegate old) => false;
}

const appLocalizationsDelegates = <LocalizationsDelegate<dynamic>>[
  L10nDelegate(),
  GlobalMaterialLocalizations.delegate,
  GlobalWidgetsLocalizations.delegate,
  GlobalCupertinoLocalizations.delegate,
];
