import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/constants/reel_emblems.dart';
import '../../../../core/theme/reel_palette.dart';
import '../../../../core/utils/duration_formatter.dart';
import '../../../../data/db/models/media_meta.dart';
import '../../../../data/db/models/stats_models.dart';
import '../../providers/stats_providers.dart';
import 'stats_card_shell.dart';

/// 1. 总览档案表（ARCHIVAL LEDGER）
class SummaryLedgerCard extends StatelessWidget {
  const SummaryLedgerCard({
    super.key,
    required this.summary,
    required this.longestStreakDays,
  });

  final PeriodStatsSummary summary;
  final int longestStreakDays;

  String _formatHours(int totalSec) {
    if (totalSec <= 0) return '0.0h';
    if (totalSec < 3600) {
      return '${(totalSec / 60).round()}m';
    }
    final hours = totalSec / 3600.0;
    return hours >= 100 ? '${hours.round()}h' : '${hours.toStringAsFixed(1)}h';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    final savedText = summary.savedBySpeedSec > 0
        ? '省时 ${DurationFormatter.formatCompact(summary.savedBySpeedSec)}'
        : '${summary.period.label}维档案';

    return StatsLedgerCard(
      key: const Key('stats-card-summary'),
      title: 'ARCHIVAL LEDGER · 总览档案',
      trailing: savedText,
      trailingAccent: true,
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(color: palette.line, width: 1),
        ),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(
                child: _SummaryCell(
                  label: '物理总时长',
                  value: _formatHours(summary.totalWallSec),
                  rightBorder: true,
                ),
              ),
              Expanded(
                child: _SummaryCell(
                  label: '放映场次',
                  value: '${summary.sessionCount} 场',
                  rightBorder: true,
                ),
              ),
              Expanded(
                child: _SummaryCell(
                  label: '连续放映',
                  value: '$longestStreakDays 天',
                  accentValue: true,
                  rightBorder: false,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SummaryCell extends StatelessWidget {
  const _SummaryCell({
    required this.label,
    required this.value,
    this.accentValue = false,
    required this.rightBorder,
  });

  final String label;
  final String value;
  final bool accentValue;
  final bool rightBorder;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
      decoration: BoxDecoration(
        border: rightBorder
            ? Border(right: BorderSide(color: palette.line, width: 1))
            : null,
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 9,
              color: palette.textMuted,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'serif',
              fontSize: 19,
              fontWeight: FontWeight.w700,
              color: accentValue ? palette.accent : palette.text,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// 2. 光影编年史（CHRONICLE · 年代跨度标尺）
class ChronicleCard extends StatelessWidget {
  const ChronicleCard({super.key, required this.chronicle});

  final ChronicleSummary chronicle;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    return StatsLedgerCard(
      key: const Key('stats-card-chronicle'),
      title: 'CHRONICLE · 光影编年史',
      trailing: chronicle.yearSpan > 0 ? '跨越 ${chronicle.yearSpan} 年' : '年代档案',
      trailingAccent: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: _ChronicleTile(
                  kicker: '最早年份剧目',
                  title: chronicle.earliestTitle != null
                      ? '《${chronicle.earliestTitle}》'
                      : '暂无档案',
                  meta: chronicle.earliestYear != null
                      ? '${chronicle.earliestYear} · ${chronicle.earliestCategory ?? ''}'
                      : '待补全上映年份',
                  accentMeta: false,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _ChronicleTile(
                  kicker: '最新年份剧目',
                  title: chronicle.latestTitle != null
                      ? '《${chronicle.latestTitle}》'
                      : '暂无档案',
                  meta: chronicle.latestYear != null
                      ? '${chronicle.latestYear} · ${chronicle.latestCategory ?? ''}'
                      : '待补全上映年份',
                  accentMeta: true,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // 5 年代柱状标尺（80s / 90s / 00s / 10s / 20s）
          Container(
            height: 86,
            padding: const EdgeInsets.fromLTRB(6, 10, 6, 6),
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(color: palette.line, width: 1),
                bottom: BorderSide(color: palette.borderStrong, width: 1.5),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: chronicle.eras
                  .map((era) {
                    final barHeight = era.count == 0
                        ? 4.0
                        : (10.0 + era.ratio * 32.0).clamp(10.0, 42.0);
                    return Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: <Widget>[
                          Container(
                            width: 22,
                            height: barHeight,
                            color: era.isPeak
                                ? palette.accent
                                : (era.count > 0 ? palette.text : palette.line),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            era.label,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 9,
                              fontWeight: era.isPeak
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: era.isPeak
                                  ? palette.accent
                                  : palette.textMuted,
                            ),
                          ),
                        ],
                      ),
                    );
                  })
                  .toList(growable: false),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                '平均上映年份：${chronicle.averageYear ?? '--'}',
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 10,
                  color: palette.textMuted,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
              Text(
                '最偏爱年代：${chronicle.favoriteEraLabel} (${chronicle.favoriteEraPct}%)',
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: palette.accent,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ChronicleTile extends StatelessWidget {
  const _ChronicleTile({
    required this.kicker,
    required this.title,
    required this.meta,
    required this.accentMeta,
  });

  final String kicker;
  final String title;
  final String meta;
  final bool accentMeta;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: palette.surfaceAlt,
        border: Border.all(color: palette.line, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            kicker,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 9,
              color: palette.textMuted,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            title,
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
            meta,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 10,
              color: accentMeta ? palette.accent : palette.bronze,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// 3. 精确放映日志（EDITING TIMELINE · 剪辑台色块）
class TimelineLedgerCard extends StatelessWidget {
  const TimelineLedgerCard({
    super.key,
    required this.entries,
    required this.globalEmblemId,
    this.onDeleteEntry,
  });

  final List<WatchTimelineEntry> entries;
  final String? globalEmblemId;
  final Future<void> Function(WatchTimelineEntry entry)? onDeleteEntry;

  String _formatDateTag(DateTime utc) {
    final local = utc.toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(local.year, local.month, local.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return '今天';
    if (diff == 1) return '昨天';
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    return '$m.$d';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    final shown = entries.take(8).toList(growable: false);

    return StatsLedgerCard(
      key: const Key('stats-card-timeline'),
      title: 'EDITING TIMELINE · 精确放映日志',
      trailing: '${entries.length} 条',
      child: shown.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                '当前时间维度暂无放映记录，点开剧目打板后将自动记录精确到秒的流水。',
                style: TextStyle(fontSize: 12, color: palette.textMuted),
              ),
            )
          : Column(
              children: shown
                  .map((entry) {
                    final meta = MediaMeta.parse(entry.metaJson);
                    final emblem = ReelEmblems.resolveForMedia(
                      mediaId: entry.mediaId,
                      preferredEmblemId: meta.emblemId,
                      globalEmblemId: globalEmblemId,
                    );
                    final epBadge = meta.resolveEpisodeBadge(entry.episodeNum);
                    final startClock = DurationFormatter.formatClockTime(
                      entry.startTime,
                    );
                    final endClock = DurationFormatter.formatClockTime(
                      entry.endTime,
                    );
                    final speedLabel = (entry.playbackSpeed - 1.0).abs() >= 0.05
                        ? ' · ${entry.playbackSpeed.toStringAsFixed(2)}x'
                        : '';

                    return Container(
                      margin: EdgeInsets.only(
                        bottom: entry == shown.last ? 0 : 7,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: palette.surfaceAlt,
                        border: Border(
                          left: BorderSide(color: palette.accent, width: 3),
                          top: BorderSide(color: palette.line, width: 1),
                          right: BorderSide(color: palette.line, width: 1),
                          bottom: BorderSide(color: palette.line, width: 1),
                        ),
                      ),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Row(
                                  children: <Widget>[
                                    SvgPicture.string(
                                      emblem.buildSvg(palette.accent),
                                      width: 13,
                                      height: 13,
                                    ),
                                    const SizedBox(width: 5),
                                    Flexible(
                                      child: Text(
                                        entry.mediaTitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontFamily: 'serif',
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: palette.text,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      epBadge,
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: palette.accent,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${_formatDateTag(entry.startTime)} · $startClock - $endClock$speedLabel',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 10,
                                    color: palette.textMuted,
                                    fontFeatures: const <FontFeature>[
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            DurationFormatter.formatCompact(
                              entry.wallDurationSec,
                            ),
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: palette.text,
                              fontFeatures: const <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          if (onDeleteEntry != null) ...<Widget>[
                            const SizedBox(width: 6),
                            GestureDetector(
                              key: Key(
                                'stats-timeline-delete-${entry.sessionId}',
                              ),
                              onTap: () async {
                                final confirmed = await showDialog<bool>(
                                  context: context,
                                  builder: (ctx) => Dialog(
                                    backgroundColor: palette.surface,
                                    shape: const RoundedRectangleBorder(),
                                    insetPadding: const EdgeInsets.symmetric(
                                      horizontal: 24,
                                      vertical: 24,
                                    ),
                                    child: Container(
                                      constraints: const BoxConstraints(
                                        maxWidth: 360,
                                      ),
                                      decoration: BoxDecoration(
                                        color: palette.surface,
                                        border: Border.all(
                                          color: palette.borderStrong,
                                          width: 1.5,
                                        ),
                                        boxShadow: <BoxShadow>[
                                          BoxShadow(
                                            color: palette.borderStrong,
                                            offset: const Offset(4, 4),
                                          ),
                                        ],
                                      ),
                                      padding: const EdgeInsets.all(18),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: <Widget>[
                                          Text(
                                            'DELETE LOG · 确认删除',
                                            style: TextStyle(
                                              fontFamily: 'monospace',
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                              letterSpacing: 1.2,
                                              color: palette.accent,
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          Text(
                                            '删除这条观看记录？',
                                            style: TextStyle(
                                              fontFamily: 'serif',
                                              fontSize: 18,
                                              fontWeight: FontWeight.w700,
                                              color: palette.text,
                                            ),
                                          ),
                                          const SizedBox(height: 8),
                                          Text(
                                            '${entry.mediaTitle} · '
                                            '${DurationFormatter.formatCompact(entry.wallDurationSec)}',
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              color: palette.textMuted,
                                            ),
                                          ),
                                          const SizedBox(height: 16),
                                          Row(
                                            children: <Widget>[
                                              Expanded(
                                                child: GestureDetector(
                                                  onTap: () => Navigator.of(
                                                    ctx,
                                                  ).pop(false),
                                                  child: Container(
                                                    height: 36,
                                                    alignment: Alignment.center,
                                                    decoration: BoxDecoration(
                                                      border: Border.all(
                                                        color: palette
                                                            .borderStrong,
                                                      ),
                                                    ),
                                                    child: Text(
                                                      '保留',
                                                      style: TextStyle(
                                                        fontFamily: 'monospace',
                                                        fontSize: 11,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: palette.text,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: GestureDetector(
                                                  key: const Key(
                                                    'timeline-delete-confirm',
                                                  ),
                                                  onTap: () => Navigator.of(
                                                    ctx,
                                                  ).pop(true),
                                                  child: Container(
                                                    height: 36,
                                                    alignment: Alignment.center,
                                                    color: palette.accent,
                                                    child: const Text(
                                                      '删除',
                                                      style: TextStyle(
                                                        fontFamily: 'monospace',
                                                        fontSize: 11,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: Color(
                                                          0xFFEAE5DA,
                                                        ),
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
                                  ),
                                );
                                if (confirmed == true) {
                                  await onDeleteEntry!(entry);
                                }
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 2,
                                ),
                                child: Text(
                                  '删除',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: palette.accent,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    );
                  })
                  .toList(growable: false),
            ),
    );
  }
}

/// 4. 个人最高纪录殿堂（HALL OF RECORDS）
class PersonalRecordsCard extends StatelessWidget {
  const PersonalRecordsCard({super.key, required this.records});

  final PersonalRecords records;

  String _formatDate(DateTime d) {
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '${d.year}.$m.$day';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    final longestMediaText = records.longestMedia != null
        ? '${records.longestMedia!.title} · ${DurationFormatter.formatCompact(records.longestMedia!.totalWallSec)}'
        : '暂无纪录';
    final longestDayText = records.longestDay != null
        ? '${_formatDate(records.longestDay!.date)} · ${DurationFormatter.formatCompact(records.longestDay!.totalWallSec)}'
        : '暂无纪录';
    final longestSessionText = records.longestSession != null
        ? DurationFormatter.formatHms(records.longestSession!.wallDurationSec)
        : '暂无纪录';
    final latestNightText = records.latestNight != null
        ? DurationFormatter.formatClockTime(records.latestNight!.endTime)
        : '暂无纪录';

    return StatsLedgerCard(
      key: const Key('stats-card-records'),
      title: 'HALL OF RECORDS · 个人最高纪录',
      trailing: 'ARCHIVE',
      child: Column(
        children: <Widget>[
          _RecordRow(
            emblemId: 'hourglass',
            label: '累计耗时最久',
            value: longestMediaText,
            showDivider: true,
          ),
          _RecordRow(
            emblemId: 'curtain',
            label: '单日最长放映',
            value: longestDayText,
            showDivider: true,
          ),
          _RecordRow(
            emblemId: 'starburst',
            label: '单次连看马拉松',
            value: longestSessionText,
            showDivider: true,
          ),
          _RecordRow(
            emblemId: 'lunar',
            label: '最晚午夜场',
            value: latestNightText,
            valueColor: palette.accent,
            showDivider: false,
          ),
        ],
      ),
    );
  }
}

class _RecordRow extends StatelessWidget {
  const _RecordRow({
    required this.emblemId,
    required this.label,
    required this.value,
    this.valueColor,
    required this.showDivider,
  });

  final String emblemId;
  final String label;
  final String value;
  final Color? valueColor;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    final emblem = ReelEmblems.byId(emblemId);
    return Container(
      padding: EdgeInsets.only(bottom: showDivider ? 7 : 0, top: 2),
      margin: EdgeInsets.only(bottom: showDivider ? 7 : 0),
      decoration: BoxDecoration(
        border: showDivider
            ? Border(bottom: BorderSide(color: palette.line, width: 1))
            : null,
      ),
      child: Row(
        children: <Widget>[
          SvgPicture.string(
            emblem.buildSvg(palette.accent),
            width: 14,
            height: 14,
          ),
          const SizedBox(width: 6),
          Text(label, style: TextStyle(fontSize: 12, color: palette.textMuted)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: valueColor ?? palette.text,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 5. 追剧通关率卡片（COMPLETION · 完结率与状态分布）
class CompletionLedgerCard extends StatelessWidget {
  const CompletionLedgerCard({super.key, required this.completion});

  final CompletionStats completion;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    final pct = (completion.completionRate * 100).round();

    return StatsLedgerCard(
      key: const Key('stats-card-completion'),
      title: 'COMPLETION · 追剧通关率',
      trailing: '$pct% CLEAR',
      trailingAccent: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            height: 8,
            decoration: BoxDecoration(
              color: palette.surfaceAlt,
              border: Border.all(color: palette.line, width: 1),
            ),
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: completion.completionRate.clamp(0.0, 1.0),
              child: ColoredBox(color: palette.accent),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: <Widget>[
              _StatusChip(label: '在看', count: completion.watchingCount),
              _StatusChip(
                label: '看完',
                count: completion.completedCount,
                accent: true,
              ),
              _StatusChip(label: '想看', count: completion.wishlistCount),
              _StatusChip(label: '搁置', count: completion.onHoldCount),
              _StatusChip(label: '抛弃', count: completion.droppedCount),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.label,
    required this.count,
    this.accent = false,
  });

  final String label;
  final int count;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: palette.surfaceAlt,
        border: Border.all(
          color: accent ? palette.accent : palette.line,
          width: 1,
        ),
      ),
      child: Text(
        '$label $count',
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: 10,
          fontWeight: accent ? FontWeight.w700 : FontWeight.w500,
          color: accent ? palette.accent : palette.text,
          fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}
