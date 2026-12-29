import 'package:flutter_test/flutter_test.dart';
import 'package:redv/core/l10n.dart';

void main() {
  test('every supported language covers all English strings', () {
    final keys = L10n.english.keys.toSet();
    for (final locale in L10n.supportedLocales) {
      final code = locale.languageCode;
      final table = L10n.tableFor(code);
      expect(table, isNotNull, reason: 'Missing table for $code');
      expect(table!.keys.toSet(), keys, reason: 'Keys differ for $code');
      for (final entry in table.entries) {
        expect(
          entry.value.trim(),
          isNotEmpty,
          reason: 'Empty translation for ${entry.key} in $code',
        );
      }
      expect(L10n.languageNames[code], isNotEmpty);
    }
  });

  test('translations are used for non-English locales', () {
    final l = L10n('hi');
    expect(l.t('download_history'), 'डाउनलोड इतिहास');
    expect(l.t('retrying_automatically'), 'स्वतः दोबारा कोशिश');
    expect(const L10n('bn').t('download_history'), 'ডাউনলোড ইতিহাস');
    expect(const L10n('ta').t('download_history'), 'பதிவிறக்க வரலாறு');
  });
}
