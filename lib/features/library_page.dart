import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../app.dart';
import '../core/l10n.dart';
import '../core/utils.dart';
import '../data/media_source.dart';
import '../data/media_store.dart';
import '../data/models.dart';
import '../data/settings.dart';
import '../reddit/link_parser.dart';
import '../services/thumbnail_service.dart';
import '../services/vault_service.dart';
import '../ui/common.dart';
import 'duplicates_page.dart';
import 'media_viewer_page.dart';

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage>
    with SingleTickerProviderStateMixin {
  final _searchController = TextEditingController();
  late final TabController _tabController;
  int _lastTab = 0;
  String _query = '';
  String _filter = 'all';
  int? _collectionId;
  String _subreddit = '';
  DateTime? _from;
  DateTime? _to;
  String _sizeBucket = 'any';
  String _durationBucket = 'any';
  String _resolution = 'any';
  bool _searching = false;
  bool _selecting = false;
  final Set<int> _selected = {};

  static const _tabs = ['all', 'video', 'reddit', 'x', 'pinterest'];
  String get _tab => _tabs[_tabController.index];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: _tabs.length, vsync: this);
    _tabController.addListener(() {
      if (_tabController.index == _lastTab) return;
      _lastTab = _tabController.index;
      if (mounted) setState(() => _collectionId = null);
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  bool get _hasAdvanced =>
      _filter != 'all' ||
      _subreddit.isNotEmpty ||
      _from != null ||
      _sizeBucket != 'any' ||
      _durationBucket != 'any' ||
      _resolution != 'any';

  List<MediaItem> _visible(List<MediaItem> source) {
    var items = source.where((e) => !e.vaulted && !e.isTrashed);
    if (_query.isNotEmpty) {
      final q = _query.toLowerCase();
      items = items.where(
        (e) =>
            e.title.toLowerCase().contains(q) ||
            (e.subreddit?.toLowerCase().contains(q) ?? false) ||
            e.tags.toLowerCase().contains(q),
      );
    }
    items = items.where((e) => matchesLibraryTab(e, _tab));
    if (_filter == 'video')
      items = items.where((e) => e.kind == MediaKind.video);
    if (_filter == 'image')
      items = items.where((e) => e.kind == MediaKind.image);
    if (_filter == 'gif') items = items.where((e) => e.kind == MediaKind.gif);
    if (_filter == 'audio')
      items = items.where((e) => e.kind == MediaKind.audio);
    if (_collectionId != null)
      items = items.where((e) => e.collectionId == _collectionId);
    if (_subreddit.isNotEmpty) {
      final sub = _subreddit.toLowerCase();
      items = items.where(
        (e) => e.subreddit?.toLowerCase().contains(sub) ?? false,
      );
    }
    if (_from != null || _to != null) {
      items = items.where((e) {
        final date = DateTime.fromMillisecondsSinceEpoch(e.createdAt);
        if (_from != null && date.isBefore(_from!)) return false;
        if (_to != null && date.isAfter(_to!.add(const Duration(days: 1))))
          return false;
        return true;
      });
    }
    if (_sizeBucket == 'small') {
      items = items.where((e) => e.sizeBytes < 10 * 1024 * 1024);
    } else if (_sizeBucket == 'medium') {
      items = items.where(
        (e) =>
            e.sizeBytes >= 10 * 1024 * 1024 && e.sizeBytes < 100 * 1024 * 1024,
      );
    } else if (_sizeBucket == 'large') {
      items = items.where((e) => e.sizeBytes >= 100 * 1024 * 1024);
    }
    if (_durationBucket == 'short') {
      items = items.where((e) => e.durationMs > 0 && e.durationMs < 30000);
    } else if (_durationBucket == 'medium') {
      items = items.where(
        (e) => e.durationMs >= 30000 && e.durationMs < 300000,
      );
    } else if (_durationBucket == 'long') {
      items = items.where((e) => e.durationMs >= 300000);
    }
    if (_resolution == 'hd') {
      items = items.where((e) => e.height >= 720);
    } else if (_resolution == 'fullhd') {
      items = items.where((e) => e.height >= 1080);
    } else if (_resolution == 'uhd') {
      items = items.where((e) => e.height >= 2160);
    }

    final list = items.toList();
    final sort = context.read<Settings>().sort;
    switch (sort) {
      case 'oldest':
        list.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      case 'largest':
        list.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
      case 'name':
        list.sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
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

  List<MediaItem> get _selectedItems => context
      .read<MediaStore>()
      .library
      .where((e) => _selected.contains(e.id))
      .toList();

  Future<void> _shareSelected() async {
    final files = _selectedItems
        .map((e) => XFile(e.path))
        .where((f) => File(f.path).existsSync())
        .toList();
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
                leading: Icon(
                  Icons.folder_rounded,
                  color: Color(collection.color),
                ),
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
    final value = await promptText(
      context,
      title: 'Tags',
      hint: 'comma, separated',
    );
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
        content: const Text(
          'The files stay recoverable from Trash until you empty it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Move to Trash'),
          ),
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
        title: _selecting
            ? Text('${_selected.length} selected')
            : Text(l.t('library')),
        leading: _selecting
            ? IconButton(
                onPressed: _exitSelection,
                tooltip: l.t('exit_selection'),
                icon: const Icon(Icons.close_rounded),
              )
            : null,
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [
            Tab(text: l.t('all')),
            Tab(text: l.t('videos')),
            const Tab(text: 'Reddit'),
            const Tab(text: 'X'),
            const Tab(text: 'Pinterest'),
          ],
        ),
        actions: _selecting
            ? [
                IconButton(
                  onPressed: _addToCollection,
                  tooltip: l.t('collections'),
                  icon: const Icon(Icons.folder_outlined),
                ),
                IconButton(
                  onPressed: _tagSelected,
                  tooltip: l.t('tags'),
                  icon: const Icon(Icons.sell_outlined),
                ),
                IconButton(
                  onPressed: _shareSelected,
                  tooltip: l.t('share'),
                  icon: const Icon(Icons.ios_share_rounded),
                ),
                IconButton(
                  onPressed: _moveSelectedToVault,
                  tooltip: l.t('vault'),
                  icon: const Icon(Icons.lock_outline_rounded),
                ),
                IconButton(
                  onPressed: _deleteSelected,
                  tooltip: l.t('delete'),
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
              ]
            : [
                IconButton(
                  onPressed: _showAdvancedFilters,
                  tooltip: l.t('filters'),
                  icon: const Icon(Icons.filter_list_rounded),
                ),
                IconButton(
                  onPressed: () => setState(() => _searching = !_searching),
                  tooltip: l.t('search'),
                  icon: const Icon(Icons.search_rounded),
                ),
                PopupMenuButton<String>(
                  onSelected: (value) async {
                    if (value == 'sort') {
                      await _showSort();
                    } else if (value == 'trash') {
                      await pushPage(context, const TrashPage());
                    } else if (value == 'tags') {
                      await _showTagFilter();
                    } else if (value == 'duplicates') {
                      await pushPage(context, const DuplicatesPage());
                    } else if (value == 'import') {
                      await _importMedia(context);
                    }
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem(value: 'sort', child: Text('Sort')),
                    PopupMenuItem(value: 'tags', child: Text('Tags')),
                    PopupMenuItem(
                      value: 'duplicates',
                      child: Text('Find duplicates'),
                    ),
                    PopupMenuItem(value: 'import', child: Text('Import media')),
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
                    tooltip: l.t('clear_search'),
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
                          void openItem() {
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
                          }

                          void toggleSelection() => _toggleSelection(item);
                          final semanticsLabel =
                              '${item.title}, ${item.kind.label}, '
                              '${formatBytes(item.sizeBytes)}';
                          return Semantics(
                            button: true,
                            selected: selected,
                            label: semanticsLabel,
                            onTap: openItem,
                            onLongPress: toggleSelection,
                            child: GestureDetector(
                              excludeFromSemantics: true,
                              onTap: openItem,
                              onLongPress: toggleSelection,
                              child: ExcludeSemantics(
                                child: Stack(
                                  children: [
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          child: Container(
                                            decoration: BoxDecoration(
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                              border: selected
                                                  ? Border.all(
                                                      color: Theme.of(
                                                        context,
                                                      ).colorScheme.primary,
                                                      width: 2.5,
                                                    )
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
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        Text(
                                          '${item.kind.label} · ${formatBytes(item.sizeBytes)}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .onSurface
                                                .withValues(alpha: 0.5),
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (selected)
                                      const Positioned(
                                        right: 6,
                                        top: 6,
                                        child: CircleAvatar(
                                          radius: 11,
                                          child: Icon(
                                            Icons.check_rounded,
                                            size: 14,
                                          ),
                                        ),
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
          ),
        ],
      ),
    );
  }

  Future<void> _importMedia(BuildContext context) async {
    final picked = await FilePicker.pickFiles(type: FileType.media);
    if (picked.isEmpty || !context.mounted) return;

    final settings = context.read<Settings>();
    final store = context.read<MediaStore>();
    await ensureDir(settings.downloadDir);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    var added = 0;

    for (final source in picked) {
      String sourcePath;
      if (source.path != null) {
        sourcePath = source.path!;
      } else {
        final temp = File(
          p.join(
            Directory.systemTemp.path,
            'redv_import_${stamp}_${source.name}',
          ),
        );
        await temp.writeAsBytes(await source.readAsBytes());
        sourcePath = temp.path;
      }

      final ext = p.extension(source.name).toLowerCase();
      final base = p.basenameWithoutExtension(source.name);
      final target = uniquePath(
        settings.downloadDir,
        sanitizeFileName(base.isEmpty ? 'imported' : base, max: 60),
        ext.isEmpty ? '.bin' : ext,
      );
      try {
        await File(sourcePath).copy(target);
      } catch (_) {
        continue;
      }

      final url = 'file://$target';
      final kind = LinkParser.isGifFile(url)
          ? MediaKind.gif
          : LinkParser.isImageFile(url)
          ? MediaKind.image
          : (ext == '.mp3' ||
                ext == '.m4a' ||
                ext == '.aac' ||
                ext == '.wav' ||
                ext == '.ogg' ||
                ext == '.flac' ||
                ext == '.opus')
          ? MediaKind.audio
          : MediaKind.video;
      final file = File(target);
      String? thumb;
      if (kind == MediaKind.video || kind == MediaKind.gif) {
        thumb = await makeThumbnail(
          target,
          stamp + added,
          settings.downloadDir,
        );
      }
      await store.add(
        MediaItem(
          path: target,
          thumbPath: thumb,
          title: base.isEmpty ? 'Imported' : base,
          kind: kind,
          sizeBytes: await file.length(),
          createdAt: stamp + added,
        ),
      );
      added++;
    }

    if (context.mounted) {
      showSnack(
        context,
        added == 0 ? 'Nothing was imported' : 'Imported $added item(s)',
      );
    }
  }

  Future<void> _showAdvancedFilters() async {
    final l = L10n.of(context);
    final controller = TextEditingController(text: _subreddit);
    String type = _filter;
    String size = _sizeBucket;
    String duration = _durationBucket;
    String resolution = _resolution;
    DateTime? from = _from;
    DateTime? to = _to;

    Widget dropdown(
      String label,
      String value,
      Map<String, String> options,
      ValueChanged<String?> onChanged,
    ) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: DropdownButtonFormField<String>(
          initialValue: value,
          decoration: InputDecoration(labelText: label),
          items: [
            for (final entry in options.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
          ],
          onChanged: onChanged,
        ),
      );
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              20,
              8,
              20,
              MediaQuery.of(context).viewInsets.bottom + 20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Advanced filters',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: controller,
                  decoration: const InputDecoration(
                    labelText: 'Subreddit or source',
                    hintText: 'e.g. aww or X',
                    prefixIcon: Icon(Icons.tag_rounded),
                  ),
                ),
                const SizedBox(height: 10),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.date_range_rounded),
                  title: const Text('Date range'),
                  subtitle: Text(
                    from == null
                        ? 'Any time'
                        : '${DateFormat.yMMMd().format(from!)} – '
                              '${DateFormat.yMMMd().format(to ?? from!)}',
                  ),
                  onTap: () async {
                    final range = await showDateRangePicker(
                      context: context,
                      firstDate: DateTime(2020),
                      lastDate: DateTime.now(),
                    );
                    if (range != null) {
                      setSheet(() {
                        from = range.start;
                        to = range.end;
                      });
                    }
                  },
                ),
                const Divider(height: 20),
                dropdown('Media type', type, {
                  'all': l.t('all'),
                  'video': l.t('videos'),
                  'image': l.t('images'),
                  'gif': l.t('gifs'),
                  'audio': l.t('audio'),
                }, (value) => setSheet(() => type = value ?? 'all')),
                dropdown('Size', size, const {
                  'any': 'Any size',
                  'small': 'Under 10 MB',
                  'medium': '10 – 100 MB',
                  'large': 'Over 100 MB',
                }, (value) => setSheet(() => size = value ?? 'any')),
                dropdown('Duration', duration, const {
                  'any': 'Any length',
                  'short': 'Under 30 seconds',
                  'medium': '30 seconds – 5 minutes',
                  'long': 'Over 5 minutes',
                }, (value) => setSheet(() => duration = value ?? 'any')),
                dropdown('Resolution', resolution, const {
                  'any': 'Any resolution',
                  'hd': 'HD (720p+)',
                  'fullhd': 'Full HD (1080p+)',
                  'uhd': '4K (2160p+)',
                }, (value) => setSheet(() => resolution = value ?? 'any')),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () {
                        controller.clear();
                        setState(() {
                          _filter = 'all';
                          _subreddit = '';
                          _from = null;
                          _to = null;
                          _sizeBucket = 'any';
                          _durationBucket = 'any';
                          _resolution = 'any';
                        });
                        Navigator.pop(context);
                      },
                      child: const Text('Reset'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () {
                        setState(() {
                          _filter = type;
                          _subreddit = controller.text.trim();
                          _from = from;
                          _to = to;
                          _sizeBucket = size;
                          _durationBucket = duration;
                          _resolution = resolution;
                        });
                        Navigator.pop(context);
                      },
                      child: const Text('Apply'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    controller.dispose();
  }

  Widget _filterRow(MediaStore store) {
    final l = L10n.of(context);
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              avatar: const Icon(Icons.tune_rounded, size: 16),
              label: Text(_hasAdvanced ? 'More · on' : 'More'),
              selected: _hasAdvanced,
              onSelected: (_) => _showAdvancedFilters(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              avatar: const Icon(Icons.folder_rounded, size: 16),
              label: Text(
                '${l.t('collections')}${store.collections.isEmpty ? '' : ' (${store.collections.length})'}',
              ),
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
                leading: Icon(
                  Icons.folder_rounded,
                  color: Color(collection.color),
                ),
                title: Text(
                  '${collection.name} · ${store.library.where((e) => e.collectionId == collection.id).length}',
                ),
                trailing: IconButton(
                  tooltip: L10n.of(context).t('delete_collection'),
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
            ? const Padding(
                padding: EdgeInsets.all(24),
                child: Text('No tags yet. Select items to add tags.'),
              )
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
    final l = L10n.of(context);
    final store = context.watch<MediaStore>();
    final items = store.trashed;
    return Scaffold(
      appBar: AppBar(
        title: Text(l.t('trash')),
        actions: [
          if (items.isNotEmpty)
            IconButton(
              tooltip: l.t('empty_trash'),
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: Text(l.t('delete_forever_confirm')),
                    content: const Text('This cannot be undone.'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: Text(l.t('cancel')),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: Text(l.t('delete')),
                      ),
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
          ? EmptyState(
              title: l.t('trash_empty'),
              message: 'Deleted items stay here until you empty the trash.',
            )
          : ListView.builder(
              itemCount: items.length,
              itemBuilder: (context, index) {
                final item = items[index];
                return ListTile(
                  leading: SizedBox(
                    width: 52,
                    height: 52,
                    child: MediaThumb(item: item, showBadge: false),
                  ),
                  title: Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${item.kind.label} · ${formatBytes(item.sizeBytes)}',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: l.t('restore'),
                        icon: const Icon(Icons.restore_rounded),
                        onPressed: () => store.restore(item),
                      ),
                      IconButton(
                        tooltip: l.t('delete_forever'),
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
