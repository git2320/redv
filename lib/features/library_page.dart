import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../app.dart';
import '../core/l10n.dart';
import '../core/utils.dart';
import '../data/media_store.dart';
import '../data/models.dart';
import '../data/settings.dart';
import '../services/vault_service.dart';
import '../ui/common.dart';
import 'media_viewer_page.dart';

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final _searchController = TextEditingController();
  String _query = '';
  String _filter = 'all';
  int? _collectionId;
  bool _searching = false;
  bool _selecting = false;
  final Set<int> _selected = {};

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<MediaItem> _visible(List<MediaItem> source) {
    var items = source.where((e) => !e.vaulted && !e.isTrashed);
    if (_query.isNotEmpty) {
      final q = _query.toLowerCase();
      items = items.where((e) =>
          e.title.toLowerCase().contains(q) ||
          (e.subreddit?.toLowerCase().contains(q) ?? false) ||
          e.tags.toLowerCase().contains(q));
    }
    if (_filter == 'video') items = items.where((e) => e.kind == MediaKind.video);
    if (_filter == 'image') items = items.where((e) => e.kind == MediaKind.image);
    if (_filter == 'gif') items = items.where((e) => e.kind == MediaKind.gif);
    if (_filter == 'audio') items = items.where((e) => e.kind == MediaKind.audio);
    if (_collectionId != null) items = items.where((e) => e.collectionId == _collectionId);

    final list = items.toList();
    final sort = context.read<Settings>().sort;
    switch (sort) {
      case 'oldest':
        list.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      case 'largest':
        list.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
      case 'name':
        list.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      default:
        list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    }
    return list;
  }

  void _toggleSelection(MediaItem item) {
    final id = item.id;
    if (id == null) return;
    setState(() {
      _selecting = true;
      if (!_selected.remove(id)) _selected.add(id);
      if (_selected.isEmpty) _selecting = false;
    });
  }

  void _exitSelection() => setState(() {
        _selecting = false;
        _selected.clear();
      });

  List<MediaItem> get _selectedItems =>
      context.read<MediaStore>().library.where((e) => _selected.contains(e.id)).toList();

  Future<void> _shareSelected() async {
    final files = _selectedItems.map((e) => XFile(e.path)).where((f) => File(f.path).existsSync()).toList();
    if (files.isNotEmpty) {
      await SharePlus.instance.share(ShareParams(files: files));
    }
    _exitSelection();
  }

  Future<void> _addToCollection() async {
    final store = context.read<MediaStore>();
    final choice = await showModalBottomSheet<Collection?>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.inbox_outlined),
              title: const Text('No collection'),
              onTap: () => Navigator.pop(context, null),
            ),
            for (final collection in store.collections)
              ListTile(
                leading: Icon(Icons.folder_rounded, color: Color(collection.color)),
                title: Text(collection.name),
                onTap: () => Navigator.pop(context, collection),
              ),
            ListTile(
              leading: const Icon(Icons.create_new_folder_outlined),
              title: const Text('New collection'),
              onTap: () async {
                Navigator.pop(context);
                final name = await promptText(context, title: 'New collection');
                if (name != null && name.isNotEmpty) {
                  final created = await store.addCollection(name, 0xFFD62828);
                  await store.setCollection(_selectedItems, created);
                }
              },
            ),
          ],
        ),
      ),
    );
    if (choice != null) await store.setCollection(_selectedItems, choice);
    _exitSelection();
  }

  Future<void> _tagSelected() async {
    final value = await promptText(context, title: 'Tags', hint: 'comma, separated');
    if (value == null) return;
    await context.read<MediaStore>().setTags(_selectedItems, value);
    _exitSelection();
  }

  Future<void> _moveSelectedToVault() async {
    final vault = context.read<VaultService>();
    final store = context.read<MediaStore>();
    if (!vault.hasPin) {
      showSnack(context, 'Set a Vault PIN first, in the Vault tab.');
      _exitSelection();
      return;
    }
    final items = _selectedItems;
    for (final item in items) {
      try {
        final secured = await vault.encryptIntoVault(item);
        await store.update(secured);
      } catch (e) {
        showSnack(context, 'Could not move ${item.title}');
      }
    }
    showSnack(context, 'Moved to Vault');
    _exitSelection();
  }

  Future<void> _deleteSelected() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Move to Trash?'),
        content: const Text('The files stay recoverable from Trash until you empty it.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Move to Trash')),
        ],
      ),
    );
    if (confirmed != true) return;
    final store = context.read<MediaStore>();
    for (final item in _selectedItems) {
      await store.moveToTrash(item);
    }
    _exitSelection();
  }

  Future<void> _showSort() async {
    final settings = context.read<Settings>();
    final value = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final entry in const {
              'newest': 'Newest first',
              'oldest': 'Oldest first',
              'largest': 'Largest first',
              'name': 'Name',
            }.entries)
              RadioListTile<String>(
                value: entry.key,
                groupValue: settings.sort,
                title: Text(entry.value),
                onChanged: (value) => Navigator.pop(context, value),
              ),
          ],
        ),
      ),
    );
    if (value != null) await settings.setSort(value);
  }

  @override
  Widget build(BuildContext context) {
    final l = L10n.of(context);
    final store = context.watch<MediaStore>();
    final items = _visible(store.library);

    return Scaffold(
      appBar: AppBar(
        title: _selecting ? Text('${_selected.length} selected') : Text(l.t('library')),
        leading: _selecting
            ? IconButton(onPressed: _exitSelection, icon: const Icon(Icons.close_rounded))
            : null,
        actions: _selecting
            ? [
                IconButton(onPressed: _addToCollection, tooltip: l.t('collections'), icon: const Icon(Icons.folder_outlined)),
                IconButton(onPressed: _tagSelected, tooltip: l.t('tags'), icon: const Icon(Icons.sell_outlined)),
                IconButton(onPressed: _shareSelected, tooltip: l.t('share'), icon: const Icon(Icons.ios_share_rounded)),
                IconButton(onPressed: _moveSelectedToVault, tooltip: l.t('vault'), icon: const Icon(Icons.lock_outline_rounded)),
                IconButton(onPressed: _deleteSelected, tooltip: l.t('delete'), icon: const Icon(Icons.delete_outline_rounded)),
              ]
            : [
                IconButton(onPressed: () => setState(() => _searching = !_searching), icon: const Icon(Icons.search_rounded)),
                PopupMenuButton<String>(
                  onSelected: (value) async {
                    if (value == 'sort') {
                      await _showSort();
                    } else if (value == 'trash') {
                      await pushPage(context, const TrashPage());
                    } else if (value == 'tags') {
                      await _showTagFilter();
                    }
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem(value: 'sort', child: Text('Sort')),
                    PopupMenuItem(value: 'tags', child: Text('Tags')),
                    PopupMenuItem(value: 'trash', child: Text('Trash')),
                  ],
                ),
              ],
      ),
      body: Column(
        children: [
          if (_searching)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                controller: _searchController,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: l.t('search'),
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => setState(() {
                      _searchController.clear();
                      _query = '';
                    }),
                  ),
                ),
                onChanged: (value) => setState(() => _query = value),
              ),
            ),
          _filterRow(store),
          Expanded(
            child: items.isEmpty
                ? EmptyState(
                    title: l.t('empty_library'),
                    message: l.t('empty_library_hint'),
                    asset: 'assets/svg/empty.svg',
                  )
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final columns = constraints.maxWidth > 900
                          ? 6
                          : constraints.maxWidth > 640
                              ? 4
                              : 2;
                      return GridView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: columns,
                          crossAxisSpacing: 10,
                          mainAxisSpacing: 10,
                          childAspectRatio: 0.78,
                        ),
                        itemCount: items.length,
                        itemBuilder: (context, index) {
                          final item = items[index];
                          final selected = _selected.contains(item.id);
                          return GestureDetector(
                            onTap: () {
                              if (_selecting) {
                                _toggleSelection(item);
                              } else {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    fullscreenDialog: true,
                                    builder: (_) => MediaViewerPage(
                                      items: items,
                                      initialIndex: index,
                                    ),
                                  ),
                                );
                              }
                            },
                            onLongPress: () => _toggleSelection(item),
                            child: Stack(
                              children: [
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Container(
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(14),
                                          border: selected
                                              ? Border.all(color: Theme.of(context).colorScheme.primary, width: 2.5)
                                              : null,
                                        ),
                                        child: MediaThumb(item: item),
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      item.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                    ),
                                    Text(
                                      '${item.kind.label} · ${formatBytes(item.sizeBytes)}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5),
                                      ),
                                    ),
                                  ],
                                ),
                                if (selected)
                                  const Positioned(
                                    right: 6,
                                    top: 6,
                                    child: CircleAvatar(radius: 11, child: Icon(Icons.check_rounded, size: 14)),
                                  ),
                              ],
                            ),
                          );
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _filterRow(MediaStore store) {
    final l = L10n.of(context);
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          for (final entry in {
            'all': l.t('all'),
            'video': l.t('videos'),
            'image': l.t('images'),
            'gif': l.t('gifs'),
            'audio': l.t('audio'),
          }.entries)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(entry.value),
                selected: _filter == entry.key && _collectionId == null,
                onSelected: (_) => setState(() {
                  _filter = entry.key;
                  _collectionId = null;
                }),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              avatar: const Icon(Icons.folder_rounded, size: 16),
              label: Text('${l.t('collections')}${store.collections.isEmpty ? '' : ' (${store.collections.length})'}'),
              selected: _collectionId != null,
              onSelected: (_) => _pickCollectionFilter(store),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pickCollectionFilter(MediaStore store) async {
    if (store.collections.isEmpty) {
      final name = await promptText(context, title: 'New collection');
      if (name != null && name.isNotEmpty) {
        await store.addCollection(name, 0xFFD62828);
      }
      return;
    }
    final choice = await showModalBottomSheet<Object?>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.clear_rounded),
              title: const Text('All collections'),
              onTap: () => Navigator.pop(context, 'all'),
            ),
            for (final collection in store.collections)
              ListTile(
                leading: Icon(Icons.folder_rounded, color: Color(collection.color)),
                title: Text('${collection.name} · ${store.library.where((e) => e.collectionId == collection.id).length}'),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline_rounded),
                  onPressed: () async {
                    Navigator.pop(context);
                    await store.deleteCollection(collection);
                  },
                ),
                onTap: () => Navigator.pop(context, collection),
              ),
          ],
        ),
      ),
    );
    if (choice is Collection) setState(() => _collectionId = choice.id);
    if (choice == 'all') setState(() => _collectionId = null);
  }

  Future<void> _showTagFilter() async {
    final tags = context.read<MediaStore>().allTags.toList();
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: tags.isEmpty
            ? const Padding(padding: EdgeInsets.all(24), child: Text('No tags yet. Select items to add tags.'))
            : Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final tag in tags)
                    ActionChip(
                      label: Text(tag),
                      onPressed: () {
                        Navigator.pop(context);
                        setState(() => _query = tag);
                      },
                    ),
                ],
              ),
      ),
    );
  }
}

class TrashPage extends StatelessWidget {
  const TrashPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<MediaStore>();
    final items = store.trashed;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Trash'),
        actions: [
          if (items.isNotEmpty)
            IconButton(
              tooltip: 'Empty trash',
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('Delete forever?'),
                    content: const Text('This cannot be undone.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                      FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
                    ],
                  ),
                );
                if (ok == true) await store.emptyTrash();
              },
              icon: const Icon(Icons.delete_sweep_outlined),
            ),
        ],
      ),
      body: items.isEmpty
          ? const EmptyState(title: 'Trash is empty', message: 'Deleted items stay here until you empty the trash.')
          : ListView.builder(
              itemCount: items.length,
              itemBuilder: (context, index) {
                final item = items[index];
                return ListTile(
                  leading: SizedBox(width: 52, height: 52, child: MediaThumb(item: item, showBadge: false)),
                  title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${item.kind.label} · ${formatBytes(item.sizeBytes)}'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.restore_rounded),
                        onPressed: () => store.restore(item),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_forever_outlined),
                        onPressed: () => store.deleteForever(item),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}
