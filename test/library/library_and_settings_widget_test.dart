import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' hide isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reellog/app/app.dart';
import 'package:reellog/core/theme/theme_controller.dart';
import 'package:reellog/data/db/app_database.dart';
import 'package:reellog/data/db/db_provider.dart';
import 'package:reellog/data/db/seed/demo_seed_service.dart';
import 'package:reellog/features/settings/services/data_export_service.dart';
import 'package:reellog/features/sync/models/cloud_sync_config.dart';
import 'package:reellog/features/sync/providers/sync_providers.dart';
import 'package:reellog/features/sync/services/sync_crypto_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _WidgetTestHttpAdapter implements HttpClientAdapter {
  int workerVersion = 1;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.uri.host == 'api.bgm.tv') {
      return ResponseBody.fromString(
        jsonEncode(<String, Object?>{
          'data': <Map<String, Object?>>[
            <String, Object?>{
              'id': 998877,
              'type': 2,
              'name': '星际牛仔',
              'name_cn': '星际牛仔',
              'date': '1998-04-03',
              'eps': 26,
              'rating': <String, Object?>{'score': 9.1},
            },
          ],
        }),
        200,
        headers: const <String, List<String>>{
          Headers.contentTypeHeader: <String>['application/json'],
        },
      );
    }
    if (RegExp(r'^/api/sync/[a-f0-9]{32}/version$')
        .hasMatch(options.uri.path)) {
      return ResponseBody.fromString(
        jsonEncode(<String, Object?>{'version': workerVersion}),
        200,
        headers: const <String, List<String>>{
          Headers.contentTypeHeader: <String>['application/json'],
        },
      );
    }
    if (RegExp(r'^/api/sync/[a-f0-9]{32}/pull$').hasMatch(options.uri.path)) {
      return ResponseBody.fromString(
        jsonEncode(<String, Object?>{
          'version': workerVersion,
          'deltas': const <Object>[],
        }),
        200,
        headers: const <String, List<String>>{
          Headers.contentTypeHeader: <String>['application/json'],
        },
      );
    }
    if (RegExp(r'^/api/sync/[a-f0-9]{32}/push$').hasMatch(options.uri.path)) {
      workerVersion += 1;
      return ResponseBody.fromString(
        jsonEncode(<String, Object?>{
          'version': workerVersion,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        }),
        200,
        headers: const <String, List<String>>{
          Headers.contentTypeHeader: <String>['application/json'],
        },
      );
    }
    return ResponseBody.fromString('ok', 200);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  late SharedPreferences prefs;
  late AppDatabase db;
  late Directory tempExportDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
    db = AppDatabase(NativeDatabase.memory());
    await DemoSeedService.seedIfEmpty(db);
    tempExportDir = await Directory.systemTemp.createTemp('reellog_ui_export_');
  });

  tearDown(() async {
    await db.close();
    if (tempExportDir.existsSync()) {
      await tempExportDir.delete(recursive: true);
    }
  });

  Future<void> unmountAndFlushDriftTimers(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets(
    'Phone Library renders toolbar, airing calendar, For You, 2:3 grid, manual log & online import',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final dio = Dio()..httpClientAdapter = _WidgetTestHttpAdapter();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            appDatabaseProvider.overrideWithValue(db),
            reellogDioProvider.overrideWithValue(dio),
            syncCryptoServiceProvider.overrideWithValue(
              SyncCryptoService(pbkdf2Iterations: 500),
            ),
            dataExportServiceProvider.overrideWithValue(
              DataExportService(
                db: db,
                directoryResolver: () async => tempExportDir,
              ),
            ),
          ],
          child: const ReelLogApp(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Switch to Library tab (2nd icon)
      await tester.tap(find.byKey(const Key('nav-tab-library')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // 首页默认就是馆藏

      expect(find.text('馆藏剧目'), findsOneWidget);
      expect(find.byKey(const Key('library-wire-toolbar')), findsOneWidget);
      expect(find.text('源·2'), findsNothing);
      expect(find.text('WEEKLY AIRING · 本周追更日历'), findsOneWidget);
      expect(find.byKey(const Key('library-poster-grid')), findsOneWidget);

      // Filter by 电影 category via the filter icon sheet
      await tester.tap(find.byKey(const Key('library-filter-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const Key('library-cat-电影')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const Key('library-poster-grid')), findsOneWidget);

      // Reset to 全部
      await tester.tap(find.byKey(const Key('library-filter-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const Key('library-cat-全部')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Trigger online Bangumi search & import candidate
      await tester.enterText(
        find.byKey(const Key('library-search-input')),
        '星际牛仔',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('library-online-search-btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const Key('library-online-results')), findsOneWidget);
      expect(find.byKey(const Key('import-meta-bgm_998877')), findsOneWidget);

      await tester.tap(find.byKey(const Key('import-meta-bgm_998877')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      final imported = await db.mediaDao.getById('bgm_998877');
      expect(imported, isNotNull);
      expect(imported!.title, '星际牛仔');

      // Manual Clapperboard Log now lives in Watched (帷幕之下) tab
      await tester.tap(find.byKey(const Key('nav-tab-reviews')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const Key('watched-manual-log-btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byKey(const Key('manual-log-dialog')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('manual-log-minutes')), '30');
      await tester.tap(find.byKey(const Key('manual-log-submit')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final sessionsAfter = await db.sessionDao.getInRange();
      expect(
        sessionsAfter.any((s) => s.isManual && s.wallDurationSec == 1800),
        isTrue,
      );

      await unmountAndFlushDriftTimers(tester);
    },
  );

  testWidgets(
    'iPad Settings enables Sync Code, sets snapshot policy, syncs encrypted R2, exports JSON/CSV, and pings sources',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final dio = Dio()..httpClientAdapter = _WidgetTestHttpAdapter();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            appDatabaseProvider.overrideWithValue(db),
            reellogDioProvider.overrideWithValue(dio),
            syncCryptoServiceProvider.overrideWithValue(
              SyncCryptoService(pbkdf2Iterations: 500),
            ),
            dataExportServiceProvider.overrideWithValue(
              DataExportService(
                db: db,
                directoryResolver: () async => tempExportDir,
              ),
            ),
          ],
          child: const ReelLogApp(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Switch to Settings via iPad Navigation Rail
      await tester.tap(find.byKey(const Key('rail-tab-settings')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('暗房设置'), findsOneWidget);
      expect(find.byKey(const Key('settings-cloud-sync-card')), findsOneWidget);
      expect(find.byKey(const Key('settings-sources-card')), findsOneWidget);

      // Toggle cloud sync ON -> auto-generates a Sync Code + 32-char SHA-256 user_hash
      await tester.ensureVisible(
        find.byKey(const Key('settings-cloud-enable-toggle')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('settings-cloud-enable-toggle')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final hashText = tester.widget<Text>(
        find.byKey(const Key('settings-user-hash-display')),
      );
      expect(hashText.data, isNot('未派生'));

      // Clear floating SnackBar from enabling sync so it doesn't overlap lower buttons
      ScaffoldMessenger.of(
        tester.element(find.byKey(const Key('settings-scroll-view'))),
      ).clearSnackBars();
      await tester.pump();

      // Switch snapshot sync policy to "始终"
      await tester.ensureVisible(
        find.byKey(
          Key('snapshot-policy-${SnapshotSyncPolicy.always.storageValue}'),
        ),
      );
      await tester.pump();
      await tester.tap(
        find.byKey(
          Key('snapshot-policy-${SnapshotSyncPolicy.always.storageValue}'),
        ),
      );
      await tester.pump();

      // Trigger encrypted R2 sync -> version advances from 0 -> 2
      await tester.ensureVisible(
        find.byKey(const Key('settings-cloud-sync-btn')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('settings-cloud-sync-btn')));
      for (var i = 0; i < 4; i++) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
      }
      await tester.pump();

      // Scroll back to top header to verify SYNC v.2 badge & new Settings controls
      await tester.drag(
        find.byKey(const Key('settings-scroll-view')),
        const Offset(0, 1200),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      expect(find.text('SYNC v.2'), findsOneWidget);
      expect(find.byKey(const Key('emblem-preview-title')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('emblem-preview-title'))).data,
        '放映室',
      );

      // Clear floating SnackBar before tapping export buttons
      ScaffoldMessenger.of(
        tester.element(find.byKey(const Key('settings-scroll-view'))),
      ).clearSnackBars();
      await tester.pump();

      Future<void> flushIo() async {
        for (var i = 0; i < 4; i++) {
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
        }
        await tester.pump();
      }

      await tester.ensureVisible(
        find.byKey(const Key('settings-export-json-btn')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('settings-export-json-btn')));
      await flushIo();
      ScaffoldMessenger.of(
        tester.element(find.byKey(const Key('settings-scroll-view'))),
      ).clearSnackBars();
      await tester.pump();

      await tester.ensureVisible(
        find.byKey(const Key('settings-export-csv-btn')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('settings-export-csv-btn')));
      await flushIo();

      final exportedFiles = tempExportDir
          .listSync()
          .map((e) => e.path)
          .toList();
      expect(exportedFiles.any((p) => p.endsWith('.json')), isTrue);
      expect(exportedFiles.any((p) => p.endsWith('.csv')), isTrue);

      // Run one-click source speed test
      await tester.ensureVisible(
        find.byKey(const Key('settings-ping-sources-btn')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('settings-ping-sources-btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      await unmountAndFlushDriftTimers(tester);
    },
  );
}
