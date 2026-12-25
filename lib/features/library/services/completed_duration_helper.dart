import 'dart:async';
import 'dart:math' as math;

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../data/db/app_database.dart';
import '../../../data/db/db_provider.dart';
import '../../../data/db/models/db_enums.dart';
import '../../../data/db/models/media_meta.dart';
import '../../sync/providers/sync_providers.dart';

/// 补录「看完」时的全片真实时长自动补全助手
///
/// 当用户将作品直接标记/补录为「看完」时，若当前已记录的累计时长低于全片真实时长，
/// 自动补写一条手动补录场次，使统计总时长完整反映全片时长。
class CompletedDurationHelper {
  const CompletedDurationHelper._();

  static Future<int> ensureCompletedFullDuration({
    required WidgetRef ref,
    required MediaItem item,
    bool isWide = false,
  }) async {
    final addedMin = await ensureCompletedFullDurationInDb(
      db: ref.read(appDatabaseProvider),
      item: item,
      isWide: isWide,
    );
    unawaited(
      ref
          .read(cloudSyncControllerProvider.notifier)
          .markDirtyAndSilentPush('complete_${item.id}'),
    );
    return addedMin;
  }

  /// 纯数据库层补全实现，返回本次补录的分钟数（0 表示原时长已足够）
  static Future<int> ensureCompletedFullDurationInDb({
    required AppDatabase db,
    required MediaItem item,
    bool isWide = false,
  }) async {
    final sessionDao = db.sessionDao;
    final mediaDao = db.mediaDao;
    final meta = MediaMeta.parse(item.metaJson);

    final existingSessions = await sessionDao.getByMediaId(item.id);
    final existingTotalSec = existingSessions.fold<int>(
      0,
      (sum, s) => sum + s.wallDurationSec,
    );
    final expectedFullSec = meta.resolveFullRuntimeSec(
      category: item.category,
      totalEpisodes: item.totalEpisodes,
    );

    final now = DateTime.now().toUtc();
    final finalEp = math.max(
      1,
      math.max(item.totalEpisodes, item.currentEpisode),
    );
    await mediaDao.updatePlaybackProgress(
      mediaId: item.id,
      currentEpisode: finalEp,
      lastPositionSec: item.lastPositionSec,
      status: MediaStatus.completed,
      updatedAt: now,
    );

    final deficitSec = expectedFullSec - existingTotalSec;
    if (deficitSec <= 0) {
      return 0;
    }

    final deviceType = isWide
        ? ReelDeviceType.ipad.dbValue
        : ReelDeviceType.androidPhone.dbValue;
    final sessionId = const Uuid().v4();
    await sessionDao.appendSession(
      WatchSessionsCompanion.insert(
        sessionId: sessionId,
        mediaId: item.id,
        episodeNum: Value(finalEp),
        episodeTitle: Value(
          item.category == MediaCategories.movie ? '全片补录' : '全剧完结补录',
        ),
        startTime: now.subtract(Duration(seconds: deficitSec)),
        endTime: now,
        wallDurationSec: deficitSec,
        mediaDurationSec: deficitSec,
        playbackSpeed: const Value(1.0),
        rewatchCount: const Value(1),
        deviceType: deviceType,
        isManual: const Value(true),
        createdAt: now,
      ),
    );

    return (deficitSec / 60).round();
  }
}
