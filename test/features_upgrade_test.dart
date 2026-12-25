import 'package:dio/dio.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reellog/data/db/app_database.dart';
import 'package:reellog/data/db/models/db_enums.dart';
import 'package:reellog/data/db/models/media_meta.dart';
import 'package:reellog/features/library/services/completed_duration_helper.dart';
import 'package:reellog/features/library/services/metadata_service.dart';
import 'package:reellog/features/update/app_update_service.dart';
import 'package:reellog/features/sync/models/cloud_sync_config.dart';

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('Recommendation matching (Item 2)', () {
    test(
      'does not recommend unrelated currently-watching work based on completed work',
      () async {
        final completedAnime = MediaItem(
          id: 'completed_anime',
          title: '葬送的芙莉莲',
          category: MediaCategories.animeJp,
          status: MediaStatus.completed.dbValue,
          totalEpisodes: 28,
          currentEpisode: 28,
          lastPositionSec: 0,
          metaJson: const MediaMeta(
            tags: <String>['奇幻', '治愈'],
          ).toJsonString(),
          updatedAt: DateTime(2026, 1, 2),
        );
        final unrelatedWatchingDrama = MediaItem(
          id: 'watching_drama',
          title: '漫长的季节',
          category: MediaCategories.dramaCn,
          status: MediaStatus.watching.dbValue,
          totalEpisodes: 12,
          currentEpisode: 3,
          lastPositionSec: 600,
          metaJson: const MediaMeta(
            tags: <String>['悬疑', '年代'],
          ).toJsonString(),
          updatedAt: DateTime(2026, 1, 4),
        );

        final service = MetadataService(dio: Dio());
        final rec = await service.computeRecommendation(
          library: <MediaItem>[completedAnime, unrelatedWatchingDrama],
          durationByMediaId: const <String, int>{
            'completed_anime': 36000,
            'watching_drama': 1800,
          },
          ratingByMediaId: const <String, double>{'completed_anime': 5.0},
          allowRemote: false,
        );

        expect(rec, isNull);
      },
    );

    test('recommends same-category wishlist item when available', () async {
      final completedMovie = MediaItem(
        id: 'completed_movie',
        title: '星际穿越',
        category: MediaCategories.movie,
        status: MediaStatus.completed.dbValue,
        totalEpisodes: 1,
        currentEpisode: 1,
        lastPositionSec: 0,
        metaJson: const MediaMeta(
          tags: <String>['科幻', '太空'],
        ).toJsonString(),
        updatedAt: DateTime(2026, 1, 2),
      );
      final matchingWishlist = MediaItem(
        id: 'wish_scifi',
        title: '降临',
        category: MediaCategories.movie,
        status: MediaStatus.wishlist.dbValue,
        totalEpisodes: 1,
        currentEpisode: 0,
        lastPositionSec: 0,
        metaJson: const MediaMeta(
          tags: <String>['科幻', '语言学'],
        ).toJsonString(),
        updatedAt: DateTime(2026, 1, 4),
      );

      final service = MetadataService(dio: Dio());
      final rec = await service.computeRecommendation(
        library: <MediaItem>[completedMovie, matchingWishlist],
        durationByMediaId: const <String, int>{'completed_movie': 10140},
        ratingByMediaId: const <String, double>{'completed_movie': 5.0},
        allowRemote: false,
      );

      expect(rec, isNotNull);
      expect(rec!.localMedia?.id, 'wish_scifi');
      expect(rec.reasonLabel, contains('星际穿越'));
    });
  });

  group('Completed backfill auto-fills real runtime (Item 6)', () {
    test(
      'tops up watch duration to full real runtime when marking completed',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);

        final meta = const MediaMeta(
          totalRuntimeMin: 142,
          episodeTitles: <String>['正片'],
        );
        await db.mediaDao.upsertMedia(
          MediaItemsCompanion.insert(
            id: 'movie_backfill',
            title: '肖申克的救赎',
            category: MediaCategories.movie,
            status: Value(MediaStatus.completed.dbValue),
            totalEpisodes: const Value(1),
            currentEpisode: const Value(1),
            metaJson: Value(meta.toJsonString()),
            updatedAt: DateTime.now().toUtc(),
          ),
        );
        final item = (await db.mediaDao.getById('movie_backfill'))!;

        final addedMin =
            await CompletedDurationHelper.ensureCompletedFullDurationInDb(
              db: db,
              item: item,
            );

        expect(addedMin, 142);
        final sessions = await db.sessionDao.getByMediaId('movie_backfill');
        expect(sessions.length, 1);
        expect(sessions.first.isManual, isTrue);
        expect(sessions.first.wallDurationSec, 142 * 60);

        // Calling again should not duplicate duration
        final secondAdded =
            await CompletedDurationHelper.ensureCompletedFullDurationInDb(
              db: db,
              item: item,
            );
        expect(secondAdded, 0);
      },
    );

    test('MediaMeta resolves episode titles and runtime for series', () {
      final meta = MediaMeta.parse(
        const MediaMeta(
          episodeDurationMin: 24,
          episodeTitles: <String>['冒险的终点', '就算不是魔法也没关系'],
        ).toJsonString(),
      );
      expect(meta.episodeTitleAt(0), '冒险的终点');
      expect(meta.episodeTitleAt(1), '就算不是魔法也没关系');
      expect(meta.episodeTitleAt(2), isEmpty);
      expect(
        meta.resolveFullRuntimeSec(
          category: MediaCategories.animeJp,
          totalEpisodes: 12,
        ),
        12 * 24 * 60,
      );
    });
  });

  group('AppUpdateInfo version comparison (Item 11)', () {
    test('update endpoint defaults to live CF without changing sync endpoint', () {
      expect(AppUpdateService.resolveEndpoint(const CloudSyncState()),
          'https://update.692718.xyz');
      expect(AppUpdateService.resolveEndpoint(
          const CloudSyncState(workerEndpoint: '')),
          'https://update.692718.xyz');
      expect(AppUpdateService.resolveEndpoint(
          const CloudSyncState(workerEndpoint: 'https://custom.example/')),
          'https://custom.example');
      expect(const CloudSyncState().workerEndpoint,
          CloudSyncState.defaultWorkerEndpoint);
    });

    test('detects newer build number and picks arm64 asset on arm64 device', () {
      const current = AppPackageInfo(
        versionName: '1.0.0',
        buildNumber: 2001,
        abis: <String>['arm64-v8a', 'armeabi-v7a'],
      );
      expect(current.comparableBuildNumber, 1);

      final update = AppUpdateInfo.fromJson(<String, dynamic>{
        'version': '1.1.5',
        'build_number': 3005,
        'tag': 'latest',
        'notes': '新版本',
        'published_at': '2026-12-25T00:00:00Z',
        'signing_mode': 'release',
        'assets': <String, dynamic>{
          'arm64': <String, dynamic>{
            'name': 'ReelLog-arm64-v8a.apk',
            'size': 25000000,
            'url': 'https://cf.example/api/update/download/ReelLog-arm64-v8a.apk',
          },
          'universal': <String, dynamic>{
            'name': 'ReelLog-universal.apk',
            'size': 42000000,
            'url': 'https://cf.example/api/update/download/ReelLog-universal.apk',
          },
        },
      });

      expect(update.isNewerThan(current), isTrue);
      expect(
        update.preferredAsset(current.abis)?.name,
        'ReelLog-arm64-v8a.apk',
      );
      expect(
        update.preferredAsset(const <String>['x86_64'])?.name,
        'ReelLog-universal.apk',
      );
    });
  });
}
