import 'dart:async';

import 'package:drift/drift.dart' show Value;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/reel_shell.dart';
import '../../../core/constants/reel_emblems.dart';
import '../../../core/theme/reel_palette.dart';
import '../../../core/theme/theme_controller.dart';
import '../../../core/widgets/print_poster_art.dart';
import '../../../core/utils/poster_cache.dart';
import '../../../core/widgets/reel_star.dart';
import '../../../data/db/app_database.dart';
import '../../../data/db/db_provider.dart';
import '../../../data/db/models/db_enums.dart';
import '../../../data/db/models/media_meta.dart';
import '../../player/presentation/reel_playback_launcher.dart';
import '../../sources/models/source_models.dart';
import '../../sources/presentation/webview_sniffer_screen.dart';
import '../../sync/providers/sync_providers.dart';
import '../providers/category_providers.dart';
import '../providers/library_layout_provider.dart';
import '../providers/library_providers.dart';
import '../services/catalog_seed.dart';
import '../services/completed_duration_helper.dart';
import '../services/maccms_catalog_service.dart';
import '../services/metadata_models.dart';
import 'widgets/library_online_results_panel.dart';
import 'media_detail_screen.dart';
import 'bilibili_shell_screen.dart';

/// 私人影库页（视觉严格对齐 docs/prototype.html 5.2，零装饰数字序号）
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  late final TextEditingController _searchController;
  final ScrollController _catalogScroll = ScrollController();
  Timer? _searchDebounce;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _nextPage = 1;
  int _searchToken = 0;
  List<CatalogEntry> _catalogItems = const <CatalogEntry>[];

  static bool _cleanedSeeded = false;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController();
    _catalogScroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_cleanedSeeded) {
        _cleanedSeeded = true;
        cleanupSeededCatalog(ref);
      }
      _loadCatalogPage();
    });
  }

  void _onScroll() {
    if (ref.read(libraryQueryProvider).trim().isNotEmpty) return;
    if (!_catalogScroll.hasClients) return;
    final pos = _catalogScroll.position;
    if (pos.pixels >= pos.maxScrollExtent - 600) _loadCatalogPage();
  }

  /// 馆藏即片库：只把红牛全站目录挂在列表里浏览，不写进“想看”/更不落库。
  Future<void> _loadCatalogPage() async {
    if (_loadingMore || !_hasMore) return;
    _loadingMore = true;
    try {
      final page = await ref
          .read(maccmsCatalogServiceProvider)
          .fetchPage(page: _nextPage, pageSize: _nextPage == 1 ? 100 : 50);
      if (!mounted) return;
      setState(() {
        _catalogItems = <CatalogEntry>[..._catalogItems, ...page.items];
      });
      _nextPage++;
      _hasMore = page.hasMore;
    } catch (_) {
      // 网络差就停在这页，下次滚动再试
    } finally {
      _loadingMore = false;
    }
  }

  void _onQueryChanged(String value) {
    _searchDebounce?.cancel();
    final query = value.trim();
    if (query.isEmpty) {
      _searchToken++;
      setState(() => _catalogItems = const <CatalogEntry>[]);
      _nextPage = 1;
      _hasMore = true;
      _loadCatalogPage();
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 350), () {
      _searchCatalog(query);
    });
  }

  /// 片库接口按片名搜，结果只展示，同样不写库。
  Future<void> _searchCatalog(String query) async {
    final token = ++_searchToken;
    try {
      final page = await ref
          .read(maccmsCatalogServiceProvider)
          .fetchPage(query: query, page: 1, pageSize: 40);
      if (!mounted || token != _searchToken) return;
      setState(() => _catalogItems = page.items);
    } catch (_) {}
  }

  Future<void> _importCatalogItem(CatalogEntry entry) async {
    final choice = await _pickCategoryAndStatus(entry.title, entry.category);
    if (choice == null) return;
    await importCatalogEntry(ref, entry, choice.status, choice.category);
    var addedMin = 0;
    if (choice.status == MediaStatus.completed) {
      final saved = await ref.read(mediaDaoProvider).getById(entry.id);
      if (saved != null && mounted) {
        final isWide =
            MediaQuery.sizeOf(context).width >= ReelShell.ipadBreakpoint;
        addedMin = await CompletedDurationHelper.ensureCompletedFullDuration(
          ref: ref,
          item: saved,
          isWide: isWide,
        );
      }
    }
    if (mounted) {
      _showPrintToast(
        addedMin > 0
            ? '已收入影库 ·《${entry.title}》看完（已自动补全时长 ${addedMin}m）'
            : '已收入影库 ·《${entry.title}》${choice.status.label} · ${choice.category}',
      );
    }
  }

  Future<void> _openFilterSheet() async {
    final cats = <String>['全部', ...ref.read(mediaCategoriesProvider)];
    final current = ref.read(libraryCategoryProvider);
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: context.reelPalette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
        side: BorderSide(color: context.reelPalette.borderStrong, width: 1.5),
      ),
      builder: (ctx) {
        final p = ctx.reelPalette;
        return SafeArea(
          child: Column(
            key: const Key('library-filter-sheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Container(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: p.line)),
                ),
                child: Row(
                  children: <Widget>[
                    ReelStar(size: 10, color: p.accent),
                    const SizedBox(width: 8),
                    Text(
                      'FILTER · 按分区筛选',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                        color: p.bronze,
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: cats
                      .map(
                        (c) => ListTile(
                          key: Key('library-cat-$c'),
                          dense: true,
                          selected: c == current,
                          trailing: c == current
                              ? ReelStar(size: 10, color: p.accent)
                              : null,
                          title: Text(
                            c,
                            style: TextStyle(
                              fontFamily: 'serif',
                              fontSize: 14,
                              color: c == current ? p.accent : p.text,
                              fontWeight: c == current
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                          onTap: () => Navigator.of(ctx).pop(c),
                        ),
                      )
                      .toList(growable: false),
                ),
              ),
              const SizedBox(height: 6),
            ],
          ),
        );
      },
    );
    if (picked == null) return;
    ref.read(libraryCategoryProvider.notifier).select(picked);
  }

  Future<void> _openCatalogItem(CatalogEntry entry) async {
    await openCatalogEntry(context, ref, entry);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _catalogScroll.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _showPrintToast(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null || !messenger.mounted) return;
    final palette = context.reelPalette;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: palette.ink,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.zero,
            side: BorderSide(color: palette.accent, width: 1.2),
          ),
          duration: const Duration(seconds: 3),
          content: Row(
            children: <Widget>[
              ReelStar(size: 11, color: palette.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    color: palette.paper,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
  }

  Future<void> _importMetadataCandidate(
    MetadataCandidate candidate, {
    String? categoryOverride,
    MediaStatus status = MediaStatus.wishlist,
  }) async {
    var resolved = candidate;
    try {
      resolved = await ref
          .read(metadataServiceProvider)
          .fetchDetailWithEpisodes(candidate);
    } catch (_) {}
    var poster = (resolved.posterUrl ?? '').trim();
    if (poster.startsWith('//')) poster = 'https:$poster';
    final cachedPoster = await cachePosterLocally(poster);
    final fixedPoster = cachedPoster ?? (poster.isEmpty ? null : poster);
    var companion = resolved.toMediaCompanion(status: status);
    companion = companion.copyWith(
      posterUrl: Value(fixedPoster),
      category: Value(categoryOverride ?? resolved.category),
    );
    await ref.read(mediaDaoProvider).upsertMedia(companion);
    var addedMin = 0;
    if (status == MediaStatus.completed) {
      final saved = await ref
          .read(mediaDaoProvider)
          .getById(candidate.externalId);
      if (saved != null && mounted) {
        final isWide =
            MediaQuery.sizeOf(context).width >= ReelShell.ipadBreakpoint;
        addedMin = await CompletedDurationHelper.ensureCompletedFullDuration(
          ref: ref,
          item: saved,
          isWide: isWide,
        );
      }
    }
    unawaited(
      ref
          .read(cloudSyncControllerProvider.notifier)
          .markDirtyAndSilentPush('import_meta_${candidate.externalId}'),
    );
    if (mounted) {
      _showPrintToast(
        addedMin > 0
            ? '已将《${candidate.title}》收入并标为看完（已自动补全时长 ${addedMin}m）'
            : '已将《${candidate.title}》收入私人影库',
      );
    }
  }

  Future<void> _importMetadataCandidateWithChoice(
    MetadataCandidate candidate,
  ) async {
    final choice = await _pickCategoryAndStatus(
      candidate.title,
      candidate.category,
    );
    if (choice == null) return;
    await _importMetadataCandidate(
      candidate,
      categoryOverride: choice.category,
      status: choice.status,
    );
  }

  Future<({String category, MediaStatus status})?> _pickCategoryAndStatus(
    String title,
    String defaultCategory,
  ) async {
    final allCats = ref.read(mediaCategoriesProvider);
    var pickedCat = allCats.contains(defaultCategory)
        ? defaultCategory
        : allCats.first;
    final pickedStatus = await showModalBottomSheet<MediaStatus>(
      context: context,
      backgroundColor: context.reelPalette.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final palette = ctx.reelPalette;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    '收入影库 · $title',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: palette.bronze,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '分区',
                    style: TextStyle(fontSize: 11, color: palette.textMuted),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: allCats
                        .map(
                          (c) => GestureDetector(
                            key: Key('import-cat-$c'),
                            onTap: () => setSheet(() => pickedCat = c),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: pickedCat == c
                                    ? palette.accent
                                    : Colors.transparent,
                                border: Border.all(
                                  color: pickedCat == c
                                      ? palette.accent
                                      : palette.borderStrong,
                                ),
                              ),
                              child: Text(
                                c,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: palette.text,
                                ),
                              ),
                            ),
                          ),
                        )
                        .toList(growable: false),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '标记为',
                    style: TextStyle(fontSize: 11, color: palette.textMuted),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: MediaStatus.values
                        .where(
                          (st) =>
                              st == MediaStatus.wishlist ||
                              st == MediaStatus.watching ||
                              st == MediaStatus.completed,
                        )
                        .map(
                          (st) => GestureDetector(
                            key: Key('import-status-${st.dbValue}'),
                            onTap: () => Navigator.of(ctx).pop(st),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                border: Border.all(color: palette.accent),
                              ),
                              child: Text(
                                st.label,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: palette.text,
                                ),
                              ),
                            ),
                          ),
                        )
                        .toList(growable: false),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (pickedStatus == null) return null;
    return (category: pickedCat, status: pickedStatus);
  }

  Future<void> _playRecommendation(LibraryRecommendation rec) async {
    if (rec.localMedia != null) {
      await ReelPlaybackLauncher.launch(
        context: context,
        ref: ref,
        item: rec.localMedia!,
      );
      return;
    }
    final remote = rec.remoteCandidate;
    if (remote == null) return;
    await _importMetadataCandidate(remote);
    final saved = await ref.read(mediaDaoProvider).getById(remote.externalId);
    if (saved != null && mounted) {
      await ReelPlaybackLauncher.launch(
        context: context,
        ref: ref,
        item: saved,
      );
    }
  }

  Future<void> _playSourceHit(
    SourceSearchResult hit,
    List<MediaItem> allMedia,
  ) async {
    final cleanTitle = hit.title
        .replaceAll(RegExp(r'[\[【(（].*?[\]】)）]'), '')
        .replaceAll(
          RegExp(r'(第\s*\d+\s*[集话期]|EP?\.?\s*\d+).*$', caseSensitive: false),
          '',
        )
        .trim();
    final matched = allMedia.where((m) {
      if (m.title == hit.title || m.title == cleanTitle) return true;
      if (cleanTitle.length >= 2 &&
          (m.title.contains(cleanTitle) || cleanTitle.contains(m.title))) {
        return true;
      }
      return false;
    }).firstOrNull;
    MediaItem target;
    if (matched != null) {
      target = matched;
    } else {
      final now = DateTime.now().toUtc();
      final slug = cleanTitle.isEmpty ? hit.title : cleanTitle;
      final id = 'src_${hit.sourceId}_${Uri.encodeComponent(slug)}';
      await ref
          .read(mediaDaoProvider)
          .upsertMedia(
            MediaItemsCompanion.insert(
              id: id,
              title: hit.title,
              category: MediaCategories.animeJp,
              status: Value(MediaStatus.watching.dbValue),
              totalEpisodes: const Value(1),
              currentEpisode: const Value(1),
              currentEpTitle: Value(hit.episodeLabel),
              metaJson: Value(
                MediaMeta(
                  year: now.year.toString(),
                  emblemId: ReelEmblems.forSeed(hit.title).id,
                  epLabel: hit.episodeLabel,
                ).toJsonString(),
              ),
              updatedAt: now,
            ),
          );
      target = (await ref.read(mediaDaoProvider).getById(id))!;
    }
    if (!mounted) return;
    var epIndex = target.currentEpisode - 1;
    if (epIndex < 0 || epIndex >= hit.episodes.length) epIndex = 0;
    final streamUrl = hit.episodes.isNotEmpty
        ? hit.episodes[epIndex].streamUrl
        : hit.streamUrl;
    if (streamUrl == null || streamUrl.trim().isEmpty) return;
    final oldMeta = MediaMeta.parse(target.metaJson);
    final savedMeta = oldMeta.copyWith(
      sourceId: hit.sourceId,
      sourceName: hit.sourceName,
      episodes: hit.episodes.isNotEmpty
          ? hit.episodes
                .map((e) => MediaEpisode(label: e.label, url: e.streamUrl))
                .toList(growable: false)
          : <MediaEpisode>[
              MediaEpisode(label: hit.episodeLabel, url: streamUrl),
            ],
    );
    await ref
        .read(mediaDaoProvider)
        .upsertMedia(
          target
              .toCompanion(false)
              .copyWith(
                metaJson: Value(savedMeta.toJsonString()),
                currentEpisode: Value(epIndex + 1),
                currentEpTitle: Value(
                  hit.episodes.isNotEmpty
                      ? hit.episodes[epIndex].label
                      : target.currentEpTitle,
                ),
                updatedAt: Value(DateTime.now().toUtc()),
              ),
        );
    if (!mounted) return;
    await ReelPlaybackLauncher.launch(
      context: context,
      ref: ref,
      item: target,
      initialStreamUrl: streamUrl,
      initialEpisodes: hit.episodes,
      initialEpisodeIndex: epIndex,
    );
  }

  Future<void> _sniffSourceHit(
    SourceSearchResult hit,
    List<MediaItem> allMedia,
  ) async {
    final resolvedUrl = await ref
        .read(sourceAggregatorProvider)
        .resolvePlayPageForHit(hit);
    if (!mounted) return;
    final capturedUrl = await WebViewSnifferScreen.open(
      context: context,
      initialUrl: resolvedUrl.isNotEmpty
          ? resolvedUrl
          : (hit.pageUrl ?? 'https://example.com'),
      title: hit.title,
      headers: hit.headers,
    );
    if (capturedUrl == null || !mounted) return;
    await _playSourceHit(
      SourceSearchResult(
        sourceId: hit.sourceId,
        sourceName: hit.sourceName,
        sourceType: hit.sourceType,
        title: hit.title,
        episodeLabel: '嗅探直链',
        streamUrl: capturedUrl,
        headers: hit.headers,
      ),
      allMedia,
    );
  }

  Future<void> _showMediaQuickActions(MediaItem item) async {
    final palette = context.reelPalette;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
        side: BorderSide(color: palette.borderStrong, width: 1.5),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  'ARCHIVE ACTION · ${item.title}',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: palette.bronze,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: MediaStatus.values
                      .where((st) => st != MediaStatus.browsed)
                      .map((st) {
                        final active = MediaStatus.fromDb(item.status) == st;
                        return GestureDetector(
                          onTap: () =>
                              Navigator.of(ctx).pop('status:${st.dbValue}'),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: active ? palette.accent : palette.bg,
                              border: Border.all(
                                color: active
                                    ? palette.accent
                                    : palette.borderStrong,
                              ),
                            ),
                            child: Text(
                              st.label,
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: active
                                    ? const Color(0xFFEAE5DA)
                                    : palette.text,
                              ),
                            ),
                          ),
                        );
                      })
                      .toList(growable: false),
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: GestureDetector(
                        onTap: () => Navigator.of(ctx).pop('search_sources'),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          decoration: BoxDecoration(
                            border: Border.all(color: palette.borderStrong),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            '检索本片直链源',
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                              color: palette.text,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: GestureDetector(
                        onTap: () => Navigator.of(ctx).pop('open_sniffer'),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          color: palette.accent,
                          alignment: Alignment.center,
                          child: const Text(
                            '打开网页嗅探 ↗',
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFEAE5DA),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );

    if (action == null || !mounted) return;
    if (action.startsWith('status:')) {
      final statusVal = MediaStatus.fromDb(action.substring('status:'.length));
      if (statusVal == MediaStatus.completed) {
        final isWide =
            MediaQuery.sizeOf(context).width >= ReelShell.ipadBreakpoint;
        final addedMin =
            await CompletedDurationHelper.ensureCompletedFullDuration(
              ref: ref,
              item: item,
              isWide: isWide,
            );
        if (mounted) {
          _showPrintToast(
            addedMin > 0
                ? '《${item.title}》已标为看完，并自动补全全片时长 ${addedMin}m'
                : '《${item.title}》状态已更新为「看完」',
          );
        }
      } else {
        await ref
            .read(mediaDaoProvider)
            .updatePlaybackProgress(
              mediaId: item.id,
              currentEpisode: item.currentEpisode,
              lastPositionSec: item.lastPositionSec,
              status: statusVal,
            );
        unawaited(
          ref
              .read(cloudSyncControllerProvider.notifier)
              .markDirtyAndSilentPush('media_status_${item.id}'),
        );
        if (mounted) {
          _showPrintToast('《${item.title}》状态已更新为「${statusVal.label}」');
        }
      }
    } else if (action == 'search_sources') {
      _searchController.text = item.title;
      ref.read(libraryQueryProvider.notifier).update(item.title);
      await ref
          .read(libraryOnlineSearchProvider.notifier)
          .searchOnline(item.title);
    } else if (action == 'open_sniffer') {
      final url = await WebViewSnifferScreen.open(
        context: context,
        initialUrl:
            'https://www.google.com/search?q=${Uri.encodeQueryComponent(item.title)}',
        title: item.title,
      );
      if (url != null && mounted) {
        await ReelPlaybackLauncher.launch(
          context: context,
          ref: ref,
          item: item,
          initialStreamUrl: url,
        );
      }
    }
  }

  Future<void> _openSortSheet() async {
    final current = ref.read(librarySortProvider);
    final picked = await showModalBottomSheet<LibrarySortMode>(
      context: context,
      backgroundColor: context.reelPalette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
        side: BorderSide(color: context.reelPalette.borderStrong, width: 1.5),
      ),
      builder: (ctx) {
        final p = ctx.reelPalette;
        return SafeArea(
          child: Column(
            key: const Key('library-sort-sheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Container(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: p.line)),
                ),
                child: Row(
                  children: <Widget>[
                    ReelStar(size: 10, color: p.accent),
                    const SizedBox(width: 8),
                    Text(
                      'SORT · 馆藏排序方式',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                        color: p.bronze,
                      ),
                    ),
                  ],
                ),
              ),
              ...LibrarySortMode.values.map(
                (m) => ListTile(
                  key: Key('library-sort-${m.name}'),
                  dense: true,
                  selected: m == current,
                  trailing: m == current
                      ? ReelStar(size: 10, color: p.accent)
                      : null,
                  title: Text(
                    m.label,
                    style: TextStyle(
                      fontFamily: 'serif',
                      fontSize: 14,
                      color: m == current ? p.accent : p.text,
                      fontWeight: m == current
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                  onTap: () => Navigator.of(ctx).pop(m),
                ),
              ),
              const SizedBox(height: 6),
            ],
          ),
        );
      },
    );
    if (picked == null) return;
    ref.read(librarySortProvider.notifier).select(picked);
  }

  List<MediaItem> _sortLocalMedia(
    List<MediaItem> input,
    LibrarySortMode mode,
  ) {
    final list = List<MediaItem>.from(input);
    switch (mode) {
      case LibrarySortMode.recent:
        list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      case LibrarySortMode.yearDesc:
        list.sort((a, b) {
          final ya = MediaMeta.parse(a.metaJson).year;
          final yb = MediaMeta.parse(b.metaJson).year;
          return yb.compareTo(ya);
        });
      case LibrarySortMode.ratingDesc:
        list.sort((a, b) {
          final ra = MediaMeta.parse(a.metaJson).rating ?? -1;
          final rb = MediaMeta.parse(b.metaJson).rating ?? -1;
          return rb.compareTo(ra);
        });
      case LibrarySortMode.titleAsc:
        list.sort((a, b) => a.title.compareTo(b.title));
    }
    return list;
  }

  List<CatalogEntry> _sortCatalogEntries(
    List<CatalogEntry> input,
    LibrarySortMode mode,
  ) {
    final list = List<CatalogEntry>.from(input);
    switch (mode) {
      case LibrarySortMode.recent:
        break;
      case LibrarySortMode.yearDesc:
        list.sort((a, b) => b.year.compareTo(a.year));
      case LibrarySortMode.ratingDesc:
        break;
      case LibrarySortMode.titleAsc:
        list.sort((a, b) => a.title.compareTo(b.title));
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    final appearance = ref.watch(appearanceControllerProvider);
    ref.listen<String>(
      libraryQueryProvider,
      (_, next) => _onQueryChanged(next),
    );
    final selectedCat = ref.watch(libraryCategoryProvider);
    final sortMode = ref.watch(librarySortProvider);
    final query = ref.watch(libraryQueryProvider);
    final allMedia =
        ref.watch(allLibraryMediaProvider).value ?? const <MediaItem>[];
    final rawFilteredMedia =
        ref.watch(filteredLibraryMediaProvider).value ?? const <MediaItem>[];
    final filteredMedia = _sortLocalMedia(rawFilteredMedia, sortMode);
    final queryNow = query.trim();
    final localIds = allMedia.map((m) => m.id).toSet();
    final catalogItems = _sortCatalogEntries(
      _catalogItems
          .where(
            (e) =>
                !localIds.contains(e.id) &&
                (selectedCat == '全部' || e.category == selectedCat) &&
                (queryNow.isEmpty || e.title.contains(queryNow)),
          )
          .toList(),
      sortMode,
    );
    final airingList = ref.watch(weeklyAiringProvider);
    final recommendation = ref.watch(libraryRecommendationProvider).value;
    final onlineState = ref.watch(libraryOnlineSearchProvider);
    final mode = ref.watch(libraryModeProvider);

    final isWide = MediaQuery.sizeOf(context).width >= ReelShell.ipadBreakpoint;
    final gridColumns = ref.watch(libraryLayoutProvider);
    final gridAspect = gridColumns == 1
        ? 0.64
        : (gridColumns == 3 ? 0.52 : 0.56);
    final existingIds = allMedia.map((m) => m.id).toSet();

    if (mode == 'bilibili') {
      return SafeArea(
        bottom: false,
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '馆藏 · 内置 B 站',
                      style: TextStyle(
                        fontFamily: 'serif',
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: palette.text,
                      ),
                    ),
                  ),
                  GestureDetector(
                    key: const Key('library-mode-library'),
                    onTap: () => ref
                        .read(libraryModeProvider.notifier)
                        .select('library'),
                    child: Container(
                      height: 32,
                      padding: const EdgeInsets.symmetric(horizontal: 11),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: palette.surface,
                        border: Border.all(
                          color: palette.borderStrong,
                          width: 1.4,
                        ),
                      ),
                      child: Text(
                        '返回馆藏',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: palette.text,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Expanded(child: BilibiliShellScreen(embedded: true)),
          ],
        ),
      );
    }

    final filterActive = selectedCat != '全部';
    final sortActive = sortMode != LibrarySortMode.recent;

    return SafeArea(
      bottom: false,
      child: CustomScrollView(
        key: const Key('library-scroll-view'),
        controller: _catalogScroll,
        slivers: <Widget>[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 12),
            sliver: SliverList(
              delegate: SliverChildListDelegate(<Widget>[
                // 1. 页头 + 统一尺寸版画风顶栏操作键（B站 / 排序 / 筛选）
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'ARCHIVE · 私人影库',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 10,
                              letterSpacing: 1.5,
                              color: palette.bronze,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '馆藏剧目',
                            style: TextStyle(
                              fontFamily: 'serif',
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              color: palette.text,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        _LibraryHeaderBtn(
                          key: const Key('library-mode-bilibili'),
                          label: 'B站 ↗',
                          active: false,
                          onTap: () => ref
                              .read(libraryModeProvider.notifier)
                              .select('bilibili'),
                        ),
                        const SizedBox(width: 6),
                        _LibraryHeaderBtn(
                          key: const Key('library-sort-button'),
                          label: sortActive ? '排序 ·' : '排序',
                          active: sortActive,
                          onTap: _openSortSheet,
                        ),
                        const SizedBox(width: 6),
                        _LibraryHeaderBtn(
                          key: const Key('library-filter-button'),
                          label: filterActive ? selectedCat : '筛选',
                          active: filterActive,
                          onTap: _openFilterSheet,
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // 2. 极简版画检索条（去除源计数与补录，视觉更轻盈耐看）
                Container(
                  key: const Key('library-wire-toolbar'),
                  height: 42,
                  decoration: BoxDecoration(
                    color: palette.surface,
                    border: Border.all(color: palette.borderStrong, width: 1.5),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: palette.shadowHard,
                        offset: const Offset(3, 3),
                        blurRadius: 0,
                      ),
                    ],
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Container(
                        width: 36,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          border: Border(
                            right: BorderSide(color: palette.line, width: 1),
                          ),
                        ),
                        child: ReelStar(size: 11, color: palette.accent),
                      ),
                      Expanded(
                        child: TextField(
                          key: const Key('library-search-input'),
                          controller: _searchController,
                          onChanged: (val) {
                            ref
                                .read(libraryQueryProvider.notifier)
                                .update(val);
                            if (val.trim().isEmpty && onlineState.hasSession) {
                              ref
                                  .read(libraryOnlineSearchProvider.notifier)
                                  .clear();
                            }
                          },
                          onSubmitted: (val) => ref
                              .read(libraryOnlineSearchProvider.notifier)
                              .searchOnline(val),
                          style: TextStyle(
                            fontFamily: 'serif',
                            fontSize: 13,
                            color: palette.text,
                          ),
                          decoration: InputDecoration(
                            isDense: true,
                            border: InputBorder.none,
                            hintText: '搜索片名、番剧或电影…',
                            hintStyle: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11.5,
                              color: palette.textMuted,
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 11,
                            ),
                          ),
                        ),
                      ),
                      if (query.trim().isNotEmpty) ...<Widget>[
                        GestureDetector(
                          onTap: () {
                            _searchController.clear();
                            ref.read(libraryQueryProvider.notifier).clear();
                            ref
                                .read(libraryOnlineSearchProvider.notifier)
                                .clear();
                          },
                          child: Container(
                            width: 32,
                            alignment: Alignment.center,
                            child: Text(
                              '✕',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                                color: palette.textMuted,
                              ),
                            ),
                          ),
                        ),
                        GestureDetector(
                          key: const Key('library-online-search-btn'),
                          onTap: () => ref
                              .read(libraryOnlineSearchProvider.notifier)
                              .searchOnline(query),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 13),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: palette.accent,
                              border: Border(
                                left: BorderSide(
                                  color: palette.borderStrong,
                                  width: 1.5,
                                ),
                              ),
                            ),
                            child: const Text(
                              '在线检索',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.6,
                                color: Color(0xFFEAE5DA),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                // 在线元数据 + 开源影视源检索展开区
                if (onlineState.hasSession) ...<Widget>[
                  const SizedBox(height: 12),
                  LibraryOnlineResultsPanel(
                    state: onlineState,
                    existingMediaIds: existingIds,
                    onClose: () =>
                        ref.read(libraryOnlineSearchProvider.notifier).clear(),
                    onImportMetadata: _importMetadataCandidate,
                    onLongPressMetadata: _importMetadataCandidateWithChoice,
                    onPlaySourceHit: (hit) => _playSourceHit(hit, allMedia),
                    onSniffSourceHit: (hit) => _sniffSourceHit(hit, allMedia),
                  ),
                ],

                // 3. 本周追更日历条
                if (airingList.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 16),
                  Text(
                    'WEEKLY AIRING · 本周追更日历',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 10,
                      letterSpacing: 1.2,
                      color: palette.bronze,
                    ),
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    key: const Key('library-airing-strip'),
                    height: 52,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: airingList.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (context, idx) {
                        final item = airingList[idx];
                        final meta = MediaMeta.parse(item.metaJson);
                        return GestureDetector(
                          key: Key('airing-pill-${item.id}'),
                          onTap: () => ReelPlaybackLauncher.launch(
                            context: context,
                            ref: ref,
                            item: item,
                          ),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: palette.surface,
                              border: Border.all(color: palette.line),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 2,
                                  ),
                                  color: palette.accent,
                                  child: Text(
                                    weekdayShortLabel(item.airWeekday ?? 1),
                                    style: const TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 9,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFFEAE5DA),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      item.title,
                                      style: TextStyle(
                                        fontFamily: 'serif',
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: palette.text,
                                      ),
                                    ),
                                    Text(
                                      meta.resolveEpisodeBadge(
                                        item.currentEpisode,
                                      ),
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 9,
                                        color: palette.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],

                // 5. 猜你喜欢极简推荐条
                if (recommendation != null) ...<Widget>[
                  const SizedBox(height: 14),
                  Container(
                    key: const Key('library-for-you-banner'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: palette.surface,
                      border: Border.all(color: palette.line),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                recommendation.reasonLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 9,
                                  letterSpacing: 1.0,
                                  color: palette.accent,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                recommendation.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: 'serif',
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: palette.text,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        GestureDetector(
                          key: const Key('library-for-you-play'),
                          onTap: () => _playRecommendation(recommendation),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              border: Border.all(color: palette.accent),
                            ),
                            child: Text(
                              '放映 ▶',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: palette.accent,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 4),
              ]),
            ),
          ),

          // 6. 2:3 海报网格（手机 2 列 / iPad 4 列）
          if (filteredMedia.isEmpty && catalogItems.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 32),
              sliver: SliverToBoxAdapter(
                child: Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: palette.surface,
                    border: Border.all(color: palette.line),
                  ),
                  child: Column(
                    children: <Widget>[
                      ReelStar(size: 14, color: palette.accent),
                      const SizedBox(height: 8),
                      Text(
                        query.trim().isNotEmpty
                            ? '本地影库无匹配《$query》'
                            : '该分区暂无馆藏剧目',
                        style: TextStyle(
                          fontFamily: 'serif',
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: palette.text,
                        ),
                      ),
                      if (query.trim().isNotEmpty) ...<Widget>[
                        const SizedBox(height: 10),
                        GestureDetector(
                          onTap: () => ref
                              .read(libraryOnlineSearchProvider.notifier)
                              .searchOnline(query),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            color: palette.accent,
                            child: const Text(
                              '检索 TMDB / Bangumi 与开源源',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFFEAE5DA),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
              sliver: SliverGrid(
                key: const Key('library-poster-grid'),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: gridColumns,
                  crossAxisSpacing: isWide ? 16 : 14,
                  mainAxisSpacing: isWide ? 20 : 18,
                  // 2:3 海报 + 下方约 44px 片名与分区元信息
                  childAspectRatio: gridAspect,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  if (index < filteredMedia.length) {
                    final item = filteredMedia[index];
                    return _LibraryPosterCard(
                      item: item,
                      globalEmblemId: appearance.globalEmblemId,
                      applyPrintFilter: appearance.posterPrintFilter,
                      onTap: () => MediaDetailScreen.open(context, item.id),
                      onLongPress: () => _showMediaQuickActions(item),
                    );
                  }
                  final entry = catalogItems[index - filteredMedia.length];
                  return _CatalogPosterCard(
                    entry: entry,
                    applyPrintFilter: appearance.posterPrintFilter,
                    onTap: () => _openCatalogItem(entry),
                    onLongPress: () => _importCatalogItem(entry),
                  );
                }, childCount: filteredMedia.length + catalogItems.length),
              ),
            ),
        ],
      ),
    );
  }
}

class _LibraryPosterCard extends StatelessWidget {
  const _LibraryPosterCard({
    required this.item,
    required this.globalEmblemId,
    required this.applyPrintFilter,
    required this.onTap,
    required this.onLongPress,
  });

  final MediaItem item;
  final String? globalEmblemId;
  final bool applyPrintFilter;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    final meta = MediaMeta.parse(item.metaJson);
    final status = MediaStatus.fromDb(item.status);
    final emblem = globalEmblemId != null
        ? ReelEmblems.byId(globalEmblemId)
        : ReelEmblems.byId(meta.emblemId ?? ReelEmblems.forSeed(item.title).id);

    return GestureDetector(
      key: Key('library-poster-${item.id}'),
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: AspectRatio(
              aspectRatio: 2 / 3,
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF0D1113),
                  border: Border.all(color: palette.borderStrong, width: 1.5),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: palette.shadowHard,
                      offset: const Offset(3, 3),
                      blurRadius: 0,
                    ),
                  ],
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    PrintPosterArt(
                      title: item.title,
                      subtitle: meta.year,
                      posterUrl: item.posterUrl,
                      posterKey: meta.posterKey,
                      applyPrintFilter: applyPrintFilter,
                    ),
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 2,
                        ),
                        color: palette.accent,
                        child: Text(
                          status.label,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFEAE5DA),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              SvgPicture.string(
                emblem.buildSvg(palette.accent),
                width: 14,
                height: 14,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'serif',
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: palette.text,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            '${item.category} · ${meta.resolveEpisodeBadge(item.currentEpisode)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 10,
              color: palette.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _CatalogPosterCard extends StatelessWidget {
  const _CatalogPosterCard({
    required this.entry,
    required this.applyPrintFilter,
    required this.onTap,
    this.onLongPress,
  });

  final CatalogEntry entry;
  final bool applyPrintFilter;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    return GestureDetector(
      key: Key('library-catalog-${entry.id}'),
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: AspectRatio(
              aspectRatio: 2 / 3,
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF0D1113),
                  border: Border.all(color: palette.borderStrong, width: 1.5),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: palette.shadowHard,
                      offset: const Offset(3, 3),
                      blurRadius: 0,
                    ),
                  ],
                ),
                child: PrintPosterArt(
                  title: entry.title,
                  subtitle: entry.year,
                  posterUrl: entry.posterUrl.isEmpty ? null : entry.posterUrl,
                  applyPrintFilter: applyPrintFilter,
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            entry.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: palette.text,
            ),
          ),
          Text(
            '${entry.year.isNotEmpty ? entry.year : '—'} · ${entry.category}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 9,
              color: palette.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _LibraryHeaderBtn extends StatelessWidget {
  const _LibraryHeaderBtn({
    super.key,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 32,
        constraints: const BoxConstraints(minWidth: 52),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active ? palette.accent : palette.surface,
          border: Border.all(
            color: active ? palette.accent : palette.borderStrong,
            width: 1.4,
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: palette.shadowHard,
              offset: const Offset(2, 2),
              blurRadius: 0,
            ),
          ],
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
            color: active ? const Color(0xFFEAE5DA) : palette.text,
          ),
        ),
      ),
    );
  }
}
