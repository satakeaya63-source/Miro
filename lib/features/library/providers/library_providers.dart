import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/db/app_database.dart';
import '../../../data/db/db_provider.dart';
import '../../../data/db/models/db_enums.dart';

import '../../sources/models/source_models.dart';
import '../../sync/providers/sync_providers.dart';
import '../services/library_catalog_service.dart';
import '../services/maccms_catalog_service.dart';
import '../services/metadata_models.dart';
import '../services/metadata_preferences.dart';

/// 影库筛选分区状态（全部 / 日漫 / 美漫 / 国产剧 / 电影）
final libraryCategoryProvider =
    NotifierProvider<LibraryCategoryNotifier, String>(
      LibraryCategoryNotifier.new,
    );

class LibraryCategoryNotifier extends Notifier<String> {
  @override
  String build() => '全部';

  void select(String category) {
    if (state != category) state = category;
  }
}

/// 影库搜索关键词状态
final libraryQueryProvider = NotifierProvider<LibraryQueryNotifier, String>(
  LibraryQueryNotifier.new,
);

class LibraryQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void update(String value) {
    if (state != value) state = value;
  }

  void clear() {
    if (state.isNotEmpty) state = '';
  }
}

/// 馆藏排序方式
enum LibrarySortMode {
  recent('最近更新'),
  yearDesc('年份最新'),
  ratingDesc('评分最高'),
  titleAsc('片名排序');

  const LibrarySortMode(this.label);
  final String label;
}

final librarySortProvider =
    NotifierProvider<LibrarySortNotifier, LibrarySortMode>(
      LibrarySortNotifier.new,
    );

class LibrarySortNotifier extends Notifier<LibrarySortMode> {
  @override
  LibrarySortMode build() => LibrarySortMode.recent;

  void select(LibrarySortMode mode) {
    if (state != mode) state = mode;
  }
}

/// 影库页签：馆藏剧目 / 内置 B 站
final libraryModeProvider = NotifierProvider<LibraryModeNotifier, String>(
  LibraryModeNotifier.new,
);

class LibraryModeNotifier extends Notifier<String> {
  @override
  String build() => 'library';

  void select(String mode) {
    if (state != mode) state = mode;
  }
}

/// 每次打开 App 触发一次目录更新（provider 非 autoDispose，同一次启动不重复拉）
final libraryCatalogRefreshProvider = FutureProvider<int>((ref) async {
  final service = LibraryCatalogService(
    metadataService: ref.watch(metadataServiceProvider),
    mediaDao: ref.watch(mediaDaoProvider),
  );
  return service.refreshCatalog();
});

/// 全部馆藏剧目实时流（供追更日历、手动补录下拉与猜你喜欢使用）
final allLibraryMediaProvider = StreamProvider<List<MediaItem>>((ref) {
  return ref.watch(mediaDaoProvider).watchAll();
});

/// 按分区与搜索词实时筛选后的馆藏剧目列表
final filteredLibraryMediaProvider = StreamProvider<List<MediaItem>>((ref) {
  final category = ref.watch(libraryCategoryProvider);
  final query = ref.watch(libraryQueryProvider);
  return ref
      .watch(mediaDaoProvider)
      .watchLibrary(category: category, query: query);
});

/// 本周追更日历（筛选带 airWeekday 的剧目，按周一..周日排序）
final weeklyAiringProvider = Provider<List<MediaItem>>((ref) {
  final all = ref.watch(allLibraryMediaProvider).value ?? const <MediaItem>[];
  final airing = all.where((m) => m.airWeekday != null).toList();
  airing.sort((a, b) {
    final cmp = (a.airWeekday ?? 8).compareTo(b.airWeekday ?? 8);
    if (cmp != 0) return cmp;
    return b.updatedAt.compareTo(a.updatedAt);
  });
  return airing;
});

/// 已启用的影视源数量（供设置页源管理使用）
final videoSourcesStreamProvider = StreamProvider<List<VideoSource>>((ref) {
  return ref.watch(sourceDaoProvider).watchAll();
});

/// 猜你喜欢推荐（结合同类型/同标签本地想看或在线同类型高分作品推荐，杜绝跨类型乱推在看片）
final libraryRecommendationProvider = FutureProvider<LibraryRecommendation?>((
  ref,
) async {
  final db = ref.watch(appDatabaseProvider);
  // 监听库变化以便增删剧目后自动刷新
  final library =
      ref.watch(allLibraryMediaProvider).value ??
      await db.select(db.mediaItems).get();
  if (library.isEmpty) return null;

  final sessions = await db.sessionDao.getInRange();
  final reviews = await db.reviewDao.getActiveReviews();

  final durationByMedia = <String, int>{};
  for (final s in sessions) {
    durationByMedia[s.mediaId] =
        (durationByMedia[s.mediaId] ?? 0) + s.wallDurationSec;
  }

  final ratingByMedia = <String, double>{};
  for (final r in reviews) {
    final prev = ratingByMedia[r.mediaId];
    if (prev == null || r.rating > prev) {
      ratingByMedia[r.mediaId] = r.rating;
    }
  }

  final metaService = ref.watch(metadataServiceProvider);
  return metaService.computeRecommendation(
    library: library,
    durationByMediaId: durationByMedia,
    ratingByMediaId: ratingByMedia,
    allowRemote: true,
  );
});

/// 在线元数据 + 开源影视源双轨搜索状态
class LibraryOnlineSearchState {
  const LibraryOnlineSearchState({
    this.query = '',
    this.loading = false,
    this.metadataHits = const <MetadataCandidate>[],
    this.sourceHits = const <SourceSearchResult>[],
    this.error,
  });

  final String query;
  final bool loading;
  final List<MetadataCandidate> metadataHits;
  final List<SourceSearchResult> sourceHits;
  final String? error;

  bool get hasSession => query.isNotEmpty;
}

final libraryOnlineSearchProvider =
    NotifierProvider<LibraryOnlineSearchController, LibraryOnlineSearchState>(
      LibraryOnlineSearchController.new,
    );

class LibraryOnlineSearchController extends Notifier<LibraryOnlineSearchState> {
  @override
  LibraryOnlineSearchState build() => const LibraryOnlineSearchState();

  Future<void> searchOnline(String rawQuery) async {
    final q = rawQuery.trim();
    if (q.isEmpty) {
      clear();
      return;
    }

    state = LibraryOnlineSearchState(query: q, loading: true);
    try {
      final metaService = ref.read(metadataServiceProvider);
      final sourceAggregator = ref.read(sourceAggregatorProvider);
      final category = ref.read(libraryCategoryProvider);
      final order = ref.read(metadataSourceOrderProvider);

      final results = await Future.wait<Object>(<Future<Object>>[
        metaService.searchOrdered(q, order: order, categoryFilter: category),
        sourceAggregator.searchAllEnabled(q),
      ]);

      final metaHits = results[0] as List<MetadataCandidate>;
      final srcHits = results[1] as List<SourceSearchResult>;

      state = LibraryOnlineSearchState(
        query: q,
        loading: false,
        metadataHits: metaHits,
        sourceHits: srcHits,
      );
    } catch (err) {
      state = LibraryOnlineSearchState(
        query: q,
        loading: false,
        error: '在线检索失败：$err',
      );
    }
  }

  void clear() {
    state = const LibraryOnlineSearchState();
  }
}

/// 周几标签格式化（周一..周日）
String weekdayShortLabel(int weekday) {
  switch (weekday) {
    case 1:
      return '周一';
    case 2:
      return '周二';
    case 3:
      return '周三';
    case 4:
      return '周四';
    case 5:
      return '周五';
    case 6:
      return '周六';
    case 7:
      return '周日';
    default:
      return '连载';
  }
}

/// 影库分区选项卡清单
const List<String> libraryFilterCategories = <String>[
  '全部',
  MediaCategories.animeJp,
  MediaCategories.animeUs,
  MediaCategories.dramaCn,
  MediaCategories.movie,
];

/// 在线「发现好片」：豆瓣一周口碑 + Bangumi 高分，每次打开现拉
final libraryDiscoverProvider =
    FutureProvider.autoDispose<List<MetadataCandidate>>((ref) async {
      return ref.watch(metadataServiceProvider).discoverFilms();
    });

/// 发现页当前分类（MacCMS type_id）
final discoverCategoryProvider =
    NotifierProvider<DiscoverCategoryNotifier, int>(
      DiscoverCategoryNotifier.new,
    );

class DiscoverCategoryNotifier extends Notifier<int> {
  @override
  int build() => 5;

  void select(int typeId) {
    if (state != typeId) state = typeId;
  }
}

final maccmsCatalogServiceProvider = Provider<MaccmsCatalogService>((ref) {
  return MaccmsCatalogService();
});

/// 发现页筛选：年份 / 地区（红牛接口不支持服务端筛选，本地扫库过滤）
final discoverYearProvider = NotifierProvider<DiscoverFilterNotifier, String>(
  DiscoverFilterNotifier.new,
);

class DiscoverFilterNotifier extends Notifier<String> {
  @override
  String build() => '';

  void select(String value) {
    if (state != value) state = value;
  }
}

final discoverAreaProvider = NotifierProvider<DiscoverFilterNotifier, String>(
  DiscoverFilterNotifier.new,
);

class DiscoverFeedState {
  const DiscoverFeedState({
    required this.items,
    required this.nextPage,
    required this.hasMore,
    this.loadingMore = false,
  });

  final List<CatalogEntry> items;
  final int nextPage;
  final bool hasMore;
  final bool loadingMore;

  DiscoverFeedState copyWith({
    List<CatalogEntry>? items,
    int? nextPage,
    bool? hasMore,
    bool? loadingMore,
  }) {
    return DiscoverFeedState(
      items: items ?? this.items,
      nextPage: nextPage ?? this.nextPage,
      hasMore: hasMore ?? this.hasMore,
      loadingMore: loadingMore ?? this.loadingMore,
    );
  }
}

class DiscoverFeedNotifier extends AsyncNotifier<DiscoverFeedState> {
  static const int _pageSize = 30;

  /// 筛选时一次并发扫多少页（每页 100 条）
  static const int _scanBatch = 3;

  @override
  Future<DiscoverFeedState> build() async {
    ref.watch(discoverCategoryProvider);
    ref.watch(discoverYearProvider);
    ref.watch(discoverAreaProvider);
    final filtersActive =
        ref.read(discoverYearProvider).isNotEmpty ||
        ref.read(discoverAreaProvider).isNotEmpty;
    if (!filtersActive) {
      final page = await _service.fetchPage(
        typeId: ref.read(discoverCategoryProvider),
        page: 1,
        pageSize: _pageSize,
      );
      return DiscoverFeedState(
        items: page.items,
        nextPage: 2,
        hasMore: page.hasMore,
      );
    }
    final result = await _scanPages(startPage: 1);
    return DiscoverFeedState(
      items: result.items,
      nextPage: result.nextPage,
      hasMore: result.hasMore,
    );
  }

  MaccmsCatalogService get _service => ref.read(maccmsCatalogServiceProvider);

  bool _matches(CatalogEntry e) {
    final year = ref.read(discoverYearProvider);
    final area = ref.read(discoverAreaProvider);
    if (year.isNotEmpty) {
      if (year == '更早') {
        final y = int.tryParse(e.year) ?? 9999;
        if (y >= 2020) return false;
      } else if (e.year != year) {
        return false;
      }
    }
    if (area.isNotEmpty && !e.area.contains(area)) return false;
    return true;
  }

  /// 筛选模式：并发扫 3 页×100 条，收够 ~24 条匹配再交给列表
  Future<({List<CatalogEntry> items, int nextPage, bool hasMore})> _scanPages({
    required int startPage,
  }) async {
    final typeId = ref.read(discoverCategoryProvider);
    final matched = <CatalogEntry>[];
    var page = startPage;
    var hasMore = true;
    var rounds = 0;
    while (hasMore && matched.length < 24 && rounds < 3) {
      final pages = <int>[for (var i = 0; i < _scanBatch; i++) page + i];
      final results = await Future.wait(
        pages.map(
          (p) => _service.fetchPage(typeId: typeId, page: p, pageSize: 100),
        ),
      );
      for (final r in results) {
        matched.addAll(r.items.where(_matches));
        if (!r.hasMore) {
          hasMore = false;
          break;
        }
      }
      page += _scanBatch;
      rounds++;
    }
    return (items: matched, nextPage: page, hasMore: hasMore);
  }

  Future<void> loadMore() async {
    final current = state.value;
    if (current == null || current.loadingMore || !current.hasMore) return;
    state = AsyncData(current.copyWith(loadingMore: true));
    try {
      final filtersActive =
          ref.read(discoverYearProvider).isNotEmpty ||
          ref.read(discoverAreaProvider).isNotEmpty;
      if (!filtersActive) {
        final next = await _service.fetchPage(
          typeId: ref.read(discoverCategoryProvider),
          page: current.nextPage,
          pageSize: _pageSize,
        );
        state = AsyncData(
          DiscoverFeedState(
            items: <CatalogEntry>[...current.items, ...next.items],
            nextPage: current.nextPage + 1,
            hasMore: next.hasMore,
          ),
        );
        return;
      }
      final batch = await _scanPages(startPage: current.nextPage);
      state = AsyncData(
        DiscoverFeedState(
          items: <CatalogEntry>[...current.items, ...batch.items],
          nextPage: batch.nextPage,
          hasMore: batch.hasMore,
        ),
      );
    } catch (_) {
      state = AsyncData(current.copyWith(loadingMore: false));
    }
  }
}

final discoverFeedProvider =
    AsyncNotifierProvider<DiscoverFeedNotifier, DiscoverFeedState>(
      DiscoverFeedNotifier.new,
    );
