import 'dart:async';
import 'dart:math' as math;

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/reel_shell.dart';
import '../../../core/theme/reel_palette.dart';
import '../../../core/theme/theme_controller.dart';
import '../../../core/utils/duration_formatter.dart';
import '../../../core/utils/poster_cache.dart';
import '../../../core/widgets/print_poster_art.dart';
import '../../../core/widgets/reel_star.dart';
import '../../../data/db/app_database.dart';
import '../../../data/db/db_provider.dart';
import '../../../data/db/models/db_enums.dart';
import '../../../data/db/models/media_meta.dart';
import '../../player/presentation/reel_playback_launcher.dart';
import '../../reviews/presentation/widgets/laser_ticket_dialog.dart';
import '../../reviews/presentation/widgets/ticket_composer_dialog.dart';
import '../../reviews/providers/reviews_providers.dart';
import '../../sources/models/source_models.dart';
import '../../sources/presentation/webview_sniffer_screen.dart';
import '../../sync/providers/sync_providers.dart';
import '../providers/category_providers.dart';
import '../services/completed_duration_helper.dart';
import '../services/metadata_models.dart';
import '../services/metadata_preferences.dart';
import 'widgets/manual_log_dialog.dart';

enum _DetailTab {
  overview('概览'),
  episodes('选集'),
  records('记录'),
  metadata('资料');

  const _DetailTab(this.label);
  final String label;
}

/// 作品详情页（ReelLog 版画档案风格 + 分页收纳：概览 / 选集 / 记录 / 资料）
class MediaDetailScreen extends ConsumerStatefulWidget {
  const MediaDetailScreen({super.key, required this.mediaId});

  final String mediaId;

  static Future<void> open(BuildContext context, String mediaId) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => MediaDetailScreen(mediaId: mediaId),
      ),
    );
  }

  @override
  ConsumerState<MediaDetailScreen> createState() => _MediaDetailScreenState();
}

class _MediaDetailScreenState extends ConsumerState<MediaDetailScreen> {
  final TextEditingController _metaQueryController = TextEditingController();
  List<MetadataCandidate> _metaHits = const <MetadataCandidate>[];
  List<SourceSearchResult> _sourceHits = const <SourceSearchResult>[];
  List<ExternalComment> _comments = const <ExternalComment>[];
  MetadataCandidate? _activeCandidate;
  bool _loadingMeta = false;
  bool _loadingSource = false;
  bool _loadingComments = false;
  String? _hint;

  _DetailTab _tab = _DetailTab.overview;
  int _episodeRangeIndex = 0;
  bool _episodeReversed = false;
  bool _episodeGridMode = false;
  bool _rangeInitialized = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final item = await ref.read(mediaDaoProvider).getById(widget.mediaId);
      if (!mounted || item == null) return;
      _metaQueryController.text = item.title;
      final candidate = _candidateFromStored(item);
      if (candidate != null) {
        setState(() => _activeCandidate = candidate);
        unawaited(_loadComments(candidate));
      }
    });
  }

  @override
  void dispose() {
    _metaQueryController.dispose();
    super.dispose();
  }

  MetadataCandidate? _candidateFromStored(MediaItem item) {
    final meta = MediaMeta.parse(item.metaJson);
    if (item.id.startsWith('douban_')) {
      return MetadataCandidate(
        externalId: item.id,
        provider: MetadataProviderType.douban,
        title: item.title,
        category: item.category,
        year: meta.year,
        posterUrl: item.posterUrl,
        totalEpisodes: item.totalEpisodes,
        overview: meta.overview,
        rating: meta.rating,
        externalUrl: meta.externalUrl,
      );
    }
    if (item.id.startsWith('bili_')) {
      return MetadataCandidate(
        externalId: item.id,
        provider: MetadataProviderType.bilibili,
        title: item.title,
        category: item.category,
        year: meta.year,
        posterUrl: item.posterUrl,
        totalEpisodes: item.totalEpisodes,
        overview: meta.overview,
        externalUrl: meta.externalUrl,
      );
    }
    return null;
  }

  void _toast(String msg) {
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
          content: Row(
            children: <Widget>[
              ReelStar(size: 11, color: palette.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  msg,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    color: palette.paper,
                  ),
                ),
              ),
            ],
          ),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  static String _cleanTitleQuery(String raw) {
    return raw
        .replaceAll(RegExp(r'[\[【(（].*?[\]】)）]'), '')
        .replaceAll(
          RegExp(r'\s*(第\s*\d+\s*[集话期]|EP?\.?\s*\d+).*$', caseSensitive: false),
          '',
        )
        .trim();
  }

  Future<void> _setStatus(MediaItem item, MediaStatus status) async {
    if (MediaStatus.fromDb(item.status) == status) return;
    if (status == MediaStatus.completed) {
      final isWide = MediaQuery.sizeOf(context).width >= ReelShell.ipadBreakpoint;
      final addedMin = await CompletedDurationHelper.ensureCompletedFullDuration(
        ref: ref,
        item: item,
        isWide: isWide,
      );
      if (mounted) {
        _toast(
          addedMin > 0
              ? '已标为「看完」，并自动补齐全片时长 ${addedMin}m'
              : '已标为「看完」',
        );
      }
      return;
    }
    await ref
        .read(mediaDaoProvider)
        .updatePlaybackProgress(
          mediaId: item.id,
          currentEpisode: item.currentEpisode,
          lastPositionSec: item.lastPositionSec,
          status: status,
        );
    unawaited(
      ref
          .read(cloudSyncControllerProvider.notifier)
          .markDirtyAndSilentPush('detail_status_${item.id}'),
    );
    if (mounted) _toast('状态已更新为「${status.label}」');
  }

  Future<void> _searchMetadata(String rawQuery) async {
    final cleaned = _cleanTitleQuery(rawQuery);
    final query = cleaned.isEmpty ? rawQuery.trim() : cleaned;
    if (query.isEmpty) return;
    setState(() {
      _loadingMeta = true;
      _hint = null;
      _metaHits = const <MetadataCandidate>[];
    });
    final order = ref.read(metadataSourceOrderProvider);
    final service = ref.read(metadataServiceProvider);
    try {
      final hits = await service.searchOrdered(query, order: order, limit: 8);
      if (!mounted) return;
      setState(() {
        _metaHits = hits;
        _loadingMeta = false;
        _hint = hits.isEmpty ? '按当前优先级没有搜到结果，可到设置里调整站点顺序' : null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingMeta = false;
        _hint = '搜索失败，请检查网络后重试';
      });
    }
  }

  Future<void> _applyCandidate(MetadataCandidate candidate) async {
    final service = ref.read(metadataServiceProvider);
    setState(() => _loadingMeta = true);
    var resolved = candidate;
    try {
      resolved = await service.fetchDetailWithEpisodes(candidate);
    } catch (_) {}
    try {
      final item = await ref.read(mediaDaoProvider).getById(widget.mediaId);
      if (item == null || !mounted) return;
      final oldMeta = MediaMeta.parse(item.metaJson);
      final total = resolved.totalEpisodes > 0
          ? resolved.totalEpisodes
          : (resolved.episodeTitles.isNotEmpty
                ? resolved.episodeTitles.length
                : item.totalEpisodes);
      final isMovie = resolved.category == MediaCategories.movie;
      final epLabel = isMovie
          ? '正片'
          : (total > 0
                ? (resolved.isReleased ? '完结 · 全$total集' : '连载中 · 共$total集')
                : oldMeta.epLabel);
      final nextEpTitles = resolved.episodeTitles.isNotEmpty
          ? resolved.episodeTitles
          : oldMeta.episodeTitles;
      final meta = oldMeta.copyWith(
        year: resolved.year.isNotEmpty ? resolved.year : oldMeta.year,
        overview: resolved.overview.isNotEmpty
            ? resolved.overview
            : oldMeta.overview,
        externalUrl: resolved.externalUrl.isNotEmpty
            ? resolved.externalUrl
            : oldMeta.externalUrl,
        rating: resolved.rating ?? oldMeta.rating,
        epLabel: epLabel,
        episodeTitles: nextEpTitles,
        episodeDurationMin:
            resolved.episodeDurationMin ?? oldMeta.episodeDurationMin,
        totalRuntimeMin: resolved.totalRuntimeMin ?? oldMeta.totalRuntimeMin,
      );
      var remotePoster = (resolved.posterUrl ?? '').trim();
      if (remotePoster.isEmpty) {
        remotePoster = (candidate.posterUrl ?? '').trim();
      }
      if (remotePoster.startsWith('//')) remotePoster = 'https:$remotePoster';
      final cached = await cachePosterLocally(remotePoster);
      final finalPoster =
          cached ?? (remotePoster.isNotEmpty ? remotePoster : item.posterUrl);
      final curEpIdx = item.currentEpisode > 0 ? item.currentEpisode - 1 : 0;
      final nextCurEpTitle =
          (curEpIdx >= 0 &&
              curEpIdx < nextEpTitles.length &&
              nextEpTitles[curEpIdx].trim().isNotEmpty)
          ? nextEpTitles[curEpIdx].trim()
          : item.currentEpTitle;

      final companion = item
          .toCompanion(false)
          .copyWith(
            title: Value(resolved.title),
            posterUrl: Value(finalPoster),
            totalEpisodes: Value(total),
            currentEpTitle: Value(nextCurEpTitle),
            metaJson: Value(meta.toJsonString()),
            updatedAt: Value(DateTime.now().toUtc()),
          );
      await ref.read(mediaDaoProvider).upsertMedia(companion);
      unawaited(
        ref
            .read(cloudSyncControllerProvider.notifier)
            .markDirtyAndSilentPush('meta_apply_${item.id}'),
      );
      if (!mounted) return;
      setState(() {
        _metaHits = const <MetadataCandidate>[];
        _activeCandidate = resolved;
        _loadingMeta = false;
      });
      final epMsg = nextEpTitles.isNotEmpty
          ? '（已收录 ${nextEpTitles.length} 集标题）'
          : '';
      _toast('已用${resolved.provider.badge}资料补全《${resolved.title}》$epMsg');
      unawaited(_loadComments(resolved));
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _loadingMeta = false;
        _hint = '采用失败：$err';
      });
    }
  }

  Future<void> _loadComments(MetadataCandidate candidate) async {
    setState(() {
      _loadingComments = true;
      _comments = const <ExternalComment>[];
    });
    try {
      final comments = await ref
          .read(metadataServiceProvider)
          .fetchExternalComments(candidate);
      if (!mounted) return;
      setState(() {
        _comments = comments;
        _loadingComments = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingComments = false);
    }
  }

  Future<void> _loadCommentsForItem(MediaItem item) async {
    final stored = _activeCandidate ?? _candidateFromStored(item);
    if (stored != null) {
      await _loadComments(stored);
      return;
    }
    final order = ref.read(metadataSourceOrderProvider);
    final hits = await ref
        .read(metadataServiceProvider)
        .searchOrdered(item.title, order: order, limit: 3);
    if (!mounted) return;
    if (hits.isEmpty) {
      _toast('没有找到可看短评的豆瓣 / B站条目');
      return;
    }
    final target = hits.firstWhere(
      (e) =>
          e.provider == MetadataProviderType.douban ||
          e.provider == MetadataProviderType.bilibili,
      orElse: () => hits.first,
    );
    setState(() => _activeCandidate = target);
    await _loadComments(target);
  }

  Future<void> _searchSources(MediaItem item) async {
    setState(() {
      _loadingSource = true;
      _sourceHits = const <SourceSearchResult>[];
      _tab = _DetailTab.metadata;
    });
    try {
      final hits = await ref
          .read(sourceAggregatorProvider)
          .searchAllEnabled(item.title);
      if (!mounted) return;
      setState(() {
        _sourceHits = hits;
        _loadingSource = false;
      });
      if (hits.isEmpty) _toast('当前启用的影视源没有搜到《${item.title}》');
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingSource = false);
      _toast('源搜索失败，请检查网络或源配置');
    }
  }

  Future<void> _playSourceHit(MediaItem item, SourceSearchResult hit) async {
    var streamUrl = hit.streamUrl?.trim() ?? '';
    if (streamUrl.isEmpty && hit.episodes.isEmpty) {
      final pageUrl = await ref
          .read(sourceAggregatorProvider)
          .resolvePlayPageForHit(hit);
      if (!mounted) return;
      if (pageUrl.isEmpty) {
        _toast('这条源没有可播放的直链，也没有网页可供嗅探');
        return;
      }
      final sniffed = await WebViewSnifferScreen.open(
        context: context,
        initialUrl: pageUrl,
        title: hit.title,
        headers: hit.headers,
      );
      if (!mounted) return;
      streamUrl = sniffed?.trim() ?? '';
      if (streamUrl.isEmpty) return;
    }
    var episodeIndex = item.currentEpisode - 1;
    if (episodeIndex < 0 || episodeIndex >= hit.episodes.length) {
      episodeIndex = 0;
    }
    await _launchWithHit(
      item: item,
      hit: hit,
      episodeIndex: episodeIndex,
      fallbackStreamUrl: streamUrl,
    );
  }

  Future<void> _launchWithHit({
    required MediaItem item,
    required SourceSearchResult hit,
    required int episodeIndex,
    String? fallbackStreamUrl,
  }) async {
    final episodes = hit.episodes;
    var idx = episodeIndex;
    if (episodes.isNotEmpty && (idx < 0 || idx >= episodes.length)) idx = 0;
    final streamUrl = episodes.isNotEmpty
        ? episodes[idx].streamUrl
        : (fallbackStreamUrl ?? hit.streamUrl?.trim() ?? '');
    if (streamUrl.isEmpty) {
      _toast('这条源没有可播放的直链');
      return;
    }
    final oldMeta = MediaMeta.parse(item.metaJson);
    final mergedEpisodes = episodes.isNotEmpty
        ? List<SourceEpisode>.generate(episodes.length, (i) {
            final epTitle = oldMeta.episodeTitleAt(i);
            final srcLabel = episodes[i].label;
            final label = epTitle.isNotEmpty && !srcLabel.contains(epTitle)
                ? 'EP.${(i + 1).toString().padLeft(2, '0')} · $epTitle'
                : srcLabel;
            return SourceEpisode(label: label, streamUrl: episodes[i].streamUrl);
          }, growable: false)
        : const <SourceEpisode>[];

    final savedMeta = oldMeta.copyWith(
      sourceId: hit.sourceId,
      sourceName: hit.sourceName,
      episodes: mergedEpisodes.isNotEmpty
          ? mergedEpisodes
                .map((e) => MediaEpisode(label: e.label, url: e.streamUrl))
                .toList(growable: false)
          : <MediaEpisode>[
              MediaEpisode(label: hit.episodeLabel, url: streamUrl),
            ],
      epLabel: oldMeta.epLabel,
    );
    final epTitle = oldMeta.episodeTitleAt(idx);
    final updated = item
        .toCompanion(false)
        .copyWith(
          metaJson: Value(savedMeta.toJsonString()),
          currentEpisode: Value(idx + 1),
          currentEpTitle: Value(
            epTitle.isNotEmpty
                ? epTitle
                : (mergedEpisodes.isNotEmpty
                      ? mergedEpisodes[idx].label
                      : item.currentEpTitle),
          ),
          updatedAt: Value(DateTime.now().toUtc()),
        );
    await ref.read(mediaDaoProvider).upsertMedia(updated);
    if (!mounted) return;
    await ReelPlaybackLauncher.launch(
      context: context,
      ref: ref,
      item: item,
      initialStreamUrl: streamUrl,
      initialEpisodes: mergedEpisodes,
      initialEpisodeIndex: idx,
    );
  }

  Future<void> _playEpisode(MediaItem item, MediaMeta meta, int index) async {
    if (meta.episodes.isNotEmpty &&
        index >= 0 &&
        index < meta.episodes.length) {
      final eps = List<SourceEpisode>.generate(meta.episodes.length, (i) {
        final t = meta.episodeTitleAt(i);
        final raw = meta.episodes[i].label;
        final label = t.isNotEmpty && !raw.contains(t)
            ? 'EP.${(i + 1).toString().padLeft(2, '0')} · $t'
            : raw;
        return SourceEpisode(label: label, streamUrl: meta.episodes[i].url);
      }, growable: false);
      final hit = SourceSearchResult(
        sourceId: meta.sourceId ?? 'saved',
        sourceName: meta.sourceName ?? '已记录源',
        sourceType: VideoSourceType.ruleJson,
        title: item.title,
        episodeLabel: eps[index].label,
        streamUrl: eps[index].streamUrl,
        episodes: eps,
      );
      await _launchWithHit(item: item, hit: hit, episodeIndex: index);
      return;
    }
    setState(() {
      _loadingSource = true;
      _sourceHits = const <SourceSearchResult>[];
    });
    try {
      final cleaned = _cleanTitleQuery(item.title);
      final hits = await ref
          .read(sourceAggregatorProvider)
          .searchAllEnabled(cleaned.isEmpty ? item.title : cleaned);
      if (!mounted) return;
      setState(() {
        _sourceHits = hits;
        _loadingSource = false;
      });
      final playable = hits
          .where((h) => h.episodes.length > index || h.isDirectPlayable)
          .toList(growable: false);
      if (playable.isEmpty) {
        _toast('没有找到可播放第 ${index + 1} 集的源');
        return;
      }
      await _launchWithHit(
        item: item,
        hit: playable.first,
        episodeIndex: index,
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingSource = false);
      _toast('源搜索失败，请检查网络或源配置');
    }
  }

  Future<void> _editMedia(MediaItem item) async {
    final meta = MediaMeta.parse(item.metaJson);
    final titleCtrl = TextEditingController(text: item.title);
    final yearCtrl = TextEditingController(text: meta.year);
    final totalEpCtrl = TextEditingController(
      text: item.totalEpisodes > 0 ? '${item.totalEpisodes}' : '',
    );
    final runtimeCtrl = TextEditingController(
      text: meta.episodeDurationMin != null
          ? '${meta.episodeDurationMin}'
          : '',
    );
    final overviewCtrl = TextEditingController(text: meta.overview);
    final tagsCtrl = TextEditingController(text: meta.tags.join('，'));
    final posterCtrl = TextEditingController(text: item.posterUrl ?? '');
    final urlCtrl = TextEditingController(text: meta.externalUrl);
    var category = item.category;
    var categories = ref.read(mediaCategoriesProvider);
    if (!categories.contains(category)) {
      categories = <String>[...categories, category];
    }

    final saved = await showDialog<bool>(
      context: context,
      barrierColor: const Color(0xD607090A),
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          final p = dialogContext.reelPalette;
          return Dialog(
            backgroundColor: Colors.transparent,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 18,
              vertical: 22,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420, maxHeight: 620),
              child: Container(
                key: const Key('media-edit-dialog'),
                decoration: BoxDecoration(
                  color: p.surface,
                  border: Border.all(color: p.borderStrong, width: 2),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: p.accent,
                      offset: const Offset(6, 6),
                      blurRadius: 0,
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    // 弹窗顶栏
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(color: p.borderStrong, width: 1.5),
                        ),
                      ),
                      child: Row(
                        children: <Widget>[
                          ReelStar(size: 11, color: p.accent),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '档案编修 · 编辑作品资料',
                              style: TextStyle(
                                fontFamily: 'serif',
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: p.text,
                              ),
                            ),
                          ),
                          GestureDetector(
                            onTap: () => Navigator.of(dialogContext).pop(false),
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Text(
                                '✕',
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 14,
                                  color: p.textMuted,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // 表单内容
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            _PrintFieldLabel('TITLE · 片名'),
                            TextField(
                              key: const Key('media-edit-title'),
                              controller: titleCtrl,
                              style: TextStyle(
                                fontFamily: 'serif',
                                fontSize: 13.5,
                                color: p.text,
                              ),
                              decoration: _printInputDecoration(p, '输入作品名称'),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: <Widget>[
                                const _PrintFieldLabel('CATEGORY · 分区'),
                                GestureDetector(
                                  key: const Key('media-edit-manage-categories'),
                                  onTap: () async {
                                    final added = await _openManageCategories(
                                      dialogContext,
                                    );
                                    if (added == null || !mounted) return;
                                    setDialogState(() {
                                      categories = ref.read(
                                        mediaCategoriesProvider,
                                      );
                                      if (!categories.contains(category)) {
                                        categories = <String>[
                                          ...categories,
                                          category,
                                        ];
                                      }
                                      final name = added.trim();
                                      if (name.isNotEmpty && name != '全部') {
                                        category = name;
                                      }
                                    });
                                  },
                                  child: Text(
                                    '+ 管理分区',
                                    style: TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: p.accent,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: categories
                                  .map((c) {
                                    final active = category == c;
                                    return GestureDetector(
                                      key: Key('media-edit-cat-$c'),
                                      onTap: () =>
                                          setDialogState(() => category = c),
                                      child: Container(
                                        height: 30,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                        ),
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: active ? p.accent : p.bg,
                                          border: Border.all(
                                            color: active
                                                ? p.accent
                                                : p.borderStrong,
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
                            const SizedBox(height: 12),
                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      const _PrintFieldLabel('YEAR · 年份'),
                                      TextField(
                                        controller: yearCtrl,
                                        keyboardType: TextInputType.number,
                                        style: TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 12,
                                          color: p.text,
                                        ),
                                        decoration: _printInputDecoration(
                                          p,
                                          '2024',
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      const _PrintFieldLabel('EPISODES · 总集数'),
                                      TextField(
                                        controller: totalEpCtrl,
                                        keyboardType: TextInputType.number,
                                        style: TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 12,
                                          color: p.text,
                                        ),
                                        decoration: _printInputDecoration(
                                          p,
                                          '12',
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      const _PrintFieldLabel('MIN · 单集/片长'),
                                      TextField(
                                        controller: runtimeCtrl,
                                        keyboardType: TextInputType.number,
                                        style: TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 12,
                                          color: p.text,
                                        ),
                                        decoration: _printInputDecoration(
                                          p,
                                          '24',
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            const _PrintFieldLabel('OVERVIEW · 简介'),
                            TextField(
                              key: const Key('media-edit-overview'),
                              controller: overviewCtrl,
                              maxLines: 4,
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.5,
                                color: p.text,
                              ),
                              decoration: _printInputDecoration(p, '输入剧情简介…'),
                            ),
                            const SizedBox(height: 12),
                            const _PrintFieldLabel('TAGS · 标签（逗号分隔）'),
                            TextField(
                              key: const Key('media-edit-tags'),
                              controller: tagsCtrl,
                              style: TextStyle(fontSize: 12, color: p.text),
                              decoration: _printInputDecoration(
                                p,
                                '治愈，二刷，神作',
                              ),
                            ),
                            const SizedBox(height: 12),
                            const _PrintFieldLabel('POSTER · 海报图片地址'),
                            TextField(
                              controller: posterCtrl,
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                                color: p.text,
                              ),
                              decoration: _printInputDecoration(
                                p,
                                'https://...',
                              ),
                            ),
                            const SizedBox(height: 12),
                            const _PrintFieldLabel('LINK · 豆瓣 / B站 / Bangumi'),
                            TextField(
                              controller: urlCtrl,
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                                color: p.text,
                              ),
                              decoration: _printInputDecoration(
                                p,
                                'https://...',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    // 底部等宽等高按钮栏
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        border: Border(top: BorderSide(color: p.line)),
                      ),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: _DetailUniformBtn(
                              label: '取消',
                              height: 38,
                              onTap: () =>
                                  Navigator.of(dialogContext).pop(false),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _DetailUniformBtn(
                              key: const Key('media-edit-save'),
                              label: '保存修改',
                              height: 38,
                              filled: true,
                              onTap: () =>
                                  Navigator.of(dialogContext).pop(true),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    if (saved == true) {
      final nextTags = tagsCtrl.text
          .split(RegExp(r'[,，、]'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toSet()
          .toList(growable: false);
      final parsedTotalEps = int.tryParse(totalEpCtrl.text.trim());
      final parsedMin = int.tryParse(runtimeCtrl.text.trim());
      final resolvedEps = (parsedTotalEps != null && parsedTotalEps > 0)
          ? parsedTotalEps
          : item.totalEpisodes;
      final nextMeta = meta.copyWith(
        year: yearCtrl.text.trim(),
        overview: overviewCtrl.text.trim(),
        tags: nextTags,
        externalUrl: urlCtrl.text.trim(),
        episodeDurationMin:
            (parsedMin != null && parsedMin > 0)
                ? parsedMin
                : meta.episodeDurationMin,
        totalRuntimeMin:
            (parsedMin != null && parsedMin > 0)
                ? (category == MediaCategories.movie
                      ? parsedMin
                      : parsedMin * math.max(1, resolvedEps))
                : meta.totalRuntimeMin,
      );
      await ref
          .read(mediaDaoProvider)
          .upsertMedia(
            MediaItemsCompanion(
              id: Value(item.id),
              title: Value(
                titleCtrl.text.trim().isEmpty
                    ? item.title
                    : titleCtrl.text.trim(),
              ),
              category: Value(category),
              totalEpisodes: Value(resolvedEps),
              posterUrl: Value(
                posterCtrl.text.trim().isEmpty ? null : posterCtrl.text.trim(),
              ),
              metaJson: Value(nextMeta.toJsonString()),
              updatedAt: Value(DateTime.now().toUtc()),
            ),
          );
      if (mounted) _toast('作品资料已保存');
    }
    titleCtrl.dispose();
    yearCtrl.dispose();
    totalEpCtrl.dispose();
    runtimeCtrl.dispose();
    overviewCtrl.dispose();
    tagsCtrl.dispose();
    posterCtrl.dispose();
    urlCtrl.dispose();
  }

  Future<String?> _openManageCategories(BuildContext parentContext) async {
    final ctrl = TextEditingController();
    final added = await showDialog<String>(
      context: parentContext,
      barrierColor: const Color(0xD607090A),
      builder: (dctx) => StatefulBuilder(
        builder: (dctx, setManage) {
          final p = dctx.reelPalette;
          final custom = ref.watch(customCategoriesProvider);
          return Dialog(
            backgroundColor: Colors.transparent,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 22,
              vertical: 24,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Container(
                decoration: BoxDecoration(
                  color: p.surface,
                  border: Border.all(color: p.borderStrong, width: 2),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: p.accent,
                      offset: const Offset(5, 5),
                      blurRadius: 0,
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(color: p.borderStrong, width: 1.5),
                        ),
                      ),
                      child: Row(
                        children: <Widget>[
                          ReelStar(size: 10, color: p.accent),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '新增 / 管理自定义分区',
                              style: TextStyle(
                                fontFamily: 'serif',
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: p.text,
                              ),
                            ),
                          ),
                          GestureDetector(
                            onTap: () => Navigator.of(dctx).pop(),
                            child: Text(
                              '✕',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 13,
                                color: p.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          TextField(
                            key: const Key('new-category-input'),
                            controller: ctrl,
                            autofocus: true,
                            style: TextStyle(fontSize: 13, color: p.text),
                            decoration: _printInputDecoration(
                              p,
                              '例如：纪录片 / 韩剧 / 综艺',
                            ),
                          ),
                          if (custom.isNotEmpty) ...<Widget>[
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: custom
                                  .map(
                                    (c) => Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: p.surfaceAlt,
                                        border: Border.all(
                                          color: p.borderStrong,
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: <Widget>[
                                          Text(
                                            c,
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: p.text,
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          GestureDetector(
                                            key: Key('delete-category-$c'),
                                            onTap: () async {
                                              await ref
                                                  .read(
                                                    customCategoriesProvider
                                                        .notifier,
                                                  )
                                                  .remove(c);
                                              if (dctx.mounted) {
                                                setManage(() {});
                                              }
                                            },
                                            child: Text(
                                              '✕',
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w700,
                                                color: p.accent,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  )
                                  .toList(growable: false),
                            ),
                          ],
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        border: Border(top: BorderSide(color: p.line)),
                      ),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: _DetailUniformBtn(
                              label: '取消',
                              height: 36,
                              onTap: () => Navigator.of(dctx).pop(),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _DetailUniformBtn(
                              key: const Key('new-category-save'),
                              label: '添加分区',
                              height: 36,
                              filled: true,
                              onTap: () => Navigator.of(dctx).pop(ctrl.text),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    ctrl.dispose();
    if (added == null) return null;
    await ref.read(customCategoriesProvider.notifier).add(added);
    return added;
  }

  Future<void> _deleteMedia(MediaItem item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: const Color(0xD607090A),
      builder: (dialogContext) {
        final p = dialogContext.reelPalette;
        return Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 350),
            child: Container(
              decoration: BoxDecoration(
                color: p.surface,
                border: Border.all(color: p.borderStrong, width: 2),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: p.accent,
                    offset: const Offset(5, 5),
                    blurRadius: 0,
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: p.borderStrong, width: 1.5),
                      ),
                    ),
                    child: Row(
                      children: <Widget>[
                        ReelStar(size: 10, color: p.accent),
                        const SizedBox(width: 8),
                        Text(
                          '删除档案确认',
                          style: TextStyle(
                            fontFamily: 'serif',
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: p.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      '确定删除《${item.title}》？将同时清空该片的观看记录、影评票根与快门笔记，且无法恢复。',
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.6,
                        color: p.text,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      border: Border(top: BorderSide(color: p.line)),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: _DetailUniformBtn(
                            label: '保留',
                            height: 36,
                            onTap: () => Navigator.of(dialogContext).pop(false),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _DetailUniformBtn(
                            key: const Key('media-delete-confirm'),
                            label: '确认删除',
                            height: 36,
                            filled: true,
                            onTap: () => Navigator.of(dialogContext).pop(true),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (confirmed != true) return;
    await ref.read(mediaDaoProvider).deleteCascade(item.id);
    unawaited(
      ref
          .read(cloudSyncControllerProvider.notifier)
          .markDirtyAndSilentPush('delete_media_${item.id}'),
    );
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _manualLog(MediaItem item) async {
    final allMedia = await ref.read(mediaDaoProvider).watchAll().first;
    if (!mounted) return;
    final result = await ManualLogDialog.show(
      context: context,
      mediaItems: allMedia,
      initialMediaId: item.id,
    );
    if (result != null && mounted) _toast('已补录 ${result.minutes} 分钟');
  }

  Future<void> _writeReview(MediaItem item, {Review? existing}) async {
    final allMedia = await ref.read(mediaDaoProvider).watchAll().first;
    if (!mounted) return;
    Review? review = existing;
    if (review == null) {
      final list = await ref
          .read(reviewDaoProvider)
          .watchActiveReviews()
          .first;
      review = list.where((r) => r.mediaId == item.id).firstOrNull;
    }
    if (!mounted) return;
    await TicketComposerDialog.show(
      context: context,
      mediaChoices: allMedia,
      existingReview: review,
      initialMediaId: item.id,
    );
  }

  InputDecoration _printInputDecoration(ReelPalette palette, String hint) {
    return InputDecoration(
      isDense: true,
      hintText: hint,
      hintStyle: TextStyle(
        fontFamily: 'monospace',
        fontSize: 11,
        color: palette.textMuted,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      filled: true,
      fillColor: palette.surfaceAlt,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.zero,
        borderSide: BorderSide(color: palette.borderStrong),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.zero,
        borderSide: BorderSide(color: palette.borderStrong),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.zero,
        borderSide: BorderSide(color: palette.accent, width: 1.5),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    final db = ref.watch(appDatabaseProvider);
    final appearance = ref.watch(appearanceControllerProvider);

    return Scaffold(
      backgroundColor: palette.bg,
      body: SafeArea(
        bottom: false,
        child: StreamBuilder<List<MediaItem>>(
          stream: db.mediaDao.watchAll(),
          builder: (context, mediaSnap) {
            final items = mediaSnap.data ?? const <MediaItem>[];
            final item = items.where((e) => e.id == widget.mediaId).firstOrNull;
            if (item == null) {
              return Column(
                children: <Widget>[
                  _buildTopBar(context, null),
                  Expanded(
                    child: Center(
                      child: Text(
                        mediaSnap.connectionState == ConnectionState.waiting
                            ? 'LOADING DOSSIER…'
                            : '这部作品已不在影库',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          color: palette.textMuted,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            }
            final meta = MediaMeta.parse(item.metaJson);

            final epCount = _resolveEpisodeCount(item, meta);
            if (!_rangeInitialized && epCount > 30) {
              _rangeInitialized = true;
              final cur = (item.currentEpisode - 1).clamp(0, epCount - 1);
              _episodeRangeIndex = cur ~/ 30;
            }

            return Column(
              key: const Key('media-detail-screen'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _buildTopBar(context, item),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                    children: <Widget>[
                      _buildHeroCard(
                        context,
                        item,
                        meta,
                        appearance.posterPrintFilter,
                      ),
                      const SizedBox(height: 12),
                      _buildUniformActions(context, item),
                      const SizedBox(height: 16),
                      _buildTabBar(context, epCount),
                      const SizedBox(height: 14),
                      switch (_tab) {
                        _DetailTab.overview => _buildOverviewTab(
                          context,
                          item,
                          meta,
                        ),
                        _DetailTab.episodes => _buildEpisodesTab(
                          context,
                          item,
                          meta,
                        ),
                        _DetailTab.records => _buildRecordsTab(
                          context,
                          item,
                          meta,
                        ),
                        _DetailTab.metadata => _buildMetadataTab(
                          context,
                          item,
                          meta,
                        ),
                      },
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildTopBar(BuildContext context, MediaItem? item) {
    final palette = context.reelPalette;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
      decoration: BoxDecoration(
        color: palette.bg,
        border: Border(
          bottom: BorderSide(color: palette.borderStrong, width: 1.5),
        ),
      ),
      child: Row(
        children: <Widget>[
          GestureDetector(
            onTap: () => Navigator.of(context).pop(),
            child: Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: palette.surface,
                border: Border.all(color: palette.borderStrong, width: 1.3),
              ),
              child: Text(
                '←',
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: palette.text,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'FILM DOSSIER · 影片档案',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 9,
                    letterSpacing: 1.3,
                    color: palette.bronze,
                  ),
                ),
                Text(
                  item?.title ?? '作品详情',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'serif',
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: palette.text,
                  ),
                ),
              ],
            ),
          ),
          if (item != null) ...<Widget>[
            const SizedBox(width: 8),
            _DetailUniformBtn(
              key: const Key('media-detail-edit'),
              label: '编辑',
              height: 32,
              minWidth: 52,
              onTap: () => _editMedia(item),
            ),
            const SizedBox(width: 6),
            _DetailUniformBtn(
              key: const Key('media-detail-delete'),
              label: '删除',
              height: 32,
              minWidth: 52,
              onTap: () => _deleteMedia(item),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHeroCard(
    BuildContext context,
    MediaItem item,
    MediaMeta meta,
    bool applyPrintFilter,
  ) {
    final palette = context.reelPalette;
    final currentStatus = MediaStatus.fromDb(item.status);
    final statuses = const <MediaStatus>[
      MediaStatus.watching,
      MediaStatus.wishlist,
      MediaStatus.completed,
      MediaStatus.onHold,
    ];

    return Container(
      padding: const EdgeInsets.all(12),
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
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 102,
            child: AspectRatio(
              aspectRatio: 2 / 3,
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF0D1113),
                  border: Border.all(color: palette.borderStrong, width: 1.5),
                ),
                child: PrintPosterArt(
                  title: item.title,
                  subtitle: meta.year,
                  posterUrl: item.posterUrl,
                  posterKey: meta.posterKey,
                  applyPrintFilter: applyPrintFilter,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  item.title,
                  key: const Key('media-detail-title'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'serif',
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                    color: palette.text,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    ReelIndexBox(text: item.category),
                    if (meta.year.isNotEmpty) ReelIndexBox(text: meta.year),
                    if (item.totalEpisodes > 0)
                      ReelIndexBox(
                        text: item.category == MediaCategories.movie
                            ? '正片'
                            : '全${item.totalEpisodes}集',
                      ),
                    if (meta.rating != null && meta.rating! > 0)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          ReelStar(size: 11, color: palette.accent),
                          const SizedBox(width: 3),
                          Text(
                            meta.rating!.toStringAsFixed(1),
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: palette.bronze,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                // 四态切换条（等高统一，点击「看完」自动补齐全片时长）
                Row(
                  children: statuses.asMap().entries.map((entry) {
                    final st = entry.value;
                    final active = currentStatus == st;
                    return Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(
                          right: entry.key == statuses.length - 1 ? 0 : 4,
                        ),
                        child: GestureDetector(
                          key: Key('detail-status-${st.dbValue}'),
                          onTap: () => _setStatus(item, st),
                          child: Container(
                            height: 28,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: active
                                  ? palette.accent
                                  : palette.surfaceAlt,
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
                                fontSize: 10,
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
                      ),
                    );
                  }).toList(growable: false),
                ),
                if (meta.tags.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 5,
                    runSpacing: 4,
                    children: meta.tags
                        .map(
                          (t) => Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: palette.surfaceAlt,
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
                        )
                        .toList(growable: false),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 严格统一尺寸的操作按钮栏
  Widget _buildUniformActions(BuildContext context, MediaItem item) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _DetailUniformBtn(
          key: const Key('media-detail-play'),
          label: item.currentEpisode > 0
              ? '▶ 继续放映 · EP.${item.currentEpisode.toString().padLeft(2, '0')}'
              : '▶ 开始放映',
          height: 40,
          filled: true,
          onTap: () => ReelPlaybackLauncher.launch(
            context: context,
            ref: ref,
            item: item,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(
              child: _DetailUniformBtn(
                key: const Key('media-detail-find-sources'),
                label: _loadingSource ? '找源中…' : '⌕ 找源',
                height: 36,
                onTap: _loadingSource ? null : () => _searchSources(item),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _DetailUniformBtn(
                key: const Key('media-detail-manual-log'),
                label: '+ 补录',
                height: 36,
                onTap: () => _manualLog(item),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _DetailUniformBtn(
                key: const Key('media-detail-write-review'),
                label: '✎ 影评',
                height: 36,
                onTap: () => _writeReview(item),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTabBar(BuildContext context, int epCount) {
    final palette = context.reelPalette;
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border.all(color: palette.borderStrong, width: 1.5),
      ),
      child: Row(
        children: _DetailTab.values.asMap().entries.map((entry) {
          final tab = entry.value;
          final active = _tab == tab;
          final label = tab == _DetailTab.episodes && epCount > 0
              ? '${tab.label} ($epCount)'
              : tab.label;
          return Expanded(
            child: GestureDetector(
              key: Key('detail-tab-${tab.name}'),
              onTap: () => setState(() => _tab = tab),
              child: Container(
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: active ? palette.accent : Colors.transparent,
                  border: entry.key == _DetailTab.values.length - 1
                      ? null
                      : Border(right: BorderSide(color: palette.line)),
                ),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: active ? const Color(0xFFEAE5DA) : palette.text,
                  ),
                ),
              ),
            ),
          );
        }).toList(growable: false),
      ),
    );
  }

  int _resolveEpisodeCount(MediaItem item, MediaMeta meta) {
    final maxCount = math.max(
      meta.episodes.length,
      math.max(meta.episodeTitles.length, item.totalEpisodes),
    );
    if (item.category == MediaCategories.movie && maxCount <= 1) return 1;
    return maxCount;
  }

  Widget _buildOverviewTab(BuildContext context, MediaItem item, MediaMeta meta) {
    final palette = context.reelPalette;
    final fullMin = (meta.resolveFullRuntimeSec(
              category: item.category,
              totalEpisodes: item.totalEpisodes,
            ) /
            60)
        .round();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _PrintSectionCard(
          title: 'SYNOPSIS · 剧情简介',
          trailing: '全片约 ${DurationFormatter.formatCompact(fullMin * 60)}',
          child: meta.overview.trim().isNotEmpty
              ? Text(
                  meta.overview,
                  key: const Key('media-detail-overview'),
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.65,
                    color: palette.text,
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '暂无剧情简介，可前往「资料」分页一键搜索补全豆瓣 / Bangumi 资料与每集名称。',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.55,
                        color: palette.textMuted,
                      ),
                    ),
                    const SizedBox(height: 10),
                    _DetailUniformBtn(
                      label: '前往补全资料 →',
                      height: 34,
                      onTap: () => setState(() => _tab = _DetailTab.metadata),
                    ),
                  ],
                ),
        ),
        const SizedBox(height: 14),
        _PrintSectionCard(
          title: _activeCandidate != null
              ? 'COMMENTS · ${_activeCandidate!.provider.badge}热门短评'
              : 'COMMENTS · 外部热门短评',
          trailingWidget: GestureDetector(
            key: const Key('media-detail-load-comments'),
            onTap: _loadingComments ? null : () => _loadCommentsForItem(item),
            child: Text(
              _loadingComments ? '加载中…' : '刷新短评 ↻',
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: palette.accent,
              ),
            ),
          ),
          child: _comments.isEmpty
              ? Text(
                  '点击右上角「刷新短评」拉取豆瓣或 B 站观众短评。',
                  style: TextStyle(fontSize: 12, color: palette.textMuted),
                )
              : Column(
                  children: _comments
                      .map(
                        (c) => Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: palette.surfaceAlt,
                            border: Border.all(color: palette.line),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Text(
                                      c.author,
                                      style: TextStyle(
                                        fontFamily: 'serif',
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: palette.bronze,
                                      ),
                                    ),
                                  ),
                                  if (c.rating != null)
                                    Text(
                                      '★ ${c.rating!.toStringAsFixed(0)}',
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 10,
                                        color: palette.accent,
                                      ),
                                    ),
                                  if (c.likes > 0) ...<Widget>[
                                    const SizedBox(width: 6),
                                    Text(
                                      '${c.likes}赞',
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 10,
                                        color: palette.textMuted,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                c.content,
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.55,
                                  color: palette.text,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                      .toList(growable: false),
                ),
        ),
      ],
    );
  }

  /// 独立「选集」分页：支持长剧分段（每 30 集一段）、每集名称显示、正/倒序切换与网格/列表切换
  Widget _buildEpisodesTab(BuildContext context, MediaItem item, MediaMeta meta) {
    final palette = context.reelPalette;
    final total = _resolveEpisodeCount(item, meta);
    if (total <= 0) {
      return _PrintSectionCard(
        title: 'EPISODES · 分集目录',
        child: Text(
          '暂无分集信息，请在「资料」分页搜索并采用剧集资料，或点击「找源」获取播放分集。',
          style: TextStyle(fontSize: 12, color: palette.textMuted, height: 1.6),
        ),
      );
    }

    const pageSize = 30;
    final pageCount = (total / pageSize).ceil();
    final safePage = _episodeRangeIndex
        .clamp(0, math.max(0, pageCount - 1))
        .toInt();
    final start = safePage * pageSize;
    final end = math.min(total, start + pageSize);
    final indices = List<int>.generate(end - start, (k) => start + k);
    if (_episodeReversed) {
      indices.sort((a, b) => b.compareTo(a));
    }

    final hasNamedEpisodes = meta.episodeTitles.any((t) => t.trim().isNotEmpty);
    final useGrid = _episodeGridMode || !hasNamedEpisodes;

    return _PrintSectionCard(
      key: const Key('media-detail-episodes'),
      title:
          'EPISODES · 共 $total 集${meta.sourceName != null ? ' · ${meta.sourceName}' : ''}',
      trailingWidget: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          GestureDetector(
            onTap: () => setState(() => _episodeReversed = !_episodeReversed),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                border: Border.all(color: palette.borderStrong),
              ),
              child: Text(
                _episodeReversed ? '倒序' : '正序',
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 9.5,
                  color: palette.text,
                ),
              ),
            ),
          ),
          if (hasNamedEpisodes) ...<Widget>[
            const SizedBox(width: 6),
            GestureDetector(
              onTap: () => setState(() => _episodeGridMode = !_episodeGridMode),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  border: Border.all(color: palette.borderStrong),
                ),
                child: Text(
                  useGrid ? '集名列表' : '紧凑集号',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 9.5,
                    color: palette.accent,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (pageCount > 1) ...<Widget>[
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: List<Widget>.generate(pageCount, (pIdx) {
                  final rStart = pIdx * pageSize + 1;
                  final rEnd = math.min(total, (pIdx + 1) * pageSize);
                  final active = pIdx == safePage;
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: GestureDetector(
                      key: Key('detail-ep-range-$pIdx'),
                      onTap: () => setState(() => _episodeRangeIndex = pIdx),
                      child: Container(
                        height: 28,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: active ? palette.accent : palette.surfaceAlt,
                          border: Border.all(
                            color: active
                                ? palette.accent
                                : palette.borderStrong,
                          ),
                        ),
                        child: Text(
                          '$rStart-$rEnd',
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
                    ),
                  );
                }),
              ),
            ),
            const SizedBox(height: 10),
          ],
          if (!hasNamedEpisodes)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                '提示：在「资料」分页搜索并采用豆瓣 / Bangumi / TMDB 条目后，将自动收录每集名称。',
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 10,
                  color: palette.textMuted,
                ),
              ),
            ),
          if (useGrid)
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
                childAspectRatio: 2.1,
              ),
              itemCount: indices.length,
              itemBuilder: (context, k) {
                final epIdx = indices[k];
                final active = item.currentEpisode == epIdx + 1;
                final label = epIdx < meta.episodes.length
                    ? meta.episodes[epIdx].label
                    : 'EP.${(epIdx + 1).toString().padLeft(2, '0')}';
                return GestureDetector(
                  key: Key('media-detail-ep-$epIdx'),
                  onTap: () => _playEpisode(item, meta, epIdx),
                  child: Container(
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: BoxDecoration(
                      color: active
                          ? palette.accent.withValues(alpha: 0.2)
                          : palette.surfaceAlt,
                      border: Border.all(
                        color: active ? palette.accent : palette.borderStrong,
                        width: active ? 1.5 : 1,
                      ),
                    ),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10.5,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                        color: active ? palette.accent : palette.text,
                      ),
                    ),
                  ),
                );
              },
            )
          else
            Column(
              children: indices.map((epIdx) {
                final active = item.currentEpisode == epIdx + 1;
                final epCode = 'EP.${(epIdx + 1).toString().padLeft(2, '0')}';
                final epTitle = meta.episodeTitleAt(epIdx);
                final fallbackLabel = epIdx < meta.episodes.length
                    ? meta.episodes[epIdx].label
                    : '第${epIdx + 1}集';
                return GestureDetector(
                  key: Key('media-detail-ep-$epIdx'),
                  onTap: () => _playEpisode(item, meta, epIdx),
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: active
                          ? palette.accent.withValues(alpha: 0.16)
                          : palette.surfaceAlt,
                      border: Border.all(
                        color: active ? palette.accent : palette.line,
                        width: active ? 1.4 : 1,
                      ),
                    ),
                    child: Row(
                      children: <Widget>[
                        Container(
                          width: 48,
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: active
                                  ? palette.accent
                                  : palette.borderStrong,
                            ),
                          ),
                          child: Text(
                            epCode,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: active ? palette.accent : palette.bronze,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            epTitle.isNotEmpty ? epTitle : fallbackLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'serif',
                              fontSize: 13,
                              fontWeight: active
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: palette.text,
                            ),
                          ),
                        ),
                        Text(
                          active ? '▶' : '›',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                            color: active ? palette.accent : palette.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(growable: false),
            ),
        ],
      ),
    );
  }

  Widget _buildRecordsTab(BuildContext context, MediaItem item, MediaMeta meta) {
    final palette = context.reelPalette;
    final db = ref.watch(appDatabaseProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // 我的影评（点击弹出镭射电影票）
        StreamBuilder<List<Review>>(
          stream: db.reviewDao.watchActiveReviews(),
          builder: (context, snap) {
            final reviews = (snap.data ?? const <Review>[])
                .where((r) => r.mediaId == item.id)
                .toList(growable: false);
            return _PrintSectionCard(
              title: 'MY REVIEW · 我的影评',
              trailingWidget: GestureDetector(
                onTap: () => _writeReview(item),
                child: Text(
                  '+ 写影评',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: palette.accent,
                  ),
                ),
              ),
              child: reviews.isEmpty
                  ? Text(
                      '还没写过这部作品的影评。',
                      style: TextStyle(fontSize: 12, color: palette.textMuted),
                    )
                  : Column(
                      children: reviews
                          .map((r) {
                            final ticketItem = ReviewTicketItem(
                              review: r,
                              mediaTitle: item.title,
                              category: item.category,
                              reelLetter: 'A',
                              posterUrl: item.posterUrl,
                              posterKey: meta.posterKey,
                              year: meta.year,
                            );
                            return GestureDetector(
                              onTap: () => LaserTicketDialog.show(
                                context: context,
                                item: ticketItem,
                                onEdit: () => _writeReview(item, existing: r),
                              ),
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 8),
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: palette.surfaceAlt,
                                  border: Border.all(color: palette.line),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: <Widget>[
                                        Row(
                                          children: <Widget>[
                                            ReelStar(
                                              size: 11,
                                              color: palette.accent,
                                            ),
                                            const SizedBox(width: 4),
                                            Text(
                                              '${r.rating.toStringAsFixed(0)} 星',
                                              style: TextStyle(
                                                fontFamily: 'monospace',
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w700,
                                                color: palette.bronze,
                                              ),
                                            ),
                                          ],
                                        ),
                                        Text(
                                          '展开镭射票 ✦',
                                          style: TextStyle(
                                            fontFamily: 'monospace',
                                            fontSize: 9.5,
                                            color: palette.accent,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      r.content,
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        height: 1.55,
                                        color: palette.text,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          })
                          .toList(growable: false),
                    ),
            );
          },
        ),
        const SizedBox(height: 14),
        // 快门笔记
        StreamBuilder<List<TimestampNote>>(
          stream: db.noteDao.watchByMediaId(item.id),
          builder: (context, snap) {
            final notes = snap.data ?? const <TimestampNote>[];
            return _PrintSectionCard(
              title: 'SHUTTER NOTES · 本片快门笔记',
              trailing: '${notes.length} 条',
              child: notes.isEmpty
                  ? Text(
                      '放映时点击「✦ 快门笔记」留下的精彩画面与感想会收录于此。',
                      style: TextStyle(fontSize: 12, color: palette.textMuted),
                    )
                  : Column(
                      children: notes
                          .map((n) {
                            final ts = DurationFormatter.formatHms(
                              n.mediaTimestampSec,
                            );
                            return Container(
                              margin: const EdgeInsets.only(bottom: 6),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: palette.surfaceAlt,
                                border: Border.all(color: palette.line),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  ReelIndexBox(
                                    text: 'EP.${n.episodeNum} $ts',
                                    accent: true,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      n.noteText,
                                      style: TextStyle(
                                        fontSize: 12,
                                        height: 1.45,
                                        color: palette.text,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          })
                          .toList(growable: false),
                    ),
            );
          },
        ),
        const SizedBox(height: 14),
        // 观看记录
        StreamBuilder<List<WatchSession>>(
          stream: db.sessionDao.watchRecent(limit: 200),
          builder: (context, snap) {
            final sessions = (snap.data ?? const <WatchSession>[])
                .where((s) => s.mediaId == item.id)
                .toList(growable: false);
            final totalSec = sessions.fold<int>(
              0,
              (sum, s) => sum + s.wallDurationSec,
            );
            return _PrintSectionCard(
              title: 'WATCH LOG · 观看记录',
              trailing: DurationFormatter.formatCompact(totalSec),
              child: sessions.isEmpty
                  ? Text(
                      '还没有观看记录。放映满 10 秒自动记入，或点「+ 补录」手动记录。',
                      style: TextStyle(fontSize: 12, color: palette.textMuted),
                    )
                  : Column(
                      children: sessions
                          .map((s) {
                            final local = s.startTime.toLocal();
                            final date =
                                '${local.year}.${local.month.toString().padLeft(2, '0')}.${local.day.toString().padLeft(2, '0')}';
                            final startClock = DurationFormatter.formatClockTime(
                              s.startTime,
                            );
                            return Container(
                              key: Key('media-session-${s.sessionId}'),
                              margin: const EdgeInsets.only(bottom: 6),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: palette.surfaceAlt,
                                border: Border.all(color: palette.line),
                              ),
                              child: Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Text(
                                      '$date $startClock · EP.${s.episodeNum} · '
                                      '${DurationFormatter.formatCompact(s.wallDurationSec)}'
                                      '${s.isManual ? ' · 补录' : ''}',
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 10.5,
                                        color: palette.text,
                                      ),
                                    ),
                                  ),
                                  GestureDetector(
                                    key: Key(
                                      'media-session-delete-${s.sessionId}',
                                    ),
                                    onTap: () async {
                                      await ref
                                          .read(sessionDaoProvider)
                                          .deleteById(s.sessionId);
                                      unawaited(
                                        ref
                                            .read(
                                              cloudSyncControllerProvider
                                                  .notifier,
                                            )
                                            .markDirtyAndSilentPush(
                                              'delete_session_${s.sessionId}',
                                            ),
                                      );
                                      if (mounted) _toast('已删除这条观看记录');
                                    },
                                    child: Text(
                                      '删除',
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        color: palette.accent,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          })
                          .toList(growable: false),
                    ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildMetadataTab(BuildContext context, MediaItem item, MediaMeta meta) {
    final palette = context.reelPalette;
    final order = ref.watch(metadataSourceOrderProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _PrintSectionCard(
          title: 'METADATA · 资料补全（收录简介、封面、时长与每集名称）',
          trailing: order.first.label,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: SizedBox(
                      height: 38,
                      child: TextField(
                        key: const Key('media-detail-meta-query'),
                        controller: _metaQueryController,
                        style: TextStyle(
                          fontFamily: 'serif',
                          fontSize: 13,
                          color: palette.text,
                        ),
                        decoration: _printInputDecoration(
                          palette,
                          '输入片名搜索豆瓣 / B站 / Bangumi',
                        ),
                        onSubmitted: _searchMetadata,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _DetailUniformBtn(
                    key: const Key('media-detail-meta-search'),
                    label: _loadingMeta ? '搜索中…' : '搜索资料',
                    height: 38,
                    minWidth: 82,
                    filled: true,
                    onTap: _loadingMeta
                        ? null
                        : () => _searchMetadata(_metaQueryController.text),
                  ),
                ],
              ),
              if (_hint != null) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  _hint!,
                  style: TextStyle(fontSize: 11.5, color: palette.textMuted),
                ),
              ],
              if (meta.externalUrl.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  '已关联档案：${meta.externalUrl}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 10,
                    color: palette.bronze,
                  ),
                ),
              ],
              if (_metaHits.isNotEmpty) ...<Widget>[
                const SizedBox(height: 10),
                ..._metaHits.map(
                  (c) => GestureDetector(
                    key: Key('media-meta-hit-${c.externalId}'),
                    onTap: () => _applyCandidate(c),
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 7),
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: palette.surfaceAlt,
                        border: Border.all(color: palette.borderStrong),
                      ),
                      child: Row(
                        children: <Widget>[
                          SizedBox(
                            width: 38,
                            height: 54,
                            child: PrintPosterArt(
                              title: c.title,
                              subtitle: c.year,
                              posterUrl: c.posterUrl,
                              applyPrintFilter: false,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  c.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontFamily: 'serif',
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: palette.text,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '${c.provider.badge} · ${c.category}'
                                  '${c.year.isNotEmpty ? ' · ${c.year}' : ''}'
                                  '${c.rating != null ? ' · ★${c.rating!.toStringAsFixed(1)}' : ''}',
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 10,
                                    color: palette.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              border: Border.all(color: palette.accent),
                            ),
                            child: Text(
                              '采用',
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
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (_sourceHits.isNotEmpty) ...<Widget>[
          const SizedBox(height: 14),
          _PrintSectionCard(
            title: 'SOURCES · 开源播放线路',
            trailing: '${_sourceHits.length} 条',
            child: Column(
              children: _sourceHits
                  .take(12)
                  .map(
                    (hit) => GestureDetector(
                      key: Key('media-source-hit-${hit.sourceId}-${hit.title}'),
                      onTap: () => _playSourceHit(item, hit),
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: palette.surfaceAlt,
                          border: Border.all(color: palette.line),
                        ),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                hit.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: 'serif',
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: palette.text,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${hit.sourceName} · ${hit.episodeLabel}',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 9.5,
                                color: palette.bronze,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                  .toList(growable: false),
            ),
          ),
        ],
      ],
    );
  }
}

class _PrintFieldLabel extends StatelessWidget {
  const _PrintFieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(
        text,
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: 9.5,
          letterSpacing: 0.9,
          fontWeight: FontWeight.w700,
          color: context.reelPalette.bronze,
        ),
      ),
    );
  }
}

class _PrintSectionCard extends StatelessWidget {
  const _PrintSectionCard({
    super.key,
    required this.title,
    required this.child,
    this.trailing,
    this.trailingWidget,
  });

  final String title;
  final Widget child;
  final String? trailing;
  final Widget? trailingWidget;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border.all(color: palette.borderStrong, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              ReelStar(size: 9, color: palette.accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.0,
                    color: palette.bronze,
                  ),
                ),
              ),
              if (trailingWidget != null)
                trailingWidget!
              else if (trailing != null)
                Text(
                  trailing!,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 10,
                    color: palette.textMuted,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Container(height: 1, color: palette.line),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _DetailUniformBtn extends StatelessWidget {
  const _DetailUniformBtn({
    super.key,
    required this.label,
    required this.height,
    this.minWidth,
    this.filled = false,
    this.onTap,
  });

  final String label;
  final double height;
  final double? minWidth;
  final bool filled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: height,
        constraints: minWidth != null
            ? BoxConstraints(minWidth: minWidth!)
            : const BoxConstraints(),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: filled ? palette.accent : palette.surface,
          border: Border.all(
            color: filled ? palette.borderStrong : palette.borderStrong,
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
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
            color: filled ? const Color(0xFFEAE5DA) : palette.text,
          ),
        ),
      ),
    );
  }
}
