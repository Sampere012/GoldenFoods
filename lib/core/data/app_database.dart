import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';

import 'schema_contract.dart';

class AppDatabase {
  AppDatabase._(
    this._database,
    this._path, {
    this.isTestInstance = false,
    DatabaseFactory? testFactory,
    // ignore: prefer_initializing_formals
  }) : _testFactory = testFactory;

  Database _database;
  Future<void>? _reopening;
  final String _path;
  final bool isTestInstance;
  final DatabaseFactory? _testFactory;

  Database get database => _database;

  String get path => _path;

  bool get isOpen => _database.isOpen;

  static AppDatabase? _defaultInstance;

  static Future<AppDatabase> openDefault() async {
    final current = _defaultInstance;
    if (current != null && current.isOpen) return current;
    if (kIsWeb) {
      databaseFactory = databaseFactoryFfiWeb;
      const path = 'golden_foods.db';
      final instance = AppDatabase._(await _open(path), path);
      _defaultInstance = instance;
      return instance;
    }
    final directory = await getApplicationSupportDirectory();
    final path = p.join(directory.path, 'golden_foods.db');
    final instance = AppDatabase._(await _open(path), path);
    _defaultInstance = instance;
    return instance;
  }

  static Future<AppDatabase> openForTesting(DatabaseFactory factory) =>
      openAtForTesting(factory, inMemoryDatabasePath);

  static Future<AppDatabase> openAtForTesting(
    DatabaseFactory factory,
    String path,
  ) async {
    final database = await factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: SchemaContract.currentVersion,
        onCreate: _createSchema,
        onUpgrade: _upgradeSchema,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      ),
    );
    return AppDatabase._(
      database,
      path,
      isTestInstance: true,
      testFactory: factory,
    );
  }

  static Future<Database> _open(String path) =>
      _openWithFactory(databaseFactory, path);

  static Future<Database> _openWithFactory(
    DatabaseFactory factory,
    String path,
  ) => factory.openDatabase(
    path,
    options: OpenDatabaseOptions(
      version: SchemaContract.currentVersion,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: _createSchema,
      onUpgrade: _upgradeSchema,
    ),
  );

  static Future<void> _upgradeSchema(Database db, int oldVersion, int _) =>
      SchemaContract.migrate(db, oldVersion);

  /// Reabre la conexión si algo la cerró mientras la interfaz seguía activa.
  /// Así una lectura nunca termina en el error "database is closed".
  Future<void> ensureOpen() async {
    if (_database.isOpen) return;
    final pending = _reopening;
    if (pending != null) {
      await pending;
      return;
    }
    final reopening =
        (_testFactory == null
                ? _open(_path)
                : _openWithFactory(_testFactory, _path))
            .then<void>((database) {
              _database = database;
            });
    _reopening = reopening;
    try {
      await reopening;
    } finally {
      if (identical(_reopening, reopening)) _reopening = null;
    }
  }

  static Future<void> _createSchema(DatabaseExecutor db, int version) =>
      SchemaContract.createSchema(db);

  Future<void> close() async {
    if (!_database.isOpen) return;
    await _database.close();
    if (identical(_defaultInstance, this)) _defaultInstance = null;
  }
}
