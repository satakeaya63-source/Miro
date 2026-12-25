import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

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
import '../../sources/models/source_models.dart';
import '../../sources/presentation/webview_sniffer_screen.dart';
import '../../sync/providers/sync_providers.dart';
import '../engine/reel_media_engine.dart';
import '../engine/sleep_guard_storage.dart';
import '../engine/watch_timer_engine.dart';
import 'shutter_note_dialog.dart';
import 'sleep_guard_dialog.dart';
import 'source_switcher_dialog.dart';

/// 结束放映归档摘要（返回给调用方提示用户）
@immutable
class PlayerArchiveResult {
  const PlayerArchiveResult({
    required this.mediaTitle,
    required this.totalWallDurationSec,
    required this.totalMediaDurationSec,
    required this.settledSlicesCount,
    required this.lastPositionSec,
  });

  final String mediaTitle;
  final int totalWallDurationSec;
  final int totalMediaDurationSec;
  final int settledSlicesCount;
  final int lastPositionSec;
}

/// 放映室影院沉浸放映页
///
/// - 16:9 银幕居中悬置，底部复古 35mm 放映机向上投射氛围光束（放映时明亮，暂停时黯淡）
/// - 点击底部放映机即可暂停/继续放映
/// - 点击视频画面呼出进度条、倍速切换、选集与全屏控件
/// - 顶栏轻量展示 REC 呼吸灯与实时统计计时，移除冗余底部三栏遥测表
class ReelPlayerScreen extends ConsumerStatefulWidget {
  const ReelPlayerScreen({
    super.key,
    required this.mediaItem,
    required this.takeCount,
    required this.launchTime,
    this.initialStreamUrl,
    this.initialEpisodes = const <SourceEpisode>[],
    this.initialEpisodeIndex = 0,
    this.sliceIdleThreshold = const Duration(minutes: 10),
    this.sleepDetectionThreshold = const Duration(minutes: 150),
  });

  final MediaItem mediaItem;
  final int takeCount;
  final DateTime launchTime;
  final String? initialStreamUrl;
  final List<SourceEpisode> initialEpisodes;
  final int initialEpisodeIndex;
  final Duration sliceIdleThreshold;
  final Duration sleepDetectionThreshold;

  @override
  ConsumerState<ReelPlayerScreen> createState() => _ReelPlayerScreenState();
}

class _ReelPlayerScreenState extends ConsumerState<ReelPlayerScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  static const List<double> _speedOptions = <double>[1.0, 1.25, 1.5, 2.0];
  static const Color _screenBg = Color(0xFF0A0D0F);
  static const Color _paper = Color(0xFFEAE5DA);

  late final ReelMediaEngine _engine;
  late final WatchTimerEngine _timerEngine;
  late final MediaMeta _meta;
  late final AnimationController _reelSpinCtrl;

  StreamSubscription<ReelPlaybackSnapshot>? _engineSub;
  Timer? _tickTimer;
  Timer? _shutterFlashTimer;
  Timer? _viewportHudTimer;

  ReelPlaybackSnapshot _snapshot = const ReelPlaybackSnapshot();
  List<VideoSource> _sources = const <VideoSource>[];
  String? _activeSourceId;
  String _activeSourceName = 'OPEN-SOURCE STREAM · MPV CORE';
  List<SourceEpisode> _episodes = const <SourceEpisode>[];
  int _episodeIndex = 0;

  bool _recBlinkOn = true;
  bool _shutterFlashVisible = false;
  bool _finishing = false;
  bool _sleepDialogOpen = false;
  bool _fullscreen = false;
  bool _fsControlsVisible = true;
  bool _viewportControlsVisible = true;
  Timer? _fsHideTimer;
  int _speedIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _reelSpinCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 7),
    )..repeat();

    _meta = MediaMeta.parse(widget.mediaItem.metaJson);
    _engine = ref.read(reelMediaEngineFactoryProvider)();

    final view = WidgetsBinding.instance.platformDispatcher.views.firstOrNull;
    final logicalWidth = view != null
        ? view.physicalSize.width / view.devicePixelRatio
        : 390.0;
    final deviceType = logicalWidth >= ReelShell.ipadBreakpoint
        ? ReelDeviceType.ipad
        : ReelDeviceType.androidPhone;

    _timerEngine = WatchTimerEngine(
      mediaId: widget.mediaItem.id,
      mediaTitle: widget.mediaItem.title,
      episodeNum: widget.mediaItem.currentEpisode,
      episodeLabel: _meta.resolveEpisodeBadge(widget.mediaItem.currentEpisode),
      episodeTitle: widget.mediaItem.currentEpTitle,
      rewatchCount: widget.takeCount < 1 ? 1 : widget.takeCount,
      deviceType: deviceType,
      sliceIdleThreshold: widget.sliceIdleThreshold,
      sleepDetectionThreshold: widget.sleepDetectionThreshold,
      clock: () => DateTime.now().toUtc(),
      onSliceSettled: _persistSettledSlice,
      onSleepSuspected: _handleSleepSuspected,
    );

    _engineSub = _engine.stream.listen(_onEngineSnapshot);
    _initPlaybackAndSources();

    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      _timerEngine.onTick();
      setState(() {
        _recBlinkOn = _timerEngine.state.isCounting ? !_recBlinkOn : false;
      });
    });
  }

  Future<void> _initPlaybackAndSources() async {
    final startPos = Duration(
      seconds: widget.mediaItem.lastPositionSec.clamp(0, 86400),
    );
    final defaultDuration = _resolveFallbackDuration();

    try {
      final enabledSources = await ref
          .read(sourceDaoProvider)
          .getEnabledSources();
      if (mounted && enabledSources.isNotEmpty) {
        setState(() {
          _sources = enabledSources;
          _activeSourceId = enabledSources.first.sourceId;
          _activeSourceName = enabledSources.first.name;
        });
      }
    } catch (_) {}

    var url = widget.initialStreamUrl?.trim() ?? '';
    if (widget.initialEpisodes.isNotEmpty) {
      _episodes = widget.initialEpisodes;
      final idx = widget.initialEpisodeIndex;
      _episodeIndex = (idx >= 0 && idx < _episodes.length) ? idx : 0;
    } else if (_meta.episodes.isNotEmpty) {
      _episodes = _meta.episodes
          .map((e) => SourceEpisode(label: e.label, streamUrl: e.url))
          .toList(growable: false);
    }

    // 继续观看没有带直链：优先用上次看过的源与分集直链，没有再按片名现找
    if (url.isEmpty) {
      if (_episodes.isNotEmpty) {
        var idx = widget.mediaItem.currentEpisode - 1;
        if (idx < 0 || idx >= _episodes.length) idx = 0;
        _episodeIndex = idx;
        url = _episodes[idx].streamUrl;
        final meta = _meta;
        _activeSourceId = meta.sourceId;
        if (meta.sourceName != null && meta.sourceName!.isNotEmpty) {
          _activeSourceName = meta.sourceName!;
        }
      }
    }
    if (url.isEmpty) {
      final hit = await _resolveAutoSource();
      if (hit != null && mounted) {
        if (hit.episodes.isNotEmpty) {
          _episodes = hit.episodes;
          var idx = widget.mediaItem.currentEpisode - 1;
          if (idx < 0 || idx >= _episodes.length) idx = 0;
          _episodeIndex = idx;
          url = _episodes[idx].streamUrl;
        } else {
          url = hit.streamUrl?.trim() ?? '';
        }
        setState(() {
          _activeSourceId = hit.sourceId;
          _activeSourceName = hit.sourceName;
        });
        // 记住这次找到的源，下次继续观看直接复用
        final savedMeta = _meta.copyWith(
          sourceId: hit.sourceId,
          sourceName: hit.sourceName,
          episodes: hit.episodes.isNotEmpty
              ? hit.episodes
                    .map((e) => MediaEpisode(label: e.label, url: e.streamUrl))
                    .toList(growable: false)
              : <MediaEpisode>[
                  MediaEpisode(
                    label: hit.episodeLabel,
                    url: hit.streamUrl?.trim() ?? '',
                  ),
                ],
        );
        unawaited(
          ref
              .read(mediaDaoProvider)
              .upsertMedia(
                widget.mediaItem
                    .toCompanion(false)
                    .copyWith(
                      metaJson: Value(savedMeta.toJsonString()),
                      currentEpisode: Value(
                        _episodes.isNotEmpty ? _episodeIndex + 1 : 1,
                      ),
                      currentEpTitle: Value(
                        hit.episodes.isNotEmpty
                            ? hit.episodes[_episodeIndex].label
                            : widget.mediaItem.currentEpTitle,
                      ),
                      updatedAt: Value(DateTime.now().toUtc()),
                    ),
              ),
        );
      }
    }

    if (url.isNotEmpty) {
      await _engine.openStream(url, startAt: startPos, autoPlay: true);
    } else {
      await _engine.startPreviewMode(
        startAt: startPos,
        defaultDuration: defaultDuration,
        autoPlay: true,
      );
    }
  }

  /// 按片名自动找一条能直接起播的源（优先标题完全一致的直链/多集源）
  Future<SourceSearchResult?> _resolveAutoSource() async {
    try {
      final hits = await ref
          .read(sourceAggregatorProvider)
          .searchAllEnabled(widget.mediaItem.title);
      final playable = hits
          .where((h) => h.isDirectPlayable || h.episodes.isNotEmpty)
          .toList(growable: false);
      if (playable.isEmpty) return null;
      final exact = playable.where(
        (h) => h.title.trim() == widget.mediaItem.title.trim(),
      );
      return exact.isNotEmpty ? exact.first : playable.first;
    } catch (_) {
      return null;
    }
  }

  Future<void> _openEpisodePicker() async {
    _onUserTouch();
    if (_episodes.isEmpty) {
      _showBanner('当前线路暂无多集列表，请先点「切源」选择剧集线路');
      await _openSourceSwitcher();
      return;
    }
    final picked = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: context.reelPalette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
        side: BorderSide(color: context.reelPalette.borderStrong, width: 1.5),
      ),
      builder: (ctx) {
        final p = ctx.reelPalette;
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.56,
            ),
            child: Column(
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
                        'EPISODES · 切换剧集 (${_episodes.length} 集)',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.1,
                          color: p.bronze,
                        ),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: _episodes.length,
                    itemBuilder: (ctx, i) {
                      final active = i == _episodeIndex;
                      final titleHint = _meta.episodeTitleAt(i);
                      final rawLabel = _episodes[i].label;
                      final displayLabel =
                          titleHint.isNotEmpty && !rawLabel.contains(titleHint)
                          ? '$rawLabel · $titleHint'
                          : rawLabel;
                      return ListTile(
                        key: Key('player-ep-option-$i'),
                        dense: true,
                        selected: active,
                        trailing: active
                            ? ReelStar(size: 10, color: p.accent)
                            : null,
                        title: Text(
                          displayLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'serif',
                            fontSize: 13.5,
                            color: active ? p.accent : p.text,
                            fontWeight: active
                                ? FontWeight.w700
                                : FontWeight.w400,
                          ),
                        ),
                        onTap: () => Navigator.of(ctx).pop(i),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (picked == null || picked == _episodeIndex || !mounted) return;
    final ep = _episodes[picked];
    setState(() => _episodeIndex = picked);
    await _engine.openStream(
      ep.streamUrl,
      startAt: Duration.zero,
      autoPlay: true,
    );
    final dao = ref.read(mediaDaoProvider);
    final item = await dao.getById(widget.mediaItem.id);
    if (item != null) {
      await dao.upsertMedia(
        item
            .toCompanion(false)
            .copyWith(
              currentEpisode: Value(picked + 1),
              currentEpTitle: Value(ep.label),
              status: Value(MediaStatus.watching.dbValue),
              updatedAt: Value(DateTime.now().toUtc()),
            ),
      );
    }
    if (mounted) _showBanner('已切到 ${ep.label}');
  }

  Future<void> _openNotesSheet(List<TimestampNote> notes) async {
    _onUserTouch();
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.reelPalette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
        side: BorderSide(color: context.reelPalette.borderStrong, width: 1.5),
      ),
      builder: (ctx) {
        final p = ctx.reelPalette;
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.5,
            ),
            child: Column(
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
                        'SHUTTER NOTES · 快门笔记 (${notes.length})',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: p.bronze,
                        ),
                      ),
                    ],
                  ),
                ),
                if (notes.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      '暂无快门笔记，点「✦ 快门」随时记录当前画面时间戳。',
                      style: TextStyle(fontSize: 12, color: p.textMuted),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: notes.length,
                      itemBuilder: (ctx, i) {
                        final note = notes[i];
                        final ts = DurationFormatter.formatHms(
                          note.mediaTimestampSec,
                        );
                        return ListTile(
                          dense: true,
                          leading: ReelIndexBox(text: ts, accent: true),
                          title: Text(
                            note.noteText,
                            style: TextStyle(fontSize: 12.5, color: p.text),
                          ),
                          onTap: () {
                            Navigator.of(ctx).pop();
                            _engine.seek(
                              Duration(seconds: note.mediaTimestampSec),
                            );
                            _showBanner('已定位至快门时间戳 $ts');
                          },
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Duration _resolveFallbackDuration() {
    if (widget.mediaItem.category == MediaCategories.movie) {
      return const Duration(minutes: 90);
    }
    if (widget.mediaItem.category == MediaCategories.dramaCn) {
      return const Duration(minutes: 45);
    }
    return const Duration(minutes: 24);
  }

  void _onEngineSnapshot(ReelPlaybackSnapshot snap) {
    _timerEngine.setPlaybackSpeed(snap.rate);
    _timerEngine.updatePlaybackState(
      playing: snap.isPlaying,
      buffering: snap.isBuffering,
    );
    if (snap.isPlaying && !snap.isBuffering) {
      if (!_reelSpinCtrl.isAnimating) _reelSpinCtrl.repeat();
    } else {
      if (_reelSpinCtrl.isAnimating) _reelSpinCtrl.stop();
    }
    if (!mounted) return;
    setState(() {
      _snapshot = snap;
      if (!_timerEngine.state.isCounting) {
        _recBlinkOn = false;
      }
    });
  }

  Future<void> _toggleFullscreen() async {
    _onUserTouch();
    final next = !_fullscreen;
    setState(() => _fullscreen = next);
    if (next) {
      _fsControlsVisible = true;
      _startFsHideTimer();
      await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      _fsHideTimer?.cancel();
      await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
        DeviceOrientation.portraitUp,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  void _startFsHideTimer() {
    _fsHideTimer?.cancel();
    _fsHideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _fullscreen) {
        setState(() => _fsControlsVisible = false);
      }
    });
  }

  /// 全屏下点一下：控件显示/隐藏切换
  void _onFsTap() {
    _onUserTouch();
    final nextVisible = !_fsControlsVisible;
    setState(() => _fsControlsVisible = nextVisible);
    if (nextVisible) _startFsHideTimer();
  }

  /// 竖屏点击银幕：呼出 / 隐藏进度条、倍速与选集浮层
  void _onViewportTap() {
    _onUserTouch();
    _viewportHudTimer?.cancel();
    final nextVisible = !_viewportControlsVisible;
    setState(() => _viewportControlsVisible = nextVisible);
    if (nextVisible && _snapshot.isPlaying) {
      _viewportHudTimer = Timer(const Duration(seconds: 4), () {
        if (mounted && _snapshot.isPlaying) {
          setState(() => _viewportControlsVisible = false);
        }
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _timerEngine.onAppLifecycleChanged(state);
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _persistSettledSlice(WatchSessionSlice slice) async {
    try {
      await ref.read(sessionDaoProvider).appendSession(slice.toCompanion());
      await _syncMediaProgress(positionSec: _snapshot.position.inSeconds);
    } catch (_) {}
  }

  Future<void> _handleSleepSuspected(PendingSleepGuard record) async {
    try {
      await ref.read(sleepGuardStorageProvider).savePending(record);
    } catch (_) {}
  }

  Future<void> _maybePromptSleepGuardOnWake() async {
    if (_sleepDialogOpen || !mounted) return;
    final storage = ref.read(sleepGuardStorageProvider);
    final pending = storage.readPending();
    if (pending == null || pending.mediaId != widget.mediaItem.id) return;

    // 仅在场次已落库或用户从疑似睡着状态唤醒触碰屏幕时核对
    final stored = await ref
        .read(sessionDaoProvider)
        .getById(pending.sessionId);
    if (stored == null || !mounted) return;

    _sleepDialogOpen = true;
    await SleepGuardDialog.show(
      context: context,
      record: pending,
      sessionDao: ref.read(sessionDaoProvider),
      storage: storage,
    );
    _sleepDialogOpen = false;
  }

  Future<void> _syncMediaProgress({required int positionSec}) async {
    final currentStatus = MediaStatus.fromDb(widget.mediaItem.status);
    final nextStatus =
        currentStatus == MediaStatus.wishlist ||
            currentStatus == MediaStatus.browsed
        ? MediaStatus.watching
        : null;
    await ref
        .read(mediaDaoProvider)
        .updatePlaybackProgress(
          mediaId: widget.mediaItem.id,
          currentEpisode: widget.mediaItem.currentEpisode,
          currentEpTitle: widget.mediaItem.currentEpTitle,
          lastPositionSec: positionSec < 0 ? 0 : positionSec,
          status: nextStatus,
        );
  }

  void _onUserTouch() {
    final wasSleepSuspected = _timerEngine.state.sleepSuspected;
    _timerEngine.recordUserInteraction();
    if (wasSleepSuspected) {
      _maybePromptSleepGuardOnWake();
    }
  }

  Future<void> _togglePlayPause() async {
    _onUserTouch();
    if (_snapshot.isPlaying) {
      await _engine.pause();
    } else {
      await _engine.play();
    }
  }

  Future<void> _cycleSpeed() async {
    _onUserTouch();
    _speedIndex = (_speedIndex + 1) % _speedOptions.length;
    final nextRate = _speedOptions[_speedIndex];
    await _engine.setRate(nextRate);
    _showBanner(
      '倍速 ${nextRate.toStringAsFixed(nextRate == 1.25 ? 2 : 1)}x · 物理耗时独立精确统计',
    );
  }

  Future<void> _openSourceSwitcher() async {
    _onUserTouch();
    final preservedPosition = _snapshot.position;
    final wasPlaying = _snapshot.isPlaying;

    final selection = await SourceSwitcherDialog.show(
      context: context,
      sources: _sources,
      activeSourceId: _activeSourceId,
      currentPositionSec: preservedPosition.inSeconds,
      currentStreamUrl: _snapshot.streamUrl,
      mediaTitle: widget.mediaItem.title,
      onSearchSources: () => ref
          .read(sourceAggregatorProvider)
          .searchAllEnabled(widget.mediaItem.title),
      onOpenSniffer: () => WebViewSnifferScreen.open(
        context: context,
        initialUrl:
            'https://www.google.com/search?q=${Uri.encodeQueryComponent(widget.mediaItem.title)}',
        title: widget.mediaItem.title,
      ),
      onSniffHit: (hit) async {
        final resolvedUrl = await ref
            .read(sourceAggregatorProvider)
            .resolvePlayPageForHit(hit);
        if (!mounted) return null;
        return WebViewSnifferScreen.open(
          context: context,
          initialUrl: resolvedUrl.isNotEmpty
              ? resolvedUrl
              : (hit.pageUrl ?? 'https://example.com'),
          title: hit.title,
          headers: hit.headers,
        );
      },
    );
    if (selection == null || !mounted) return;

    setState(() {
      _activeSourceId = selection.sourceId;
      _activeSourceName = selection.sourceName;
    });

    if (selection.streamUrl != null && selection.streamUrl!.trim().isNotEmpty) {
      await _engine.openStream(
        selection.streamUrl!,
        startAt: preservedPosition,
        autoPlay: wasPlaying,
      );
    } else {
      await _engine.startPreviewMode(
        startAt: preservedPosition,
        defaultDuration: _snapshot.duration > Duration.zero
            ? _snapshot.duration
            : _resolveFallbackDuration(),
        autoPlay: wasPlaying,
      );
    }
    _showBanner(
      '已切换至 ${selection.sourceName} · 保留进度 ${DurationFormatter.formatHms(preservedPosition.inSeconds)}',
    );
  }

  Future<void> _captureShutterNote() async {
    _onUserTouch();
    HapticFeedback.lightImpact();

    final frozenPositionSec = _snapshot.position.inSeconds;
    final episodeBadge = _meta.resolveEpisodeBadge(
      widget.mediaItem.currentEpisode,
    );

    // 触发剧场快门微闪反馈
    _shutterFlashTimer?.cancel();
    setState(() {
      _shutterFlashVisible = true;
    });
    _shutterFlashTimer = Timer(const Duration(milliseconds: 160), () {
      if (mounted) {
        setState(() {
          _shutterFlashVisible = false;
        });
      }
    });

    // 若已挂载真实视频流，截取画面并落盘，随后由独立异步队列压缩为 WebP (1080px/q75) 加密上传至 R2
    String? snapshotPath;
    final rawShot = await _engine.takeScreenshot();
    if (rawShot != null && rawShot.isNotEmpty) {
      snapshotPath = await _saveLocalSnapshot(rawShot);
    }

    if (!mounted) return;
    final noteText = await ShutterNoteDialog.show(
      context: context,
      mediaTitle: widget.mediaItem.title,
      episodeBadge: episodeBadge,
      mediaTimestampSec: frozenPositionSec,
      hasSnapshot: snapshotPath != null,
    );
    if (noteText == null || !mounted) return;

    final noteId = const Uuid().v4();
    await ref
        .read(noteDaoProvider)
        .addNote(
          TimestampNotesCompanion.insert(
            noteId: noteId,
            mediaId: widget.mediaItem.id,
            episodeNum: Value(widget.mediaItem.currentEpisode),
            mediaTimestampSec: frozenPositionSec,
            noteText: noteText,
            snapshotPath: Value(snapshotPath),
            createdAt: DateTime.now().toUtc(),
          ),
        );
    final syncController = ref.read(cloudSyncControllerProvider.notifier);
    unawaited(syncController.markDirtyAndSilentPush('note_$noteId'));
    if (snapshotPath != null) {
      unawaited(
        syncController.enqueueSnapshotUpload(
          noteId: noteId,
          localPath: snapshotPath,
        ),
      );
    }
    _showBanner(
      '已封存快门笔记 · 时间戳 ${DurationFormatter.formatHms(frozenPositionSec)}',
    );
  }

  Future<String?> _saveLocalSnapshot(Uint8List bytes) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final snapDir = Directory(p.join(dir.path, 'reellog_snapshots'));
      if (!await snapDir.exists()) {
        await snapDir.create(recursive: true);
      }
      final filePath = p.join(snapDir.path, 'shot_${const Uuid().v4()}.png');
      await File(filePath).writeAsBytes(bytes, flush: true);
      return filePath;
    } catch (_) {
      return null;
    }
  }

  Future<void> _finishAndArchive() async {
    if (_finishing) return;
    _finishing = true;
    _tickTimer?.cancel();

    try {
      await _engine.pause();
    } catch (_) {}

    final finalSlice = _timerEngine.finishAndSettle();
    if (finalSlice != null) {
      // onSliceSettled 已异步写入，此处等待一次显式幂等插入确保返回前落盘
      await ref
          .read(sessionDaoProvider)
          .appendSession(finalSlice.toCompanion());
    }
    final lastPosSec = _snapshot.position.inSeconds;
    await _syncMediaProgress(positionSec: lastPosSec);

    final timerState = _timerEngine.state;
    final result = PlayerArchiveResult(
      mediaTitle: widget.mediaItem.title,
      totalWallDurationSec: timerState.totalWallDurationSec,
      totalMediaDurationSec: timerState.totalMediaDurationSec,
      settledSlicesCount: timerState.settledSlicesCount,
      lastPositionSec: lastPosSec,
    );

    if (mounted) {
      Navigator.of(context).pop(result);
    }
  }

  void _showBanner(String message) {
    if (!mounted) return;
    final palette = context.reelPalette;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF0E1315),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.zero,
            side: BorderSide(color: palette.accent, width: 1.5),
          ),
          duration: const Duration(seconds: 2),
          content: Row(
            children: <Widget>[
              ReelStar(size: 11, color: palette.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    color: _paper,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
  }

  @override
  void dispose() {
    _fsHideTimer?.cancel();
    _viewportHudTimer?.cancel();
    _reelSpinCtrl.dispose();
    if (_fullscreen) {
      SystemChrome.setPreferredOrientations(<DeviceOrientation>[
        DeviceOrientation.portraitUp,
      ]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    WidgetsBinding.instance.removeObserver(this);
    _tickTimer?.cancel();
    _shutterFlashTimer?.cancel();
    _engineSub?.cancel();
    unawaited(_engine.dispose());
    super.dispose();
  }

  String _statusHeadline(WatchTimerState timerState) {
    if (timerState.isBuffering) return '缓冲中 · 计时暂停';
    if (!timerState.isPlaying) return '已暂停 · 计时挂起';
    return '放映中 · 精确计时运行';
  }

  String _formatRate(double rate) {
    if ((rate - 1.25).abs() < 0.01) return '1.25x';
    return '${rate.toStringAsFixed(1)}x';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    final appearance = ref.watch(appearanceControllerProvider);
    final notesAsync = ref.watch(_mediaNotesProvider(widget.mediaItem.id));
    final notes = notesAsync.value ?? const <TimestampNote>[];
    final timerState = _timerEngine.state;
    final epBadge = _episodes.isNotEmpty
        ? _episodes[_episodeIndex].label
        : _meta.resolveEpisodeBadge(widget.mediaItem.currentEpisode);
    final epTitleHint = _meta.episodeTitleAt(
      _episodes.isNotEmpty
          ? _episodeIndex
          : (widget.mediaItem.currentEpisode > 0
                ? widget.mediaItem.currentEpisode - 1
                : 0),
    );
    final epLine = epTitleHint.isNotEmpty && !epBadge.contains(epTitleHint)
        ? '$epBadge · $epTitleHint'
        : (widget.mediaItem.currentEpTitle != null &&
                  widget.mediaItem.currentEpTitle!.trim().isNotEmpty &&
                  !epBadge.contains(widget.mediaItem.currentEpTitle!.trim())
              ? '$epBadge · ${widget.mediaItem.currentEpTitle!.trim()}'
              : epBadge);
    final videoWidget = _engine.buildVideoWidget();
    final isWide = MediaQuery.sizeOf(context).width >= ReelShell.ipadBreakpoint;
    final isLit = _snapshot.isPlaying && !_snapshot.isBuffering;

    if (_fullscreen) {
      final fullVideo = _engine.buildVideoWidget();
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _toggleFullscreen();
        },
        child: Scaffold(
          key: const Key('reel-player-fullscreen'),
          backgroundColor: const Color(0xFF000000),
          body: GestureDetector(
            key: const Key('player-fullscreen-surface'),
            behavior: HitTestBehavior.opaque,
            onTap: _onFsTap,
            child: Stack(
              children: <Widget>[
                Positioned.fill(
                  child:
                      fullVideo ??
                      Center(
                        child: Text(
                          '当前为预览幕 · 请从切源选择可播放线路',
                          style: TextStyle(color: palette.bronze, fontSize: 12),
                        ),
                      ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    ignoring: !_fsControlsVisible,
                    child: AnimatedOpacity(
                      opacity: _fsControlsVisible ? 1 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: Stack(
                        children: <Widget>[
                          Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            child: Container(
                              padding: const EdgeInsets.only(
                                top: 10,
                                bottom: 10,
                                left: 14,
                                right: 12,
                              ),
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: <Color>[
                                    Color(0x99000000),
                                    Color(0x00000000),
                                  ],
                                ),
                              ),
                              child: SafeArea(
                                bottom: false,
                                child: Row(
                                  children: <Widget>[
                                    Expanded(
                                      child: Text(
                                        '${widget.mediaItem.title} · $epLine',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontFamily: 'serif',
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: _paper,
                                        ),
                                      ),
                                    ),
                                    GestureDetector(
                                      onTap: _openEpisodePicker,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 9,
                                          vertical: 5,
                                        ),
                                        margin: const EdgeInsets.only(right: 8),
                                        decoration: BoxDecoration(
                                          color: const Color(0x800C1012),
                                          border: Border.all(
                                            color: _paper.withValues(alpha: 0.5),
                                          ),
                                        ),
                                        child: const Text(
                                          '选集',
                                          style: TextStyle(
                                            fontFamily: 'monospace',
                                            fontSize: 10.5,
                                            color: _paper,
                                          ),
                                        ),
                                      ),
                                    ),
                                    GestureDetector(
                                      onTap: _cycleSpeed,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 9,
                                          vertical: 5,
                                        ),
                                        margin: const EdgeInsets.only(right: 8),
                                        decoration: BoxDecoration(
                                          color: const Color(0x800C1012),
                                          border: Border.all(
                                            color: palette.bronze,
                                          ),
                                        ),
                                        child: Text(
                                          _formatRate(_snapshot.rate),
                                          style: TextStyle(
                                            fontFamily: 'monospace',
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                            color: palette.bronze,
                                          ),
                                        ),
                                      ),
                                    ),
                                    GestureDetector(
                                      key: const Key('player-fullscreen-exit'),
                                      onTap: _toggleFullscreen,
                                      child: Container(
                                        padding: const EdgeInsets.all(6),
                                        color: const Color(0x660C1012),
                                        child: const Icon(
                                          Icons.fullscreen_exit,
                                          size: 22,
                                          color: _paper,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: Container(
                              padding: const EdgeInsets.only(
                                left: 14,
                                right: 14,
                                bottom: 8,
                                top: 8,
                              ),
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.bottomCenter,
                                  end: Alignment.topCenter,
                                  colors: <Color>[
                                    Color(0xB3000000),
                                    Color(0x00000000),
                                  ],
                                ),
                              ),
                              child: SafeArea(
                                top: false,
                                child: Row(
                                  children: <Widget>[
                                    GestureDetector(
                                      onTap: _togglePlayPause,
                                      child: Padding(
                                        padding: const EdgeInsets.only(
                                          right: 10,
                                        ),
                                        child: Icon(
                                          _snapshot.isPlaying
                                              ? Icons.pause
                                              : Icons.play_arrow,
                                          color: _paper,
                                          size: 22,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      DurationFormatter.formatHms(
                                        _snapshot.position.inSeconds,
                                      ),
                                      key: const Key(
                                        'player-fullscreen-position',
                                      ),
                                      style: const TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 11,
                                        color: _paper,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: _PlaybackProgressBar(
                                        position: _snapshot.position,
                                        duration: _snapshot.duration,
                                        notes: notes,
                                        accent: palette.accent,
                                        bronze: palette.bronze,
                                        compact: true,
                                        onSeek: (target) {
                                          _onUserTouch();
                                          _engine.seek(target);
                                          _startFsHideTimer();
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      DurationFormatter.formatHms(
                                        _snapshot.duration.inSeconds,
                                      ),
                                      style: const TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 11,
                                        color: _paper,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _finishAndArchive();
        }
      },
      child: Listener(
        onPointerDown: (_) => _onUserTouch(),
        child: Scaffold(
          key: const Key('reel-player-screen'),
          backgroundColor: _screenBg,
          body: SafeArea(
            child: Column(
              children: <Widget>[
                // 1. 极简顶栏：REC 呼吸灯 + 实时统计时长 + 片名集数 + 结束放映
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: _paper.withValues(alpha: 0.14),
                        width: 1,
                      ),
                    ),
                  ),
                  child: Row(
                    children: <Widget>[
                      // REC + 统计耗时整合小牌（干净不占地）
                      Container(
                        key: const Key('player-rec-badge'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: timerState.isCounting
                                ? palette.accent
                                : palette.bronze.withValues(alpha: 0.6),
                            width: 1,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            AnimatedOpacity(
                              duration: const Duration(milliseconds: 120),
                              opacity: timerState.isCounting
                                  ? (_recBlinkOn ? 1.0 : 0.2)
                                  : 0.25,
                              child: Container(
                                key: const Key('player-rec-lamp'),
                                width: 7,
                                height: 7,
                                color: palette.accent,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              DurationFormatter.formatHms(
                                timerState.totalWallDurationSec,
                              ),
                              key: const Key('player-elapsed-val'),
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: timerState.isCounting
                                    ? _paper
                                    : palette.bronze,
                                fontFeatures: const <FontFeature>[
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              widget.mediaItem.title,
                              key: const Key('player-title'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: 'serif',
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: _paper,
                              ),
                            ),
                            Text(
                              epLine,
                              key: const Key('player-episode'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 9.5,
                                color: palette.bronze,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      GestureDetector(
                        key: const Key('player-finish-button'),
                        onTap: _finishAndArchive,
                        child: Container(
                          height: 30,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          alignment: Alignment.center,
                          color: palette.accent,
                          child: const Text(
                            '结束放映',
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.5,
                              color: _paper,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // 2. 影院沉浸主舞台：居中 16:9 银幕 + 底部放映机向上投射体积光束
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final stageW = constraints.maxWidth;
                      final stageH = constraints.maxHeight;
                      final horizPad = isWide ? 42.0 : 14.0;
                      final screenW = math.min(
                        isWide ? 680.0 : 520.0,
                        stageW - horizPad * 2,
                      );
                      final screenH = screenW * 9 / 16;
                      // 银幕严格居中，偏上微调给底部放映机与光束留出剧场纵深
                      final screenTop = math.max(
                        12.0,
                        (stageH - screenH) * 0.44,
                      );
                      final screenBottom = screenTop + screenH;

                      return Stack(
                        clipBehavior: Clip.none,
                        children: <Widget>[
                          // 2A. 向上投射的影院放映光束（放映明亮 / 暂停暗淡）
                          Positioned.fill(
                            child: IgnorePointer(
                              child: TweenAnimationBuilder<double>(
                                tween: Tween<double>(
                                  end: isLit ? 1.0 : 0.08,
                                ),
                                duration: const Duration(milliseconds: 420),
                                curve: Curves.easeOutCubic,
                                builder: (context, lightPower, _) {
                                  return CustomPaint(
                                    painter: _ProjectorLightBeamPainter(
                                      screenWidth: screenW,
                                      screenBottomY: screenBottom,
                                      projectorTopY: stageH - 76,
                                      power: lightPower,
                                      beamWarmColor: palette.bronze,
                                      accentColor: palette.accent,
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),

                          // 2B. 画面正中央的 16:9 电影银幕（点击画面切换进度条与倍速/选集浮层）
                          Positioned(
                            top: screenTop,
                            left: (stageW - screenW) / 2,
                            width: screenW,
                            height: screenH,
                            child: GestureDetector(
                              onTap: _onViewportTap,
                              child: AnimatedContainer(
                                key: const Key('player-viewport'),
                                duration: const Duration(milliseconds: 350),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF060809),
                                  border: Border.all(
                                    color: _shutterFlashVisible
                                        ? palette.accent
                                        : (isLit
                                              ? _paper.withValues(alpha: 0.85)
                                              : _paper.withValues(alpha: 0.3)),
                                    width: 1.5,
                                  ),
                                  boxShadow: isLit
                                      ? <BoxShadow>[
                                          BoxShadow(
                                            color: palette.bronze.withValues(
                                              alpha: 0.18,
                                            ),
                                            blurRadius: 34,
                                            spreadRadius: 2,
                                          ),
                                        ]
                                      : const <BoxShadow>[],
                                ),
                                clipBehavior: Clip.hardEdge,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: <Widget>[
                                    if (videoWidget != null)
                                      videoWidget
                                    else ...<Widget>[
                                      Opacity(
                                        opacity: isLit ? 0.44 : 0.20,
                                        child: PrintPosterArt(
                                          title: widget.mediaItem.title,
                                          subtitle: epBadge,
                                          posterUrl: widget.mediaItem.posterUrl,
                                          posterKey: _meta.posterKey,
                                          applyPrintFilter:
                                              appearance.posterPrintFilter,
                                        ),
                                      ),
                                      Center(
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 14,
                                            vertical: 10,
                                          ),
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: <Widget>[
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 3,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: const Color(
                                                    0xB30C1012,
                                                  ),
                                                  border: Border.all(
                                                    color: palette.bronze,
                                                    width: 1,
                                                  ),
                                                ),
                                                child: Text(
                                                  _activeSourceName,
                                                  key: const Key(
                                                    'player-source-badge',
                                                  ),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontFamily: 'monospace',
                                                    fontSize: 9,
                                                    letterSpacing: 1.1,
                                                    color: palette.bronze,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(height: 8),
                                              Text(
                                                _statusHeadline(timerState),
                                                key: const Key(
                                                  'player-status-text',
                                                ),
                                                textAlign: TextAlign.center,
                                                style: const TextStyle(
                                                  fontFamily: 'serif',
                                                  fontSize: 17,
                                                  fontWeight: FontWeight.w700,
                                                  color: _paper,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],

                                    if (_shutterFlashVisible)
                                      IgnorePointer(
                                        child: ColoredBox(
                                          color: _paper.withValues(alpha: 0.18),
                                        ),
                                      ),

                                    // 画面点击呼出的悬浮控制层（进度条 + 倍速 + 选集 + 全屏）
                                    Positioned.fill(
                                      child: IgnorePointer(
                                        ignoring: !_viewportControlsVisible,
                                        child: AnimatedOpacity(
                                          opacity: _viewportControlsVisible
                                              ? 1.0
                                              : 0.0,
                                          duration: const Duration(
                                            milliseconds: 180,
                                          ),
                                          child: Stack(
                                            children: <Widget>[
                                              // 右上角全屏键
                                              Positioned(
                                                top: 8,
                                                right: 8,
                                                child: GestureDetector(
                                                  key: const Key(
                                                    'player-fullscreen-btn',
                                                  ),
                                                  onTap: _toggleFullscreen,
                                                  child: Container(
                                                    padding:
                                                        const EdgeInsets.all(5),
                                                    color: const Color(
                                                      0xA60C1012,
                                                    ),
                                                    child: const Icon(
                                                      Icons.fullscreen,
                                                      size: 19,
                                                      color: _paper,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              // 底部进度条 + 倍速 + 选集
                                              Positioned(
                                                left: 0,
                                                right: 0,
                                                bottom: 0,
                                                child: _PlaybackProgressBar(
                                                  position: _snapshot.position,
                                                  duration: _snapshot.duration,
                                                  notes: notes,
                                                  accent: palette.accent,
                                                  bronze: palette.bronze,
                                                  rateLabel: _formatRate(
                                                    _snapshot.rate,
                                                  ),
                                                  onCycleSpeed: _cycleSpeed,
                                                  onOpenEpisodes:
                                                      _openEpisodePicker,
                                                  onSeek: (target) {
                                                    _onUserTouch();
                                                    _engine.seek(target);
                                                  },
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),

                          if (_snapshot.errorMessage != null)
                            Positioned(
                              top: screenBottom + 8,
                              left: 16,
                              right: 16,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.accent.withValues(alpha: 0.16),
                                  border: Border.all(color: palette.accent),
                                ),
                                child: Text(
                                  _snapshot.errorMessage!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 10,
                                    color: _paper,
                                  ),
                                ),
                              ),
                            ),

                          // 2C. 底部放映机控制台：左侧(选集/切源) · 中央(点击放映机暂停/播放) · 右侧(快门/笔记)
                          Positioned(
                            left: 12,
                            right: 12,
                            bottom: 10,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: <Widget>[
                                Expanded(
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.start,
                                    children: <Widget>[
                                      Flexible(
                                        child: _CinemaSideBtn(
                                          key: const Key('player-episode-button'),
                                          label: '选集',
                                          onTap: _openEpisodePicker,
                                        ),
                                      ),
                                      const SizedBox(width: 5),
                                      Flexible(
                                        child: _CinemaSideBtn(
                                          key: const Key('player-source-button'),
                                          label: '切源',
                                          accentText: palette.bronze,
                                          onTap: _openSourceSwitcher,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                // 中央复古 35mm 电影院放映机（点击暂停/继续放映，光束随之熄灭/亮起）
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                  child: _CinemaProjectorButton(
                                    key: const Key('player-pause-button'),
                                    isPlaying: isLit,
                                    spinAnimation: _reelSpinCtrl,
                                    accent: palette.accent,
                                    bronze: palette.bronze,
                                    onTap: () {
                                      HapticFeedback.lightImpact();
                                      _togglePlayPause();
                                    },
                                  ),
                                ),
                                Expanded(
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: <Widget>[
                                      Flexible(
                                        child: _CinemaSideBtn(
                                          key: const Key('player-shutter-button'),
                                          label: '✦ 快门',
                                          highlighted: true,
                                          onTap: _captureShutterNote,
                                        ),
                                      ),
                                      const SizedBox(width: 5),
                                      Flexible(
                                        child: _CinemaSideBtn(
                                          key: const Key('player-notes-toggle'),
                                          label: notes.isEmpty
                                              ? '笔记'
                                              : '笔记(${notes.length})',
                                          onTap: () => _openNotesSheet(notes),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

final _mediaNotesProvider = StreamProvider.autoDispose
    .family<List<TimestampNote>, String>(
      (ref, mediaId) => ref.watch(noteDaoProvider).watchByMediaId(mediaId),
    );

class _CinemaSideBtn extends StatelessWidget {
  const _CinemaSideBtn({
    super.key,
    required this.label,
    required this.onTap,
    this.highlighted = false,
    this.accentText,
  });

  final String label;
  final VoidCallback onTap;
  final bool highlighted;
  final Color? accentText;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 7),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: highlighted
              ? palette.accent.withValues(alpha: 0.2)
              : const Color(0xB312171B),
          border: Border.all(
            color: highlighted
                ? palette.accent
                : const Color(0xFFEAE5DA).withValues(alpha: 0.35),
            width: 1.1,
          ),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            maxLines: 1,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: accentText ?? const Color(0xFFEAE5DA),
            ),
          ),
        ),
      ),
    );
  }
}

/// 底部向上投射至电影银幕的体积光束绘制器
class _ProjectorLightBeamPainter extends CustomPainter {
  const _ProjectorLightBeamPainter({
    required this.screenWidth,
    required this.screenBottomY,
    required this.projectorTopY,
    required this.power,
    required this.beamWarmColor,
    required this.accentColor,
  });

  final double screenWidth;
  final double screenBottomY;
  final double projectorTopY;
  final double power;
  final Color beamWarmColor;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final topY = screenBottomY - 4;
    final bottomY = math.max(topY + 24, projectorTopY);
    final leftTop = cx - screenWidth / 2;
    final rightTop = cx + screenWidth / 2;
    const lensHalfW = 10.0;

    final conePath = Path()
      ..moveTo(cx - lensHalfW, bottomY)
      ..lineTo(leftTop, topY)
      ..lineTo(rightTop, topY)
      ..lineTo(cx + lensHalfW, bottomY)
      ..close();

    final rect = Rect.fromLTRB(leftTop, topY, rightTop, bottomY);
    final beamGradient = LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      stops: const <double>[0.0, 0.35, 0.78, 1.0],
      colors: <Color>[
        const Color(0xFFFFF4D6).withValues(alpha: 0.42 * power),
        beamWarmColor.withValues(alpha: 0.22 * power),
        const Color(0xFFEAE5DA).withValues(alpha: 0.10 * power),
        const Color(0xFFEAE5DA).withValues(alpha: 0.02 * power),
      ],
    );
    canvas.drawPath(conePath, Paint()..shader = beamGradient.createShader(rect));

    // 光束核心细芒
    final innerPath = Path()
      ..moveTo(cx - 5, bottomY)
      ..lineTo(cx - screenWidth * 0.28, topY)
      ..lineTo(cx + screenWidth * 0.28, topY)
      ..lineTo(cx + 5, bottomY)
      ..close();
    final innerGrad = LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      colors: <Color>[
        const Color(0xFFFFFFFF).withValues(alpha: 0.34 * power),
        Colors.transparent,
      ],
    );
    canvas.drawPath(innerPath, Paint()..shader = innerGrad.createShader(rect));

    // 光束两侧细微边界线，增强版画剧场氛围
    final edgePaint = Paint()
      ..color = beamWarmColor.withValues(alpha: 0.28 * power)
      ..strokeWidth = 0.8;
    canvas.drawLine(Offset(cx - lensHalfW, bottomY), Offset(leftTop, topY), edgePaint);
    canvas.drawLine(Offset(cx + lensHalfW, bottomY), Offset(rightTop, topY), edgePaint);

    // 放映时的微光尘埃粒子
    if (power > 0.2) {
      final dustPaint = Paint()
        ..color = const Color(0xFFFFF3D4).withValues(alpha: 0.35 * power);
      const specks = <(double, double, double)>[
        (-0.18, 0.28, 1.2),
        (0.12, 0.38, 1.5),
        (-0.08, 0.55, 1.0),
        (0.22, 0.62, 1.1),
        (-0.24, 0.74, 1.3),
        (0.05, 0.20, 1.1),
      ];
      for (final (xf, yf, r) in specks) {
        final y = bottomY - (bottomY - topY) * yf;
        final spread = lensHalfW + (screenWidth / 2 - lensHalfW) * yf;
        canvas.drawCircle(Offset(cx + spread * xf * 1.4, y), r, dustPaint);
      }
    }
  }

  @override
  bool shouldRepaint(_ProjectorLightBeamPainter oldDelegate) =>
      oldDelegate.power != power ||
      oldDelegate.screenWidth != screenWidth ||
      oldDelegate.screenBottomY != screenBottomY ||
      oldDelegate.projectorTopY != projectorTopY;
}

/// 底部交互式 35mm 电影院放映机（点击暂停 / 继续放映）
class _CinemaProjectorButton extends StatelessWidget {
  const _CinemaProjectorButton({
    super.key,
    required this.isPlaying,
    required this.spinAnimation,
    required this.accent,
    required this.bronze,
    required this.onTap,
  });

  final bool isPlaying;
  final Animation<double> spinAnimation;
  final Color accent;
  final Color bronze;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            width: 82,
            height: 62,
            child: AnimatedBuilder(
              animation: spinAnimation,
              builder: (context, _) {
                return CustomPaint(
                  painter: _CinemaProjectorPainter(
                    angle: spinAnimation.value * 2 * math.pi,
                    isLit: isPlaying,
                    accent: accent,
                    bronze: bronze,
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 2),
          Text(
            isPlaying ? 'PROJECTING · 点机暂停' : 'PAUSED · 点机续映',
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 8,
              letterSpacing: 0.9,
              color: isPlaying ? bronze : const Color(0x88EAE5DA),
            ),
          ),
        ],
      ),
    );
  }
}

class _CinemaProjectorPainter extends CustomPainter {
  const _CinemaProjectorPainter({
    required this.angle,
    required this.isLit,
    required this.accent,
    required this.bronze,
  });

  final double angle;
  final bool isLit;
  final Color accent;
  final Color bronze;

  void _drawReel(Canvas canvas, Offset center, double radius) {
    final rimPaint = Paint()
      ..color = isLit ? const Color(0xFFEAE5DA) : const Color(0x77EAE5DA)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    final fillPaint = Paint()..color = const Color(0xFF151B1F);
    canvas.drawCircle(center, radius, fillPaint);
    canvas.drawCircle(center, radius, rimPaint);

    // 胶片卷辐条
    final spokePaint = Paint()
      ..color = bronze.withValues(alpha: isLit ? 0.9 : 0.45)
      ..strokeWidth = 1.2;
    for (var i = 0; i < 3; i++) {
      final a = angle + i * (2 * math.pi / 3);
      canvas.drawLine(
        center,
        Offset(
          center.dx + math.cos(a) * (radius - 2),
          center.dy + math.sin(a) * (radius - 2),
        ),
        spokePaint,
      );
    }
    canvas.drawCircle(center, 2.6, Paint()..color = isLit ? accent : bronze);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;

    // 1. 向上投影的镜头筒 + 发光镜片
    final lensRect = Rect.fromCenter(
      center: Offset(cx, 12),
      width: 18,
      height: 14,
    );
    canvas.drawRect(lensRect, Paint()..color = const Color(0xFF1D2429));
    canvas.drawRect(
      lensRect,
      Paint()
        ..color = isLit ? bronze : const Color(0x66EAE5DA)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3,
    );

    // 镜头光晕
    if (isLit) {
      canvas.drawCircle(
        Offset(cx, 6),
        11,
        Paint()
          ..color = const Color(0xFFFFF2CF).withValues(alpha: 0.45)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
      );
    }
    canvas.drawLine(
      Offset(cx - 7, 5),
      Offset(cx + 7, 5),
      Paint()
        ..color = isLit ? const Color(0xFFFFF6DC) : const Color(0x4450585C)
        ..strokeWidth = 3.0,
    );

    // 2. 放映机主机身
    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(cx - 24, 18, 48, 30),
      const Radius.circular(2),
    );
    canvas.drawRRect(bodyRect, Paint()..color = const Color(0xFF161C20));
    canvas.drawRRect(
      bodyRect,
      Paint()
        ..color = isLit ? const Color(0xFFEAE5DA) : const Color(0x77EAE5DA)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );

    // 机身状态指示窗（放映亮灯 / 暂停暗灯）
    canvas.drawRect(
      Rect.fromCenter(center: Offset(cx, 33), width: 14, height: 8),
      Paint()
        ..color = isLit
            ? accent.withValues(alpha: 0.9)
            : const Color(0xFF282F33),
    );

    // 3. 两侧双胶片大轮盘
    _drawReel(canvas, Offset(cx - 24, 24), 12);
    _drawReel(canvas, Offset(cx + 24, 24), 12);

    // 4. 机座支架
    final standPaint = Paint()
      ..color = bronze.withValues(alpha: isLit ? 0.85 : 0.4)
      ..strokeWidth = 1.6;
    canvas.drawLine(Offset(cx - 14, 48), Offset(cx - 22, 58), standPaint);
    canvas.drawLine(Offset(cx + 14, 48), Offset(cx + 22, 58), standPaint);
    canvas.drawLine(Offset(cx - 26, 58), Offset(cx + 26, 58), standPaint);
  }

  @override
  bool shouldRepaint(_CinemaProjectorPainter oldDelegate) =>
      oldDelegate.angle != angle || oldDelegate.isLit != isLit;
}

class _PlaybackProgressBar extends StatelessWidget {
  const _PlaybackProgressBar({
    required this.position,
    required this.duration,
    required this.notes,
    required this.accent,
    required this.bronze,
    required this.onSeek,
    this.rateLabel,
    this.onCycleSpeed,
    this.onOpenEpisodes,
    this.compact = false,
  });

  final Duration position;
  final Duration duration;
  final List<TimestampNote> notes;
  final Color accent;
  final Color bronze;
  final ValueChanged<Duration> onSeek;
  final String? rateLabel;
  final VoidCallback? onCycleSpeed;
  final VoidCallback? onOpenEpisodes;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final totalSec = duration.inSeconds;
    final ratio = totalSec > 0
        ? (position.inSeconds / totalSec).clamp(0.0, 1.0)
        : 0.0;

    return Container(
      padding: EdgeInsets.fromLTRB(
        compact ? 4 : 10,
        compact ? 4 : 6,
        compact ? 4 : 10,
        compact ? 4 : 7,
      ),
      decoration: compact
          ? null
          : BoxDecoration(
              color: const Color(0xE00C1012),
              border: Border(
                top: BorderSide(
                  color: const Color(0xFFEAE5DA).withValues(alpha: 0.2),
                  width: 1,
                ),
              ),
            ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          LayoutBuilder(
            builder: (context, constraints) {
              final trackWidth = constraints.maxWidth;
              void handleTapAt(double dx) {
                if (totalSec <= 0 || trackWidth <= 0) return;
                final p = (dx / trackWidth).clamp(0.0, 1.0);
                onSeek(Duration(seconds: (p * totalSec).round()));
              }

              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => handleTapAt(d.localPosition.dx),
                onHorizontalDragUpdate: (d) => handleTapAt(d.localPosition.dx),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: SizedBox(
                    height: 6,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: <Widget>[
                        Positioned.fill(
                          child: ColoredBox(
                            color: const Color(0xFFEAE5DA)
                                .withValues(alpha: 0.2),
                          ),
                        ),
                        FractionallySizedBox(
                          widthFactor: ratio,
                          child: ColoredBox(color: accent),
                        ),
                        if (totalSec > 0)
                          ...notes.map((n) {
                            final left =
                                ((n.mediaTimestampSec / totalSec).clamp(
                                          0.0,
                                          1.0,
                                        ) *
                                        trackWidth)
                                    .clamp(0.0, trackWidth - 3);
                            return Positioned(
                              left: left,
                              top: -2,
                              bottom: -2,
                              width: 3,
                              child: const ColoredBox(color: Color(0xFFEAE5DA)),
                            );
                          }),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
          if (!compact) ...<Widget>[
            const SizedBox(height: 3),
            Row(
              children: <Widget>[
                Text(
                  '${DurationFormatter.formatHms(position.inSeconds)} / ${DurationFormatter.formatHms(totalSec)}',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 9.5,
                    color: bronze,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
                const Spacer(),
                if (onOpenEpisodes != null)
                  GestureDetector(
                    onTap: onOpenEpisodes,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      margin: const EdgeInsets.only(right: 6),
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: const Color(0xFFEAE5DA).withValues(alpha: 0.4),
                        ),
                      ),
                      child: const Text(
                        '选集',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 9.5,
                          color: Color(0xFFEAE5DA),
                        ),
                      ),
                    ),
                  ),
                if (rateLabel != null && onCycleSpeed != null)
                  GestureDetector(
                    key: const Key('player-speed-button'),
                    onTap: onCycleSpeed,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        border: Border.all(color: bronze),
                      ),
                      child: Text(
                        rateLabel!,
                        key: const Key('player-speed-val'),
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          color: bronze,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
