import 'package:drift/drift.dart';

import '../app_database.dart';
import '../tables/timestamp_notes_table.dart';

part 'note_dao.g.dart';

/// 快门时间戳笔记数据访问对象
@DriftAccessor(tables: <Type>[TimestampNotes])
class NoteDao extends DatabaseAccessor<AppDatabase> with _$NoteDaoMixin {
  NoteDao(super.db);

  Future<void> addNote(TimestampNotesCompanion entry) {
    return into(timestampNotes).insertOnConflictUpdate(entry);
  }

  Stream<List<TimestampNote>> watchAll() {
    return (select(timestampNotes)
          ..orderBy(<OrderingTerm Function(TimestampNotes)>[
            (t) => OrderingTerm.desc(t.createdAt),
          ]))
        .watch();
  }

  Stream<List<TimestampNote>> watchByMediaId(String mediaId) {
    return (select(timestampNotes)
          ..where((t) => t.mediaId.equals(mediaId))
          ..orderBy(<OrderingTerm Function(TimestampNotes)>[
            (t) => OrderingTerm.asc(t.episodeNum),
            (t) => OrderingTerm.asc(t.mediaTimestampSec),
          ]))
        .watch();
  }

  Future<List<TimestampNote>> getByMediaId(String mediaId) {
    return (select(timestampNotes)
          ..where((t) => t.mediaId.equals(mediaId))
          ..orderBy(<OrderingTerm Function(TimestampNotes)>[
            (t) => OrderingTerm.asc(t.episodeNum),
            (t) => OrderingTerm.asc(t.mediaTimestampSec),
          ]))
        .get();
  }

  Future<int> deleteById(String noteId) {
    return (delete(timestampNotes)..where((t) => t.noteId.equals(noteId))).go();
  }
}
