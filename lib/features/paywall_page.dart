import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app.dart';
import '../core/config.dart';
import '../core/theme.dart';
import '../data/settings.dart';
import '../services/pro_service.dart';

class PaywallPage extends StatefulWidget {
  const PaywallPage({super.key});

  @override
  State<PaywallPage> createState() => _PaywallPageState();
}

class _PaywallPageState extends State<PaywallPage> {
  bool _busy = false;

  Future<void> _unlock() async {
    setState(() => _busy = true);
    final pro = context.read<ProService>();
    if (pro.billingConfigured) {
      // RevenueCat call site: Purchases.purchase(...) belongs here.
      showSnack(context, 'Billing is configured but not connected in this build.');
    } else {
      await pro.unlockLocally();
      if (mounted) {
        showSnack(context, 'Pro unlocked on this device');
        Navigator.of(context).pop();
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _restore() async {
    final pro = context.read<ProService>();
    final restored = await pro.restore();
    if (!mounted) return;
    showSnack(context, restored ? 'Pro restored. Welcome back.' : 'No purchases to restore.');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pro = context.watch<ProService>();
    final settings = context.watch<Settings>();

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            expandedHeight: 230,
            pinned: true,
            backgroundColor: AppTheme.brandDeep,
            iconTheme: const IconThemeData(color: Colors.white),
            flexibleSpace: FlexibleSpaceBar(
              background: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [AppTheme.brandDeep, AppTheme.brand, Color(0xFF8E1A1A)],
                  ),
                ),
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 60, 24, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        const Icon(Icons.workspace_premium_rounded, color: Colors.white, size: 38),
                        const SizedBox(height: 10),
                        Text('redv Pro',
                            style: theme.textTheme.headlineSmall
                                ?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 6),
                        const Text('Everything unlocked, forever on this device.',
                            style: TextStyle(color: Colors.white70, fontSize: 13)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final perk in ProService.perks)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Row(
                        children: [
                          const Icon(Icons.check_circle_rounded, size: 20, color: AppTheme.brand),
                          const SizedBox(width: 10),
                          Expanded(child: Text(perk, style: const TextStyle(fontSize: 14))),
                        ],
                      ),
                    ),
                  const SizedBox(height: 14),
                  if (!pro.isPro) ...[
                    _PlanCard(
                      title: 'Monthly',
                      price: '₹99',
                      note: 'Cancel anytime',
                      onTap: _busy ? null : _unlock,
                    ),
                    _PlanCard(
                      title: 'Yearly',
                      price: '₹799',
                      note: 'Save 33% · best value',
                      highlight: true,
                      onTap: _busy ? null : _unlock,
                    ),
                    _PlanCard(
                      title: 'Lifetime',
                      price: '₹1,999',
                      note: 'One payment, yours forever',
                      onTap: _busy ? null : _unlock,
                    ),
                    if (!pro.billingConfigured)
                      Container(
                        margin: const EdgeInsets.only(top: 10),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Test build', style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
                            const SizedBox(height: 4),
                            Text(
                              'Billing is not configured (no RevenueCat key). Unlocking here flips the local entitlement so every Pro feature can be tested.',
                              style: TextStyle(fontSize: 11, height: 1.4, color: theme.colorScheme.onSurface.withValues(alpha: 0.6)),
                            ),
                          ],
                        ),
                      ),
                  ] else
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppTheme.brand.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.verified_rounded, color: AppTheme.brand),
                          const SizedBox(width: 10),
                          const Expanded(child: Text('Pro is active', style: TextStyle(fontWeight: FontWeight.w600))),
                          TextButton(
                            onPressed: () async {
                              await context.read<ProService>().revokeLocal();
                              if (context.mounted) Navigator.of(context).pop();
                            },
                            child: const Text('Turn off'),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 18),
                  Center(
                    child: TextButton(
                      onPressed: _restore,
                      child: const Text('Restore purchases'),
                    ),
                  ),
                  Center(
                    child: Text(
                      AppConfig.hasBilling
                          ? 'Billed through Google Play. Renews automatically until cancelled.'
                          : 'Billing is disabled in this build. Purchases are simulated locally.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 10, color: theme.colorScheme.onSurface.withValues(alpha: 0.4)),
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (settings.pro)
                    const Center(
                      child: Text('Thanks for supporting redv.', style: TextStyle(fontSize: 11)),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.title,
    required this.price,
    required this.note,
    this.highlight = false,
    this.onTap,
  });

  final String title;
  final String price;
  final String note;
  final bool highlight;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: highlight ? AppTheme.brand.withValues(alpha: 0.08) : theme.cardColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: highlight ? AppTheme.brand : theme.dividerColor,
            width: highlight ? 1.6 : 1,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                          if (highlight) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppTheme.brand,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Text('BEST',
                                  style: TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w700)),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(note, style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurface.withValues(alpha: 0.55))),
                    ],
                  ),
                ),
                Text(price, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
