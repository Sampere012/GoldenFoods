import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:golden_foods_control/core/data/app_database.dart';
import 'package:golden_foods_control/core/data/backup_compatibility.dart';
import 'package:golden_foods_control/core/data/business_repository.dart';
import 'package:golden_foods_control/core/data/schema_contract.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory directory;
  late AppDatabase database;
  late BusinessRepository repository;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('gf-compat-');
    database = await AppDatabase.openAtForTesting(
      databaseFactoryFfi,
      p.join(directory.path, 'main.db'),
    );
    repository = BusinessRepository(database);
    await repository.createRecord('inventory', {
      'name': 'Harina actual',
      'unit': 'kg',
      'quantity': 10.0,
      'unitCost': 100.0,
      'minimum': 1.0,
    }, actor: 'test');
  });

  tearDown(() async {
    await database.close();
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  Map<String, Object?> legacyJson(Map<String, Object?> current) {
    final records = (current['records'] as List)
        .map(
          (row) => {
            ...Map<String, Object?>.from(row as Map),
            if (row['module'] == 'inventory')
              'payload': jsonEncode({
                ...jsonDecode(row['payload'] as String) as Map<String, dynamic>,
                'category': 'Harina',
              }),
          },
        )
        .toList();
    return {...current, 'records': records}..removeWhere(
      (key, _) => [
        'schemaVersion',
        'ipbBalances',
        'ipbMovements',
        'ipbBom',
      ].contains(key),
    );
  }

  test(
    'preflight detecta copias JSON antiguas y migra sin perder datos',
    () async {
      final legacy = legacyJson(await repository.exportData());
      final report = await repository.preflightJsonBackup(legacy);

      expect(report.verdict, BackupVerdict.needsMigration);
      expect(report.sourceSchemaVersion, 1);
      expect(report.migrationSteps.join(' '), contains('v1 → v2'));
      expect(report.warnings.join(' '), contains('tablas auxiliares antiguas'));

      final safety = await repository.importData(legacy);
      expect(await safety.exists(), isTrue);
      expect(await safety.length(), greaterThan(0));

      final restored = await repository.list('inventory');
      expect(restored, hasLength(1));
      expect(restored.single['name'], 'Harina actual');
      expect(restored.single['category'], 'Harina');

      final settings = await database.database.query('settings');
      expect(
        settings.map((row) => row['key']),
        containsAll(['setup_completed', 'ipb_enabled']),
      );

      // Una segunda importación de la misma copia no duplica ni altera nada.
      await repository.importData(legacy);
      expect(await repository.list('inventory'), hasLength(1));
    },
  );

  test('rellena columnas nuevas faltantes sin perder los registros', () async {
    final backup = await repository.exportData();
    final records = (backup['records'] as List).map((row) {
      final legacyRow = Map<String, Object?>.from(row as Map)
        ..remove('title')
        ..remove('created_at')
        ..remove('updated_at');
      return legacyRow;
    }).toList();
    final legacy = {...backup, 'records': records};
    final report = await repository.preflightJsonBackup(legacy);

    expect(report.canRestore, isTrue);
    expect(report.verdict, BackupVerdict.needsMigration);
    expect(
      report.columnNotes['records']!.join(' '),
      contains('valores seguros'),
    );

    await repository.importData(legacy);
    final restored = await repository.list('inventory');
    final storedRecord = (await database.database.query(
      'records',
      where: 'module = ?',
      whereArgs: ['inventory'],
    )).single;
    expect(restored, hasLength(1));
    expect(restored.single['name'], 'Harina actual');
    expect(restored.single['title'], 'Harina actual');
    expect(storedRecord['created_at'], isNotNull);
    expect(storedRecord['updated_at'], isNotNull);
  });

  test('crea tablas de módulos ausentes y conserva los registros', () async {
    await database.database.insert('users', {
      'id': 'local-user',
      'name': 'Usuario local',
      'role': 'Propietario',
      'salt': 'local-salt',
      'password_hash': 'local-hash',
      'created_at': '2025-01-01T00:00:00.000Z',
    });
    await database.database.insert('settings', {
      'key': 'local_preference',
      'value': 'preserve',
    });
    final backup = await repository.exportData();
    final legacy = Map<String, Object?>.from(backup)
      ..remove('users')
      ..remove('audit')
      ..remove('distributions')
      ..remove('settings');
    final report = await repository.preflightJsonBackup(legacy);

    expect(report.canRestore, isTrue);
    expect(report.verdict, BackupVerdict.needsMigration);
    expect(report.missingTables, containsAll(['users', 'audit_log']));

    await repository.importData(legacy);
    expect(
      (await repository.list('inventory')).single['name'],
      'Harina actual',
    );
    final users = await database.database.query('users');
    expect(users.single['id'], 'local-user');
    final settings = await database.database.query('settings');
    expect(
      settings.map((row) => row['key']),
      containsAll(['local_preference', 'setup_completed', 'schema_version']),
    );
    expect(
      settings.singleWhere((row) => row['key'] == 'local_preference')['value'],
      'preserve',
    );
  });

  test(
    'migra SQLite con tablas nuevas ausentes sin borrar registros',
    () async {
      await database.database.insert('users', {
        'id': 'local-user',
        'name': 'Usuario local',
        'role': 'Propietario',
        'salt': 'local-salt',
        'password_hash': 'local-hash',
        'created_at': '2025-01-01T00:00:00.000Z',
      });
      await database.database.insert('settings', {
        'key': 'local_preference',
        'value': 'preserve',
      });
      final sourcePath = p.join(directory.path, 'unconfigured-legacy.db');
      final source = await databaseFactoryFfi.openDatabase(
        sourcePath,
        options: OpenDatabaseOptions(version: 1),
      );
      await SchemaContract.createCoreSchema(source);
      for (final table in ['users', 'audit_log', 'distributions', 'settings']) {
        await source.execute('DROP TABLE $table');
      }
      await source.insert('records', {
        'id': 'legacy-record',
        'module': 'inventory',
        'title': 'Harina importada',
        'payload': jsonEncode({
          'name': 'Harina importada',
          'quantity': 8.0,
          'category': 'Insumo',
        }),
        'created_at': '2025-01-01T00:00:00.000Z',
        'updated_at': '2025-01-01T00:00:00.000Z',
      });
      await source.close();

      final report = await repository.preflightSqliteBackup(sourcePath);
      expect(report.canRestore, isTrue);
      expect(report.missingTables, containsAll(['users', 'audit_log']));

      await repository.importSqliteDatabase(sourcePath);
      final restored = (await repository.list('inventory')).single;
      expect(restored['name'], 'Harina importada');
      expect(restored['category'], 'Insumo');
      final users = await database.database.query('users');
      expect(users.single['id'], 'local-user');
      final settings = await database.database.query('settings');
      expect(
        settings.map((row) => row['key']),
        containsAll(['local_preference', 'setup_completed', 'schema_version']),
      );
      expect(
        settings.singleWhere(
          (row) => row['key'] == 'local_preference',
        )['value'],
        'preserve',
      );
    },
  );

  test(
    'copias de una versión superior se rechazan sin tocar la base',
    () async {
      final future = {
        ...await repository.exportData(),
        'schemaVersion': SchemaContract.currentVersion + 1,
      };
      final report = await repository.preflightJsonBackup(future);
      expect(report.verdict, BackupVerdict.incompatible);
      expect(report.canRestore, isFalse);

      await expectLater(
        repository.importData(future),
        throwsA(isA<FormatException>()),
      );
      expect(await repository.list('inventory'), hasLength(1));
    },
  );

  test('una copia antigua conserva el historial IPB del dispositivo', () async {
    final now = DateTime.now().toUtc().toIso8601String();
    await database.database.insert('ipb_movements', {
      'id': 'mov-historico',
      'movement_key': 'mov-historico',
      'item_type': 'inventory',
      'item_id': 'item-1',
      'item_name': 'Harina',
      'direction': 'in',
      'quantity': 1.0,
      'unit_cost': 10.0,
      'total_cost': 10.0,
      'currency': 'CUP',
      'base_amount': 10.0,
      'balance_after': 1.0,
      'average_cost_after': 10.0,
      'module': 'purchases',
      'record_id': 'old-record',
      'reason': 'Compra',
      'actor': 'test',
      'happened_at': now,
      'created_at': now,
    });

    await repository.importData(legacyJson(await repository.exportData()));

    final movements = await database.database.query('ipb_movements');
    expect(movements, hasLength(1));
    expect(movements.single['id'], 'mov-historico');
  });

  test('el respaldo actual incluye esquema e historial IPB', () async {
    final backup = await repository.exportData();
    expect(backup['schemaVersion'], SchemaContract.currentVersion);
    expect(backup['ipbBalances'], isA<List>());
    expect(backup['ipbMovements'], isA<List>());
    expect(backup['ipbBom'], isA<List>());
  });

  test(
    'un respaldo sqlite sin tablas IPB no borra el historial actual',
    () async {
      final sourcePath = p.join(directory.path, 'legacy-no-ipb.db');
      final source = await databaseFactoryFfi.openDatabase(
        sourcePath,
        options: OpenDatabaseOptions(version: 1),
      );
      await SchemaContract.createCoreSchema(source);
      await source.close();

      final now = DateTime.now().toUtc().toIso8601String();
      await database.database.insert('ipb_movements', {
        'id': 'mov-legacy',
        'movement_key': 'mov-legacy',
        'item_type': 'inventory',
        'item_id': 'item-1',
        'item_name': 'Harina',
        'direction': 'in',
        'quantity': 1.0,
        'unit_cost': 10.0,
        'total_cost': 10.0,
        'currency': 'CUP',
        'base_amount': 10.0,
        'balance_after': 1.0,
        'average_cost_after': 10.0,
        'module': 'purchases',
        'record_id': 'old-record',
        'reason': 'Compra',
        'actor': 'test',
        'happened_at': now,
        'created_at': now,
      });

      final report = await repository.preflightSqliteBackup(sourcePath);
      expect(
        report.warnings.join(' '),
        contains('se conservará el historial actual'),
      );

      await repository.importSqliteDatabase(sourcePath);
      final movements = await database.database.query('ipb_movements');
      expect(movements, hasLength(1));
      expect(movements.single['id'], 'mov-legacy');
    },
  );

  test('SQLite con columnas reordenadas se importa por nombre', () async {
    final sourcePath = p.join(directory.path, 'reordered.db');
    final source = await databaseFactoryFfi.openDatabase(
      sourcePath,
      options: OpenDatabaseOptions(version: 1),
    );
    await SchemaContract.createCoreSchema(source);
    await source.execute('DROP TABLE records');
    await source.execute('''
      CREATE TABLE records (
        updated_at TEXT NOT NULL,
        id TEXT PRIMARY KEY,
        module TEXT NOT NULL,
        title TEXT NOT NULL,
        payload TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');
    await source.execute('PRAGMA user_version = 3');
    await source.insert('records', {
      'id': 'reordered-1',
      'module': 'inventory',
      'title': 'Harina reordenada',
      'payload': jsonEncode({'name': 'Harina reordenada', 'quantity': 7.0}),
      'created_at': '2026-11-20T00:00:00.000Z',
      'updated_at': '2026-11-20T00:00:00.000Z',
    });
    await source.close();

    final report = await repository.preflightSqliteBackup(sourcePath);
    expect(report.verdict, BackupVerdict.needsMigration);
    expect(report.columnNotes['records']!.join(' '), contains('Orden'));

    await repository.importSqliteDatabase(sourcePath);
    final restored = await repository.list('inventory');
    expect(restored, hasLength(1));
    expect(restored.single['title'], 'Harina reordenada');
    expect(restored.single['name'], 'Harina reordenada');
    expect(restored.single['quantity'], 7.0);
  });

  test('SQLite antiguo agrega columnas nuevas y conserva sus datos', () async {
    final sourcePath = p.join(directory.path, 'legacy.sqlite3');
    final source = await databaseFactoryFfi.openDatabase(
      sourcePath,
      options: OpenDatabaseOptions(version: 1),
    );
    await source.execute('''
      CREATE TABLE records (
        id TEXT PRIMARY KEY,
        module TEXT NOT NULL,
        payload TEXT NOT NULL
      )
    ''');
    await source.insert('records', {
      'id': 'legacy-record',
      'module': 'inventory',
      'payload': jsonEncode({'name': 'Harina importada', 'quantity': 8.0}),
    });
    await source.close();

    final report = await repository.preflightSqliteBackup(sourcePath);
    expect(report.canRestore, isTrue);
    expect(report.verdict, BackupVerdict.needsMigration);
    expect(
      report.missingColumns['records'],
      containsAll(['title', 'created_at', 'updated_at']),
    );

    await repository.importSqliteDatabase(sourcePath);
    final restored = (await repository.list('inventory')).single;
    final storedRecord = (await database.database.query(
      'records',
      where: 'id = ?',
      whereArgs: ['legacy-record'],
    )).single;
    expect(restored['id'], 'legacy-record');
    expect(restored['name'], 'Harina importada');
    expect(restored['title'], 'Harina importada');
    expect(storedRecord['created_at'], isNotNull);
    expect(storedRecord['updated_at'], isNotNull);
  });

  test('SQLite sin tablas obligatorias se rechaza sin borrar datos', () async {
    final sourcePath = p.join(directory.path, 'incomplete.db');
    final source = await databaseFactoryFfi.openDatabase(
      sourcePath,
      options: OpenDatabaseOptions(version: 1),
    );
    await SchemaContract.createCoreSchema(source);
    await source.execute('DROP TABLE records');
    await source.execute('PRAGMA user_version = 3');
    await source.close();

    final report = await repository.preflightSqliteBackup(sourcePath);
    expect(report.verdict, BackupVerdict.incompatible);
    expect(report.missingTables, contains('records'));

    await expectLater(
      repository.importSqliteDatabase(sourcePath),
      throwsA(isA<FormatException>()),
    );
    expect(await repository.list('inventory'), hasLength(1));
  });

  test('createPreRestoreSafetyBackup genera un archivo verificable', () async {
    final safety = await repository.createPreRestoreSafetyBackup();
    expect(await safety.exists(), isTrue);
    expect(await safety.length(), greaterThan(0));
    expect(p.extension(safety.path), isIn(['.db', '.json']));
  });
}
