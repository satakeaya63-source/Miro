import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/reel_shell.dart';
import '../../../core/theme/reel_palette.dart';
import '../../../core/theme/theme_controller.dart';
import '../../../core/utils/duration_formatter.dart';
import '../../../core/widgets/print_poster_art.dart';
import '../../../core/widgets/reel_star.dart';
import '../../../data/db/app_database.dart';
import '../../../data/db/db_provider.dart';
import '../../../data/db/models/db_enums.dart';
import '../../../data/db/models/media_meta.dart';
import '../providers/category_providers.dart';
import '../providers/library_layout_provider.dart';
import 'media_detail_screen.dart';
import 'widgets/manual_log_dialog.dart';

enum _WatchedStatusTab {
  all('全部', null),
  watching('在看', MediaStatus.watching),
  wishlist('想看', MediaStatus.wishlist),
  completed('看完', MediaStatus.completed),
  onHold('待看', MediaStatus.onHold);

  const _WatchedStatusTab(this.label, this.status);
  final String label;
  final MediaStatus? status;
}

enum _WatchedSortMode {
  recent('最近动态'),
  durationDesc('观看时长'),
  ratingDesc('评分最高'),
  yearDesc('年份最新'),
  titleAsc('片名排序');

  const _WatchedSortMode(this.label);
  final String label;
}

/// 帷幕之下：剧院幕布主题观影档案
///
/// - 剧场帷幕版画页眉（褶皱幕帘 + 铜金穗饰 + 补录入口）
/// - 与在看 / 想看 / 看完 / 待看一致的状态分页
/// - 每页统一配备等高「排序」与「筛选」（将分区与标签收纳为一个筛选面板）
/// - 支持在设置页切换每行 1 / 2 / 3 部排布
class WatchedScreen extends ConsumerStatefulWidget {
  const WatchedScreen({super.key});

  @override
  ConsumerState<WatchedScreen> createState() => _WatchedScreenState();
}

class _WatchedScreenState extends ConsumerState<WatchedScreen> {
  _WatchedStatusTab _statusTab = _WatchedStatusTab.all;
  _WatchedSortMode _sortMode = _WatchedSortMode.recent;
  String _category = '全部';
  String? _tag;

  void _showToast(String message) {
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

  Future<void> _openManualLog(List<MediaItem> allMedia) async {
    final result = await ManualLogDialog.show(
      context: context,
      mediaItems: allMedia,
    );
    if (result != null && mounted) {
      _showToast(
        '已补录《${result.mediaTitle}》${result.episodeLabel} · ${result.minutes}m',
      );
    }
  }

  Future<void> _openSortSheet() async {
    final picked = await showModalBottomSheet<_WatchedSortMode>(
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
            key: const Key('watched-sort-sheet'),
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
                      'SORT · 排序方式',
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
              ..._WatchedSortMode.values.map(
                (m) => ListTile(
                  key: Key('watched-sort-${m.name}'),
                  dense: true,
                  selected: m == _sortMode,
                  trailing: m == _sortMode
                      ? ReelStar(size: 10, color: p.accent)
                      : null,
                  title: Text(
                    m.label,
                    style: TextStyle(
                      fontFamily: 'serif',
                      fontSize: 14,
                      color: m == _sortMode ? p.accent : p.text,
                      fontWeight: m == _sortMode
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
    if (picked != null && mounted) {
      setState(() => _sortMode = picked);
    }
  }

  Future<void> _openFilterSheet(List<String> allTags) async {
    final cats = <String>['全部', ...ref.read(mediaCategoriesProvider)];
    var nextCat = _category;
    var nextTag = _tag;

    final applied = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: context.reelPalette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
        side: BorderSide(color: context.reelPalette.borderStrong, width: 1.5),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final p = ctx.reelPalette;
          return SafeArea(
            child: Padding(
              key: const Key('watched-filter-sheet'),
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          ReelStar(size: 10, color: p.accent),
                          const SizedBox(width: 8),
                          Text(
                            'FILTER · 分区与标签筛选',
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
                      GestureDetector(
                        onTap: () => setSheet(() {
                          nextCat = '全部';
                          nextTag = null;
                        }),
                        child: Text(
                          '重置',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: p.accent,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'CATEGORY · 分区',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 9.5,
                      color: p.textMuted,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: cats
                        .map((c) {
                          final active = nextCat == c;
                          return GestureDetector(
                            key: Key('watched-cat-$c'),
                            onTap: () => setSheet(() => nextCat = c),
                            child: Container(
                              height: 30,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                              ),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: active ? p.accent : p.surfaceAlt,
                                border: Border.all(
                                  color: active ? p.accent : p.borderStrong,
                                ),
                              ),
                              child: Text(
                                c,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 10.5,
                                  fontWeight: active
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: active
                                      ? const Color(0xFFEAE5DA)
                                      : p.text,
                                ),
                              ),
                            ),
                          );
                        })
                        .toList(growable: false),
                  ),
                  if (allTags.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 14),
                    Text(
                      'TAGS · 标签',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 9.5,
                        color: p.textMuted,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: <String?>[null, ...allTags]
                          .map((t) {
                            final active = nextTag == t;
                            return GestureDetector(
                              key: Key('watched-tag-${t ?? 'all'}'),
                              onTap: () => setSheet(() => nextTag = t),
                              child: Container(
                                height: 28,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                ),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: active ? p.bronze : p.surfaceAlt,
                                  border: Border.all(
                                    color: active ? p.bronze : p.line,
                                  ),
                                ),
                                child: Text(
                                  t == null ? '不限标签' : '#$t',
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 10,
                                    fontWeight: active
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: active
                                        ? const Color(0xFF13191B)
                                        : p.textMuted,
                                  ),
                                ),
                              ),
                            );
                          })
                          .toList(growable: false),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: GestureDetector(
                          onTap: () => Navigator.of(ctx).pop(false),
                          child: Container(
                            height: 36,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: p.borderStrong,
                                width: 1.4,
                              ),
                            ),
                            child: Text(
                              '取消',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: p.text,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: GestureDetector(
                          key: const Key('watched-filter-apply'),
                          onTap: () => Navigator.of(ctx).pop(true),
                          child: Container(
                            height: 36,
                            color: p.accent,
                            alignment: Alignment.center,
                            child: const Text(
                              '应用筛选',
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
      ),
    );
    if (applied == true && mounted) {
      setState(() {
        _category = nextCat;
        _tag = nextTag;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    final db = ref.watch(appDatabaseProvider);
    final appearance = ref.watch(appearanceControllerProvider);
    final columns = ref.watch(watchedLayoutProvider);
    final isWide = MediaQuery.sizeOf(context).width >= ReelShell.ipadBreakpoint;

    return SafeArea(
      bottom: false,
      child: StreamBuilder<List<MediaItem>>(
        stream: db.mediaDao.watchAll(),
        builder: (context, mediaSnap) {
          return StreamBuilder<List<WatchSession>>(
            stream: db.sessionDao.watchRecent(limit: 500),
            builder: (context, sessionSnap) {
              final sessions = sessionSnap.data ?? const <WatchSession>[];
              final totals = <String, int>{};
              final lastAt = <String, DateTime>{};
              for (final s in sessions) {
                totals[s.mediaId] =
                    (totals[s.mediaId] ?? 0) + s.wallDurationSec;
                if (lastAt[s.mediaId] == null ||
                    s.startTime.isAfter(lastAt[s.mediaId]!)) {
                  lastAt[s.mediaId] = s.startTime;
                }
              }

              final allUserMedia = (mediaSnap.data ?? const <MediaItem>[])
                  .where((m) => MediaStatus.fromDb(m.status) != MediaStatus.browsed)
                  .toList(growable: false);

              DateTime seenAt(MediaItem m) => lastAt[m.id] ?? m.updatedAt;

              // 按状态分页筛选
              var list = allUserMedia.where((m) {
                final st = _statusTab.status;
                if (st == null) return true;
                return MediaStatus.fromDb(m.status) == st;
              }).toList();

              final allTags = <String>{
                for (final m in allUserMedia) ...MediaMeta.parse(m.metaJson).tags,
              }.toList()..sort();

              if (_tag != null && !allTags.contains(_tag)) {
                _tag = null;
              }
              if (_category != '全部') {
                list = list.where((m) => m.category == _category).toList();
              }
              if (_tag != null) {
                list = list
                    .where(
                      (m) => MediaMeta.parse(m.metaJson).tags.contains(_tag),
                    )
                    .toList();
              }

              // 排序
              switch (_sortMode) {
                case _WatchedSortMode.recent:
                  list.sort((a, b) => seenAt(b).compareTo(seenAt(a)));
                case _WatchedSortMode.durationDesc:
                  list.sort(
                    (a, b) => (totals[b.id] ?? 0).compareTo(totals[a.id] ?? 0),
                  );
                case _WatchedSortMode.ratingDesc:
                  list.sort((a, b) {
                    final ra = MediaMeta.parse(a.metaJson).rating ?? -1;
                    final rb = MediaMeta.parse(b.metaJson).rating ?? -1;
                    return rb.compareTo(ra);
                  });
                case _WatchedSortMode.yearDesc:
                  list.sort((a, b) {
                    final ya = MediaMeta.parse(a.metaJson).year;
                    final yb = MediaMeta.parse(b.metaJson).year;
                    return yb.compareTo(ya);
                  });
                case _WatchedSortMode.titleAsc:
                  list.sort((a, b) => a.title.compareTo(b.title));
              }

              final activeFilters =
                  (_category != '全部' ? 1 : 0) + (_tag != null ? 1 : 0);
              final sortActive = _sortMode != _WatchedSortMode.recent;
              final effectiveCols = isWide ? math.max(columns, 3) : columns;

              return CustomScrollView(
                key: const Key('watched-screen'),
                slivers: <Widget>[
                  // 1. 帷幕主题页眉
                  SliverToBoxAdapter(
                    child: _TheaterCurtainBanner(
                      count: list.length,
                      onManualLog: () => _openManualLog(allUserMedia),
                    ),
                  ),

                  // 2. 状态分页栏 + 等高 排序 / 筛选 操作条
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      isWide ? 24 : 16,
                      12,
                      isWide ? 24 : 16,
                      12,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          // 状态分类切换器：全部 / 在看 / 想看 / 看完 / 待看
                          Container(
                            height: 34,
                            decoration: BoxDecoration(
                              color: palette.surface,
                              border: Border.all(
                                color: palette.borderStrong,
                                width: 1.5,
                              ),
                            ),
                            child: Row(
                              children: _WatchedStatusTab.values
                                  .asMap()
                                  .entries
                                  .map((entry) {
                                    final tab = entry.value;
                                    final active = _statusTab == tab;
                                    return Expanded(
                                      child: GestureDetector(
                                        key: Key('watched-status-${tab.name}'),
                                        onTap: () =>
                                            setState(() => _statusTab = tab),
                                        child: Container(
                                          alignment: Alignment.center,
                                          decoration: BoxDecoration(
                                            color: active
                                                ? palette.accent
                                                : Colors.transparent,
                                            border:
                                                entry.key ==
                                                    _WatchedStatusTab
                                                            .values
                                                            .length -
                                                        1
                                                ? null
                                                : Border(
                                                    right: BorderSide(
                                                      color: palette.line,
                                                    ),
                                                  ),
                                          ),
                                          child: Text(
                                            tab.label,
                                            style: TextStyle(
                                              fontFamily: 'monospace',
                                              fontSize: 10.5,
                                              fontWeight: active
                                                  ? FontWeight.w700
                                                  : FontWeight.w500,
                                              color: active
                                                  ? const Color(0xFFEAE5DA)
                                                  : palette.text,
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  })
                                  .toList(growable: false),
                            ),
                          ),
                          const SizedBox(height: 10),
                          // 排序键 + 筛选键 + 当前状态计数（按钮高度严格一致）
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  activeFilters > 0
                                      ? '${_category != '全部' ? _category : '全部分区'}${_tag != null ? ' · #$_tag' : ''}'
                                      : '${_statusTab.label}剧目 · ${_sortMode.label}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 10,
                                    color: palette.bronze,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              _WatchedToolBtn(
                                key: const Key('watched-sort-button'),
                                label: sortActive ? '排序 ·' : '排序',
                                active: sortActive,
                                onTap: _openSortSheet,
                              ),
                              const SizedBox(width: 6),
                              _WatchedToolBtn(
                                key: const Key('watched-filter-button'),
                                label: activeFilters > 0
                                    ? '筛选 ($activeFilters)'
                                    : '筛选',
                                active: activeFilters > 0,
                                onTap: () => _openFilterSheet(allTags),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),

                  // 3. 空态或 1/2/3 列网格内容
                  if (list.isEmpty)
                    SliverPadding(
                      padding: EdgeInsets.symmetric(
                        horizontal: isWide ? 24 : 16,
                        vertical: 16,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: Container(
                          padding: const EdgeInsets.all(24),
                          decoration: BoxDecoration(
                            color: palette.surface,
                            border: Border.all(
                              color: palette.borderStrong,
                              width: 1.2,
                            ),
                          ),
                          child: Column(
                            children: <Widget>[
                              ReelStar(size: 14, color: palette.accent),
                              const SizedBox(height: 10),
                              Text(
                                allUserMedia.isEmpty
                                    ? '帷幕初启 · 点击右上角「+ 补录」记录看过的影片，或前往馆藏挑一部收入片单。'
                                    : '当前分类与筛选下暂无剧目。',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: palette.textMuted,
                                  height: 1.6,
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  else if (effectiveCols == 1)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        isWide ? 24 : 16,
                        0,
                        isWide ? 24 : 16,
                        28,
                      ),
                      sliver: SliverList(
                        delegate: SliverChildBuilderDelegate((context, idx) {
                          final item = list[idx];
                          return _WatchedRowCard(
                            item: item,
                            totalSec: totals[item.id] ?? 0,
                            applyPrintFilter: appearance.posterPrintFilter,
                            onTap: () => MediaDetailScreen.open(context, item.id),
                            onTapTag: (t) => setState(() => _tag = t),
                          );
                        }, childCount: list.length),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        isWide ? 24 : 16,
                        0,
                        isWide ? 24 : 16,
                        28,
                      ),
                      sliver: SliverGrid(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: effectiveCols,
                          crossAxisSpacing: 12,
                          mainAxisSpacing: 16,
                          childAspectRatio: effectiveCols == 3 ? 0.50 : 0.55,
                        ),
                        delegate: SliverChildBuilderDelegate((context, idx) {
                          final item = list[idx];
                          return _WatchedGridCard(
                            item: item,
                            totalSec: totals[item.id] ?? 0,
                            applyPrintFilter: appearance.posterPrintFilter,
                            onTap: () => MediaDetailScreen.open(context, item.id),
                          );
                        }, childCount: list.length),
                      ),
                    ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

/// 剧场帷幕版画页眉（褶皱幕布 + 金铜饰边 + 补录按钮）
class _TheaterCurtainBanner extends StatelessWidget {
  const _TheaterCurtainBanner({
    required this.count,
    required this.onManualLog,
  });

  final int count;
  final VoidCallback onManualLog;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(
          bottom: BorderSide(color: palette.borderStrong, width: 1.5),
        ),
      ),
      child: Stack(
        children: <Widget>[
          // 顶部剧场帷幕褶皱装饰画
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 28,
            child: IgnorePointer(
              child: CustomPaint(
                painter: _CurtainValancePainter(
                  drapeColor: palette.accent.withValues(
                    alpha: palette.isDark ? 0.30 : 0.16,
                  ),
                  trimColor: palette.bronze,
                  lineColor: palette.borderStrong.withValues(alpha: 0.45),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 30, 16, 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          ReelStar(size: 9, color: palette.accent),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'BEHIND THE CURTAIN · 放映档案',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 9.5,
                                letterSpacing: 1.2,
                                color: palette.bronze,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: <Widget>[
                          Text(
                            '帷幕之下',
                            style: TextStyle(
                              fontFamily: 'serif',
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              color: palette.text,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '$count 部',
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 10.5,
                              color: palette.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  key: const Key('watched-manual-log-btn'),
                  onTap: onManualLog,
                  child: Container(
                    height: 32,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: palette.accent,
                      border: Border.all(
                        color: palette.borderStrong,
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
                    child: const Text(
                      '+ 补录',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFEAE5DA),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 剧场帷幕波浪垂帘绘制器
class _CurtainValancePainter extends CustomPainter {
  const _CurtainValancePainter({
    required this.drapeColor,
    required this.trimColor,
    required this.lineColor,
  });

  final Color drapeColor;
  final Color trimColor;
  final Color lineColor;

  @override
  void paint(Canvas canvas, Size size) {
    final fillPaint = Paint()..color = drapeColor;
    final trimPaint = Paint()
      ..color = trimColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final pleatPaint = Paint()
      ..color = lineColor
      ..strokeWidth = 0.7;

    const swagCount = 5;
    final swagW = size.width / swagCount;
    final path = Path()..moveTo(0, 0);
    final edgePath = Path();

    for (var i = 0; i < swagCount; i++) {
      final x0 = i * swagW;
      final x1 = (i + 1) * swagW;
      final midX = (x0 + x1) / 2;
      if (i == 0) {
        path.lineTo(0, size.height * 0.42);
        edgePath.moveTo(0, size.height * 0.42);
      }
      path.quadraticBezierTo(midX, size.height * 1.05, x1, size.height * 0.42);
      edgePath.quadraticBezierTo(
        midX,
        size.height * 1.05,
        x1,
        size.height * 0.42,
      );
      // 垂直幕布褶皱线条
      for (final f in const <double>[0.25, 0.5, 0.75]) {
        final px = x0 + swagW * f;
        final bottomY = size.height * (0.42 + 0.34 * math.sin(f * math.pi));
        canvas.drawLine(Offset(px, 0), Offset(px, bottomY), pleatPaint);
      }
      // 幕布节口小穗饰
      if (i > 0) {
        canvas.drawCircle(
          Offset(x0, size.height * 0.46),
          2.1,
          Paint()..color = trimColor,
        );
      }
    }
    path
      ..lineTo(size.width, 0)
      ..close();

    canvas.drawPath(path, fillPaint);
    canvas.drawPath(edgePath, trimPaint);
  }

  @override
  bool shouldRepaint(_CurtainValancePainter oldDelegate) =>
      oldDelegate.drapeColor != drapeColor ||
      oldDelegate.trimColor != trimColor ||
      oldDelegate.lineColor != lineColor;
}

class _WatchedToolBtn extends StatelessWidget {
  const _WatchedToolBtn({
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

/// 单列模式下的丰满横排剧场档案卡
class _WatchedRowCard extends StatelessWidget {
  const _WatchedRowCard({
    required this.item,
    required this.totalSec,
    required this.applyPrintFilter,
    required this.onTap,
    required this.onTapTag,
  });

  final MediaItem item;
  final int totalSec;
  final bool applyPrintFilter;
  final VoidCallback onTap;
  final ValueChanged<String> onTapTag;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    final meta = MediaMeta.parse(item.metaJson);
    final status = MediaStatus.fromDb(item.status);
    final pct = meta.resolveProgressPct(
      currentEpisode: item.currentEpisode,
      totalEpisodes: item.totalEpisodes,
    );

    return GestureDetector(
      key: Key('watched-item-${item.id}'),
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: palette.surface,
          border: Border.all(color: palette.borderStrong, width: 1.2),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: palette.shadowHard,
              offset: const Offset(2, 2),
              blurRadius: 0,
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              width: 62,
              height: 92,
              decoration: BoxDecoration(
                color: const Color(0xFF0D1113),
                border: Border.all(color: palette.borderStrong, width: 1.2),
              ),
              child: PrintPosterArt(
                title: item.title,
                subtitle: meta.year,
                posterUrl: item.posterUrl,
                posterKey: meta.posterKey,
                applyPrintFilter: applyPrintFilter,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'serif',
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: palette.text,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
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
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          <String>[
                            item.category,
                            if (meta.year.isNotEmpty) meta.year,
                            meta.resolveEpisodeBadge(item.currentEpisode),
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 10,
                            color: palette.textMuted,
                          ),
                        ),
                      ),
                      Text(
                        totalSec > 0
                            ? DurationFormatter.formatCompact(totalSec)
                            : '尚无计时',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: palette.bronze,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 7),
                  ClipRect(
                    child: SizedBox(
                      height: 3,
                      child: Stack(
                        children: <Widget>[
                          Positioned.fill(
                            child: ColoredBox(color: palette.line),
                          ),
                          FractionallySizedBox(
                            widthFactor: (pct / 100.0).clamp(0.0, 1.0),
                            child: ColoredBox(color: palette.accent),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (meta.tags.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 7),
                    Wrap(
                      spacing: 5,
                      runSpacing: 4,
                      children: meta.tags
                          .take(4)
                          .map(
                            (t) => GestureDetector(
                              onTap: () => onTapTag(t),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  border: Border.all(color: palette.line),
                                ),
                                child: Text(
                                  '#$t',
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 9.5,
                                    color: palette.textMuted,
                                  ),
                                ),
                              ),
                            ),
                          )
                          .toList(growable: false),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 2列 / 3列海报卡片排版
class _WatchedGridCard extends StatelessWidget {
  const _WatchedGridCard({
    required this.item,
    required this.totalSec,
    required this.applyPrintFilter,
    required this.onTap,
  });

  final MediaItem item;
  final int totalSec;
  final bool applyPrintFilter;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    final meta = MediaMeta.parse(item.metaJson);
    final status = MediaStatus.fromDb(item.status);

    return GestureDetector(
      key: Key('watched-item-${item.id}'),
      onTap: onTap,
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
                      top: 5,
                      right: 5,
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
                            fontSize: 8.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFEAE5DA),
                          ),
                        ),
                      ),
                    ),
                    if (totalSec > 0)
                      Positioned(
                        left: 5,
                        bottom: 5,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          color: const Color(0xCC0D1113),
                          child: Text(
                            DurationFormatter.formatCompact(totalSec),
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 8.5,
                              fontWeight: FontWeight.w700,
                              color: palette.bronze,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            item.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'serif',
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: palette.text,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${item.category}${meta.year.isNotEmpty ? ' · ${meta.year}' : ''}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 9.5,
              color: palette.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}
