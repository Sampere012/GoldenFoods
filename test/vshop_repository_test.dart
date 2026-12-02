import 'package:flutter_test/flutter_test.dart';
import 'package:golden_foods_control/core/data/app_database.dart';
import 'package:golden_foods_control/core/data/business_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late BusinessRepository repo;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    final uniquePath =
        'vshop_test_db_${DateTime.now().microsecondsSinceEpoch}.db';
    final db = await AppDatabase.openAtForTesting(
      databaseFactoryFfi,
      uniquePath,
    );
    repo = BusinessRepository(db);
    await repo.openCash(amount: 1000, actor: 'test');
  });

  group('BusinessRepository – pedidos web', () {
    Future<void> seedProduct(
      String name, {
      double quantity = 10,
      double price = 100,
    }) async {
      await repo.createRecord('finished_products', {
        'name': name,
        'unit': 'unidad',
        'quantity': quantity,
        'sellingPrice': price,
      }, actor: 'test');
      await repo.createRecord('products', {
        'name': name,
        'sellingPrice': price,
        'yieldCount': 1,
      }, actor: 'test');
    }

    Map<String, Object?> webOrder(
      String id,
      List<Map<String, Object?>> lines, {
      double total = 350,
      String status = 'pending',
    }) => {
      'vshopOrderId': id,
      'vshopOrderNumber': 'VS-$id',
      'vshopStatus': status,
      'customerName': 'Cliente Web',
      'phone': '5555-5555',
      'address': 'Dirección web',
      'items': lines,
      'total': total,
      'deliveryDate': '2026-11-22',
      'currency': 'MXN',
    };

    test(
      'importa un pedido con varias líneas sin descontar stock ni cobrar',
      () async {
        await seedProduct('Pan', quantity: 10, price: 100);
        await seedProduct('Croissant', quantity: 10, price: 125);

        final result = await repo.upsertWebOrder(
          webOrder('1001', [
            {'productName': 'Pan', 'quantity': 2, 'unitPrice': 100.0},
            {'productName': 'Croissant', 'quantity': 1, 'unitPrice': 150.0},
          ], total: 350),
          actor: 'test',
        );

        expect(result.isNew, isTrue);
        expect(result.order['origin'], 'web');
        expect(result.order['stockDeducted'], false);
        expect(result.order['paidAmount'], 0.0);
        expect(result.order['quantity'], 3.0);
        expect(BusinessRepository.orderLines(result.order), hasLength(2));

        final pan = (await repo.list('finished_products'))
            .firstWhere((item) => item['name'] == 'Pan');
        final croissant = (await repo.list('finished_products'))
            .firstWhere((item) => item['name'] == 'Croissant');
        expect(pan['quantity'], 10.0);
        expect(croissant['quantity'], 10.0);

        final cash = await repo.list('cash');
        expect(cash, isEmpty);
      },
    );

    test('la importación es idempotente por vshopOrderId', () async {
      await seedProduct('Pan');
      final first = await repo.upsertWebOrder(
        webOrder('1002', [
          {'productName': 'Pan', 'quantity': 2, 'unitPrice': 100.0},
        ]),
        actor: 'test',
      );
      final second = await repo.upsertWebOrder(
        webOrder('1002', [
          {'productName': 'Pan', 'quantity': 3, 'unitPrice': 100.0},
        ], total: 300),
        actor: 'test',
      );

      expect(first.isNew, isTrue);
      expect(second.isNew, isFalse);
      expect(second.order['id'], first.order['id']);
      expect((await repo.list('orders')), hasLength(1));
    });

    test(
      'stock publicado descuenta reservas de pedidos web pendientes',
      () async {
        await seedProduct('Pan', quantity: 10);
        await repo.upsertWebOrder(
          webOrder('1003', [
            {'productName': 'Pan', 'quantity': 3, 'unitPrice': 100.0},
          ]),
          actor: 'test',
        );

        final stock = await repo.publishedStock();
        expect(stock['Pan']!['stock'], 10.0);
        expect(stock['Pan']!['reserved'], 3.0);
        expect(stock['Pan']!['quantity'], 7.0);
      },
    );

    test(
      'marcar entregado descuenta stock de todas las líneas y cobra una vez',
      () async {
        await repo.setSetting(
          'vshop_default_payment_method',
          'Transferencia',
          actor: 'test',
        );
        await seedProduct('Pan', quantity: 10, price: 100);
        await seedProduct('Croissant', quantity: 10, price: 125);
        final imported = await repo.upsertWebOrder(
          webOrder('1004', [
            {'productName': 'Pan', 'quantity': 2, 'unitPrice': 100.0},
            {'productName': 'Croissant', 'quantity': 1, 'unitPrice': 150.0},
          ], total: 350),
          actor: 'test',
        );
        final id = imported.order['id']! as String;

        await repo.updateRecord(id, 'orders', {
          ...imported.order,
          'status': 'Entregado',
        }, actor: 'test');

        final pan = (await repo.list('finished_products'))
            .firstWhere((item) => item['name'] == 'Pan');
        final croissant = (await repo.list('finished_products'))
            .firstWhere((item) => item['name'] == 'Croissant');
        expect(pan['quantity'], 8.0);
        expect(croissant['quantity'], 9.0);

        final updated = (await repo.list('orders'))
            .singleWhere((order) => order['id'] == id);
        expect(updated['paidAmount'], 350.0);
        expect(updated['stockDeducted'], true);

        final cash = await repo.list('cash');
        expect(cash, hasLength(1));
        expect(cash.single['category'], 'Cobro de pedido web');
        expect(cash.single['amount'], 350.0);
        expect(cash.single['paymentMethod'], 'Transferencia');

        // Un segundo guardado no debe duplicar el cobro ni el descuento.
        await repo.updateRecord(id, 'orders', {
          ...updated,
          'notes': 'Editado',
        }, actor: 'test');
        expect(await repo.list('cash'), hasLength(1));
        final panAgain = (await repo.list('finished_products'))
            .firstWhere((item) => item['name'] == 'Pan');
        expect(panAgain['quantity'], 8.0);
      },
    );

    test('encola el cambio de estado para enviarlo a VShop', () async {
      await seedProduct('Pan');
      final imported = await repo.upsertWebOrder(
        webOrder('1005', [
          {'productName': 'Pan', 'quantity': 1, 'unitPrice': 100.0},
        ]),
        actor: 'test',
      );
      final id = imported.order['id']! as String;
      await repo.updateRecord(id, 'orders', {
        ...imported.order,
        'status': 'Preparado',
      }, actor: 'test');

      final queue = await repo.pendingVShopOrderStatusUpdates();
      expect(queue, hasLength(1));
      expect(queue.single['vshopOrderId'], '1005');
      expect(queue.single['status'], 'preparing');
      expect(BusinessRepository.vshopStatusForLocal('Entregado'), 'delivered');
      expect(BusinessRepository.vshopStatusForLocal('Cancelado'), 'cancelled');
    });

    test(
      'rechaza entregar sin stock suficiente sumando líneas repetidas',
      () async {
        await seedProduct('Pan', quantity: 2);
        final imported = await repo.upsertWebOrder(
          webOrder('1006', [
            {'productName': 'Pan', 'quantity': 2, 'unitPrice': 100.0},
            {'productName': 'Pan', 'quantity': 1, 'unitPrice': 100.0},
          ], total: 300),
          actor: 'test',
        );
        final id = imported.order['id']! as String;

        expect(
          () => repo.updateRecord(id, 'orders', {
            ...imported.order,
            'status': 'Entregado',
          }, actor: 'test'),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              contains('Pan'),
            ),
          ),
        );
      },
    );

    test(
      'los pedidos manuales siguen usando una sola línea y precio local',
      () async {
        await seedProduct('Pan', quantity: 5, price: 100);
        final order = await repo.createOrder({
          'customerName': 'Cliente local',
          'productName': 'Pan',
          'quantity': 2.0,
          'paidAmount': 0.0,
          'status': 'Pendiente',
          'deliveryDate': '2026-11-22',
        }, actor: 'test');
        expect(order['origin'], 'manual');
        expect(BusinessRepository.orderLines(order), hasLength(1));
        expect(BusinessRepository.orderLines(order).single['unitPrice'], 100.0);
      },
    );

    test(
      'los pedidos manuales admiten varios productos y calculan el total',
      () async {
        await seedProduct('Pan', quantity: 8, price: 100);
        await seedProduct('Croissant', quantity: 8, price: 250);
        final order = await repo.createOrder({
          'customerName': 'Cliente local',
          'items': [
            {'productName': 'Pan', 'quantity': 2.0},
            {'productName': 'Croissant', 'quantity': 1.0},
          ],
          'paidAmount': 0.0,
          'status': 'Pendiente',
          'deliveryDate': '2026-11-22',
        }, actor: 'test');

        final lines = BusinessRepository.orderLines(order);
        expect(lines, hasLength(2));
        expect(lines.map((line) => line['productName']), ['Pan', 'Croissant']);
        expect(order['productName'], 'Pan');
        expect(order['quantity'], 3.0);
        expect(order['total'], 450.0);
        final delivery = (await repo.list('delivery')).single;
        expect(BusinessRepository.orderLines(delivery), hasLength(2));
      },
    );

    test(
      'editar un pedido web desde el formulario conserva líneas y metadatos',
      () async {
        await seedProduct('Pan', quantity: 10, price: 100);
        await seedProduct('Croissant', quantity: 10, price: 250);
        final imported = await repo.upsertWebOrder(
          webOrder('web-edit', [
            {
              'productName': 'Pan',
              'quantity': 2.0,
              'unitPrice': 100.0,
              'lineTotal': 200.0,
            },
            {
              'productName': 'Croissant',
              'quantity': 1.0,
              'unitPrice': 150.0,
              'lineTotal': 150.0,
            },
          ]),
          actor: 'test',
        );

        await repo.updateRecord(imported.order['id']! as String, 'orders', {
          'customerName': 'Cliente editado',
          'status': 'Preparado',
          'deliveryDate': '2026-11-23',
        }, actor: 'test');
        final updated = (await repo.list('orders')).single;
        expect(updated['vshopOrderId'], 'web-edit');
        expect(updated['vshopOrderNumber'], 'VS-web-edit');
        expect(updated['currency'], isNotNull);
        expect(BusinessRepository.orderLines(updated), hasLength(2));
        expect(updated['total'], 350.0);
        expect((await repo.list('delivery')).single['items'], isA<List>());
      },
    );
  });
}
