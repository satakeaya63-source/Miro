import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reellog/app/app.dart';
import 'package:reellog/core/theme/theme_controller.dart';
import 'package:reellog/data/db/app_database.dart';
import 'package:reellog/data/db/db_provider.dart';
import 'package:reellog/data/db/models/db_enums.dart';
import 'package:reellog/data/db/seed/demo_seed_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  late SharedPreferences prefs;
  late AppDatabase db;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
    db = AppDatabase(NativeDatabase.memory());
    await DemoSeedService.seedIfEmpty(db);
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> unmountAndFlushDriftTimers(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets(
    'ReviewsScreen displays physical bone/ink tickets, toggles face, auto-imports summary & shutter notes on create, and supports soft-delete',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Seed a shutter timestamp note for bgm_frieren to verify auto-import in composer
      await db.noteDao.addNote(
        TimestampNotesCompanion.insert(
          noteId: 'note-frieren-test',
          mediaId: 'bgm_frieren',
          episodeNum: const Value(8),
          mediaTimestampSec: 980,
          noteText: '星空下的长镜头极度治愈',
          createdAt: DateTime.now().toUtc(),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            appDatabaseProvider.overrideWithValue(db),
          ],
          child: const ReelLogApp(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // 影评票根已迁移到统计分页：先确认「看过」分页替换了原影评页
      await tester.tap(find.byKey(const Key('nav-tab-reviews')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const Key('watched-screen')), findsOneWidget);

      await tester.tap(find.byKey(const Key('nav-tab-stats')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('光影账簿'), findsOneWidget);

      // Switch to Comments sub-page (评论 -> 影评 / 快门笔记)
      await tester.tap(find.byKey(const Key('stats-subtab-comments')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(
        find.byKey(const Key('cinema-ticket-seed-review-frieren')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('cinema-ticket-seed-review-season')),
        findsOneWidget,
      );
      expect(find.text('已映 · ARCHIVED'), findsNWidgets(2));
      expect(find.text('ADMIT ONE'), findsNWidgets(2));

      // Quick-toggle bone <-> ink style on seed-review-frieren
      await tester.tap(
        find.byKey(const Key('ticket-style-toggle-seed-review-frieren')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      final toggled = await db.reviewDao.getById('seed-review-frieren');
      expect(toggled, isNotNull);
      expect(toggled!.ticketStyle, TicketStyle.dark.dbValue);

      // Check Shutter Notes sub-tab shows seeded timestamp note
      await tester.tap(find.byKey(const Key('comments-subtab-shutterNotes')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.byKey(const Key('shutter-note-card-note-frieren-test')),
        findsOneWidget,
      );
      // Switch back to Reviews sub-tab
      await tester.tap(find.byKey(const Key('comments-subtab-reviews')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Open composer to print a new ticket -> verifies auto summary & shutter note insertion
      await tester.ensureVisible(
        find.byKey(const Key('reviews-new-ticket-btn')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('reviews-new-ticket-btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const Key('ticket-composer-dialog')), findsOneWidget);
      expect(find.byKey(const Key('ticket-auto-summary-box')), findsOneWidget);
      // Seeded session for bgm_frieren is 2893s = 48m 13s
      expect(find.textContaining('48m 13s'), findsWidgets);

      // Tap shutter note to insert timestamp quote into review text
      await tester.ensureVisible(
        find.byKey(const Key('ticket-insert-note-note-frieren-test')),
      );
      await tester.tap(
        find.byKey(const Key('ticket-insert-note-note-frieren-test')),
      );
      await tester.pump();

      // Pick 4 stars & Ink face and submit
      await tester.tap(find.byKey(const Key('ticket-rate-4')));
      await tester.tap(find.byKey(const Key('ticket-face-dark')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('ticket-submit-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byKey(const Key('ticket-composer-dialog')), findsNothing);
      final activeAfterAdd = await db.reviewDao.getActiveReviews();
      expect(activeAfterAdd.length, 3);
      final created = activeAfterAdd.first;
      expect(created.rating, 4.0);
      expect(created.ticketStyle, TicketStyle.dark.dbValue);
      expect(created.content, contains('[00:16:20] 星空下的长镜头极度治愈'));
      expect(created.watchedSummary, contains('48m 13s'));

      // Tap existing ticket -> opens holographic LaserTicketDialog -> tear & flip -> edit -> soft-delete
      await tester.ensureVisible(
        find.byKey(const Key('cinema-ticket-seed-review-season')),
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const Key('cinema-ticket-seed-review-season')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const Key('laser-ticket-dialog')), findsOneWidget);

      await tester.tap(find.byKey(const Key('laser-ticket-flip-btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 560));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 620));
      expect(find.byKey(const Key('laser-ticket-back')), findsOneWidget);

      await tester.tap(find.byKey(const Key('laser-ticket-edit-btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const Key('ticket-composer-dialog')), findsOneWidget);

      await tester.tap(find.byKey(const Key('ticket-delete-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final deletedRow = await db.reviewDao.getById('seed-review-season');
      expect(deletedRow, isNotNull);
      expect(deletedRow!.isDeleted, isTrue);

      await unmountAndFlushDriftTimers(tester);
    },
  );

  testWidgets(
    'iPad landscape renders Comments sub-page in two-column ticket grid',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            appDatabaseProvider.overrideWithValue(db),
          ],
          child: const ReelLogApp(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.byKey(const Key('rail-tab-stats')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.byKey(const Key('stats-subtab-comments')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(
        find.byKey(const Key('cinema-ticket-seed-review-frieren')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('cinema-ticket-seed-review-season')),
        findsOneWidget,
      );

      await unmountAndFlushDriftTimers(tester);
    },
  );
}
