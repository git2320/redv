import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app.dart';
import '../core/utils.dart';
import '../data/media_store.dart';
import '../data/models.dart';
import '../ui/common.dart';

/// Finds visually identical downloads by hashing a sample of each file.
class DuplicatesPage extends StatefulWidget {
  const DuplicatesPage({super.key});

  @override
  State<DuplicatesPage> createState() => _DuplicatesPageState();
}

class _DuplicatesPageState extends State<DuplicatesPage> {
  bool _scanning = false;
  int _scanned = 0;
  int _total = 0;
  List<List<MediaItem>> _groups = const [];
  final Set<int> _removeIds = {};

  /// One copy in every group is kept, so these are the removable extras.
  List<MediaItem> get _extras => [
        for (final group in _groups)
          for (var i = 1; i < group.length; i++) group[i],
      ];

  bool get _allSelected =>
      _extras.isNotEmpty && _extras.every((e) => _removeIds.contains(e.id));

  void _toggleSelectAll() {
    setState(() {
      if (_allSelected) {
        _removeIds.clear();
      } else {
        _removeIds
          ..clear()
          ..addAll(_extras.map((e) => e.id!));
      }
    });
  }

  void _selectGroup(List<MediaItem> group) {
    setState(() {
      for (var i = 1; i < group.length; i++) {
        _removeIds.add(group[i].id!);
      }
    });
  }

  void _clearGroup(List<MediaItem> group) {
    setState(() {
      for (var i = 1; i < group.length; i++) {
        _removeIds.remove(group[i].id);
      }
    });
  }

  Future<void> _scan() async {
    final store = context.read<MediaStore>();
    final candidates = store.all
        .where((e) => !e.vaulted && !e.isTrashed && File(e.path).existsSync())
        .toList();
    setState(() {
      _scanning = true;
      _scanned = 0;
      _total = candidates.length;
      _groups = const [];
      _removeIds.clear();
    });

    final byHash = <String, List<MediaItem>>{};
    for (final item in candidates) {
      try {
        final hash = await _sampleHash(File(item.path));
        byHash.putIfAbsent(hash, () => []).add(item);
      } catch (_) {}
      if (!mounted) return;
      setState(() => _scanned++);
    }

    final groups = byHash.values.where((e) => e.length > 1).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    if (!mounted) return;
    setState(() {
      _groups = groups;
      _scanning = false;
    });
  }

  Future<String> _sampleHash(File file) async {
    final length = await file.length();
    final take = math.min(2 * 1024 * 1024, length);
    final raf = await file.open();
    try {
      final head = await raf.read(take);
      Uint8List tail = Uint8List(0);
      if (length > take) {
        await raf.setPosition(length - take);
        tail = await raf.read(take);
      }
      final builder = BytesBuilder()
        ..add(head)
        ..add(tail)
        ..add(utf8.encode(length.toString()));
      return sha256.convert(builder.takeBytes()).toString();
    } finally {
      await raf.close();
    }
  }

  Future<void> _deleteSelected() async {
    if (_removeIds.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove duplicates?'),
        content: Text(
          '${_removeIds.length} item(s) will be moved to Trash. The first copy in '
          'each group is kept.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
        ],
      ),
    );
    if (confirmed != true) return;
    final store = context.read<MediaStore>();
    for (final item in store.all.where((e) => _removeIds.contains(e.id)).toList()) {
      await store.moveToTrash(item);
    }
    _removeIds.clear();
    await _scan();
    if (mounted) showSnack(context, 'Duplicates moved to Trash');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Duplicate finder'),
        actions: [
          if (_groups.isNotEmpty) ...[
            IconButton(
              tooltip: _allSelected ? 'Deselect all' : 'Select all duplicates',
              onPressed: _toggleSelectAll,
              icon: Icon(
                _allSelected ? Icons.deselect_rounded : Icons.select_all_rounded,
              ),
            ),
            IconButton(
              tooltip: 'Remove selected',
              onPressed: _removeIds.isEmpty ? null : _deleteSelected,
              icon: Badge(
                isLabelVisible: _removeIds.isNotEmpty,
                label: Text('${_removeIds.length}'),
                child: const Icon(Icons.delete_outline_rounded),
              ),
            ),
          ],
        ],
      ),
      body: _scanning
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(
                      value: _total == 0 ? null : _scanned / _total,
                    ),
                    const SizedBox(height: 16),
                    Text('Checking $_scanned of $_total files…'),
                  ],
                ),
              ),
            )
          : _groups.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.content_copy_outlined,
                            size: 48, color: theme.colorScheme.primary),
                        const SizedBox(height: 16),
                        Text(
                          _total == 0 ? 'Scan your library to find duplicates.' : 'No duplicates found.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _scan,
                          icon: const Icon(Icons.search_rounded),
                          label: const Text('Scan library'),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 90),
                  itemCount: _groups.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                        child: Text(
                          '${_extras.length} duplicate file(s) in '
                          '${_groups.length} group(s) · '
                          '${_removeIds.length} selected',
                          style: TextStyle(
                            fontSize: 12,
                            color: theme.colorScheme.onSurface
                                .withValues(alpha: 0.7),
                          ),
                        ),
                      );
                    }
                    final group = _groups[index - 1];
                    final selected = group
                        .skip(1)
                        .every((e) => _removeIds.contains(e.id));
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${group.length} copies · '
                                    '${formatBytes(group.first.sizeBytes)}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                TextButton(
                                  onPressed: selected
                                      ? () => _clearGroup(group)
                                      : () => _selectGroup(group),
                                  child: Text(
                                    selected ? 'Deselect' : 'Select all',
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            for (var i = 0; i < group.length; i++)
                              _row(group[i], keep: i == 0),
                          ],
                        ),
                      ),
                    );
                  },
                ),
      floatingActionButton: _scanning
          ? null
          : FloatingActionButton.extended(
              onPressed: _scan,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Rescan'),
            ),
    );
  }

  Widget _row(MediaItem item, {required bool keep}) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: SizedBox(width: 44, height: 44, child: MediaThumb(item: item, showBadge: false)),
      title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(keep ? 'Keep this copy' : formatDate(item.createdAt)),
      trailing: keep
          ? const Icon(Icons.verified_rounded, color: Colors.green)
          : Checkbox(
              value: _removeIds.contains(item.id),
              onChanged: (value) => setState(() {
                if (value == true) {
                  _removeIds.add(item.id!);
                } else {
                  _removeIds.remove(item.id);
                }
              }),
            ),
    );
  }
}
