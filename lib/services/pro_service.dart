import 'package:flutter/foundation.dart';

import '../core/config.dart';
import '../data/settings.dart';

/// Entitlement surface. With a RevenueCat key configured the real SDK can be
/// wired in here; without one, the build exposes a local unlock for testing.
class ProService extends ChangeNotifier {
  ProService(this.settings);
  final Settings settings;

  bool get isPro => settings.pro;
  bool get billingConfigured => AppConfig.hasBilling;

  Future<bool> unlockLocally() async {
    await settings.setPro(true);
    notifyListeners();
    return true;
  }

  Future<bool> restore() async {
    // A real build asks RevenueCat first; the local flag is the fallback.
    if (settings.pro) return true;
    return false;
  }

  Future<void> revokeLocal() async {
    await settings.setPro(false);
    notifyListeners();
  }

  static const perks = <String>[
    'Queue whole link lists and subreddit feeds',
    'Up to 3 downloads at the same time',
    'Cloud backup to your own Google Drive',
    'Vault extras and priority conversions',
    'Support independent development',
  ];
}
