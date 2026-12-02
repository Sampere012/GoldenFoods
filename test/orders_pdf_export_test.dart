import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:golden_foods_control/core/services/orders_pdf_export.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final orders = <Map<String, Object?>>[
    {
      'customerName': 'Ana',
      'productName': 'Pan',
      'quantity': 2,
      'unitPrice': 100,
      'total': 200,
      'paidAmount': 50,
      'requestedDate': '2026-11-18',
      'deliveryDate': '2026-11-20',
      'status': 'Pendiente',
    },
    {
      'customerName': 'Luis',
      'productName': 'Torta',
      'quantity': 1,
      'unitPrice': 500,
      'total': 500,
      'paidAmount': 500,
      'requestedDate': '2026-11-17',
      'deliveryDate': '2026-11-21',
      'status': 'Entregado',
    },
  ];

  test('filtra pedidos pendientes por fecha de entrega', () {
    final result = OrdersPdfExport.filterOrders(
      orders,
      status: 'Pendientes',
      from: DateTime(2026, 11, 20),
      to: DateTime(2026, 11, 20),
    );

    expect(result, hasLength(1));
    expect(result.single['customerName'], 'Ana');
  });

  test('genera un PDF con tabla y resumen de los pedidos filtrados', () async {
    final bytes = await OrdersPdfExport.build(
      orders: orders,
      status: 'Entregado',
      generatedAt: DateTime(2026, 11, 22),
    );

    expect(utf8.decode(bytes.take(5).toList()), '%PDF-');
    expect(bytes.length, greaterThan(1000));
  });
}
