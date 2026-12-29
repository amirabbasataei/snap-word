import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:wordchain/core/services/analytics_store.dart';

part 'app_database.g.dart';
part 'daos/match_dao.dart';
part 'daos/used_word_dao.dart';
part 'daos/stats_dao.dart';
part 'daos/powerup_cache_dao.dart';
part 'daos/analytics_dao.dart';

class LocalMatches extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get remoteId => text().nullable()();
  TextColumn get mode => text()();
  TextColumn get opponentType => text()();
  TextColumn get status => text()();
  IntColumn get score => integer().withDefault(const Constant(0))();
  IntColumn get chainLength => integer().withDefault(const Constant(0))();
  TextColumn get wordChain => text().withDefault(const Constant('[]'))();
  BoolColumn get synced => boolean().withDefault(const Constant(false))();
  DateTimeColumn get startedAt => dateTime()();
  DateTimeColumn get endedAt => dateTime().nullable()();

  /// Per-word record of a single-player run — JSON `{"t": [ms…], "s": [streak…]}`,
  /// one entry per chain word the player typed (see [ScoreTrace]). The Daily
  /// Challenge uploads it so the server can recompute the score. Null for
  /// rows from before v3; a trace shorter than the chain is never uploaded.
  TextColumn get scoreTrace => text().nullable()();

  /// The letter position that links words in this run (v4): 1 for every mode
  /// but a harder Daily variant (2 or 3, see `GameConstants.dailyVariants`).
  /// Kept so a resumed run keeps its rule and the upload names its daily.
  IntColumn get linkPosition => integer().withDefault(const Constant(1))();

  /// The Daily Challenge's required first letter (v5), so a run resumed
  /// before its first word still checks that word. Null for other modes and
  /// for rows from before v5.
  TextColumn get startLetter => text().nullable()();
}

class LocalUsedWords extends Table {
  IntColumn get matchId => integer()();
  TextColumn get word => text()();

  @override
  Set<Column> get primaryKey => {matchId, word};
}

class LocalPlayerStats extends Table {
  IntColumn get id => integer().withDefault(const Constant(1))();
  IntColumn get totalMatches => integer().withDefault(const Constant(0))();
  IntColumn get wins => integer().withDefault(const Constant(0))();
  IntColumn get bestScore => integer().withDefault(const Constant(0))();
  IntColumn get bestMatchStreak => integer().withDefault(const Constant(0))();
  IntColumn get dailyStreak => integer().withDefault(const Constant(0))();
  IntColumn get longestDailyStreak =>
      integer().withDefault(const Constant(0))();
  TextColumn get longestWord => text().nullable()();
  DateTimeColumn get lastPlayedDate => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('LocalPowerupCacheEntry')
class LocalPowerupCache extends Table {
  TextColumn get powerupType => text()();
  IntColumn get quantity => integer().withDefault(const Constant(0))();
  DateTimeColumn get lastSyncedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {powerupType};
}

/// Product-analytics events waiting to be uploaded (`AnalyticsService`). Rows
/// are deleted once the server acknowledges them; capped at a few thousand.
class LocalAnalyticsEvents extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get clientEventId => text()();
  TextColumn get name => text()();
  IntColumn get tsMs => integer()(); // Unix milliseconds, client clock
  TextColumn get sessionId => text().nullable()();
  TextColumn get screen => text().nullable()();
  TextColumn get props => text().nullable()(); // JSON object
}

@DriftDatabase(
  tables: [
    LocalMatches,
    LocalUsedWords,
    LocalPlayerStats,
    LocalPowerupCache,
    LocalAnalyticsEvents,
  ],
  daos: [MatchDao, UsedWordDao, StatsDao, PowerupCacheDao, AnalyticsDao],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openDatabase());

  /// Opens the database on a given executor (tests use an in-memory or
  /// pre-seeded file database).
  AppDatabase.forTesting(super.executor);

  static QueryExecutor _openDatabase() {
    return driftDatabase(
      name: 'wordchain.db',
      // Used by the web build only (IndexedDB behind SQLite compiled to wasm).
      // Both files live in `web/` and must match the drift / sqlite3 versions
      // in pubspec.lock: docs/web.md.
      web: DriftWebOptions(
        sqlite3Wasm: Uri.parse('sqlite3.wasm'),
        driftWorker: Uri.parse('drift_worker.js'),
      ),
    );
  }

  @override
  int get schemaVersion => 5;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, from, to) async {
      // v2 only adds a table; the match/stats tables are never touched.
      if (from < 2) await m.createTable(localAnalyticsEvents);
      // v3 adds one nullable column; no match or stats row is touched.
      if (from < 3) await m.addColumn(localMatches, localMatches.scoreTrace);
      // v4 adds one column with a default (1 = classic); no row is touched.
      if (from < 4) await m.addColumn(localMatches, localMatches.linkPosition);
      // v5 adds one nullable column; no row is touched.
      if (from < 5) await m.addColumn(localMatches, localMatches.startLetter);
    },
  );
}
