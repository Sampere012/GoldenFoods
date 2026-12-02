import 'package:flutter_test/flutter_test.dart';
import 'package:golden_foods_control/core/data/app_database.dart';
import 'package:golden_foods_control/core/data/business_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late BusinessRepository repo;
  late AppDatabase db;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await AppDatabase.openAtForTesting(
      databaseFactoryFfi,
      'price_breakdown_${DateTime.now().microsecondsSinceEpoch}.db',
    );
    repo = BusinessRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  const breakdown = {
    'version': 1,
    'currency': 'CUP',
    'components': [
      {
        'label': 'Panqueque',
        'kind': 'producto',
        'amount': 700.0,
        'note': 'Receta base',
      },
      {
        'label': 'Merengue',
        'kind': 'extra',
        'amount': 100.0,
        'note': 'Terminación',
      },
    ],
  };

  test('normaliza desgloses, suma importes y avisa si no cuadra', () {
    final result = BusinessRepository.normalizePriceBreakdown(
      breakdown,
      expectedTotal: 800,
    );
    final components = result['components']! as List<Map<String, Object?>>;
    expect(components, hasLength(2));
    expect(components.first['label'], 'Panqueque');
    expect(result['sum'], 800.0);
    expect(result['difference'], 0.0);
    expect(result['balanced'], isTrue);

    final mismatch = BusinessRepository.normalizePriceBreakdown(
      breakdown,
      expectedTotal: 750,
    );
    expect(mismatch['balanced'], isFalse);
    expect(mismatch['difference'], -50.0);

    final missing = BusinessRepository.normalizePriceBreakdown(null);
    expect(missing['components'], isEmpty);
    expect(missing['balanced'], isTrue);

    final broken = BusinessRepository.normalizePriceBreakdown('{no json');
    expect(broken['warning'], isA<String>());
    expect(broken['components'], isEmpty);
  });

  test('productCost expone el desglose junto al costo de la receta', () async {
    await repo.createRecord('inventory', {
      'name': 'Harina',
      'quantity': 20,
      'unitCost': 10,
    }, actor: 'test');
    final product = await repo.createRecord('products', {
      'name': 'Panqueque',
      'yieldCount': 10,
      'recipe': '[{"name":"Harina","quantity":2}]',
      'sellingPrice': 800,
      'priceBreakdown': breakdown,
    }, actor: 'test');

    final cost = await repo.productCost(product);
    final result = cost['priceBreakdown']! as Map<String, Object?>;
    expect(result['sum'], 800.0);
    expect(result['balanced'], isTrue);

    final resolved = await repo.priceBreakdownFor('Panqueque');
    expect(resolved['total'], 800.0);
    expect(resolved['components'], hasLength(2));
  });

  test('la producción conserva la instantánea del desglose', () async {
    await repo.createRecord('inventory', {
      'name': 'Harina',
      'quantity': 20,
      'unitCost': 10,
    }, actor: 'test');
    await repo.createRecord('products', {
      'name': 'Panqueque',
      'yieldCount': 10,
      'recipe': '[{"name":"Harina","quantity":2}]',
      'sellingPrice': 800,
      'priceBreakdown': breakdown,
    }, actor: 'test');
    await repo.createProduction({
      'productName': 'Panqueque',
      'quantity': 10,
      'defective': 0,
      'lost': 0,
    }, actor: 'test');

    final production = (await repo.list('production')).single;
    expect(
      BusinessRepository.normalizePriceBreakdown(
        production['priceBreakdown'],
      )['components'],
      hasLength(2),
    );
    final finished = (await repo.list('finished_products')).single;
    expect(
      BusinessRepository.normalizePriceBreakdown(
        finished['priceBreakdown'],
        expectedTotal: 800,
      )['balanced'],
      isTrue,
    );

    await repo.openCash(amount: 1000, actor: 'test');
    final order = await repo.createOrder({
      'customerName': 'Cliente del desglose',
      'productName': 'Panqueque',
      'quantity': 2.0,
      'paidAmount': 0.0,
      'status': 'Pendiente',
      'deliveryDate': '2026-11-22',
    }, actor: 'test');
    final line = BusinessRepository.orderLines(order).single;
    final snapshot = BusinessRepository.normalizePriceBreakdown(
      line['priceBreakdown'],
      expectedTotal: 800,
    );
    expect(snapshot['components'], hasLength(2));
    expect(snapshot['sum'], 800.0);
  });

  test('las variantes pueden llevar su propio desglose', () async {
    await repo.createRecord('products', {
      'name': 'Camisa',
      'productType': 'generico',
      'unitCost': 60,
      'sellingPrice': 200,
      'openingQuantity': 0,
      'priceBreakdown': breakdown,
      'variants':
          '[{"name":"Talla","values":[{"label":"S","price":200,"stock":2,'
          '"priceBreakdown":{"components":[{"label":"Camisa","kind":"producto","amount":180},'
          '{"label":"Bordado","kind":"extra","amount":20}]}}]}]',
    }, actor: 'test');

    final finished = (await repo.list('finished_products')).single;
    final parts =
        BusinessRepository.normalizePriceBreakdown(
              finished['priceBreakdown'],
            )['components']!
            as List<Map<String, Object?>>;
    expect(parts.map((part) => part['label']), ['Camisa', 'Bordado']);
    expect(parts.first['amount'], 180.0);
  });
}
