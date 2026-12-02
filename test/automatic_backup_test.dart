import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:golden_foods_control/core/data/app_database.dart';
import 'package:golden_foods_control/core/data/business_repository.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('el respaldo automático es SQLite .db y se puede restaurar', () async {
    final directory = await Directory.systemTemp.createTemp('gf_autobackup_');
    final database = await AppDatabase.openAtForTesting(
      databaseFactoryFfi,
      p.join(directory.path, 'golden_foods.db'),
    );
    final repository = BusinessRepository(database);
    addTearDown(() async {
      await database.close();
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });

    await repository.createRecord('customers', const {
      'name': 'Cliente respaldo',
      'phone': '555',
    }, actor: 'test');

    final backup = await repository.writeAutomaticBackup();

    expect(p.extension(backup.path), '.db');
    expect(await backup.exists(), isTrue);
    final bytes = await backup.readAsBytes();
    expect(String.fromCharCodes(bytes.take(16)), 'SQLite format 3\u0000');

    final backups = await repository.listBackups();
    final stored = backups.where((item) => item.path == backup.path).toList();
    expect(stored, hasLength(1));
    expect(stored.single.kind, 'db');

    final report = await repository.preflightSqliteBackup(backup.path);
    expect(report.canRestore, isTrue);
  });
}
