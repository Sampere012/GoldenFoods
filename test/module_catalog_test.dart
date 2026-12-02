import 'package:flutter_test/flutter_test.dart';
import 'package:golden_foods_control/features/modules/module_catalog.dart';

void main() {
  group('ModuleCatalog – Inventory', () {
    final inventory = ModuleCatalog.modules.firstWhere(
      (m) => m.id == 'inventory',
    );

    test('quantity no es requerido', () {
      final field = inventory.fields.firstWhere(
        (f) => f.key == 'quantity',
        orElse: () => throw StateError('Campo quantity no encontrado'),
      );
      expect(field.required, isFalse);
    });

    test('quantity se inicializa en 0', () {
      final field = inventory.fields.firstWhere(
        (f) => f.key == 'quantity',
        orElse: () => throw StateError('Campo quantity no encontrado'),
      );
      expect(field.initialValue, '0');
    });

    test('quantity es tipo número', () {
      final field = inventory.fields.firstWhere(
        (f) => f.key == 'quantity',
        orElse: () => throw StateError('Campo quantity no encontrado'),
      );
      expect(field.kind, InputKind.number);
    });

    test('name es requerido', () {
      final field = inventory.fields.firstWhere(
        (f) => f.key == 'name',
        orElse: () => throw StateError('Campo name no encontrado'),
      );
      expect(field.required, isTrue);
    });

    test('unitCost es requerido', () {
      final field = inventory.fields.firstWhere(
        (f) => f.key == 'unitCost',
        orElse: () => throw StateError('Campo unitCost no encontrado'),
      );
      expect(field.required, isTrue);
    });

    test('minimum se inicializa en 0', () {
      final field = inventory.fields.firstWhere(
        (f) => f.key == 'minimum',
        orElse: () => throw StateError('Campo minimum no encontrado'),
      );
      expect(field.initialValue, '0');
    });
  });

  group('ModuleCatalog – Purchases', () {
    final purchases = ModuleCatalog.modules.firstWhere(
      (m) => m.id == 'purchases',
    );

    test('paidAmount no es requerido', () {
      final field = purchases.fields.firstWhere(
        (f) => f.key == 'paidAmount',
        orElse: () => throw StateError('Campo paidAmount no encontrado'),
      );
      expect(field.required, isFalse);
    });

    test('paidAmount se inicializa en 0', () {
      final field = purchases.fields.firstWhere(
        (f) => f.key == 'paidAmount',
        orElse: () => throw StateError('Campo paidAmount no encontrado'),
      );
      expect(field.initialValue, '0');
    });

    test('paidAmount es tipo número', () {
      final field = purchases.fields.firstWhere(
        (f) => f.key == 'paidAmount',
        orElse: () => throw StateError('Campo paidAmount no encontrado'),
      );
      expect(field.kind, InputKind.number);
    });

    test('quantity en purchases es requerido', () {
      final field = purchases.fields.firstWhere(
        (f) => f.key == 'quantity',
        orElse: () => throw StateError('Campo quantity no encontrado'),
      );
      expect(field.required, isTrue);
    });

    test('unitCost se inicializa en 0', () {
      final field = purchases.fields.firstWhere(
        (f) => f.key == 'unitCost',
        orElse: () => throw StateError('Campo unitCost no encontrado'),
      );
      expect(field.initialValue, '0');
    });

    test('itemName es requerido', () {
      final field = purchases.fields.firstWhere(
        (f) => f.key == 'itemName',
        orElse: () => throw StateError('Campo itemName no encontrado'),
      );
      expect(field.required, isTrue);
    });
  });

  test('receta no solicita rendimiento y usa cantidad por unidad', () {
    final products = ModuleCatalog.modules.firstWhere(
      (module) => module.id == 'products',
    );
    final production = ModuleCatalog.modules.firstWhere(
      (module) => module.id == 'production',
    );
    expect(products.fields.any((field) => field.key == 'yieldCount'), isFalse);
    expect(
      products.fields.firstWhere((field) => field.key == 'recipe').hint,
      contains('por unidad'),
    );
    expect(
      production.fields.firstWhere((field) => field.key == 'quantity').label,
      'Cantidad producida',
    );
    expect(
      production.fields.any((field) => field.key == 'batchCount'),
      isFalse,
    );
  });
}
