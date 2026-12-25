import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../../app/reel_shell.dart';
import '../../../../core/constants/reel_emblems.dart';
import '../../../../core/theme/reel_palette.dart';
import '../../../../core/widgets/reel_star.dart';
import '../../../../data/db/app_database.dart';
import '../../../../data/db/db_provider.dart';
import '../../../../data/db/models/db_enums.dart';
import '../../../../data/db/models/media_meta.dart';
import '../../../sync/providers/sync_providers.dart';

/// 场记板 · 手动补录观影结果
@immutable
class ManualLogResult {
  const ManualLogResult({
    required this.mediaTitle,
    required this.episodeLabel,
    required this.minutes,
  });

  final String mediaTitle;
  final String episodeLabel;
  final int minutes;
}

/// 场记板 · 手动补录观影弹窗（对齐 docs/prototype.html 2914-2943）
///
/// 支持两种模式：
/// 1. 从现有馆藏剧目中选择一部，填入集数与耗时（分钟）写入 `watch_sessions` (`isManual: true`)；
/// 2. 快速新建自定义剧目入库并同时记录一条手动补录场次；
/// 保存后自动触发静默 VPS 增量同步。
class ManualLogDialog extends ConsumerStatefulWidget {
  const ManualLogDialog({
    super.key,
    required this.mediaItems,
    this.initialMediaId,
  });

  final List<MediaItem> mediaItems;
  final String? initialMediaId;

  static Future<ManualLogResult?> show({
    required BuildContext context,
    required List<MediaItem> mediaItems,
    String? initialMediaId,
  }) {
    return showDialog<ManualLogResult>(
      context: context,
      barrierColor: const Color(0xD607090A),
      builder: (_) => ManualLogDialog(
        mediaItems: mediaItems,
        initialMediaId: initialMediaId,
      ),
    );
  }

  @override
  ConsumerState<ManualLogDialog> createState() => _ManualLogDialogState();
}

class _ManualLogDialogState extends ConsumerState<ManualLogDialog> {
  late bool _createNewMode;
  late String _selectedMediaId;
  late String _newCategory;
  bool _markCompleted = false;
  late final TextEditingController _newTitleController;
  late final TextEditingController _episodeController;
  late final TextEditingController _minutesController;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _createNewMode = widget.mediaItems.isEmpty;
    _selectedMediaId =
        widget.initialMediaId ??
        (widget.mediaItems.isNotEmpty ? widget.mediaItems.first.id : '');
    _newCategory = MediaCategories.animeJp;
    _newTitleController = TextEditingController();

    final initialItem = _findSelectedMedia();
    final nextEp = (initialItem?.currentEpisode ?? 0) + 1;
    _episodeController = TextEditingController(
      text: initialItem?.category == MediaCategories.movie
          ? '正片'
          : 'EP.${nextEp.toString().padLeft(2, '0')}',
    );
    _minutesController = TextEditingController(text: '45');
  }

  @override
  void dispose() {
    _newTitleController.dispose();
    _episodeController.dispose();
    _minutesController.dispose();
    super.dispose();
  }

  MediaItem? _findSelectedMedia() {
    for (final m in widget.mediaItems) {
      if (m.id == _selectedMediaId) return m;
    }
    return widget.mediaItems.isNotEmpty ? widget.mediaItems.first : null;
  }

  int _estimatedFullMinutes() {
    if (_createNewMode) {
      final totalEps = _newCategory == MediaCategories.movie
          ? 1
          : _parseEpisodeNumber(_episodeController.text.trim(), 12);
      return (const MediaMeta().resolveFullRuntimeSec(
                category: _newCategory,
                totalEpisodes: totalEps,
              ) /
              60)
          .round();
    }
    final selected = _findSelectedMedia();
    if (selected == null) return 90;
    final meta = MediaMeta.parse(selected.metaJson);
    return (meta.resolveFullRuntimeSec(
              category: selected.category,
              totalEpisodes: selected.totalEpisodes,
            ) /
            60)
        .round();
  }

  void _toggleMarkCompleted(bool value) {
    setState(() {
      _markCompleted = value;
      if (value) {
        final fullMin = _estimatedFullMinutes();
        final currentMin = int.tryParse(_minutesController.text.trim()) ?? 0;
        if (currentMin < fullMin) {
          _minutesController.text = '$fullMin';
        }
        final selected = _findSelectedMedia();
        if (!_createNewMode && selected != null) {
          if (selected.category == MediaCategories.movie) {
            _episodeController.text = '正片';
          } else if (selected.totalEpisodes > 0) {
            _episodeController.text = '全${selected.totalEpisodes}集';
          }
        }
      }
    });
  }

  int _parseEpisodeNumber(String raw, int fallback) {
    final match = RegExp(r'\d+').firstMatch(raw);
    if (match != null) {
      final parsed = int.tryParse(match.group(0)!);
      if (parsed != null && parsed > 0) return parsed;
    }
    return fallback > 0 ? fallback : 1;
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final rawMinutes = int.tryParse(_minutesController.text.trim()) ?? 0;
    final epRaw = _episodeController.text.trim();
    final epLabel = epRaw.isEmpty ? '正片' : epRaw;

    final now = DateTime.now().toUtc();
    final isWide = MediaQuery.sizeOf(context).width >= ReelShell.ipadBreakpoint;
    final deviceType = isWide
        ? ReelDeviceType.ipad.dbValue
        : ReelDeviceType.androidPhone.dbValue;

    setState(() => _submitting = true);

    String targetMediaId;
    String targetTitle;
    String targetCategory;
    int targetTotalEps;
    MediaMeta targetMeta;
    int epNum;

    if (_createNewMode) {
      final newTitle = _newTitleController.text.trim();
      if (newTitle.isEmpty) {
        setState(() => _submitting = false);
        return;
      }
      targetMediaId = 'manual_${const Uuid().v4().substring(0, 8)}';
      targetTitle = newTitle;
      targetCategory = _newCategory;
      epNum = _parseEpisodeNumber(epLabel, 1);
      targetTotalEps = _newCategory == MediaCategories.movie
          ? 1
          : (_markCompleted ? (epNum > 1 ? epNum : 12) : 12);
      targetMeta = MediaMeta(
        year: now.year.toString(),
        emblemId: ReelEmblems.forSeed(newTitle).id,
        epLabel: epLabel,
        playbillTag: '$_newCategory · $epLabel',
      );
      await ref
          .read(mediaDaoProvider)
          .upsertMedia(
            MediaItemsCompanion.insert(
              id: targetMediaId,
              title: newTitle,
              category: _newCategory,
              status: Value(
                _markCompleted
                    ? MediaStatus.completed.dbValue
                    : MediaStatus.watching.dbValue,
              ),
              totalEpisodes: Value(targetTotalEps),
              currentEpisode: Value(_markCompleted ? targetTotalEps : epNum),
              currentEpTitle: Value(epLabel),
              lastPositionSec: const Value(0),
              metaJson: Value(targetMeta.toJsonString()),
              updatedAt: now,
            ),
          );
    } else {
      final selected = _findSelectedMedia();
      if (selected == null) {
        setState(() => _submitting = false);
        return;
      }
      targetMediaId = selected.id;
      targetTitle = selected.title;
      targetCategory = selected.category;
      targetTotalEps = selected.totalEpisodes;
      targetMeta = MediaMeta.parse(selected.metaJson);
      epNum = _markCompleted
          ? (selected.totalEpisodes > 0
                ? selected.totalEpisodes
                : _parseEpisodeNumber(epLabel, selected.currentEpisode))
          : _parseEpisodeNumber(epLabel, selected.currentEpisode + 1);
      await ref
          .read(mediaDaoProvider)
          .updatePlaybackProgress(
            mediaId: targetMediaId,
            currentEpisode: epNum,
            lastPositionSec: selected.lastPositionSec,
            status: _markCompleted
                ? MediaStatus.completed
                : MediaStatus.watching,
            updatedAt: now,
          );
    }

    // 直接补录成「看完」且时长不足时，自动补足至全片真实时长
    var durationSec = (rawMinutes < 1 ? 45 : rawMinutes) * 60;
    if (_markCompleted) {
      final existingSessions = await ref
          .read(sessionDaoProvider)
          .getByMediaId(targetMediaId);
      final existingSec = existingSessions.fold<int>(
        0,
        (sum, s) => sum + s.wallDurationSec,
      );
      final expectedFullSec = targetMeta.resolveFullRuntimeSec(
        category: targetCategory,
        totalEpisodes: targetTotalEps,
      );
      final enteredSec = rawMinutes > 0 ? rawMinutes * 60 : 0;
      final neededSec = expectedFullSec - existingSec;
      if (neededSec > enteredSec) {
        durationSec = neededSec;
      } else {
        durationSec = enteredSec;
      }
    }

    final finalMinutes = (durationSec / 60).round();
    if (durationSec > 0) {
      final sessionId = const Uuid().v4();
      await ref
          .read(sessionDaoProvider)
          .appendSession(
            WatchSessionsCompanion.insert(
              sessionId: sessionId,
              mediaId: targetMediaId,
              episodeNum: Value(epNum),
              episodeTitle: Value(_markCompleted ? '全片补录 · $epLabel' : epLabel),
              startTime: now.subtract(Duration(seconds: durationSec)),
              endTime: now,
              wallDurationSec: durationSec,
              mediaDurationSec: durationSec,
              playbackSpeed: const Value(1.0),
              rewatchCount: const Value(1),
              deviceType: deviceType,
              isManual: const Value(true),
              createdAt: now,
            ),
          );

      unawaited(
        ref
            .read(cloudSyncControllerProvider.notifier)
            .markDirtyAndSilentPush('manual_log_$sessionId'),
      );
    }

    if (mounted) {
      Navigator.of(context).pop(
        ManualLogResult(
          mediaTitle: targetTitle,
          episodeLabel: epLabel,
          minutes: finalMinutes,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 390),
        child: Container(
          key: const Key('manual-log-dialog'),
          decoration: BoxDecoration(
            color: palette.surface,
            border: Border.all(color: palette.borderStrong, width: 2),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: palette.accent,
                offset: const Offset(6, 6),
                blurRadius: 0,
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // 顶部栏
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: palette.borderStrong, width: 1.5),
                  ),
                ),
                child: Row(
                  children: <Widget>[
                    ReelStar(size: 11, color: palette.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '场记板 · 手动补录观影',
                        style: TextStyle(
                          fontFamily: 'serif',
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: palette.text,
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: () => Navigator.of(context).pop(),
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
              ),

              Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    // 模式切换：馆藏剧目 / 新建入库
                    if (widget.mediaItems.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: _ModeTab(
                                label: '选择馆藏剧目',
                                active: !_createNewMode,
                                onTap: () =>
                                    setState(() => _createNewMode = false),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _ModeTab(
                                key: const Key('manual-log-new-mode'),
                                label: '+ 新建片名入库',
                                active: _createNewMode,
                                onTap: () =>
                                    setState(() => _createNewMode = true),
                              ),
                            ),
                          ],
                        ),
                      ),

                    if (_createNewMode) ...<Widget>[
                      Text(
                        'TITLE · 片名与分区',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 9.5,
                          color: palette.bronze,
                        ),
                      ),
                      const SizedBox(height: 5),
                      TextField(
                        key: const Key('manual-log-new-title'),
                        controller: _newTitleController,
                        style: TextStyle(
                          fontFamily: 'serif',
                          fontSize: 13,
                          color: palette.text,
                        ),
                        decoration: _inputDecoration(
                          palette,
                          hint: '输入影片或番剧名称...',
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: MediaCategories.defaults
                            .map((cat) {
                              final active = _newCategory == cat;
                              return GestureDetector(
                                onTap: () => setState(() => _newCategory = cat),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 5,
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
                                    cat,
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
                              );
                            })
                            .toList(growable: false),
                      ),
                    ] else ...<Widget>[
                      Text(
                        'FILM · 选择剧目',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 9.5,
                          color: palette.bronze,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: palette.surfaceAlt,
                          border: Border.all(color: palette.borderStrong),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            key: const Key('manual-log-media-select'),
                            value: _selectedMediaId,
                            isExpanded: true,
                            dropdownColor: palette.surface,
                            style: TextStyle(
                              fontFamily: 'serif',
                              fontSize: 13,
                              color: palette.text,
                            ),
                            items: widget.mediaItems
                                .map(
                                  (m) => DropdownMenuItem<String>(
                                    value: m.id,
                                    child: Text(
                                      '${m.title} (${m.category})',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(growable: false),
                            onChanged: (val) {
                              if (val == null) return;
                              setState(() {
                                _selectedMediaId = val;
                                final found = _findSelectedMedia();
                                if (found != null) {
                                  _episodeController.text =
                                      found.category == MediaCategories.movie
                                      ? '正片'
                                      : 'EP.${(found.currentEpisode + 1).toString().padLeft(2, '0')}';
                                }
                              });
                            },
                          ),
                        ),
                      ),
                    ],

                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                'EPISODE · 集数',
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 9.5,
                                  color: palette.bronze,
                                ),
                              ),
                              const SizedBox(height: 4),
                              TextField(
                                key: const Key('manual-log-episode'),
                                controller: _episodeController,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 12,
                                  color: palette.text,
                                ),
                                decoration: _inputDecoration(
                                  palette,
                                  hint: 'EP.09',
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                'DURATION · 分钟',
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 9.5,
                                  color: palette.bronze,
                                ),
                              ),
                              const SizedBox(height: 4),
                              TextField(
                                key: const Key('manual-log-minutes'),
                                controller: _minutesController,
                                keyboardType: TextInputType.number,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 12,
                                  color: palette.text,
                                ),
                                decoration: _inputDecoration(
                                  palette,
                                  hint: '45',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    GestureDetector(
                      key: const Key('manual-log-completed-toggle'),
                      onTap: () => _toggleMarkCompleted(!_markCompleted),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: _markCompleted
                              ? palette.accent.withValues(alpha: 0.14)
                              : palette.surfaceAlt,
                          border: Border.all(
                            color: _markCompleted
                                ? palette.accent
                                : palette.borderStrong,
                          ),
                        ),
                        child: Row(
                          children: <Widget>[
                            Container(
                              width: 16,
                              height: 16,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: _markCompleted
                                    ? palette.accent
                                    : Colors.transparent,
                                border: Border.all(
                                  color: _markCompleted
                                      ? palette.accent
                                      : palette.borderStrong,
                                ),
                              ),
                              child: _markCompleted
                                  ? const Text(
                                      '✓',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFFEAE5DA),
                                        height: 1.0,
                                      ),
                                    )
                                  : null,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    '直接标为「看完」',
                                    style: TextStyle(
                                      fontFamily: 'serif',
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: palette.text,
                                    ),
                                  ),
                                  Text(
                                    '时长不足时自动补齐至全片真实时长（约 ${_estimatedFullMinutes()} 分钟）',
                                    style: TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 9.5,
                                      color: palette.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    GestureDetector(
                      key: const Key('manual-log-submit'),
                      onTap: _submitting ? null : _submit,
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        color: palette.accent,
                        alignment: Alignment.center,
                        child: Text(
                          _submitting ? '写入中…' : '写入日志并加密同步',
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.0,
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
        ),
      ),
    );
  }

  InputDecoration _inputDecoration(
    ReelPalette palette, {
    required String hint,
  }) {
    return InputDecoration(
      isDense: true,
      hintText: hint,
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
}

class _ModeTab extends StatelessWidget {
  const _ModeTab({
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
        padding: const EdgeInsets.symmetric(vertical: 7),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active ? palette.surfaceAlt : palette.bg,
          border: Border.all(
            color: active ? palette.accent : palette.borderStrong,
            width: active ? 1.5 : 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 10,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            color: active ? palette.accent : palette.textMuted,
          ),
        ),
      ),
    );
  }
}
