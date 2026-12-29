import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app.dart';
import '../core/l10n.dart';
import '../core/theme.dart';
import '../data/media_store.dart';
import '../data/models.dart';
import '../data/settings.dart';
import '../services/vault_service.dart';
import '../ui/common.dart';
import 'media_viewer_page.dart';

class VaultPage extends StatefulWidget {
  const VaultPage({super.key});

  @override
  State<VaultPage> createState() => _VaultPageState();
}

class _VaultPageState extends State<VaultPage> {
  String _firstPin = '';

  Future<void> _setup(String pin) async {
    if (_firstPin.isEmpty) {
      setState(() => _firstPin = pin);
      return;
    }
    if (_firstPin != pin) {
      setState(() => _firstPin = '');
      showSnack(context, 'PINs did not match. Try again.');
      return;
    }
    await context.read<VaultService>().setPin(pin);
    if (!mounted) return;
    setState(() {
      _firstPin = '';
    });
    showSnack(context, 'Vault PIN set');
  }

  Future<void> _unlock(String pin) async {
    final vault = context.read<VaultService>();
    final result = vault.verifyPin(pin);
    if (result == PinResult.wrong) {
      HapticFeedback.mediumImpact();
      if (context.read<Settings>().breakInCapture) {
        showSnack(context, 'Failed attempt recorded');
      }
      return;
    }
    if (result == PinResult.decoy) {
      showSnack(context, 'Vault unlocked');
    }
  }

  Future<void> _openSettings() async {
    final vault = context.read<VaultService>();
    final settings = context.read<Settings>();
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: StatefulBuilder(
          builder: (context, setSheetState) => ListView(
            shrinkWrap: true,
            children: [
              SectionHeader('Vault security'),
              SectionTile(
                icon: Icons.pin_outlined,
                title: 'Change PIN',
                onTap: () async {
                  final pin = await _promptPin(context, 'New Vault PIN');
                  if (pin != null) await vault.setPin(pin);
                },
              ),
              SectionTile(
                icon: Icons.visibility_off_outlined,
                title: 'Decoy PIN',
                subtitle: vault.hasDecoyPin
                    ? 'Set'
                    : 'A second PIN that opens an empty Vault',
                onTap: () async {
                  if (vault.hasDecoyPin) {
                    await vault.clearPin(decoy: true);
                    setSheetState(() {});
                    return;
                  }
                  final pin = await _promptPin(context, 'Decoy PIN');
                  if (pin != null) await vault.setPin(pin, decoy: true);
                  setSheetState(() {});
                },
              ),
              SwitchListTile(
                secondary: const Icon(Icons.fingerprint_rounded),
                title: const Text('Biometric lock'),
                subtitle: const Text('Unlock with fingerprint or face'),
                value: vault.biometricEnabled,
                onChanged: (value) async {
                  await vault.setBiometric(value);
                  setSheetState(() {});
                },
              ),
              SwitchListTile(
                secondary: const Icon(Icons.photo_camera_front_outlined),
                title: const Text('Break-in capture'),
                subtitle: const Text('Record failed unlock attempts'),
                value: settings.breakInCapture,
                onChanged: (value) async {
                  await settings.setBreakInCapture(value);
                  setSheetState(() {});
                },
              ),
              SectionTile(
                icon: Icons.cleaning_services_outlined,
                title: 'Clear decrypted cache',
                subtitle: 'Remove temporary playback files',
                onTap: () async {
                  await vault.wipeCache();
                  if (context.mounted) showSnack(context, 'Cache cleared');
                },
              ),
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Vault files are encrypted with AES-256-GCM. The key never leaves the Android Keystore.',
                  style: TextStyle(fontSize: 12, height: 1.4),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<String?> _promptPin(BuildContext context, String title) async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          obscureText: true,
          keyboardType: TextInputType.number,
          maxLength: 8,
          decoration: const InputDecoration(hintText: '4–8 digits'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final pin = controller.text.trim();
              if (pin.length >= 4) Navigator.pop(context, pin);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    return value;
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.watch<VaultService>();
    final store = context.watch<MediaStore>();
    final l = L10n.of(context);

    if (!vault.hasPin) {
      return Scaffold(
        appBar: AppBar(title: Text(l.t('vault'))),
        body: _PinScreen(
          title: _firstPin.isEmpty ? 'Create a Vault PIN' : 'Confirm your PIN',
          subtitle: _firstPin.isEmpty
              ? 'Choose a 4–8 digit PIN. It gates an encrypted, private space.'
              : 'Enter the same PIN once more.',
          onSubmit: _setup,
          onCancel: _firstPin.isEmpty
              ? null
              : () => setState(() {
                  _firstPin = '';
                }),
        ),
      );
    }

    if (!vault.unlocked) {
      return Scaffold(
        appBar: AppBar(title: Text(l.t('vault'))),
        body: _PinScreen(
          title: l.t('vault_locked'),
          subtitle: l.t('enter_pin'),
          onSubmit: _unlock,
          biometric: vault.biometricEnabled,
          onBiometric: () async {
            final ok = await context
                .read<VaultService>()
                .unlockWithBiometrics();
            if (!ok && context.mounted)
              showSnack(context, 'Biometric unlock failed');
          },
        ),
      );
    }

    final items = vault.decoySession ? <MediaItem>[] : store.vaulted;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Text(l.t('vault')),
            const SizedBox(width: 8),
            Icon(Icons.lock_rounded, size: 16, color: AppTheme.vault),
          ],
        ),
        actions: [
          IconButton(
            tooltip: l.t('lock'),
            onPressed: () {
              context.read<VaultService>().lock();
              context.read<VaultService>().wipeCache();
            },
            icon: const Icon(Icons.lock_rounded),
          ),
          IconButton(
            tooltip: l.t('vault_settings'),
            onPressed: _openSettings,
            icon: const Icon(Icons.more_vert_rounded),
          ),
        ],
      ),
      body: items.isEmpty
          ? EmptyState(
              title: l.t('empty_vault'),
              message: l.t('empty_vault_hint'),
              asset: 'assets/svg/locked.svg',
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth > 900
                    ? 6
                    : (constraints.maxWidth > 640 ? 4 : 2);
                return GridView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10,
                    childAspectRatio: 0.78,
                  ),
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    final item = items[index];
                    void openItem() => Navigator.of(context).push(
                      MaterialPageRoute(
                        fullscreenDialog: true,
                        builder: (_) =>
                            MediaViewerPage(items: items, initialIndex: index),
                      ),
                    );
                    return Semantics(
                      button: true,
                      label:
                          '${item.title}, ${item.kind.label}, '
                          '${_size(item.sizeBytes)}',
                      onTap: openItem,
                      onLongPress: () => _itemMenu(item),
                      child: GestureDetector(
                        excludeFromSemantics: true,
                        onTap: openItem,
                        onLongPress: () => _itemMenu(item),
                        child: ExcludeSemantics(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: MediaThumb(item: item, showBadge: false),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                '${item.kind.label} · ${_size(item.sizeBytes)}',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
    );
  }

  String _size(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  Future<void> _itemMenu(MediaItem item) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.lock_open_rounded),
              title: const Text('Remove from Vault'),
              onTap: () => Navigator.pop(context, 'out'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_forever_outlined),
              title: const Text('Delete forever'),
              onTap: () => Navigator.pop(context, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    final store = context.read<MediaStore>();
    final settings = context.read<Settings>();
    if (action == 'out') {
      try {
        final freed = await context.read<VaultService>().decryptFromVault(
          item,
          settings.downloadDir,
        );
        await store.update(freed);
        if (mounted) showSnack(context, 'Removed from Vault');
      } catch (e) {
        if (mounted) showSnack(context, 'Could not decrypt this file');
      }
    } else if (action == 'delete') {
      await store.deleteForever(item);
    }
  }
}

class _PinScreen extends StatefulWidget {
  const _PinScreen({
    required this.title,
    required this.subtitle,
    required this.onSubmit,
    this.biometric = false,
    this.onBiometric,
    this.onCancel,
  });

  final String title;
  final String subtitle;
  final ValueChanged<String> onSubmit;
  final bool biometric;
  final VoidCallback? onBiometric;
  final VoidCallback? onCancel;

  @override
  State<_PinScreen> createState() => _PinScreenState();
}

class _PinScreenState extends State<_PinScreen> {
  String _pin = '';
  String? _shake;

  void _add(String digit) {
    if (_pin.length >= 8) return;
    setState(() => _pin += digit);
  }

  void _backspace() {
    if (_pin.isEmpty) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  void _submit() {
    if (_pin.length < 4) {
      setState(() => _shake = 'At least 4 digits');
      return;
    }
    widget.onSubmit(_pin);
    setState(() => _pin = '');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          children: [
            const Spacer(),
            Container(
              width: 70,
              height: 70,
              decoration: BoxDecoration(
                color: AppTheme.vault.withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.lock_rounded,
                color: AppTheme.vault,
                size: 32,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              widget.title,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              widget.subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
            const SizedBox(height: 28),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(8, (index) {
                final filled = index < _pin.length;
                return Container(
                  margin: const EdgeInsets.symmetric(horizontal: 5),
                  width: 13,
                  height: 13,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: filled
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurface.withValues(alpha: 0.15),
                  ),
                );
              }),
            ),
            const SizedBox(height: 12),
            if (_shake != null)
              Text(
                _shake!,
                style: TextStyle(fontSize: 12, color: theme.colorScheme.error),
              ),
            const Spacer(),
            _keypad(),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (widget.biometric)
                  IconButton(
                    tooltip: L10n.of(context).t('biometric'),
                    onPressed: widget.onBiometric,
                    iconSize: 30,
                    icon: const Icon(Icons.fingerprint_rounded),
                  ),
                const SizedBox(width: 12),
                FilledButton(
                  onPressed: _submit,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(140, 48),
                  ),
                  child: const Text('Unlock'),
                ),
                if (widget.onCancel != null) ...[
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: widget.onCancel,
                    child: const Text('Back'),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  Widget _keypad() {
    final theme = Theme.of(context);
    Widget key(String label, {VoidCallback? onTap, IconData? icon}) {
      return SizedBox(
        width: 74,
        height: 62,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Center(
            child: icon != null
                ? Icon(icon)
                : Text(
                    label,
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
          ),
        ),
      );
    }

    return Column(
      children: [
        for (final row in const [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9'],
        ])
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final digit in row) key(digit, onTap: () => _add(digit)),
            ],
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(width: 74, height: 62),
            key('0', onTap: () => _add('0')),
            key('', icon: Icons.backspace_outlined, onTap: _backspace),
          ],
        ),
      ],
    );
  }
}
