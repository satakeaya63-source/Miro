import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/reel_shell.dart';
import '../../../core/theme/reel_palette.dart';
import '../../../core/theme/theme_controller.dart';
import '../../../core/utils/duration_formatter.dart';
import '../../../core/widgets/reel_star.dart';
import '../../../data/db/app_database.dart';
import '../../../data/db/db_provider.dart';
import '../../../data/db/models/db_enums.dart';
import '../../../data/db/models/stats_models.dart';
import '../../library/presentation/media_detail_screen.dart';
import '../../reviews/presentation/widgets/cinema_ticket_card.dart';
import '../../reviews/presentation/widgets/laser_ticket_dialog.dart';
import '../../reviews/presentation/widgets/ticket_composer_dialog.dart';
import '../../reviews/providers/reviews_providers.dart';
import '../../sync/providers/sync_providers.dart';
import '../models/stats_module_config.dart';
import '../providers/stats_providers.dart';
import 'widgets/badge_hall_card.dart';
import 'widgets/module_manager_dialog.dart';
import 'widgets/stats_overview_cards.dart';
import 'widgets/stats_visual_cards.dart';

enum _StatsTopTab {
  ledger('统计'),
  comments('评论');

  const _StatsTopTab(this.label);
  final String label;
}

enum _CommentsSubTab {
  reviews('影评'),
  shutterNotes('快门笔记');

  const _CommentsSubTab(this.label);
  final String label;
}

/// 光影账簿（统计中心 + 评论档案双分页面）
///
/// - 统一四字标题：「光影账簿」
/// - 一级分页：「统计」 / 「评论」
/// - 评论页下二级分页：「影评」（截断预览 + 点击拆封镭射电影票） / 「快门笔记」
class StatsScreen extends ConsumerStatefulWidget {
  const StatsScreen({super.key});

  @override
  ConsumerState<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends ConsumerState<StatsScreen> {
  _StatsTopTab _topTab = _StatsTopTab.ledger;
  _CommentsSubTab _commentsSubTab = _CommentsSubTab.reviews;
  String _ticketFilter = 'all';

  Widget _buildModuleWidget({
    required StatsModuleId id,
    required StatsDashboardData data,
    required String? globalEmblemId,
    required bool isWide,
  }) {
    return switch (id) {
      StatsModuleId.summary => SummaryLedgerCard(
        summary: data.summary,
        longestStreakDays: data.longestStreakDays,
      ),
      StatsModuleId.chronicle => ChronicleCard(chronicle: data.chronicle),
      StatsModuleId.badges => BadgeHallCard(
        badges: data.badges,
        isWide: isWide,
      ),
      StatsModuleId.timeline => TimelineLedgerCard(
        entries: data.timeline,
        globalEmblemId: globalEmblemId,
        onDeleteEntry: (entry) =>
            ref.read(sessionDaoProvider).deleteById(entry.sessionId),
      ),
      StatsModuleId.moon => LunarHeatmapCard(buckets: data.heatmap),
      StatsModuleId.dial => AstronomicalDialCard(
        hourly: data.hourly,
        personaLabel: data.viewingPersona,
      ),
      StatsModuleId.records => PersonalRecordsCard(records: data.records),
      StatsModuleId.split => VinylGenreCard(items: data.categorySplit),
      StatsModuleId.deviceSplit => DualDeviceCard(items: data.deviceSplit),
      StatsModuleId.completion => CompletionLedgerCard(
        completion: data.completion,
      ),
    };
  }

  Future<void> _openComposer(
    List<MediaItem> choices, {
    Review? existing,
  }) async {
    if (choices.isEmpty) return;
    await TicketComposerDialog.show(
      context: context,
      mediaChoices: choices,
      existingReview: existing,
    );
  }

  Future<void> _toggleTicketStyle(Review review) async {
    final current = TicketStyle.fromDb(review.ticketStyle);
    final next = current == TicketStyle.light
        ? TicketStyle.dark
        : TicketStyle.light;
    await ref
        .read(reviewDaoProvider)
        .upsertReview(
          ReviewsCompanion.insert(
            reviewId: review.reviewId,
            mediaId: review.mediaId,
            rating: review.rating,
            content: review.content,
            ticketStyle: Value(next.dbValue),
            watchedSummary: Value(review.watchedSummary),
            isDeleted: Value(review.isDeleted),
            updatedAt: DateTime.now().toUtc(),
          ),
        );
  }

  Future<void> _openNoteSnapshot(TimestampNote note) async {
    final palette = context.reelPalette;
    final ts = DurationFormatter.formatHms(note.mediaTimestampSec);
    final future = ref
        .read(cloudSyncControllerProvider.notifier)
        .fetchNoteSnapshotOnDemand(note);

    await showDialog<void>(
      context: context,
      barrierColor: const Color(0xD607090A),
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 420),
          decoration: BoxDecoration(
            color: palette.surface,
            border: Border.all(color: palette.borderStrong, width: 2),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: palette.accent,
                offset: const Offset(5, 5),
                blurRadius: 0,
              ),
            ],
          ),
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    'STILL FRAME · [$ts]',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: palette.accent,
                    ),
                  ),
                  GestureDetector(
                    onTap: () => Navigator.of(ctx).pop(),
                    child: Text(
                      '✕',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 14,
                        color: palette.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              FutureBuilder<File?>(
                future: future,
                builder: (context, snap) {
                  if (snap.connectionState == ConnectionState.waiting) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Center(
                        child: Text(
                          '加载截帧中…',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 10.5,
                            color: palette.textMuted,
                          ),
                        ),
                      ),
                    );
                  }
                  final file = snap.data;
                  if (file == null || !file.existsSync()) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 18),
                      child: Text(
                        '未找到本地或云端截帧图片',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          color: palette.textMuted,
                        ),
                      ),
                    );
                  }
                  return Container(
                    decoration: BoxDecoration(
                      border: Border.all(color: palette.borderStrong),
                      color: const Color(0xFF0A0D0E),
                    ),
                    child: Image.file(file, fit: BoxFit.contain),
                  );
                },
              ),
              const SizedBox(height: 8),
              Text(
                note.noteText,
                style: TextStyle(fontSize: 12.5, color: palette.text),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    final isWide = MediaQuery.sizeOf(context).width >= ReelShell.ipadBreakpoint;

    return SafeArea(
      bottom: false,
      child: ListView(
        key: const Key('stats-screen'),
        padding: EdgeInsets.fromLTRB(
          isWide ? 24 : 16,
          18,
          isWide ? 24 : 16,
          28,
        ),
        children: <Widget>[
          // 统一四字标题页头 + 统计 / 评论 双分页面切换
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'LEDGER · 放映统计与影评',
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
                      '光影账簿',
                      key: const Key('stats-page-title'),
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
              const SizedBox(width: 10),
              // 一级分页面切换器：统计 / 评论
              Container(
                height: 34,
                decoration: BoxDecoration(
                  color: palette.surface,
                  border: Border.all(color: palette.borderStrong, width: 1.5),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: palette.shadowHard,
                      offset: const Offset(2, 2),
                      blurRadius: 0,
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: _StatsTopTab.values.asMap().entries.map((entry) {
                    final tab = entry.value;
                    final active = _topTab == tab;
                    return GestureDetector(
                      key: Key('stats-subtab-${tab.name}'),
                      onTap: () => setState(() => _topTab = tab),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: active ? palette.accent : Colors.transparent,
                          border: entry.key == 0
                              ? Border(right: BorderSide(color: palette.line))
                              : null,
                        ),
                        child: Text(
                          tab.label,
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
                  }).toList(growable: false),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (_topTab == _StatsTopTab.ledger)
            ..._buildStatsLedgerBody(context, isWide)
          else
            ..._buildCommentsBody(context, isWide),
        ],
      ),
    );
  }

  List<Widget> _buildStatsLedgerBody(BuildContext context, bool isWide) {
    final palette = context.reelPalette;
    final period = ref.watch(statsPeriodProvider);
    final layout = ref.watch(statsLayoutControllerProvider);
    final appearance = ref.watch(appearanceControllerProvider);
    final dashboardAsync = ref.watch(statsDashboardProvider);

    return <Widget>[
      // 顶部控制栏：日/月/年/全部 分段器 + 板块管理按钮（等高 32）
      Container(
        padding: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: palette.borderStrong, width: 1.5),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Container(
              height: 32,
              decoration: BoxDecoration(
                border: Border.all(color: palette.borderStrong, width: 1.5),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: StatsPeriod.values
                    .map((p) {
                      final active = p == period;
                      final isLast = p == StatsPeriod.values.last;
                      return GestureDetector(
                        key: Key('stats-period-${p.name}'),
                        onTap: () =>
                            ref.read(statsPeriodProvider.notifier).select(p),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 11),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: active
                                ? palette.accent
                                : Colors.transparent,
                            border: isLast
                                ? null
                                : Border(
                                    right: BorderSide(
                                      color: palette.line,
                                      width: 1,
                                    ),
                                  ),
                          ),
                          child: Text(
                            p.label,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                              fontWeight: active
                                  ? FontWeight.w700
                                  : FontWeight.w500,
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
            ),
            const SizedBox(width: 8),
            GestureDetector(
              key: const Key('stats-module-manager-btn'),
              onTap: () => ModuleManagerDialog.show(context),
              child: Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: palette.surface,
                  border: Border.all(color: palette.borderStrong, width: 1.5),
                ),
                child: Text(
                  '板块管理',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: palette.text,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),

      dashboardAsync.when(
        loading: () => Padding(
          padding: const EdgeInsets.symmetric(vertical: 48),
          child: Center(
            child: Text(
              'COMPILING ARCHIVAL LEDGER…',
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 11,
                letterSpacing: 1.5,
                color: palette.bronze,
              ),
            ),
          ),
        ),
        error: (err, _) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Text('统计读取异常：$err', style: TextStyle(color: palette.accent)),
        ),
        data: (data) {
          final visibleIds = layout.visibleOrdered;
          if (visibleIds.isEmpty) {
            return Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: palette.surface,
                border: Border.all(color: palette.borderStrong, width: 1.5),
              ),
              child: Column(
                children: <Widget>[
                  ReelStar(size: 16, color: palette.accent),
                  const SizedBox(height: 10),
                  Text(
                    '所有统计板块均已隐藏，点击右上角「板块管理」重新开启。',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: palette.textMuted),
                  ),
                ],
              ),
            );
          }

          final cards = visibleIds
              .map(
                (id) => _buildModuleWidget(
                  id: id,
                  data: data,
                  globalEmblemId: appearance.globalEmblemId,
                  isWide: isWide,
                ),
              )
              .toList(growable: false);

          if (!isWide) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: List<Widget>.generate(cards.length, (i) {
                return Padding(
                  padding: EdgeInsets.only(
                    bottom: i == cards.length - 1 ? 0 : 14,
                  ),
                  child: cards[i],
                );
              }),
            );
          }

          final leftCol = <Widget>[];
          final rightCol = <Widget>[];
          for (var i = 0; i < cards.length; i++) {
            if (i.isEven) {
              leftCol.add(cards[i]);
            } else {
              rightCol.add(cards[i]);
            }
          }

          return Row(
            key: const Key('stats-ipad-two-col'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: List<Widget>.generate(leftCol.length, (i) {
                    return Padding(
                      padding: EdgeInsets.only(
                        bottom: i == leftCol.length - 1 ? 0 : 14,
                      ),
                      child: leftCol[i],
                    );
                  }),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: List<Widget>.generate(rightCol.length, (i) {
                    return Padding(
                      padding: EdgeInsets.only(
                        bottom: i == rightCol.length - 1 ? 0 : 14,
                      ),
                      child: rightCol[i],
                    );
                  }),
                ),
              ),
            ],
          );
        },
      ),
    ];
  }

  List<Widget> _buildCommentsBody(BuildContext context, bool isWide) {
    final palette = context.reelPalette;
    final choices = ref.watch(reviewMediaChoicesProvider);

    return <Widget>[
      // 评论页二级切换栏：影评 / 快门笔记 + 印制票根（统一 32px 高度）
      Container(
        padding: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: palette.borderStrong, width: 1.5),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Container(
              height: 32,
              decoration: BoxDecoration(
                border: Border.all(color: palette.borderStrong, width: 1.5),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: _CommentsSubTab.values.asMap().entries.map((entry) {
                  final sub = entry.value;
                  final active = _commentsSubTab == sub;
                  return GestureDetector(
                    key: Key('comments-subtab-${sub.name}'),
                    onTap: () => setState(() => _commentsSubTab = sub),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 13),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: active ? palette.accent : Colors.transparent,
                        border: entry.key == 0
                            ? Border(right: BorderSide(color: palette.line))
                            : null,
                      ),
                      child: Text(
                        sub.label,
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
                }).toList(growable: false),
              ),
            ),
            if (_commentsSubTab == _CommentsSubTab.reviews)
              GestureDetector(
                key: const Key('reviews-new-ticket-btn'),
                onTap: () => _openComposer(choices),
                child: Container(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 11),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: palette.accent,
                    border: Border.all(color: palette.borderStrong, width: 1.4),
                  ),
                  child: const Text(
                    '+ 印制票根',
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
      const SizedBox(height: 14),
      if (_commentsSubTab == _CommentsSubTab.reviews)
        _buildReviewsList(context, isWide, choices)
      else
        _buildShutterNotesList(context),
    ];
  }

  Widget _buildReviewsList(
    BuildContext context,
    bool isWide,
    List<MediaItem> choices,
  ) {
    final palette = context.reelPalette;
    final ticketsAsync = ref.watch(reviewTicketsProvider);
    final tickets = ticketsAsync.value ?? const <ReviewTicketItem>[];
    final filtered = tickets
        .where((item) {
          final style = TicketStyle.fromDb(item.review.ticketStyle);
          if (_ticketFilter == 'light') return style == TicketStyle.light;
          if (_ticketFilter == 'dark') return style == TicketStyle.dark;
          return true;
        })
        .toList(growable: false);

    return Column(
      key: const Key('stats-card-reviews'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Wrap(
              spacing: 6,
              children: <(String, String)>[
                ('all', '全部'),
                ('light', '骨白'),
                ('dark', '墨黑'),
              ]
                  .map((entry) {
                    final active = _ticketFilter == entry.$1;
                    return GestureDetector(
                      key: Key('stats-reviews-filter-${entry.$1}'),
                      onTap: () => setState(() => _ticketFilter = entry.$1),
                      child: Container(
                        height: 28,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: active ? palette.accent : palette.surface,
                          border: Border.all(
                            color: active
                                ? palette.accent
                                : palette.borderStrong,
                          ),
                        ),
                        child: Text(
                          entry.$2,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 10,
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
            Text(
              '共 ${filtered.length} 枚票根',
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 10,
                color: palette.bronze,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (filtered.isEmpty)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: palette.surface,
              border: Border.all(color: palette.borderStrong, width: 1.2),
            ),
            child: Column(
              children: <Widget>[
                ReelStar(size: 14, color: palette.accent),
                const SizedBox(height: 8),
                Text(
                  '还没有影评票根 · 点右上角「+ 印制票根」写下第一张',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: palette.textMuted),
                ),
              ],
            ),
          )
        else if (!isWide)
          ...filtered.map(
            (item) => Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
              child: CinemaTicketCard(
                item: item,
                onTap: () => LaserTicketDialog.show(
                  context: context,
                  item: item,
                  onEdit: () => _openComposer(choices, existing: item.review),
                ),
                onToggleStyle: () => _toggleTicketStyle(item.review),
              ),
            ),
          )
        else
          Builder(
            builder: (context) {
              final left = <ReviewTicketItem>[];
              final right = <ReviewTicketItem>[];
              for (var i = 0; i < filtered.length; i++) {
                if (i.isEven) {
                  left.add(filtered[i]);
                } else {
                  right.add(filtered[i]);
                }
              }
              Widget buildCard(ReviewTicketItem item) => Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: CinemaTicketCard(
                  item: item,
                  onTap: () => LaserTicketDialog.show(
                    context: context,
                    item: item,
                    onEdit: () => _openComposer(choices, existing: item.review),
                  ),
                  onToggleStyle: () => _toggleTicketStyle(item.review),
                ),
              );
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(child: Column(children: left.map(buildCard).toList())),
                  const SizedBox(width: 20),
                  Expanded(
                    child: Column(children: right.map(buildCard).toList()),
                  ),
                ],
              );
            },
          ),
      ],
    );
  }

  Widget _buildShutterNotesList(BuildContext context) {
    final palette = context.reelPalette;
    final notesAsync = ref.watch(allShutterNotesProvider);
    final items = notesAsync.value ?? const <ShutterNoteItem>[];

    if (items.isEmpty) {
      return Container(
        key: const Key('stats-shutter-notes-view'),
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: palette.surface,
          border: Border.all(color: palette.borderStrong, width: 1.2),
        ),
        child: Column(
          children: <Widget>[
            ReelStar(size: 14, color: palette.accent),
            const SizedBox(height: 8),
            Text(
              '还没有快门笔记 · 在播放页点击「✦ 快门」即可随时封存画面时间戳与灵感',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: palette.textMuted),
            ),
          ],
        ),
      );
    }

    return Column(
      key: const Key('stats-shutter-notes-view'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: items.map((entry) {
        final note = entry.note;
        final ts = DurationFormatter.formatHms(note.mediaTimestampSec);
        final d = note.createdAt.toLocal();
        final dateStr =
            '${d.year}.${d.month.toString().padLeft(2, '0')}.${d.day.toString().padLeft(2, '0')}';
        final hasShot =
            note.snapshotPath != null && note.snapshotPath!.isNotEmpty;

        return Container(
          key: Key('shutter-note-card-${note.noteId}'),
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(12),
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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: GestureDetector(
                      onTap: () => MediaDetailScreen.open(context, note.mediaId),
                      child: Text(
                        entry.mediaTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'serif',
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: palette.text,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ReelIndexBox(text: 'EP.${note.episodeNum} · $ts', accent: true),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                note.noteText,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.6,
                  color: palette.text,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    '${entry.category} · $dateStr',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 9.5,
                      color: palette.textMuted,
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (hasShot) ...<Widget>[
                        GestureDetector(
                          onTap: () => _openNoteSnapshot(note),
                          child: Text(
                            '查看截帧 ↗',
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: palette.bronze,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                      ],
                      GestureDetector(
                        key: Key('shutter-note-delete-${note.noteId}'),
                        onTap: () async {
                          await ref.read(noteDaoProvider).deleteById(note.noteId);
                          unawaited(
                            ref
                                .read(cloudSyncControllerProvider.notifier)
                                .markDirtyAndSilentPush(
                                  'delete_note_${note.noteId}',
                                ),
                          );
                        },
                        child: Text(
                          '删除',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: palette.accent,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );
      }).toList(growable: false),
    );
  }
}
