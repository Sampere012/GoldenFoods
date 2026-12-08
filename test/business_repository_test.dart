import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:golden_foods_control/core/data/app_database.dart';
import 'package:golden_foods_control/core/data/business_repository.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late BusinessRepository repo;

  setUpAll(() {
    // Inicializa el FFI para usar SQLite en tests de escritorio
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    // Cada test usa un path único para evitar que los datos persistan entre tests
    final uniquePath = 'test_db_${DateTime.now().millisecondsSinceEpoch}.db';
    final db = await AppDatabase.openAtForTesting(
      databaseFactoryFfi,
      uniquePath,
    );
    repo = BusinessRepository(db);
  });

  group('BusinessRepository – createPurchase', () {
    test('crea un insumo nuevo y registra la compra', () async {
      await repo.createPurchase({
        'itemName': 'Harina de trigo',
        'quantity': 10,
        'unitCost': 50.0,
        'paidAmount': 500.0,
        'date': '2024-01-01',
        'paymentMethod': 'Efectivo',
      }, actor: 'test');

      final inventory = await repo.list('inventory');
      expect(inventory, hasLength(1));
      expect(inventory[0]['name'], 'Harina de trigo');
      expect(inventory[0]['quantity'], 10);
      expect(inventory[0]['unitCost'], 50.0);

      final purchases = await repo.list('purchases');
      expect(purchases, hasLength(1));
      expect(purchases[0]['itemName'], 'Harina de trigo');
      expect(purchases[0]['quantity'], 10);
    });

    test('actualiza el inventario al comprar un insumo existente', () async {
      // Crear insumo primero
      await repo.createRecord('inventory', {
        'name': 'Azúcar',
        'unit': 'kg',
        'quantity': 5,
        'unitCost': 40.0,
        'minimum': 2,
      }, actor: 'test');

      // Comprar más
      await repo.createPurchase({
        'itemName': 'Azúcar',
        'quantity': 15,
        'unitCost': 40.0,
        'paidAmount': 600.0,
        'date': '2024-01-02',
        'paymentMethod': 'Efectivo',
      }, actor: 'test');

      final inventory = await repo.list('inventory');
      expect(inventory, hasLength(1));
      expect(inventory[0]['quantity'], 20); // 5 + 15
    });

    test('permite paidAmount en 0 (no pagado aún)', () async {
      await repo.createPurchase({
        'itemName': 'Sal',
        'quantity': 8,
        'unitCost': 30.0,
        'paidAmount': 0,
        'date': '2024-01-03',
        'paymentMethod': 'Efectivo',
      }, actor: 'test');

      final purchases = await repo.list('purchases');
      expect(purchases, hasLength(1));
      expect(purchases[0]['paidAmount'], 0);

      // Verificar que no se registró gasto en caja
      final cash = await repo.list('cash');
      expect(cash, isEmpty);
    });

    test('permite paidAmount parcial (menos que el total)', () async {
      await repo.createPurchase({
        'itemName': 'Aceite',
        'quantity': 10,
        'unitCost': 100.0,
        'paidAmount': 300.0, // Total es 1000, paga 300
        'date': '2024-01-04',
        'paymentMethod': 'Efectivo',
      }, actor: 'test');

      final purchases = await repo.list('purchases');
      expect(purchases, hasLength(1));
      expect(purchases[0]['paidAmount'], 300.0);
    });

    test('lanza error si paidAmount supera el total (insumo nuevo)', () async {
      // Insumo nuevo: paidAmount (200) > quantity*unitCost (5*20=100)
      expect(
        () async => await repo.createPurchase({
          'itemName': 'Levadura',
          'quantity': 5,
          'unitCost': 20.0,
          'paidAmount': 200.0,
          'date': '2024-01-05',
          'paymentMethod': 'Efectivo',
        }, actor: 'test'),
        throwsA(isA<ArgumentError>()),
      );
    });

    test(
      'lanza error si paidAmount supera el total (insumo existente)',
      () async {
        // Crear insumo primero
        await repo.createRecord('inventory', {
          'name': 'Levadura',
          'unit': 'kg',
          'quantity': 10,
          'unitCost': 20.0,
          'minimum': 2,
        }, actor: 'test');

        // Intentar comprar con paidAmount > total
        expect(
          () async => await repo.createPurchase({
            'itemName': 'Levadura',
            'quantity': 5,
            'unitCost': 20.0,
            'paidAmount': 200.0, // Total es 100, intenta pagar 200
            'date': '2024-01-05',
            'paymentMethod': 'Efectivo',
          }, actor: 'test'),
          throwsA(isA<ArgumentError>()),
        );
      },
    );

    test('lanza error si cantidad es 0 o negativa', () async {
      expect(
        () async => await repo.createPurchase({
          'itemName': 'Harina',
          'quantity': 0,
          'unitCost': 50.0,
          'paidAmount': 0,
          'date': '2024-01-06',
          'paymentMethod': 'Efectivo',
        }, actor: 'test'),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('lanza error si paidAmount es negativo', () async {
      expect(
        () async => await repo.createPurchase({
          'itemName': 'Harina',
          'quantity': 10,
          'unitCost': 50.0,
          'paidAmount': -100,
          'date': '2024-01-06',
          'paymentMethod': 'Efectivo',
        }, actor: 'test'),
        throwsA(isA<ArgumentError>()),
      );
    });

    test(
      'usa el costo del inventario si unitCost es 0 en insumo existente',
      () async {
        // Crear insumo con costo
        await repo.createRecord('inventory', {
          'name': 'Huevos',
          'unit': 'unidad',
          'quantity': 30,
          'unitCost': 5.0,
          'minimum': 10,
        }, actor: 'test');

        // Comprar sin indicar unitCost (debería tomar el del inventario)
        await repo.createPurchase({
          'itemName': 'Huevos',
          'quantity': 20,
          'unitCost': 0, // Se toma del inventario
          'paidAmount': 100.0,
          'date': '2024-01-07',
          'paymentMethod': 'Efectivo',
        }, actor: 'test');

        final inventory = await repo.list('inventory');
        expect(inventory, hasLength(1));
        expect(inventory[0]['quantity'], 50); // 30 + 20
        expect(inventory[0]['unitCost'], 5.0);
      },
    );
  });

  group('BusinessRepository – createRecord inventory', () {
    test('crea un insumo con quantity en 0', () async {
      await repo.createRecord('inventory', {
        'name': 'Insumo vacío',
        'unit': 'kg',
        'quantity': 0,
        'unitCost': 25.0,
        'minimum': 5,
      }, actor: 'test');

      final inventory = await repo.list('inventory');
      expect(inventory, hasLength(1));
      expect(inventory[0]['quantity'], 0);
    });

    test('crea un insumo con stock mínimo', () async {
      await repo.createRecord('inventory', {
        'name': 'Insumo con mínimo',
        'unit': 'litro',
        'quantity': 3,
        'unitCost': 60.0,
        'minimum': 10,
      }, actor: 'test');

      final inventory = await repo.list('inventory');
      expect(inventory, hasLength(1));
      expect(inventory[0]['minimum'], 10);
      expect(inventory[0]['quantity'], 3);
    });
  });

  group('BusinessRepository – lowStockCount', () {
    test('detecta productos con stock bajo', () async {
      // Insumo con stock por debajo del mínimo
      await repo.createRecord('inventory', {
        'name': 'Bajo stock',
        'unit': 'kg',
        'quantity': 2,
        'unitCost': 30.0,
        'minimum': 10,
      }, actor: 'test');

      // Insumo con stock suficiente
      await repo.createRecord('inventory', {
        'name': 'Stock OK',
        'unit': 'kg',
        'quantity': 50,
        'unitCost': 20.0,
        'minimum': 10,
      }, actor: 'test');

      final count = await repo.lowStockCount();
      expect(count, 1);
    });

    test('no reporta stock bajo si minimum es 0', () async {
      await repo.createRecord('inventory', {
        'name': 'Sin mínimo',
        'unit': 'kg',
        'quantity': 0,
        'unitCost': 15.0,
        'minimum': 0,
      }, actor: 'test');

      final count = await repo.lowStockCount();
      expect(count, 0);
    });
  });

  group('BusinessRepository – producción y stock mínimo', () {
    Future<void> prepareBread() async {
      await repo.createRecord('inventory', {
        'name': 'Harina',
        'unit': 'kg',
        'unitCost': 10.0,
        'minimum': 0,
      }, actor: 'test');
      await repo.createPurchase({
        'itemName': 'Harina',
        'quantity': 40,
        'unitCost': 10.0,
        'paidAmount': 400.0,
        'date': '2024-01-10',
        'paymentMethod': 'Efectivo',
      }, actor: 'test');
      await repo.createRecord('products', {
        'name': 'Pan',
        'yieldCount': 10,
        'sellingPrice': 50.0,
        'recipe': '[{"name":"Harina","quantity":10}]',
        'minimum': 0,
      }, actor: 'test');
    }

    test(
      'aplica el mínimo indicado en producción al producto terminado',
      () async {
        await prepareBread();
        await repo.createProduction({
          'productName': 'Pan',
          'quantity': 10,
          'defective': 0,
          'lost': 0,
          'minimum': 12,
          'responsible': 'test',
          'date': '2024-01-10',
        }, actor: 'test');

        final finished = await repo.list('finished_products');
        expect(finished, hasLength(1));
        expect(finished.single['quantity'], 10);
        expect(finished.single['minimum'], 12);
        expect(await repo.lowStockCount(), 1);
      },
    );

    test('calcula producción y consumo usando cantidad producida', () async {
      await prepareBread();

      await repo.createProduction({
        'productName': 'Pan',
        'quantity': 20,
        'defective': 0,
        'lost': 0,
        'date': '2024-01-11',
      }, actor: 'test');

      final production = (await repo.list('production')).single;
      final inventory = (await repo.list('inventory')).single;
      final usage = await repo.ingredientUsageHistory(
        itemId: inventory['id']! as String,
        itemName: 'Harina',
      );

      expect(production['quantity'], 20);
      expect(production.containsKey('batchCount'), isFalse);
      expect(production.containsKey('yieldCount'), isFalse);
      expect(production['goodQuantity'], 20);
      expect(inventory['quantity'], 20);
      expect(usage, hasLength(1));
      expect(usage.single['quantity'], 20);
      expect(usage.single['batchCount'], isNull);
    });

    test(
      'usa receta por unidad para costo y descuento exacto de insumos',
      () async {
        await repo.createRecord('inventory', {
          'name': 'Chocolate',
          'unit': 'kg',
          'quantity': 10,
          'unitCost': 100.0,
        }, actor: 'test');
        final product = await repo.createRecord('products', {
          'name': 'Trufa',
          'sellingPrice': 80.0,
          'recipe': '[{"name":"Chocolate","quantity":0.25}]',
        }, actor: 'test');

        final costing = await repo.productCost(product);
        expect(costing['unitCost'], 25.0);
        expect((costing['ingredients'] as List).single['quantity'], 0.25);

        await repo.createProduction({
          'productName': 'Trufa',
          'quantity': 8,
          'defective': 0,
          'lost': 0,
          'date': '2024-01-12',
        }, actor: 'test');
        final production = (await repo.list('production')).single;

        expect(production['quantity'], 8.0);
        expect(production.containsKey('batchCount'), isFalse);
        expect(production['totalCost'], 200.0);
        expect(production['unitCost'], 25.0);
        expect((production['consumption'] as List).single['quantity'], 2.0);
        expect((await repo.list('inventory')).single['quantity'], 8.0);
      },
    );

    test(
      'rechaza producción sin stock y no guarda descuentos parciales',
      () async {
        await repo.createRecord('inventory', {
          'name': 'Cacao',
          'unit': 'kg',
          'quantity': 1,
          'unitCost': 50.0,
        }, actor: 'test');
        await repo.createRecord('products', {
          'name': 'Brownie',
          'sellingPrice': 100.0,
          'recipe': '[{"name":"Cacao","quantity":0.2},{"name":"Vainilla","quantity":0.1}]',
        }, actor: 'test');

        await expectLater(
          repo.createProduction({
            'productName': 'Brownie',
            'quantity': 6,
            'defective': 0,
            'lost': 0,
            'date': '2024-01-13',
          }, actor: 'test'),
          throwsA(isA<StateError>()),
        );
        expect((await repo.list('inventory')).single['quantity'], 1);
        expect(await repo.list('production'), isEmpty);
      },
    );

    test(
      'editar producción actualiza el mínimo aunque no cambie la cantidad',
      () async {
        await prepareBread();
        await repo.createProduction({
          'productName': 'Pan',
          'quantity': 10,
          'defective': 0,
          'lost': 0,
          'minimum': 0,
          'responsible': 'test',
          'date': '2024-01-10',
        }, actor: 'test');
        final production = (await repo.list('production')).single;

        await repo.updateRecord(production['id']! as String, 'production', {
          ...production,
          'minimum': 8,
        }, actor: 'test');

        final finished = await repo.list('finished_products');
        expect(finished.single['quantity'], 10);
        expect(finished.single['minimum'], 8);
        expect(await repo.lowStockCount(), 0);
      },
    );

    test('producción usa la foto de la receta y refleja sus cambios', () async {
      await prepareBread();
      final product = await repo.findByTitle('products', 'Pan');
      final firstImage = base64Encode(const [1, 2, 3]);
      final secondImage = base64Encode(const [4, 5, 6]);

      await repo.updateRecord(product!['id']! as String, 'products', {
        ...product,
        'imageData': firstImage,
      }, actor: 'test');

      await repo.createProduction({
        'productName': 'Pan',
        'quantity': 10,
        'defective': 0,
        'lost': 0,
        'date': '2024-01-10',
      }, actor: 'test');

      final production = (await repo.list('production')).single;
      final finished = (await repo.list('finished_products')).single;
      expect(production['imageData'], firstImage);
      expect(finished['imageData'], firstImage);

      // Al cambiar la foto de la receta, producción y VShop deben ver la
      // nueva imagen sin volver a producir.
      await repo.updateRecord(product['id']! as String, 'products', {
        ...product,
        'imageData': secondImage,
      }, actor: 'test');

      expect((await repo.list('production')).single['imageData'], secondImage);
      expect(
        (await repo.list('finished_products')).single['imageData'],
        secondImage,
      );
    });
  });

  group('BusinessRepository – corte automático de dividendos', () {
    Future<void> createDistribution({
      required bool byProfit,
      required double profitThreshold,
      required bool byProduction,
      required double productionThreshold,
    }) async {
      await repo.createRecord('dividends', {
        'name': 'Distribución automática',
        'shares': [
          {'name': 'Ana', 'percentage': 50},
          {'name': 'Luis', 'percentage': 50},
        ],
        'autoCutByProfit': byProfit,
        'autoCutProfitThreshold': profitThreshold,
        'autoCutByProduction': byProduction,
        'autoCutProductionThreshold': productionThreshold,
      }, actor: 'test');
    }

    test(
      'corta por producción aunque no se alcance el umbral de dinero',
      () async {
        await repo.createRecord('inventory', {
          'name': 'Harina',
          'unit': 'kg',
          'quantity': 20,
          'unitCost': 10.0,
          'minimum': 0,
        }, actor: 'test');
        await repo.createRecord('products', {
          'name': 'Dulce',
          'yieldCount': 10,
          'sellingPrice': 20.0,
          'recipe': '[{"name":"Harina","quantity":1}]',
        }, actor: 'test');
        await createDistribution(
          byProfit: true,
          profitThreshold: 1000,
          byProduction: true,
          productionThreshold: 8,
        );
        final today = BusinessRepository.dateKey();

        await repo.createProduction({
          'productName': 'Dulce',
          'quantity': 10,
          'defective': 0,
          'lost': 0,
          'date': today,
        }, actor: 'test');
        await repo.openCash(amount: 0, actor: 'test');
        await repo.createRecord('cash', {
          'name': 'Venta',
          'type': 'Ingreso',
          'category': 'Venta',
          'amount': 200.0,
          'date': today,
        }, actor: 'test');

        await repo.closeCash(countedAmount: 200, actor: 'test');
        final savedCut = (await repo.list('profit_distributions')).single;
        final cut = savedCut;
        final config = (await repo.list('dividends')).single;
        final allocations = savedCut['allocations']! as List;

        expect(cut['automatic'], isTrue);
        expect(cut['triggerReason'], 'producción');
        expect(savedCut['netCents'], greaterThan(0));
        expect(
          allocations.fold<int>(
            0,
            (sum, allocation) =>
                sum + (allocation as Map)['amountCents']! as int,
          ),
          savedCut['netCents'],
        );
        expect(config['accumulatedProfitCents'], 0);
        expect(config['accumulatedProductionUnits'], 0);
      },
    );

    test('corta por monto y guarda la asignación en el historial', () async {
      await createDistribution(
        byProfit: true,
        profitThreshold: 50,
        byProduction: false,
        productionThreshold: 0,
      );
      final today = BusinessRepository.dateKey();
      await repo.openCash(amount: 0, actor: 'test');
      await repo.createRecord('cash', {
        'name': 'Venta',
        'type': 'Ingreso',
        'category': 'Venta',
        'amount': 100.0,
        'date': today,
      }, actor: 'test');

      final closing = await repo.closeCash(countedAmount: 100, actor: 'test');
      final savedCut = (await repo.list('profit_distributions')).single;
      final cut = savedCut;

      expect(closing['profitDistribution'], isNull);
      expect(cut['automatic'], isTrue);
      expect(cut['triggerReason'], 'monto');
      expect(cut['allocations'], hasLength(2));
      expect((await repo.list('profit_distributions')), hasLength(1));
    });

    test('aplica un umbral de producción pendiente aunque el cierre no sume ganancia nueva', () async {
      await repo.createRecord('inventory', {
        'name': 'Harina',
        'unit': 'kg',
        'quantity': 20,
        'unitCost': 10.0,
        'minimum': 0,
      }, actor: 'test');
      await repo.createRecord('products', {
        'name': 'Dulce',
        'yieldCount': 1,
        'sellingPrice': 20.0,
        'recipe': '[{"name":"Harina","quantity":1}]',
      }, actor: 'test');
      await createDistribution(
        byProfit: true,
        profitThreshold: 1000,
        byProduction: false,
        productionThreshold: 0,
      );
      final today = BusinessRepository.dateKey();

      // Se produce de más antes de activar el umbral de producción, y el
      // cierre deja ganancia acumulada sin llegar al umbral de dinero.
      await repo.createProduction({
        'productName': 'Dulce',
        'quantity': 10,
        'defective': 0,
        'lost': 0,
        'date': today,
      }, actor: 'test');
      await repo.openCash(amount: 0, actor: 'test');
      await repo.createRecord('cash', {
        'name': 'Venta',
        'type': 'Ingreso',
        'category': 'Venta',
        'amount': 300.0,
        'date': today,
      }, actor: 'test');
      final firstClose = await repo.closeCash(
        countedAmount: 300,
        actor: 'test',
      );
      expect(firstClose['profitDistribution'], isNull);

      var config = (await repo.list('dividends')).single;
      expect(config['accumulatedProfitCents'], 20000);
      expect(config['accumulatedProductionUnits'], 10);

      // Ahora sí se activa el umbral de producción. El siguiente cierre no
      // aporta ganancia nueva, pero debe disparar el corte con la ganancia
      // que quedó acumulada del cierre anterior.
      await repo.updateRecord(config['id']! as String, 'dividends', {
        ...config,
        'autoCutByProduction': true,
        'autoCutProductionThreshold': 8.0,
      }, actor: 'test');

      await repo.openCash(
        amount: 0,
        actor: 'test',
        at: DateTime.now().add(const Duration(days: 1)),
      );
      final secondClose = await repo.closeCash(
        countedAmount: 0,
        actor: 'test',
        at: DateTime.now().add(const Duration(days: 1)),
      );
      final cut = secondClose['profitDistribution']! as Map<String, Object?>;

      expect(cut['automatic'], isTrue);
      expect(cut['triggerReason'], 'producción');
      expect(cut['netCents'], 20000);
      config = (await repo.list('dividends')).single;
      expect(config['accumulatedProfitCents'], 0);
      expect(config['accumulatedProductionUnits'], 0);
    });

    test('corta automáticamente al vender sin abrir ni cerrar caja', () async {
      await createDistribution(
        byProfit: true,
        profitThreshold: 50,
        byProduction: false,
        productionThreshold: 0,
      );
      final today = BusinessRepository.dateKey();

      await repo.createRecord('cash', {
        'name': 'Venta sin caja',
        'type': 'Ingreso',
        'category': 'Venta',
        'amount': 100.0,
        'date': today,
      }, actor: 'test');

      final cut = (await repo.list('profit_distributions')).single;
      expect(cut['automatic'], isTrue);
      expect(cut['triggerReason'], 'monto');
      expect(cut['netCents'], 10000);
    });

    test('no duplica ganancia en ventas sucesivas sin caja abierta', () async {
      await createDistribution(
        byProfit: true,
        profitThreshold: 500,
        byProduction: false,
        productionThreshold: 0,
      );
      final today = BusinessRepository.dateKey();
      for (var index = 0; index < 2; index++) {
        await repo.createRecord('cash', {
          'name': 'Venta sin caja $index',
          'type': 'Ingreso',
          'category': 'Venta',
          'amount': 100.0,
          'date': today,
        }, actor: 'test');
      }

      final config = (await repo.list('dividends')).single;
      expect(config['accumulatedProfitCents'], 20000);
      expect(await repo.list('profit_distributions'), isEmpty);
    });

    test('restaurar una copia con ventas sobre el umbral aplica el corte pendiente', () async {
      final directory = await Directory.systemTemp.createTemp('gf-div-cut-');
      final database = await AppDatabase.openAtForTesting(
        databaseFactoryFfi,
        p.join(directory.path, 'golden_foods.db'),
      );
      final restoreRepo = BusinessRepository(database);
      addTearDown(() async {
        await database.close();
        if (await directory.exists()) await directory.delete(recursive: true);
      });

      await restoreRepo.createRecord('dividends', {
        'name': 'Distribución automática',
        'shares': [
          {'name': 'Ana', 'percentage': 50},
          {'name': 'Luis', 'percentage': 50},
        ],
        'autoCutByProfit': false,
        'autoCutProfitThreshold': 0,
        'autoCutByProduction': false,
        'autoCutProductionThreshold': 0,
      }, actor: 'test');
      final today = BusinessRepository.dateKey();
      await restoreRepo.createRecord('cash', {
        'name': 'Venta previa a la copia',
        'type': 'Ingreso',
        'category': 'Venta',
        'amount': 100.0,
        'date': today,
      }, actor: 'test');

      final backup = Map<String, Object?>.from(await restoreRepo.exportData());
      final records = (backup['records']! as List).map((row) {
        final record = Map<String, Object?>.from(row as Map);
        if (record['module'] == 'dividends') {
          final payload =
              jsonDecode(record['payload']! as String) as Map<String, Object?>;
          payload['autoCutByProfit'] = true;
          payload['autoCutProfitThreshold'] = 50.0;
          record['payload'] = jsonEncode(payload);
        }
        return record;
      }).toList();
      final settings = (backup['settings'] as List? ?? const [])
          .where(
            (row) => !((row as Map)['key'] as String? ?? '').startsWith(
              'autoCutProcessedProfit:',
            ),
          )
          .toList();

      await restoreRepo.importData({
        ...backup,
        'records': records,
        'settings': settings,
      });

      final cut = (await restoreRepo.list('profit_distributions')).single;
      expect(cut['automatic'], isTrue);
      expect(cut['triggerReason'], 'monto');
      expect(cut['netCents'], 10000);
    });
  });

  group('BusinessRepository – updateCashSession', () {
    test(
      'corrige apertura y cierre recalculando esperado y diferencia',
      () async {
        await repo.openCash(amount: 100, actor: 'Propietario');
        final closed = await repo.closeCash(
          countedAmount: 120,
          actor: 'Propietario',
        );
        final id = closed['id']! as String;

        final updated = await repo.updateCashSession(
          id,
          openingAmount: 90,
          closingAmount: 110,
          notes: 'Corrección del importe mal escrito',
          actor: 'Administrador',
        );

        expect(updated['openingAmount'], 90.0);
        expect(updated['closingAmount'], 110.0);
        expect(updated['expectedAmount'], closeTo(90.0, 0.001));
        expect(updated['difference'], closeTo(20.0, 0.001));

        final persisted = (await repo.cashSessions()).singleWhere(
          (row) => row['id'] == id,
        );
        expect(persisted['notes'], 'Corrección del importe mal escrito');
        expect(persisted['status'], 'Cerrada');
      },
    );

    test('no permite corregir un cierre con importes negativos', () async {
      await repo.openCash(amount: 100, actor: 'Propietario');
      final closed = await repo.closeCash(
        countedAmount: 100,
        actor: 'Propietario',
      );

      expect(
        () => repo.updateCashSession(
          closed['id']! as String,
          closingAmount: -1,
          actor: 'Administrador',
        ),
        throwsArgumentError,
      );
    });
  });

  group('BusinessRepository – cierres diarios no acumulativos', () {
    test(
      'el cierre separa ventas en efectivo, transferencias y gastos',
      () async {
        final today = BusinessRepository.dateKey();
        await repo.openCash(amount: 100, actor: 'test');
        await repo.createRecord('cash', {
          'name': 'Venta en efectivo',
          'type': 'Ingreso',
          'category': 'Venta',
          'amount': 300.0,
          'date': today,
          'paymentMethod': 'Efectivo',
        }, actor: 'test');
        await repo.createRecord('cash', {
          'name': 'Venta por transferencia',
          'type': 'Ingreso',
          'category': 'Venta',
          'amount': 250.0,
          'date': today,
          'paymentMethod': 'Transferencia',
        }, actor: 'test');
        await repo.createRecord('cash', {
          'name': 'Gasto en efectivo',
          'type': 'Gasto',
          'category': 'Operación',
          'amount': 50.0,
          'date': today,
          'paymentMethod': 'Efectivo',
        }, actor: 'test');

        final summary = await repo.dailyCashSummary(today);
        expect(summary['sales'], 550.0);
        expect(summary['cashSales'], 300.0);
        expect(summary['nonCashSales'], 250.0);
        expect(summary['cashExpenses'], 50.0);
        expect(summary['cashMovements'], 250.0);

        final closing = await repo.closeCash(countedAmount: 350, actor: 'test');
        expect(closing['expectedAmount'], 350.0);
        expect(closing['difference'], 0.0);
        expect(closing['dailySales'], 550.0);
        expect(closing['dailyCashSales'], 300.0);
        expect(closing['dailyNonCashSales'], 250.0);
      },
    );

    test(
      'rechaza importes negativos en movimientos manuales de caja',
      () async {
        await expectLater(
          repo.createRecord('cash', {
            'name': 'Gasto con signo negativo',
            'type': 'Gasto',
            'category': 'Operación',
            'amount': -25.0,
            'date': BusinessRepository.dateKey(),
          }, actor: 'test'),
          throwsArgumentError,
        );
        expect(await repo.list('cash'), isEmpty);
      },
    );

    test(
      'reabrir cierre de hoy permite seguir operando sin duplicar cierre',
      () async {
        final today = BusinessRepository.dateKey();
        await repo.openCash(amount: 20, actor: 'test');
        await repo.createRecord('cash', {
          'name': 'Venta inicial',
          'type': 'Ingreso',
          'category': 'Venta',
          'amount': 30.0,
          'date': today,
          'paymentMethod': 'Efectivo',
        }, actor: 'test');
        final firstClose = await repo.closeCash(
          countedAmount: 50,
          actor: 'test',
        );
        final sessionId = firstClose['id']! as String;

        final reopened = await repo.reopenCashSession(sessionId, actor: 'test');
        expect(reopened['status'], 'Abierta');
        expect(await repo.isCashOpen(), isTrue);
        expect(
          (await repo.list('cash')).where(
            (movement) =>
                movement['type'] == BusinessRepository.cashClosingType,
          ),
          isEmpty,
        );

        await repo.createRecord('cash', {
          'name': 'Venta posterior a reapertura',
          'type': 'Ingreso',
          'category': 'Venta',
          'amount': 10.0,
          'date': today,
          'paymentMethod': 'Efectivo',
        }, actor: 'test');
        final secondClose = await repo.closeCash(
          countedAmount: 60,
          actor: 'test',
        );
        expect(secondClose['dailySales'], 40.0);
        expect(secondClose['expectedAmount'], 60.0);
        expect(
          (await repo.list('cash'))
              .where(
                (movement) =>
                    movement['type'] == BusinessRepository.cashClosingType,
              )
              .length,
          1,
        );
        expect(
          (await repo.auditLog()).where(
            (entry) => entry['action'] == 'reabrir caja',
          ),
          hasLength(1),
        );
      },
    );

    test(
      'al reabrir no vuelve a repartir la ganancia previamente cerrada',
      () async {
        await repo.createRecord('dividends', {
          'name': 'Distribución',
          'shares': [
            {'name': 'Ana', 'percentage': 100},
          ],
        }, actor: 'test');
        final today = BusinessRepository.dateKey();
        await repo.openCash(amount: 0, actor: 'test');
        await repo.createRecord('cash', {
          'name': 'Venta inicial',
          'type': 'Ingreso',
          'category': 'Venta',
          'amount': 100.0,
          'date': today,
          'paymentMethod': 'Efectivo',
        }, actor: 'test');
        final firstClose = await repo.closeCash(
          countedAmount: 100,
          actor: 'test',
        );
        expect(firstClose['profitDistribution'], isNotNull);
        await repo.reopenCashSession(
          firstClose['id']! as String,
          actor: 'test',
        );

        await repo.createRecord('cash', {
          'name': 'Venta luego de reabrir',
          'type': 'Ingreso',
          'category': 'Venta',
          'amount': 50.0,
          'date': today,
          'paymentMethod': 'Efectivo',
        }, actor: 'test');
        final secondClose = await repo.closeCash(
          countedAmount: 150,
          actor: 'test',
        );

        final distributions = await repo.list('profit_distributions');
        expect(distributions, hasLength(2));
        expect(distributions.first['netCents'], 5000);
        expect(secondClose['profitDistribution'], isNotNull);
      },
    );

    test(
      'cada día cierra sólo sus ventas y asienta el cierre en caja',
      () async {
        final now = DateTime.now();
        final yesterday = DateTime(now.year, now.month, now.day - 1);
        final yesterdayKey = BusinessRepository.dateKey(yesterday);
        final todayKey = BusinessRepository.dateKey(now);

        await repo.openCash(amount: 100, actor: 'test', at: yesterday);
        await repo.createRecord('cash', {
          'name': 'Venta de ayer',
          'type': 'Ingreso',
          'category': 'Cobro de pedido',
          'amount': 500.0,
          'date': yesterdayKey,
        }, actor: 'test');
        final firstClose = await repo.closeCash(
          countedAmount: 600,
          actor: 'test',
        );
        expect(firstClose['expectedAmount'], closeTo(600, 0.001));
        expect(firstClose['dailySales'], closeTo(500, 0.001));

        await repo.openCash(amount: 0, actor: 'test');
        await repo.createRecord('cash', {
          'name': 'Venta de hoy',
          'type': 'Ingreso',
          'category': 'Cobro de pedido',
          'amount': 200.0,
          'date': todayKey,
        }, actor: 'test');
        final secondClose = await repo.closeCash(
          countedAmount: 200,
          actor: 'test',
        );
        expect(secondClose['expectedAmount'], closeTo(200, 0.001));
        expect(secondClose['dailySales'], closeTo(200, 0.001));
        expect(secondClose['difference'], closeTo(0, 0.001));

        final closings = (await repo.list('cash'))
            .where(
              (movement) =>
                  movement['type'] == BusinessRepository.cashClosingType,
            )
            .toList();
        expect(closings, hasLength(2));
        expect(
          closings.map((movement) => movement['date']),
          containsAll([yesterdayKey, todayKey]),
        );
        final todayClosing = closings.singleWhere(
          (movement) => movement['date'] == todayKey,
        );
        expect(todayClosing['amount'], 200.0);
        expect(todayClosing['cashSessionId'], secondClose['id']);
      },
    );

    test(
      'corregir un cierre actualiza su asiento en caja sin duplicarlo',
      () async {
        final todayKey = BusinessRepository.dateKey();
        await repo.openCash(amount: 10, actor: 'test');
        await repo.createRecord('cash', {
          'name': 'Cobro de hoy',
          'type': 'Ingreso',
          'category': 'Cobro de pedido',
          'amount': 90.0,
          'date': todayKey,
        }, actor: 'test');
        final closed = await repo.closeCash(countedAmount: 100, actor: 'test');

        await repo.updateCashSession(
          closed['id']! as String,
          closingAmount: 95,
          notes: 'Conteo corregido',
          actor: 'Administrador',
        );

        final closings = (await repo.list('cash'))
            .where(
              (movement) =>
                  movement['type'] == BusinessRepository.cashClosingType,
            )
            .toList();
        expect(closings, hasLength(1));
        expect(closings.single['amount'], 95.0);
        expect(closings.single['notes'], contains('95.00'));
        expect(closings.single['date'], todayKey);
      },
    );

    test(
      'sin sesión abierta el saldo no acumula movimientos de otros días',
      () async {
        final yesterdayKey = BusinessRepository.dateKey(
          DateTime.now().subtract(const Duration(days: 1)),
        );
        await repo.createRecord('cash', {
          'name': 'Venta anterior',
          'type': 'Ingreso',
          'category': 'Cobro de pedido',
          'amount': 999.0,
          'date': yesterdayKey,
        }, actor: 'test');

        expect(await repo.cashBalance(), 0.0);
      },
    );
  });

  group('BusinessRepository – gastos asignados a dividendos', () {
    test(
      'descuenta gasto personal y excluye del gasto operativo general',
      () async {
        final today = BusinessRepository.dateKey();
        final config = await repo.createRecord('dividends', {
          'name': 'Participaciones',
          'shares': [
            {'name': 'Samper', 'percentage': 50},
            {'name': 'Ana', 'percentage': 50},
          ],
        }, actor: 'test');
        await repo.createProfitDistribution(
          configId: config['id']! as String,
          periodId: '2026-03',
          netCents: 2400000,
          actor: 'test',
        );
        await repo.createRecord('cash', {
          'name': 'Venta',
          'type': 'Ingreso',
          'category': 'Venta',
          'amount': 12000.0,
          'date': today,
        }, actor: 'test');
        await repo.createRecord('cash', {
          'name': 'Gasto general',
          'type': 'Gasto',
          'category': 'Operación',
          'amount': 2000.0,
          'date': today,
          'dividendParticipant': 'General',
        }, actor: 'test');
        await repo.createRecord('cash', {
          'name': 'Gasto Samper',
          'type': 'Gasto',
          'category': 'Personal',
          'amount': 5000.0,
          'date': today,
          'dividendParticipant': 'Samper',
        }, actor: 'test');

        final balances = await repo.dividendParticipantBalances();
        final samper = balances.singleWhere((row) => row['name'] == 'Samper');
        final summary = await repo.dashboardSummary();

        expect(samper['earnedCents'], 1200000);
        expect(samper['expenseCents'], 500000);
        expect(samper['balanceCents'], 700000);
        expect(summary['income'], 12000.0);
        expect(summary['expenses'], 7000.0);
        expect(summary['netToday'], 10000.0);
      },
    );

    test('rechaza gastos asignados a personas no configuradas', () async {
      await repo.createRecord('dividends', {
        'name': 'Participaciones',
        'shares': [
          {'name': 'Samper', 'percentage': 100},
        ],
      }, actor: 'test');

      await expectLater(
        repo.createRecord('cash', {
          'name': 'Gasto inválido',
          'type': 'Gasto',
          'category': 'Personal',
          'amount': 100.0,
          'date': BusinessRepository.dateKey(),
          'dividendParticipant': 'Ana',
        }, actor: 'test'),
        throwsA(isA<StateError>()),
      );
      expect(await repo.list('cash'), isEmpty);
    });
  });
}
