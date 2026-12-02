import 'package:flutter_test/flutter_test.dart';
import 'package:golden_foods_control/core/config/ipb_gate.dart';
import 'package:golden_foods_control/core/data/app_database.dart';
import 'package:golden_foods_control/core/data/business_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late BusinessRepository repo;
  late AppDatabase db;
  var counter = 0;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    counter++;
    db = await AppDatabase.openAtForTesting(
      databaseFactoryFfi,
      'ipb_test_${DateTime.now().microsecondsSinceEpoch}_$counter.db',
    );
    repo = BusinessRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  double number(Object? value) =>
      value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

  Future<List<Map<String, Object?>>> movements(String reason) => repo
      .ipbMovements()
      .then((rows) => rows.where((row) => row['reason'] == reason).toList());

  test('IPB apagado no crea movimientos ni valoración', () async {
    await repo.createPurchase({
      'itemName': 'Harina',
      'quantity': 10,
      'unitCost': 40,
      'paidAmount': 400,
      'date': '2026-11-22',
      'paymentMethod': 'Efectivo',
    }, actor: 'test');

    expect(repo.ipbEnabled, isFalse);
    expect(await repo.ipbMovements(), isEmpty);
    final valuation = await repo.ipbValuation();
    expect(valuation['count'], 0);
    expect(number(valuation['totalCost']), 0);
  });

  test('activar IPB crea saldos de apertura y ajusta cambios posteriores sin duplicar', () async {
    final item = await repo.createRecord('inventory', {
      'name': 'Azúcar',
      'quantity': 10,
      'unitCost': 50,
    }, actor: 'test');
    await repo.setIpbEnabled(true, actor: 'test');

    expect(repo.ipbEnabled, isTrue);
    expect(await movements('Saldo de apertura'), hasLength(1));
    var valuation = await repo.ipbValuation();
    expect(number(valuation['totalCost']), 500);

    await repo.updateRecord(item['id']! as String, 'inventory', {
      'name': 'Azúcar',
      'quantity': 12,
      'unitCost': 50,
    }, actor: 'test');
    await repo.setIpbEnabled(false, actor: 'test');
    expect(await db.database.query('ipb_movements'), hasLength(1));
    await repo.setIpbEnabled(true, actor: 'test');

    final adjustments = await movements('Ajuste al activar IPB');
    expect(adjustments, hasLength(1));
    expect(number(adjustments.first['quantity']), 2);
    expect(await movements('Saldo de apertura'), hasLength(1));
    valuation = await repo.ipbValuation();
    expect(number(valuation['totalCost']), 600);
  });

  test('compras actualizan el promedio ponderado', () async {
    await repo.createRecord('inventory', {
      'name': 'Aceite',
      'quantity': 10,
      'unitCost': 10,
    }, actor: 'test');
    await repo.setIpbEnabled(true, actor: 'test');
    await repo.createPurchase({
      'itemName': 'Aceite',
      'quantity': 10,
      'unitCost': 20,
      'paidAmount': 200,
      'date': '2026-11-22',
      'paymentMethod': 'Efectivo',
    }, actor: 'test');

    final purchaseMovements = await movements('Compra');
    expect(purchaseMovements, hasLength(1));
    expect(number(purchaseMovements.first['average_cost_after']), 15);
    expect(number(purchaseMovements.first['balance_after']), 20);
    final valuation = await repo.ipbValuation();
    expect(number(valuation['totalCost']), 300);
  });

  test(
    'producción elaborada consume insumos al costo promedio y guarda BOM',
    () async {
      await repo.createRecord('inventory', {
        'name': 'Harina',
        'quantity': 20,
        'unitCost': 10,
      }, actor: 'test');
      await repo.createRecord('products', {
        'name': 'Pan',
        'yieldCount': 10,
        'recipe': '[{"name":"Harina","quantity":2}]',
        'sellingPrice': 50,
      }, actor: 'test');
      await repo.setIpbEnabled(true, actor: 'test');
      await repo.createProduction({
        'productName': 'Pan',
        'quantity': 10,
        'defective': 0,
        'lost': 0,
      }, actor: 'test');

      final consumption = await movements('Consumo de producción');
      expect(consumption, hasLength(1));
      expect(number(consumption.first['quantity']), 2);
      expect(number(consumption.first['unit_cost']), 10);
      final production = await movements('Producción');
      expect(production, hasLength(1));
      expect(number(production.first['quantity']), 10);

      final bom = await db.database.query('ipb_bom');
      expect(bom, hasLength(1));
      expect(bom.first['child_name'], 'Harina');
      expect(number(bom.first['quantity']), 0.2);
    },
  );

  test(
    'producto genérico crea variantes con stock, precio y movimientos propios',
    () async {
      await repo.setIpbEnabled(true, actor: 'test');
      await repo.createRecord('products', {
        'name': 'Camisa',
        'productType': 'generico',
        'unitCost': 60,
        'sellingPrice': 90,
        'openingQuantity': 0,
        'variants':
            '[{"name":"Talla","values":[{"label":"S","price":100,"stock":3},'
            '{"label":"M","price":120,"stock":2}]}]',
      }, actor: 'test');

      final finished = await repo.list('finished_products');
      expect(finished, hasLength(2));
      final small = finished.firstWhere(
        (item) => item['name'] == 'Camisa · Talla S',
      );
      final medium = finished.firstWhere(
        (item) => item['name'] == 'Camisa · Talla M',
      );
      expect(number(small['quantity']), 3);
      expect(number(small['sellingPrice']), 100);
      expect(number(medium['quantity']), 2);
      expect(number(medium['sellingPrice']), 120);

      final variants = await movements('Alta de producto genérico');
      expect(variants, hasLength(2));
      final costing = await repo.productCost(finished.first);
      expect(costing['complete'], isTrue);
      expect(number(costing['unitCost']), 60);
    },
  );

  test(
    'editar producto genérico ajusta precio y stock de sus variantes',
    () async {
      await repo.setIpbEnabled(true, actor: 'test');
      final product = await repo.createRecord('products', {
        'name': 'Camisa',
        'productType': 'generico',
        'unitCost': 60,
        'sellingPrice': 90,
        'openingQuantity': 0,
        'variants':
            '[{"name":"Talla","values":[{"label":"S","price":100,"stock":3},'
            '{"label":"M","price":120,"stock":2}]}]',
      }, actor: 'test');

      await repo.updateRecord(product['id']! as String, 'products', {
        'name': 'Camisa',
        'productType': 'generico',
        'unitCost': 60,
        'sellingPrice': 90,
        'openingQuantity': 0,
        'variants':
            '[{"name":"Talla","values":[{"label":"S","price":110,"stock":5},'
            '{"label":"M","price":120,"stock":1}]}]',
      }, actor: 'test');

      final finished = await repo.list('finished_products');
      final small = finished.firstWhere(
        (item) => item['name'] == 'Camisa · Talla S',
      );
      final medium = finished.firstWhere(
        (item) => item['name'] == 'Camisa · Talla M',
      );
      expect(number(small['quantity']), 5);
      expect(number(small['sellingPrice']), 110);
      expect(number(medium['quantity']), 1);
      expect(number(medium['sellingPrice']), 120);

      final adjustments = await movements('Ajuste al editar producto genérico');
      expect(adjustments, hasLength(2));
      expect(
        adjustments
            .where((row) => row['item_name'] == 'Camisa · Talla S')
            .single['quantity'],
        5 - 3,
      );
      expect(
        adjustments
            .where((row) => row['item_name'] == 'Camisa · Talla M')
            .single['quantity'],
        2 - 1,
      );
      expect(await movements('Alta de producto genérico'), hasLength(2));
    },
  );

  test(
    'venta POS descuenta stock, registra caja y deja movimiento IPB',
    () async {
      await repo.createRecord('finished_products', {
        'name': 'Pan',
        'quantity': 10,
        'unitCost': 10,
        'sellingPrice': 30,
      }, actor: 'test');
      await repo.setIpbEnabled(true, actor: 'test');
      await repo.openCash(amount: 0, actor: 'test');

      final sale = await repo.createPosSale(
        lines: [
          {'productName': 'Pan', 'quantity': 2, 'unitPrice': 30},
        ],
        paymentMethod: 'Efectivo',
        actor: 'test',
      );

      expect(sale['origin'], 'pos');
      expect(number(sale['total']), 60);
      final stock = await repo.list('finished_products');
      expect(number(stock.first['quantity']), 8);
      final sales = await movements('Venta POS');
      expect(sales, hasLength(1));
      expect(number(sales.first['quantity']), 2);
      expect(number(sales.first['total_cost']), 20);
      final cash = await repo.list('cash');
      expect(cash, hasLength(1));
      expect(cash.first['name'], 'Cobro POS: Mostrador');
    },
  );

  test(
    'venta POS sin stock suficiente no cobra ni escribe movimientos',
    () async {
      await repo.createRecord('finished_products', {
        'name': 'Pan',
        'quantity': 1,
        'unitCost': 10,
        'sellingPrice': 30,
      }, actor: 'test');
      await repo.setIpbEnabled(true, actor: 'test');
      await repo.openCash(amount: 0, actor: 'test');
      final before = await repo.ipbMovements();

      await expectLater(
        repo.createPosSale(
          lines: [
            {'productName': 'Pan', 'quantity': 2, 'unitPrice': 30},
          ],
          paymentMethod: 'Efectivo',
          actor: 'test',
        ),
        throwsStateError,
      );

      expect(await repo.ipbMovements(), hasLength(before.length));
      expect(await repo.list('cash'), isEmpty);
      expect(await repo.list('orders'), isEmpty);
    },
  );

  test('gate reactivo sigue el valor persistido', () async {
    final gate = IpbGate();
    final gatedRepo = BusinessRepository(db, ipbGate: gate);
    await gatedRepo.loadFeatureFlags();
    expect(gate.value, isFalse);

    await gatedRepo.setIpbEnabled(true, actor: 'test');
    expect(gate.value, isTrue);
    expect(await gatedRepo.getSetting('ipb_enabled'), 'true');

    await gatedRepo.setIpbEnabled(false, actor: 'test');
    expect(gate.value, isFalse);
  });
}
