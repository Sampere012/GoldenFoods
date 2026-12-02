import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:golden_foods_control/core/data/app_database.dart';
import 'package:golden_foods_control/core/data/business_repository.dart';

void main() {
  late AppDatabase database;
  late BusinessRepository repository;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    database = await AppDatabase.openForTesting(databaseFactoryFfi);
    repository = BusinessRepository(database);
  });

  tearDown(() => database.close());

  group('Conservación de campos heredados en inventory', () {
    test('la migración conserva category en el payload antiguo', () async {
      final directory = await Directory.systemTemp.createTemp(
        'golden-foods-category-migration',
      );
      final path = '${directory.path}/legacy.db';
      final legacyDatabase = await AppDatabase.openAtForTesting(
        databaseFactoryFfi,
        path,
      );
      AppDatabase? migratedDatabase;
      try {
        await legacyDatabase.database.insert('records', {
          'id': 'legacy-inventory',
          'module': 'inventory',
          'title': 'Insumo legado',
          'payload': jsonEncode({
            'name': 'Insumo legado',
            'category': 'Insumo',
            'unit': 'kg',
            'quantity': 1.0,
          }),
          'created_at': '2026-11-19T00:00:00.000Z',
          'updated_at': '2026-11-19T00:00:00.000Z',
        });
        await legacyDatabase.database.execute('PRAGMA user_version = 1');
        await legacyDatabase.close();

        migratedDatabase = await AppDatabase.openAtForTesting(
          databaseFactoryFfi,
          path,
        );
        final rows = await migratedDatabase.database.query(
          'records',
          columns: ['payload'],
          where: 'id = ?',
          whereArgs: ['legacy-inventory'],
        );
        final payload = jsonDecode(rows.single['payload']! as String);
        expect(payload['category'], 'Insumo');
      } finally {
        await legacyDatabase.close();
        await migratedDatabase?.close();
        await directory.delete(recursive: true);
      }
    });

    test('conserva category al crear y editar un insumo antiguo', () async {
      final record = await repository.createRecord('inventory', {
        'name': 'Insumo legado',
        'category': 'Insumo',
        'unit': 'kg',
        'quantity': 4.0,
        'unitCost': 20.0,
      }, actor: 'Ernesto');

      expect(record['category'], 'Insumo');
      final raw = await database.database.query(
        'records',
        columns: ['payload'],
        where: 'id = ?',
        whereArgs: [record['id']],
      );
      expect(raw.single['payload'], contains('"category":"Insumo"'));

      await repository.updateRecord(record['id']! as String, 'inventory', {
        'name': 'Insumo legado actualizado',
        'unit': 'kg',
        'quantity': 5.0,
        'unitCost': 20.0,
      }, actor: 'Ernesto');
      final updated = await repository.findByTitle(
        'inventory',
        'Insumo legado actualizado',
      );
      expect(updated!['category'], 'Insumo');
    });

    test(
      'insertar insumo en inventory sin campo category funciona correctamente',
      () async {
        final record = await repository.createRecord('inventory', {
          'name': 'Harina de prueba',
          'unit': 'kg',
          'quantity': 20.0,
          'unitCost': 100.0,
          'minimum': 5.0,
          'supplier': 'Proveedor test',
          'date': '2026-11-19',
          'notes': 'Sin campo category',
        }, actor: 'Ernesto');

        expect(record['name'], 'Harina de prueba');
        expect(record['quantity'], 20.0);
        expect(record['unit'], 'kg');
        // No debe tener category o si la tiene, no afecta
        expect(record['category'], isNull);
      },
    );

    test(
      'listar inventory sin campo category muestra todos los registros',
      () async {
        await repository.createRecord('inventory', {
          'name': 'Azúcar test',
          'unit': 'kg',
          'quantity': 10.0,
          'unitCost': 120.0,
          'minimum': 2.0,
        }, actor: 'Ernesto');
        await repository.createRecord('inventory', {
          'name': 'Sal test',
          'unit': 'kg',
          'quantity': 5.0,
          'unitCost': 50.0,
          'minimum': 1.0,
        }, actor: 'Ernesto');

        final records = await repository.list('inventory');
        expect(records.length, 2);
        expect(records.any((r) => r['name'] == 'Azúcar test'), isTrue);
        expect(records.any((r) => r['name'] == 'Sal test'), isTrue);
      },
    );

    test(
      'findByTitle en inventory sin category funciona correctamente',
      () async {
        await repository.createRecord('inventory', {
          'name': 'Mantequilla test',
          'unit': 'kg',
          'quantity': 8.0,
          'unitCost': 400.0,
          'minimum': 2.0,
        }, actor: 'Ernesto');

        final record = await repository.findByTitle(
          'inventory',
          'Mantequilla test',
        );
        expect(record, isNotNull);
        expect(record!['quantity'], 8.0);
        expect(record['unit'], 'kg');
      },
    );

    test(
      'crear compra que crea inventario automáticamente sin category',
      () async {
        await repository.createPurchase({
          'itemName': 'Harina nueva',
          'quantity': 15.0,
          'unitCost': 90.0,
          'paidAmount': 1350.0,
          'date': '2026-11-19',
        }, actor: 'Ernesto');

        final inventory = await repository.findByTitle(
          'inventory',
          'Harina nueva',
        );
        expect(inventory, isNotNull);
        expect(inventory!['quantity'], 15.0);
        expect(inventory['unitCost'], 90.0);
        expect(inventory['category'], isNull);
      },
    );

    test(
      'crear compra que actualiza inventario existente sin category',
      () async {
        await repository.createRecord('inventory', {
          'name': 'Azúcar existente',
          'unit': 'kg',
          'quantity': 10.0,
          'unitCost': 100.0,
          'minimum': 2.0,
        }, actor: 'Ernesto');

        await repository.createPurchase({
          'itemName': 'Azúcar existente',
          'quantity': 5.0,
          'unit': 'kg',
          'unitCost': 110.0,
          'paidAmount': 550.0,
          'date': '2026-11-19',
        }, actor: 'Ernesto');

        final inventory = await repository.findByTitle(
          'inventory',
          'Azúcar existente',
        );
        expect(inventory!['quantity'], 15.0);
        expect(inventory['unitCost'], 110.0);
      },
    );

    test('producción crea finished_products sin campo category', () async {
      await repository.createRecord('inventory', {
        'name': 'Harina prod',
        'unit': 'kg',
        'quantity': 50.0,
        'unitCost': 100.0,
        'minimum': 5.0,
      }, actor: 'Ernesto');
      await repository.createRecord('products', {
        'name': 'Pan test',
        'yieldCount': 10.0,
        'sellingPrice': 200.0,
        'recipe': '[{"name":"Harina prod","quantity":2}]',
      }, actor: 'Ernesto');

      await repository.openCash(amount: 10000, actor: 'Ernesto');

      final result = await repository.createProduction({
        'productName': 'Pan test',
        'quantity': 10.0,
        'lost': 0.0,
        'date': '2026-11-19',
      }, actor: 'Ernesto');

      expect(result['goodQuantity'], 10.0);
      final production = (await repository.list('production')).single;
      final consumed =
          (production['consumption']! as List).single as Map<String, Object?>;
      expect(consumed['quantity'], 2.0);
      expect(consumed['unit'], 'kg');
      expect(consumed['remaining'], 48.0);

      final finished = await repository.findByTitle(
        'finished_products',
        'Pan test',
      );
      expect(finished, isNotNull);
      expect(finished!['quantity'], 10.0);
      // El campo category no debe estar presente
      expect(finished['category'], isNull);

      // Verificar que el inventario se descontó
      final inventory = await repository.findByTitle(
        'inventory',
        'Harina prod',
      );
      expect(inventory!['quantity'], 48.0);
    });

    test('stock bajo se detecta correctamente sin category', () async {
      await repository.createRecord('inventory', {
        'name': 'Insumo bajo',
        'unit': 'kg',
        'quantity': 2.0,
        'unitCost': 100.0,
        'minimum': 5.0,
      }, actor: 'Ernesto');
      await repository.createRecord('inventory', {
        'name': 'Insumo normal',
        'unit': 'kg',
        'quantity': 20.0,
        'unitCost': 100.0,
        'minimum': 5.0,
      }, actor: 'Ernesto');

      final lowStock = await repository.lowStockCount();
      expect(lowStock, 1);
    });
  });

  group('Backup y restore sin campo category', () {
    test('exportData incluye registros de inventory sin category', () async {
      await repository.createRecord('inventory', {
        'name': 'Harina backup',
        'unit': 'kg',
        'quantity': 30.0,
        'unitCost': 85.0,
        'minimum': 5.0,
      }, actor: 'Ernesto');

      final data = await repository.exportData();
      expect(data['format'], 'golden-foods-backup');
      expect(data['records'], isNotEmpty);

      final records = data['records'] as List;
      final inventoryRecords = records
          .whereType<Map<String, dynamic>>()
          .where((r) => r['module'] == 'inventory')
          .toList();
      expect(inventoryRecords.isNotEmpty, isTrue);
    });

    test('importData restaura registros de inventory sin category', () async {
      await repository.createRecord('inventory', {
        'name': 'Harina restore',
        'unit': 'kg',
        'quantity': 25.0,
        'unitCost': 90.0,
        'minimum': 5.0,
      }, actor: 'Ernesto');

      final backup = await repository.exportData();

      // Ajustar stock a cero para poder eliminar
      await repository.updateRecord(
        (await repository.list('inventory')).first['id']! as String,
        'inventory',
        {
          'name': 'Harina restore',
          'unit': 'kg',
          'quantity': 0.0,
          'unitCost': 90.0,
          'minimum': 5.0,
        },
        actor: 'Ernesto',
      );
      await repository.deleteRecord(
        (await repository.list('inventory')).first['id']! as String,
        'inventory',
        actor: 'Ernesto',
      );
      expect(await repository.count('inventory'), 0);

      // Restaurar
      await repository.importData(backup);
      expect(await repository.count('inventory'), 1);

      final restored = await repository.findByTitle(
        'inventory',
        'Harina restore',
      );
      expect(restored, isNotNull);
      expect(restored!['quantity'], 25.0);
    });

    test('export e import SQLite conserva inventory sin category', () async {
      final directory = await Directory.systemTemp.createTemp(
        'golden-foods-test',
      );
      final backupFile = File('${directory.path}/backup.db');
      final sourceDatabase = await AppDatabase.openAtForTesting(
        databaseFactoryFfi,
        '${directory.path}/source.db',
      );
      final sourceRepository = BusinessRepository(sourceDatabase);

      await sourceRepository.createRecord('inventory', {
        'name': 'Harina sqlite',
        'unit': 'kg',
        'quantity': 40.0,
        'unitCost': 80.0,
        'minimum': 5.0,
      }, actor: 'Ernesto');
      await sourceRepository.exportSqliteDatabase(backupFile);
      await sourceDatabase.close();

      final targetDatabase = await AppDatabase.openAtForTesting(
        databaseFactoryFfi,
        '${directory.path}/target.db',
      );
      final targetRepository = BusinessRepository(targetDatabase);
      await targetRepository.importSqliteDatabase(backupFile.path);

      final records = await targetRepository.list('inventory');
      expect(records, hasLength(1));
      expect(records.first['name'], 'Harina sqlite');
      expect(records.first['quantity'], 40.0);

      await targetDatabase.close();
      await directory.delete(recursive: true);
    });
  });

  group('seedSampleData sin campo category', () {
    test('seedSampleData crea inventory sin campo category', () async {
      await repository.seedSampleData(actor: 'Ernesto');

      final inventarios = await repository.list('inventory');
      expect(inventarios.length, greaterThan(0));

      // Verificar que ningún insumo tiene category
      for (final item in inventarios) {
        expect(
          item['category'],
          isNull,
          reason: 'El insumo "${item['name']}" no debería tener campo category',
        );
      }

      // Verificar que los insumos clave existen
      expect(inventarios.any((r) => r['name'] == 'Harina de trigo'), isTrue);
      expect(inventarios.any((r) => r['name'] == 'Azúcar blanca'), isTrue);
      expect(inventarios.any((r) => r['name'] == 'Mantequilla'), isTrue);
    });

    test('seedSampleData crea finished_products sin campo category', () async {
      await repository.seedSampleData(actor: 'Ernesto');

      final finished = await repository.list('finished_products');
      expect(finished.length, greaterThan(0));

      // Verificar que ningún producto terminado tiene category
      for (final item in finished) {
        expect(
          item['category'],
          isNull,
          reason:
              'El producto "${item['name']}" no debería tener campo category',
        );
      }

      // Verificar que los productos clave existen
      expect(finished.any((r) => r['name'] == 'Pan de mantequilla'), isTrue);
      expect(finished.any((r) => r['name'] == 'Torta de chocolate'), isTrue);
    });

    test('seedSampleData permite producción sin category', () async {
      await repository.seedSampleData(actor: 'Ernesto');
      await repository.openCash(amount: 50000, actor: 'Ernesto');

      // Verificar que se puede producir con los datos de ejemplo
      final result = await repository.createProduction({
        'productName': 'Pan de mantequilla',
        'quantity': 20.0,
        'lost': 0.0,
        'date': '2026-11-19',
      }, actor: 'Ernesto');

      expect(result['goodQuantity'], 20.0);

      // Verificar que el inventario se descontó
      final harina = await repository.findByTitle(
        'inventory',
        'Harina de trigo',
      );
      expect(harina, isNotNull);
      // 50kg inicial - 2kg receta = 48kg
      expect(harina!['quantity'], 48.0);
    });
  });

  group('Cash module category no afectado', () {
    test('la apertura de caja crea sesión correctamente', () async {
      await repository.openCash(amount: 10000, actor: 'Ernesto');

      final session = await repository.activeCashSession();
      expect(session, isNotNull);
      expect(session!['openingAmount'], 10000);
      expect(session['status'], 'Abierta');
    });

    test('la compra registra movimiento de caja con category', () async {
      await repository.openCash(amount: 10000, actor: 'Ernesto');

      await repository.createPurchase({
        'itemName': 'Insumo cash test',
        'quantity': 5.0,
        'unit': 'kg',
        'unitCost': 100.0,
        'paidAmount': 500.0,
        'date': '2026-11-19',
      }, actor: 'Ernesto');

      final cashRecords = await repository.list('cash');
      // Debería haber al menos el movimiento de la compra
      expect(cashRecords.isNotEmpty, isTrue);

      // El movimiento de compra debe tener category 'Compra de inventario'
      final compra = cashRecords.where((r) {
        final notes = r['notes'] as String? ?? '';
        return notes.contains('Pago registrado desde la compra');
      }).toList();
      expect(compra.isNotEmpty, isTrue);
      if (compra.isNotEmpty) {
        expect(compra.first['category'], 'Compra de inventario');
      }
    });
  });
}
