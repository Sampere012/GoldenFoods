import 'dart:convert';
import 'dart:math';

import 'package:sqflite/sqflite.dart';

import '../config/ipb_gate.dart';
import '../data/app_database.dart';

/// Operaciones de inventario valorado. La implementación NoOp mantiene el
/// comportamiento actual cuando la bandera IPB está apagada.
abstract class InventoryService {
  Future<void> initializeOpeningBalances({
    required String actor,
    DatabaseExecutor? txn,
  });

  Future<double> effectiveUnitCost({
    required String itemType,
    required String itemId,
    required double fallback,
    DatabaseExecutor? txn,
  });

  Future<void> recordMovement({
    required String itemType,
    required String itemId,
    required String itemName,
    required String direction,
    required double quantity,
    required String module,
    required String recordId,
    required String reason,
    required String actor,
    double? unitCost,
    String currency = IpbDefaults.baseCurrency,
    DatabaseExecutor? txn,
  });

  Future<void> syncBom(
    String parentId,
    List<Map<String, Object?>> lines, {
    DatabaseExecutor? txn,
  });

  Future<List<Map<String, Object?>>> movements({
    String? itemId,
    int limit = 300,
  });

  Future<Map<String, Object?>> valuation();
}

class NoOpInventoryService implements InventoryService {
  const NoOpInventoryService();

  @override
  Future<void> initializeOpeningBalances({
    required String actor,
    DatabaseExecutor? txn,
  }) async {}

  @override
  Future<double> effectiveUnitCost({
    required String itemType,
    required String itemId,
    required double fallback,
    DatabaseExecutor? txn,
  }) async => fallback;

  @override
  Future<void> recordMovement({
    required String itemType,
    required String itemId,
    required String itemName,
    required String direction,
    required double quantity,
    required String module,
    required String recordId,
    required String reason,
    required String actor,
    double? unitCost,
    String currency = IpbDefaults.baseCurrency,
    DatabaseExecutor? txn,
  }) async {}

  @override
  Future<void> syncBom(
    String parentId,
    List<Map<String, Object?>> lines, {
    DatabaseExecutor? txn,
  }) async {}

  @override
  Future<List<Map<String, Object?>>> movements({
    String? itemId,
    int limit = 300,
  }) async => const [];

  @override
  Future<Map<String, Object?>> valuation() async => const {
    'count': 0,
    'totalQuantity': 0.0,
    'totalCost': 0.0,
    'byCurrency': <String, double>{},
  };
}

/// IPB con costo promedio ponderado.
///
/// Cada movimiento actualiza `ipb_balances` dentro de la misma transacción de
/// la operación de negocio. El saldo es la fuente para el costo de salidas y
/// para el valor informado en reportes.
class IpbInventoryService implements InventoryService {
  IpbInventoryService(this._database);

  final AppDatabase _database;

  DatabaseExecutor _exec(DatabaseExecutor? txn) => txn ?? _database.database;

  static double _number(Object? value) =>
      value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

  static String _newId() {
    final random = Random.secure();
    return 'ipb-${DateTime.now().microsecondsSinceEpoch}-'
        '${random.nextInt(0x7fffffff).toRadixString(16)}';
  }

  Future<Map<String, Object?>> _balance(
    DatabaseExecutor db, {
    required String itemType,
    required String itemId,
    required String itemName,
    required String currency,
  }) async {
    final rows = await db.query(
      'ipb_balances',
      where: 'item_type = ? AND item_id = ?',
      whereArgs: [itemType, itemId],
      limit: 1,
    );
    if (rows.isEmpty) {
      final row = {
        'item_type': itemType,
        'item_id': itemId,
        'item_name': itemName,
        'quantity': 0.0,
        'average_cost': 0.0,
        'total_cost': 0.0,
        'currency': currency,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };
      await db.insert('ipb_balances', row);
      return row;
    }
    final row = Map<String, Object?>.from(rows.first);
    if ((row['item_name'] as String?) != itemName) {
      row['item_name'] = itemName;
      await db.update(
        'ipb_balances',
        {'item_name': itemName},
        where: 'item_type = ? AND item_id = ?',
        whereArgs: [itemType, itemId],
      );
    }
    return row;
  }

  @override
  Future<void> initializeOpeningBalances({
    required String actor,
    DatabaseExecutor? txn,
  }) async {
    final db = _exec(txn);
    final activationId = DateTime.now().toUtc().toIso8601String();
    final rows = await db.query(
      'records',
      where: 'module IN (?, ?)',
      whereArgs: ['inventory', 'finished_products'],
    );
    for (final row in rows) {
      final itemType = row['module']! as String;
      final itemId = row['id']! as String;
      final existing = await db.query(
        'ipb_balances',
        where: 'item_type = ? AND item_id = ?',
        whereArgs: [itemType, itemId],
        limit: 1,
      );
      final payload = Map<String, Object?>.from(
        jsonDecode(row['payload']! as String) as Map<String, dynamic>,
      );
      final itemName =
          (payload['name'] as String? ?? row['title'] as String? ?? '').trim();
      final currentQuantity = _number(payload['quantity']);
      final currentCost = _number(payload['unitCost']);
      final balance = await _balance(
        db,
        itemType: itemType,
        itemId: itemId,
        itemName: itemName,
        currency: IpbDefaults.baseCurrency,
      );
      final balanceQuantity = _number(balance['quantity']);
      if (existing.isEmpty) {
        // Primera activación: el stock actual es el saldo de apertura.
        if (currentQuantity > 0) {
          await recordMovement(
            itemType: itemType,
            itemId: itemId,
            itemName: itemName,
            direction: 'in',
            quantity: currentQuantity,
            unitCost: currentCost,
            module: 'ipb_opening',
            recordId: itemId,
            reason: 'Saldo de apertura',
            actor: actor,
            txn: db,
          );
        }
        continue;
      }
      // Activaciones posteriores: el histórico se conserva y solo se añade un
      // movimiento de ajuste si el stock cambió mientras IPB estaba apagado.
      final difference = currentQuantity - balanceQuantity;
      if (difference.abs() <= 0.000001) continue;
      await recordMovement(
        itemType: itemType,
        itemId: itemId,
        itemName: itemName,
        direction: difference > 0 ? 'in' : 'out',
        quantity: difference.abs(),
        unitCost: difference > 0 ? currentCost : null,
        module: 'ipb_activation',
        recordId: '$itemId-$activationId',
        reason: 'Ajuste al activar IPB',
        actor: actor,
        txn: db,
      );
    }
  }

  @override
  Future<double> effectiveUnitCost({
    required String itemType,
    required String itemId,
    required double fallback,
    DatabaseExecutor? txn,
  }) async {
    final db = _exec(txn);
    final rows = await db.query(
      'ipb_balances',
      columns: ['average_cost'],
      where: 'item_type = ? AND item_id = ?',
      whereArgs: [itemType, itemId],
      limit: 1,
    );
    if (rows.isEmpty) return fallback;
    final average = _number(rows.first['average_cost']);
    return average > 0 ? average : fallback;
  }

  @override
  Future<void> recordMovement({
    required String itemType,
    required String itemId,
    required String itemName,
    required String direction,
    required double quantity,
    required String module,
    required String recordId,
    required String reason,
    required String actor,
    double? unitCost,
    String currency = IpbDefaults.baseCurrency,
    DatabaseExecutor? txn,
  }) async {
    if (!quantity.isFinite || quantity <= 0) return;
    if (direction != 'in' && direction != 'out') {
      throw ArgumentError('La dirección del movimiento IPB debe ser in u out.');
    }
    if (currency != IpbDefaults.baseCurrency) {
      throw StateError(
        'IPB está configurado en ${IpbDefaults.baseCurrency}. El ítem "$itemName" '
        'está en $currency; captura una tasa explícita antes de registrarlo. '
        'La app no inventa conversiones.',
      );
    }
    final db = _exec(txn);
    final movementKey = [
      module,
      recordId,
      reason,
      itemType,
      itemId,
      direction,
      quantity.toStringAsFixed(4),
    ].join('|');
    final duplicate = await db.query(
      'ipb_movements',
      columns: ['id'],
      where: 'movement_key = ?',
      whereArgs: [movementKey],
      limit: 1,
    );
    if (duplicate.isNotEmpty) return;

    final balance = await _balance(
      db,
      itemType: itemType,
      itemId: itemId,
      itemName: itemName,
      currency: currency,
    );
    final oldQuantity = _number(balance['quantity']);
    final oldTotal = _number(balance['total_cost']);
    final effectiveCost = direction == 'in'
        ? (unitCost ?? 0)
        : (unitCost != null && unitCost > 0
              ? unitCost
              : _number(balance['average_cost']));
    final movementTotal = quantity * effectiveCost;
    final newQuantity = direction == 'in'
        ? oldQuantity + quantity
        : oldQuantity - quantity;
    if (newQuantity < -0.000001) {
      throw StateError(
        'El kardex de "$itemName" no tiene saldo suficiente para este movimiento.',
      );
    }
    final cleanQuantity = newQuantity < 0 ? 0.0 : newQuantity;
    final newTotal = direction == 'in'
        ? oldTotal + movementTotal
        : (oldTotal - movementTotal).clamp(0.0, double.infinity).toDouble();
    final newAverage = cleanQuantity > 0 ? newTotal / cleanQuantity : 0.0;
    final now = DateTime.now().toUtc().toIso8601String();

    await db.insert('ipb_movements', {
      'id': _newId(),
      'movement_key': movementKey,
      'item_type': itemType,
      'item_id': itemId,
      'item_name': itemName,
      'direction': direction,
      'quantity': quantity,
      'unit_cost': effectiveCost,
      'total_cost': movementTotal,
      'currency': currency,
      'base_amount': movementTotal,
      'balance_after': cleanQuantity,
      'average_cost_after': newAverage,
      'module': module,
      'record_id': recordId,
      'reason': reason,
      'actor': actor,
      'happened_at': now,
      'created_at': now,
    });
    await db.update(
      'ipb_balances',
      {
        'quantity': cleanQuantity,
        'average_cost': newAverage,
        'total_cost': newTotal,
        'currency': currency,
        'updated_at': now,
      },
      where: 'item_type = ? AND item_id = ?',
      whereArgs: [itemType, itemId],
    );
  }

  @override
  Future<void> syncBom(
    String parentId,
    List<Map<String, Object?>> lines, {
    DatabaseExecutor? txn,
  }) async {
    final db = _exec(txn);
    await db.delete('ipb_bom', where: 'parent_id = ?', whereArgs: [parentId]);
    for (final line in lines) {
      final childId = (line['childId'] as String? ?? '').trim();
      if (childId.isEmpty) continue;
      await db.insert('ipb_bom', {
        'parent_id': parentId,
        'child_type': line['childType'] ?? 'inventory',
        'child_id': childId,
        'child_name': line['childName'] ?? '',
        'quantity': _number(line['quantity']),
      });
    }
  }

  @override
  Future<List<Map<String, Object?>>> movements({
    String? itemId,
    int limit = 300,
  }) async {
    await _database.ensureOpen();
    final rows = await _database.database.query(
      'ipb_movements',
      where: itemId == null ? null : 'item_id = ?',
      whereArgs: itemId == null ? null : [itemId],
      orderBy: 'happened_at DESC',
      limit: limit,
    );
    return rows.map((row) => Map<String, Object?>.from(row)).toList();
  }

  @override
  Future<Map<String, Object?>> valuation() async {
    await _database.ensureOpen();
    final rows = await _database.database.query('ipb_balances');
    final byCurrency = <String, double>{};
    var quantity = 0.0;
    var cost = 0.0;
    for (final row in rows) {
      final currency = row['currency'] as String? ?? IpbDefaults.baseCurrency;
      final rowCost = _number(row['total_cost']);
      quantity += _number(row['quantity']);
      cost += rowCost;
      byCurrency[currency] = (byCurrency[currency] ?? 0) + rowCost;
    }
    return {
      'count': rows.length,
      'totalQuantity': quantity,
      'totalCost': cost,
      'byCurrency': byCurrency,
    };
  }
}
