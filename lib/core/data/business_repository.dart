import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../config/ipb_gate.dart';
import '../services/inventory_service.dart';
import '../services/notification_service.dart';
import 'app_database.dart';
import 'backup_compatibility.dart';
import 'record_payload_guard.dart';
import 'schema_contract.dart';

/// Archivo de respaldo visible desde Ajustes → Historial de respaldos.
class BackupFileInfo {
  const BackupFileInfo({
    required this.name,
    required this.path,
    required this.kind,
    required this.size,
    required this.modified,
  });

  final String name;
  final String path;
  final String kind; // 'db' (SQLite) o 'json' (copias antiguas)
  final int size;
  final DateTime modified;
}

/// Resultado de importar un pedido de la tienda virtual.
class WebOrderImport {
  const WebOrderImport({required this.order, required this.isNew});

  final Map<String, Object?> order;
  final bool isNew;
}

class BusinessRepository {
  BusinessRepository(this._database, {IpbGate? ipbGate})
    : _ipbGate = ipbGate ?? IpbGate(),
      _ipbService = IpbInventoryService(_database);

  final AppDatabase _database;
  final IpbGate _ipbGate;
  final IpbInventoryService _ipbService;

  Database get _db => _database.database;

  /// Bandera reactiva de IPB. La UI la escucha; el repositorio es el único
  /// lugar que escribe en ella.
  IpbGate get ipbGate => _ipbGate;

  bool get ipbEnabled => _ipbGate.value;

  /// Servicio activo según la bandera. Las operaciones de negocio llaman a este
  /// getter, de modo que con IPB apagado no se escribe ni se calcula nada.
  InventoryService get inventory =>
      _ipbGate.value ? _ipbService : const NoOpInventoryService();

  /// Cambia cada vez que termina una importación para que el router y la UI
  /// vuelvan a leer `setup_completed` y las banderas sin reiniciar la app.
  final ValueNotifier<int> restoreRevision = ValueNotifier<int>(0);

  /// Reparación diferida de payloads heredados con fotos demasiado grandes.
  Future<void>? _payloadRepair;

  Future<void> loadFeatureFlags() async {
    _ipbGate.setLoaded(false);
  }

  Future<void> reloadAfterRestore() async {
    await loadFeatureFlags();
    _payloadRepair = null;
    restoreRevision.value++;
  }

  /// Ejecuta una sola vez por instancia (y tras cada restauración) la
  /// compactación de filas que ya no caben en el CursorWindow de Android.
  Future<void> _ensurePayloadsFitCursor() async {
    final pending = _payloadRepair;
    if (pending != null) return pending;
    final repair = RecordPayloadGuard.repairOversizedPayloads(_db);
    _payloadRepair = repair;
    try {
      await repair;
    } catch (_) {
      _payloadRepair = null;
      rethrow;
    }
  }

  Future<void> setIpbEnabled(
    bool enabled, {
    String actor = 'configuración',
  }) async {
    await setSetting('ipb_enabled', '$enabled', actor: actor);
    if (enabled) {
      await _ipbService.initializeOpeningBalances(actor: actor);
    }
    _ipbGate.setLoaded(enabled);
  }

  Future<Map<String, Object?>> ipbValuation() => inventory.valuation();

  Future<List<Map<String, Object?>>> ipbMovements({String? itemId}) =>
      inventory.movements(itemId: itemId);

  /// Garantiza que la base esté abierta antes de cualquier operación.
  /// Evita el error "database is closed" si un cierre inesperado alcanzó
  /// a una lectura pendiente de la interfaz.
  Future<void> _ready() => _database.ensureOpen();

  Future<List<Map<String, Object?>>> list(String module) async {
    await _ready();
    await _ensurePayloadsFitCursor();
    final rows = await _db.query(
      'records',
      where: 'module = ?',
      whereArgs: [module],
      orderBy: 'created_at DESC',
    );
    final records = rows.map(_decodeRecord).toList(growable: false);
    if (module == 'production') {
      return _attachProductImages(records);
    }
    return records;
  }

  /// Producción usa la foto vigente de «Productos, recetas y costos». No se
  /// duplica la imagen en cada registro de producción: se resuelve al leer,
  /// así un cambio de foto se refleja también en el historial y no engorda
  /// la base con varias copias del mismo base64.
  Future<List<Map<String, Object?>>> _attachProductImages(
    List<Map<String, Object?>> records,
  ) async {
    if (records.isEmpty) return records;
    final imagesByName = <String, String>{};
    for (final module in ['products', 'finished_products']) {
      final rows = await _db.query(
        'records',
        where: 'module = ?',
        whereArgs: [module],
      );
      for (final row in rows) {
        final item = _decodeRecord(row);
        final name = (item['name'] as String? ?? '').trim().toLowerCase();
        final image = _imageValue(item['imageData']);
        if (name.isEmpty || image == null || imagesByName.containsKey(name)) {
          continue;
        }
        imagesByName[name] = image;
      }
    }
    for (final record in records) {
      final name = (record['productName'] as String? ?? '')
          .trim()
          .toLowerCase();
      if (name.isEmpty) continue;
      // Las variantes se llaman «Receta · Variante»: si la foto sólo está en la
      // receta base, se usa esa misma imagen.
      final baseName = name.split(' · ').first;
      final image = imagesByName[name] ?? imagesByName[baseName];
      if (image != null) record['imageData'] = image;
    }
    return records;
  }

  static String? _imageValue(Object? value) {
    if (value is String && value.trim().isNotEmpty) return value;
    return null;
  }

  Future<List<Map<String, Object?>>> ingredientUsageHistory({
    String? itemId,
    required String itemName,
  }) async {
    final normalizedName = itemName.trim().toLowerCase();
    final productions = await list('production');
    final history = <Map<String, Object?>>[];
    for (final production in productions) {
      final consumption = production['consumption'];
      if (consumption is! List) continue;
      for (final rawEntry in consumption) {
        if (rawEntry is! Map) continue;
        final matchesId =
            itemId != null && itemId.isNotEmpty && rawEntry['itemId'] == itemId;
        final matchesName =
            (rawEntry['name'] as String? ?? '').trim().toLowerCase() ==
            normalizedName;
        if (!matchesId && !matchesName) continue;
        history.add({
          'productionId': production['id'],
          'date': production['date'] ?? '',
          'productName': production['productName'] ?? '',
          'batchCount': production['batchCount'],
          'quantity': _number(rawEntry['quantity']),
          'unit': rawEntry['unit'] ?? '',
        });
      }
    }
    history.sort((a, b) {
      final dateA = DateTime.tryParse(a['date'] as String? ?? '');
      final dateB = DateTime.tryParse(b['date'] as String? ?? '');
      return (dateB ?? DateTime(0)).compareTo(dateA ?? DateTime(0));
    });
    return history;
  }

  Future<Map<String, Object?>?> findByTitle(String module, String title) async {
    await _ready();
    final rows = await _db.query(
      'records',
      where: 'module = ? AND title = ? COLLATE NOCASE',
      whereArgs: [module, title],
      limit: 1,
    );
    return rows.isEmpty ? null : _decodeRecord(rows.first);
  }

  Future<Map<String, Object?>> createRecord(
    String module,
    Map<String, Object?> values, {
    required String actor,
  }) async {
    await _ready();
    values = await _cleanRecordValues(values);
    if (module == 'cash') _validateCashMovement(values);
    final now = DateTime.now().toUtc().toIso8601String();
    final id = _newId();
    final title = _titleOf(values);
    final row = {
      'id': id,
      'module': module,
      'title': title,
      'payload': jsonEncode(values),
      'created_at': now,
      'updated_at': now,
    };
    await _db.transaction((txn) async {
      if (module == 'cash') {
        await _validateDividendExpenseParticipant(txn, values);
      }
      await txn.insert('records', row);
      await _audit(txn, actor, 'crear', module, id, {'title': title});
      if (module == 'products' && values['productType'] == 'generico') {
        if (values['recipe'] is String &&
            (values['recipe'] as String).trim().isEmpty) {
          values['recipe'] = '[]';
          await txn.update(
            'records',
            {'payload': jsonEncode(values)},
            where: 'id = ?',
            whereArgs: [id],
          );
        }
        await inventory.syncBom(id, const [], txn: txn);
        for (final variant in _variantCombinations(values['variants'])) {
          final label = variant['label']! as String;
          final productName = label.isEmpty ? title : '$title · $label';
          final stock = variant['hasStock'] == true
              ? _number(variant['stock'])
              : _number(values['openingQuantity']);
          final price = variant['hasPrice'] == true
              ? _number(variant['price'])
              : _number(values['sellingPrice']);
          await _adjustFinishedStock(
            txn,
            productName,
            stock,
            now,
            actor: actor,
            unitCost: _number(values['unitCost']),
            recipeProduct: {
              ...values,
              'name': productName,
              'sellingPrice': price,
              if (variant['hasBreakdown'] == true)
                'priceBreakdown': variant['priceBreakdown'],
            },
            movementModule: 'products',
            movementRefId: id,
            movementReason: 'Alta de producto genérico',
          );
        }
      }
    });
    if (module == 'cash' && values['type'] == 'Ingreso') {
      // El corte automático no depende del cierre manual de caja: al registrar
      // una venta (ingreso) se reevalúa el umbral y se aplica el corte si la
      // ganancia acumulada ya lo alcanzó.
      final periodDate = (values['date'] as String? ?? '').trim();
      if (periodDate.isNotEmpty) {
        try {
          await _applyAutomaticDividendForPeriod(
            periodDate: periodDate,
            actor: actor,
          );
        } catch (error) {
          // La venta ya quedó guardada; un fallo del corte no debe impedirla.
          debugPrint(
            'No se pudo aplicar el corte automático al registrar el ingreso: '
            '$error',
          );
        }
      }
    }
    return {...values, 'id': id, 'title': title};
  }

  Future<void> updateRecord(
    String id,
    String module,
    Map<String, Object?> values, {
    required String actor,
  }) async {
    await _ready();
    // Se lee fuera de la transacción: getSetting usa otra conexión y dentro
    // de una transacción sqlite podría bloquearse.
    final webPaymentMethod = module == 'orders'
        ? await getSetting('vshop_default_payment_method') ?? 'Efectivo'
        : 'Efectivo';
    values = await _cleanRecordValues(values);
    await _db.transaction((txn) async {
      final existing = await txn.query(
        'records',
        where: 'id = ? AND module = ?',
        whereArgs: [id, module],
        limit: 1,
      );
      if (existing.isEmpty) {
        throw StateError(
          'El registro ya no existe o no pertenece a este módulo.',
        );
      }
      final previous = _decodeRecord(existing.first);
      final incoming = values;
      final previousPayload = Map<String, Object?>.from(previous)
        ..remove('id')
        ..remove('title');
      values = {...previousPayload, ...incoming};
      if (module == 'cash' && !_isAutomaticCashMovement(previous)) {
        _validateCashMovement(values);
        await _validateDividendExpenseParticipant(txn, values);
      }
      if (module == 'orders') {
        if (!incoming.containsKey('items') &&
            (incoming.containsKey('productName') ||
                incoming.containsKey('quantity'))) {
          final name = (values['productName'] as String? ?? '').trim();
          final quantity = _number(values['quantity']);
          values['items'] = name.isEmpty || quantity <= 0
              ? const []
              : [
                  {
                    'productName': name,
                    'quantity': quantity,
                    'unitPrice': _number(values['unitPrice']),
                  },
                ];
        }
      }
      final now = DateTime.now().toUtc().toIso8601String();
      if (module == 'purchases') {
        await _reconcilePurchase(txn, id, previous, values, now, actor: actor);
      } else if (module == 'production') {
        await _reconcileProduction(txn, id, previous, values, now, actor);
      } else if (module == 'cash' && _isAutomaticCashMovement(previous)) {
        throw StateError(
          'Este movimiento fue creado por otra operación. Edítala desde su módulo para conservar los saldos.',
        );
      } else if (module == 'customers' &&
          _number(previous['balance']) != _number(values['balance'])) {
        throw StateError(
          'El saldo del cliente se modifica desde los pedidos y sus pagos.',
        );
      } else if (module == 'products' && previous['name'] != values['name']) {
        await _ensureProductIsUnused(txn, previous);
      } else if (module == 'finished_products' &&
          (previous['name'] != values['name'] ||
              previous['unit'] != values['unit'])) {
        await _ensureProductIsUnused(txn, previous);
      }
      if (module == 'orders') {
        final isWebOrder =
            previous['origin'] == 'web' || values['origin'] == 'web';
        values['origin'] = isWebOrder ? 'web' : 'manual';
        var paid = _number(previous['paidAmount']);
        if (values.containsKey('paidAmount') &&
            paid != _number(values['paidAmount'])) {
          throw StateError(
            'Los pagos de un pedido no se editan; registra un nuevo movimiento de caja.',
          );
        }
        values['paidAmount'] = paid;
        if (values['status'] == 'Cancelado' && paid > 0) {
          throw StateError(
            'Registra primero la devolución del pago antes de cancelar el pedido.',
          );
        }
        final productName = (values['productName'] as String? ?? '').trim();
        final previousProductName = (previous['productName'] as String? ?? '')
            .trim();
        final lines = orderLines(values);
        final previousLines = orderLines(previous);
        for (final line in lines) {
          if (line['priceBreakdown'] != null) continue;
          final prior = previousLines
              .where(
                (candidate) =>
                    '${candidate['productName']}'.toLowerCase() ==
                    '${line['productName']}'.toLowerCase(),
              )
              .firstOrNull;
          if (prior != null) {
            line['priceBreakdown'] = prior['priceBreakdown'];
          }
        }
        final units = lines.fold<double>(
          0,
          (sum, line) => sum + _number(line['quantity']),
        );
        double effectivePrice;
        double newTotal;
        if (isWebOrder) {
          // El precio y la moneda los define VShop: no se recalcula con la
          // receta local ni se aplica ninguna conversión.
          newTotal = values.containsKey('total')
              ? _number(values['total'])
              : _number(previous['total']);
          effectivePrice = units > 0 ? newTotal / units : 0;
        } else if (lines.isNotEmpty) {
          newTotal = 0;
          for (final line in lines) {
            var price = _number(line['unitPrice']);
            if (price <= 0) {
              price = await _sellingPriceForProduct(
                txn,
                line['productName'] as String,
              );
            }
            if (price <= 0) {
              throw StateError(
                'El producto "${line['productName']}" no tiene un precio de venta válido en su receta.',
              );
            }
            line['unitPrice'] = price;
            line['lineTotal'] = _number(line['quantity']) * price;
            newTotal += _number(line['lineTotal']);
          }
          effectivePrice = units > 0 ? newTotal / units : 0;
          values
            ..['items'] = lines
            ..['productName'] = lines.first['productName']
            ..['quantity'] = units;
        } else {
          effectivePrice =
              productName.toLowerCase() == previousProductName.toLowerCase()
              ? _number(previous['unitPrice'])
              : await _sellingPriceForProduct(txn, productName);
          if (effectivePrice <= 0) {
            throw StateError(
              'El producto no tiene un precio de venta válido en su receta.',
            );
          }
          newTotal = _number(values['quantity']) * effectivePrice;
        }
        values
          ..['unitPrice'] = effectivePrice
          ..['total'] = newTotal;
        // Los pedidos web se cobran al marcarlos como entregados. Se registra
        // aquí, dentro de la misma transacción, un único movimiento de caja.
        final autoWebPayment =
            isWebOrder &&
            values['status'] == 'Entregado' &&
            previous['status'] != 'Entregado' &&
            paid < newTotal - 0.01;
        if (autoWebPayment) {
          paid = newTotal;
          values['paidAmount'] = paid;
        }
        if (paid > newTotal + 0.01) {
          throw StateError(
            'El nuevo total del pedido no puede ser menor que los pagos ya recibidos.',
          );
        }
        if (!isWebOrder &&
            values['status'] == 'Entregado' &&
            paid < newTotal - 0.01) {
          throw StateError(
            'No se puede marcar como entregado: falta cobrar '
            '${(newTotal - paid).toStringAsFixed(2)} CUP.',
          );
        }
        final newDeductsStock = [
          'Preparado',
          'Entregado',
        ].contains(values['status']);
        if (paid > 0 && !_orderStockDeducted(previous) && !newDeductsStock) {
          await _ensureOrderStockForLines(txn, orderLines(values));
        }
        await _reconcileOrderStock(
          txn,
          previous,
          values,
          now,
          actor,
          movementModule: values['origin'] == 'pos' ? 'pos' : 'orders',
          movementRefId: values['ipbRef'] as String? ?? id,
          movementReason: values['origin'] == 'pos' ? 'Venta POS' : 'Venta',
        );
        if (autoWebPayment) {
          await _insertRecord(
            txn,
            'cash',
            {
              'name': 'Pago de pedido web: ${values['customerName'] ?? ''}',
              'type': 'Ingreso',
              'category': 'Cobro de pedido web',
              'amount': newTotal,
              'date': values['deliveryDate'] ?? dateKey(),
              'notes':
                  'Pedido web ${values['vshopOrderNumber'] ?? id} · $webPaymentMethod',
              'paymentMethod': webPaymentMethod,
            },
            actor,
            now,
          );
        }
        if (isWebOrder && previous['status'] != values['status']) {
          await _queueVShopOrderStatus(txn, id, values, actor, now);
        }
        final oldOutstanding = previous['status'] == 'Cancelado'
            ? 0.0
            : _number(previous['total']) - _number(previous['paidAmount']);
        final newOutstanding = values['status'] == 'Cancelado'
            ? 0.0
            : _number(values['total']) - _number(values['paidAmount']);
        final oldCustomer = (previous['customerName'] as String? ?? '').trim();
        final newCustomer = (values['customerName'] as String? ?? '').trim();
        if (oldCustomer.toLowerCase() == newCustomer.toLowerCase()) {
          await _changeCustomerBalance(
            txn,
            newCustomer,
            newOutstanding - oldOutstanding,
            actor,
            DateTime.now().toUtc().toIso8601String(),
            createIfMissing: newOutstanding > oldOutstanding,
            phone: values['phone'] as String?,
            address: values['address'] as String?,
          );
        } else {
          await _changeCustomerBalance(
            txn,
            oldCustomer,
            -oldOutstanding,
            actor,
            DateTime.now().toUtc().toIso8601String(),
            createIfMissing: false,
          );
          await _changeCustomerBalance(
            txn,
            newCustomer,
            newOutstanding,
            actor,
            DateTime.now().toUtc().toIso8601String(),
            createIfMissing: newOutstanding > 0,
            phone: values['phone'] as String?,
            address: values['address'] as String?,
          );
        }
      }
      if (module == 'products') {
        final previousImage = _imageValue(previous['imageData']);
        final currentImage = _imageValue(values['imageData']);
        if (previousImage != currentImage && currentImage != null) {
          await _syncRecipeImageToFinishedStock(
            txn,
            (values['name'] as String? ?? previous['name'] as String? ?? '')
                .trim(),
            currentImage,
            now,
          );
        }
      }
      // El merge con el registro anterior puede reintroducir campos grandes.
      values = await _cleanRecordValues(values);
      final changed = await txn.update(
        'records',
        {
          'title': _titleOf(values),
          'payload': jsonEncode(values),
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ? AND module = ?',
        whereArgs: [id, module],
      );
      if (changed != 1) {
        throw StateError('No se pudo actualizar el registro.');
      }
      if (module == 'products' &&
          previous['productType'] == 'generico' &&
          values['productType'] == 'generico') {
        await _reconcileGenericVariants(
          txn,
          id,
          previous,
          values,
          now,
          actor: actor,
        );
      }
      if (module == 'orders') {
        final allDeliveries = await txn.query(
          'records',
          where: 'module = ?',
          whereArgs: ['delivery'],
        );
        final deliveries = allDeliveries
            .where((row) => _decodeRecord(row)['orderId'] == id)
            .toList();
        for (final delivery in deliveries) {
          final data = _decodeRecord(delivery);
          data
            ..['customerName'] = values['customerName'] ?? ''
            ..['productName'] = values['productName'] ?? ''
            ..['quantity'] = values['quantity'] ?? 0
            ..['date'] = values['deliveryDate'] ?? ''
            ..['address'] = values['address'] ?? ''
            ..['phone'] = values['phone'] ?? ''
            ..['items'] = values['items'] ?? const []
            ..['origin'] = values['origin'] ?? 'manual'
            ..['amount'] = values['total'] ?? 0
            ..['status'] = values['status'] == 'Entregado'
                ? 'Entregado'
                : values['status'] == 'Cancelado'
                ? 'Cancelado'
                : values['status'] == 'Preparado'
                ? 'Preparado'
                : 'Pendiente';
          await _updateRecord(
            txn,
            delivery['id']! as String,
            'delivery',
            data,
            DateTime.now().toUtc().toIso8601String(),
          );
        }
      }
      if (module == 'delivery' && values['orderId'] is String) {
        final orderId = values['orderId']! as String;
        if ((values['customerName'] as String? ?? '') !=
                (previous['customerName'] as String? ?? '') ||
            (values['productName'] as String? ?? '') !=
                (previous['productName'] as String? ?? '') ||
            _number(values['quantity']) != _number(previous['quantity']) ||
            _number(values['amount']) != _number(previous['amount'])) {
          throw StateError(
            'Para cambiar cliente, producto, cantidad o importe, edita el pedido relacionado.',
          );
        }
        final orderRows = await txn.query(
          'records',
          where: 'id = ? AND module = ?',
          whereArgs: [orderId, 'orders'],
          limit: 1,
        );
        if (orderRows.isEmpty) {
          throw StateError('No se encuentra el pedido asociado al reparto.');
        }
        final order = _decodeRecord(orderRows.first);
        final updatedOrder = Map<String, Object?>.from(order)
          ..['status'] = values['status'] ?? 'Pendiente'
          ..['deliveryDate'] = values['date'] ?? ''
          ..['address'] = values['address'] ?? ''
          ..['phone'] = values['phone'] ?? '';
        final orderTotal = _number(order['total']);
        var orderPaid = _number(order['paidAmount']);
        final webDelivery = order['origin'] == 'web';
        final autoWebPayment =
            webDelivery &&
            updatedOrder['status'] == 'Entregado' &&
            order['status'] != 'Entregado' &&
            orderPaid < orderTotal - 0.01;
        if (autoWebPayment) {
          orderPaid = orderTotal;
          updatedOrder['paidAmount'] = orderPaid;
        }
        if (!webDelivery &&
            updatedOrder['status'] == 'Entregado' &&
            orderPaid < orderTotal - 0.01) {
          throw StateError(
            'No se puede marcar como entregado: falta cobrar '
            '${(orderTotal - orderPaid).toStringAsFixed(2)} CUP.',
          );
        }
        if (updatedOrder['status'] == 'Cancelado' && orderPaid > 0) {
          throw StateError(
            'Registra primero la devolución del pago antes de cancelar el pedido.',
          );
        }
        if (autoWebPayment) {
          await _insertRecord(
            txn,
            'cash',
            {
              'name': 'Pago de pedido web: ${order['customerName'] ?? ''}',
              'type': 'Ingreso',
              'category': 'Cobro de pedido web',
              'amount': orderTotal,
              'date': values['date'] ?? dateKey(),
              'notes':
                  'Pedido web ${order['vshopOrderNumber'] ?? orderId} · $webPaymentMethod',
              'paymentMethod': webPaymentMethod,
            },
            actor,
            now,
          );
        }
        if (webDelivery && order['status'] != updatedOrder['status']) {
          await _queueVShopOrderStatus(txn, orderId, updatedOrder, actor, now);
        }
        final total = orderTotal;
        final paid = orderPaid;
        final oldOutstanding = order['status'] == 'Cancelado'
            ? 0.0
            : total - paid;
        final newOutstanding = updatedOrder['status'] == 'Cancelado'
            ? 0.0
            : total - paid;
        await _changeCustomerBalance(
          txn,
          (order['customerName'] as String? ?? '').trim(),
          newOutstanding - oldOutstanding,
          actor,
          now,
          createIfMissing: false,
        );
        await _reconcileOrderStock(
          txn,
          order,
          updatedOrder,
          now,
          actor,
          movementModule: order['origin'] == 'pos' ? 'pos' : 'orders',
          movementRefId: order['ipbRef'] as String? ?? orderId,
          movementReason: order['origin'] == 'pos' ? 'Venta POS' : 'Venta',
        );
        await _updateRecord(txn, orderId, 'orders', updatedOrder, now);
      }
      await _audit(txn, actor, 'actualizar', module, id, {
        'title': _titleOf(values),
      });
    });
  }

  Future<void> deleteRecord(
    String id,
    String module, {
    required String actor,
  }) async {
    await _ready();
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'records',
        where: 'id = ? AND module = ?',
        whereArgs: [id, module],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError(
          'El registro ya no existe o no pertenece a este módulo.',
        );
      }
      final record = _decodeRecord(rows.first);
      final now = DateTime.now().toUtc().toIso8601String();
      if (module == 'customers') {
        if (_number(record['balance']) != 0) {
          throw StateError(
            'No se puede eliminar un cliente con un saldo distinto de cero.',
          );
        }
      }
      if (module == 'purchases') {
        await _reconcilePurchase(
          txn,
          id,
          record,
          const {},
          now,
          actor: actor,
          deleting: true,
        );
      } else if (module == 'production') {
        await _reverseProduction(txn, record, now, actor);
      } else if (module == 'orders') {
        if (_number(record['paidAmount']) > 0) {
          throw StateError(
            'No se puede eliminar un pedido con pagos. Conserva su historial y cancélalo tras registrar la devolución.',
          );
        }
        await _reconcileOrderStock(
          txn,
          record,
          {...record, 'status': 'Pendiente'},
          now,
          actor,
          movementModule: record['origin'] == 'pos' ? 'pos' : 'orders',
          movementRefId: record['ipbRef'] as String? ?? id,
          movementReason: record['origin'] == 'pos' ? 'Venta POS' : 'Venta',
        );
        final outstanding = record['status'] == 'Cancelado'
            ? 0.0
            : _number(record['total']) - _number(record['paidAmount']);
        await _changeCustomerBalance(
          txn,
          (record['customerName'] as String? ?? '').trim(),
          -outstanding,
          actor,
          now,
          createIfMissing: false,
        );
        final allDeliveries = await txn.query(
          'records',
          where: 'module = ?',
          whereArgs: ['delivery'],
        );
        for (final delivery in allDeliveries) {
          if (_decodeRecord(delivery)['orderId'] == id) {
            await txn.delete(
              'records',
              where: 'id = ? AND module = ?',
              whereArgs: [delivery['id'], 'delivery'],
            );
          }
        }
      } else if (module == 'delivery' && record['orderId'] is String) {
        throw StateError(
          'Esta entrega está conectada a un pedido. Edita o elimina el pedido para conservar su relación.',
        );
      } else if (module == 'cash' && _isAutomaticCashMovement(record)) {
        throw StateError(
          'Este movimiento fue creado por otra operación. Edítala desde su módulo para conservar los saldos.',
        );
      } else if (module == 'inventory') {
        if (_number(record['quantity']) != 0) {
          throw StateError(
            'Ajusta primero las existencias a cero para no perder insumos.',
          );
        }
        await _ensureInventoryItemIsUnused(txn, record);
      } else if (module == 'products') {
        await _ensureProductIsUnused(txn, record);
      } else if (module == 'finished_products') {
        await _ensureFinishedProductIsUnused(txn, record);
      }
      final changed = await txn.delete(
        'records',
        where: 'id = ? AND module = ?',
        whereArgs: [id, module],
      );
      if (changed != 1) {
        throw StateError(
          'El registro ya no existe o no pertenece a este módulo.',
        );
      }
      await _audit(txn, actor, 'eliminar', module, id, const {});
    });
  }

  Future<void> _reconcilePurchase(
    DatabaseExecutor txn,
    String purchaseId,
    Map<String, Object?> previous,
    Map<String, Object?> values,
    String now, {
    required String actor,
    bool deleting = false,
  }) async {
    final oldName = (previous['itemName'] as String? ?? '').trim();
    final oldQuantity = _number(previous['quantity']);
    final newName = deleting
        ? ''
        : (values['itemName'] as String? ?? '').trim();
    final newQuantity = deleting ? 0.0 : _number(values['quantity']);
    var newUnitCost = deleting ? 0.0 : _number(values['unitCost']);
    final paid = deleting ? 0.0 : _number(values['paidAmount']);
    if (!deleting &&
        (newName.isEmpty ||
            !newQuantity.isFinite ||
            newQuantity <= 0 ||
            !newUnitCost.isFinite ||
            newUnitCost < 0)) {
      throw ArgumentError('Indica insumo, cantidad y costo válidos.');
    }
    final oldRows = await txn.query(
      'records',
      where: 'module = ? AND title = ? COLLATE NOCASE',
      whereArgs: ['inventory', oldName],
      limit: 1,
    );
    if (oldRows.isEmpty) {
      throw StateError('No se encuentra el insumo de la compra original.');
    }
    final oldItem = _decodeRecord(oldRows.first);
    final oldStock = _number(oldItem['quantity']);
    Map<String, Object?>? targetItem = oldItem;
    if (!deleting) {
      if (newName.toLowerCase() != oldName.toLowerCase()) {
        final targetRows = await txn.query(
          'records',
          where: 'module = ? AND title = ? COLLATE NOCASE',
          whereArgs: ['inventory', newName],
          limit: 1,
        );
        targetItem = targetRows.isEmpty
            ? null
            : _decodeRecord(targetRows.first);
      }
      if (newUnitCost <= 0 && targetItem != null) {
        newUnitCost = _number(targetItem['unitCost']);
      }
      final expectedUnit =
          (targetItem?['unit'] as String? ?? values['unit'] as String? ?? '')
              .trim();
      final suppliedUnit = (values['unit'] as String? ?? '').trim();
      if (expectedUnit.isEmpty ||
          (suppliedUnit.isNotEmpty && suppliedUnit != expectedUnit)) {
        throw StateError('La unidad del insumo no coincide con la compra.');
      }
      if (!newUnitCost.isFinite || newUnitCost <= 0) {
        throw StateError(
          'Indica un costo válido para el insumo antes de guardar la compra.',
        );
      }
      values
        ..['unit'] = expectedUnit
        ..['unitCost'] = newUnitCost
        ..['totalCost'] = newQuantity * newUnitCost;
      if (paid > newQuantity * newUnitCost) {
        throw ArgumentError(
          'El importe pagado no puede superar el total de la compra.',
        );
      }
    }

    if (!deleting && oldName.toLowerCase() == newName.toLowerCase()) {
      final adjusted = oldStock - oldQuantity + newQuantity;
      if (adjusted < 0) {
        throw StateError(
          'No se puede reducir la compra: parte de esas existencias ya se consumió.',
        );
      }
      final inventory = Map<String, Object?>.from(oldItem)
        ..['quantity'] = adjusted
        ..['unitCost'] = newUnitCost
        ..['supplier'] = values['supplier'] ?? oldItem['supplier']
        ..['date'] = values['date'] ?? oldItem['date'];
      await _updateRecord(
        txn,
        oldItem['id']! as String,
        'inventory',
        inventory,
        now,
      );
    } else {
      final adjustedOldStock = oldStock - oldQuantity;
      if (adjustedOldStock < 0) {
        throw StateError(
          'No se puede cambiar esta compra: parte de esas existencias ya se consumió.',
        );
      }
      final updatedOld = Map<String, Object?>.from(oldItem)
        ..['quantity'] = adjustedOldStock;
      await _updateRecord(
        txn,
        oldItem['id']! as String,
        'inventory',
        updatedOld,
        now,
      );
      if (!deleting) {
        if (targetItem == null) {
          await _insertRecord(
            txn,
            'inventory',
            {
              'name': newName,
              'unit': values['unit'] ?? 'unidad',
              'quantity': newQuantity,
              'unitCost': newUnitCost,
              'minimum': 0,
              'supplier': values['supplier'] ?? '',
              'date': values['date'] ?? '',
            },
            actor,
            now,
          );
        } else {
          final item = targetItem;
          if (item['unit'] != values['unit']) {
            throw StateError(
              'La unidad del insumo no coincide con la unidad de la compra.',
            );
          }
          final updated = Map<String, Object?>.from(item)
            ..['quantity'] = _number(item['quantity']) + newQuantity
            ..['unitCost'] = newUnitCost
            ..['supplier'] = values['supplier'] ?? item['supplier'];
          await _updateRecord(
            txn,
            item['id']! as String,
            'inventory',
            updated,
            now,
          );
        }
      }
    }

    final cashRows = await txn.query(
      'records',
      where: 'module = ?',
      whereArgs: ['cash'],
    );
    final linkedCash = cashRows.where((row) {
      final movement = _decodeRecord(row);
      return (movement['notes'] as String? ?? '').contains(purchaseId);
    }).toList();
    for (final cashRow in linkedCash) {
      if (deleting || paid == 0) {
        await txn.delete(
          'records',
          where: 'id = ? AND module = ?',
          whereArgs: [cashRow['id'], 'cash'],
        );
      } else {
        final movement = _decodeRecord(cashRow)
          ..['name'] = 'Pago de compra: $newName'
          ..['amount'] = paid
          ..['date'] = values['date'] ?? ''
          ..['paymentMethod'] = values['paymentMethod'] ?? '';
        await _updateRecord(
          txn,
          cashRow['id']! as String,
          'cash',
          movement,
          now,
        );
      }
    }
    if (!deleting && paid > 0 && linkedCash.isEmpty) {
      await _insertRecord(
        txn,
        'cash',
        {
          'name': 'Pago de compra: $newName',
          'type': 'Gasto',
          'category': 'Compra de inventario',
          'amount': paid,
          'date': values['date'] ?? '',
          'notes': 'Pago registrado desde la compra $purchaseId',
        },
        actor,
        now,
      );
    }
  }

  Future<void> _reconcileProduction(
    DatabaseExecutor txn,
    String productionId,
    Map<String, Object?> previous,
    Map<String, Object?> values,
    String now,
    String actor,
  ) async {
    final oldQuantity = _number(previous['quantity']);
    final productName = (values['productName'] as String? ?? '').trim();
    final products = await txn.query(
      'records',
      where: 'module = ? AND title = ? COLLATE NOCASE',
      whereArgs: ['products', productName],
      limit: 1,
    );
    if (products.isEmpty) {
      throw StateError('No se encuentra la receta del producto indicado.');
    }
    final product = _decodeRecord(products.first);
    final generic = product['productType'] == 'generico';
    final newQuantity = _number(values['quantity']);
    values
      ..remove('yieldCount')
      ..remove('batchCount');
    final oldDefective = _number(previous['defective']);
    final oldLost = _number(previous['lost']);
    final newDefective = _number(values['defective']);
    final newLost = _number(values['lost']);
    if (!newQuantity.isFinite || newQuantity <= 0) {
      throw ArgumentError('La cantidad producida debe ser mayor que cero.');
    }
    if (!newDefective.isFinite ||
        !newLost.isFinite ||
        newDefective < 0 ||
        newLost < 0 ||
        newDefective + newLost > newQuantity) {
      throw ArgumentError(
        'Defectos y pérdidas no pueden superar la cantidad producida.',
      );
    }
    final oldConsumption = previous['consumption'];
    if (oldConsumption is! List) {
      if (oldQuantity != newQuantity ||
          previous['productName'] != values['productName'] ||
          oldDefective != newDefective ||
          oldLost != newLost) {
        throw StateError(
          'Esta producción antigua no guarda el detalle de sus movimientos y no se puede ajustar con seguridad.',
        );
      }
      values
        ..['totalCost'] = previous['totalCost'] ?? 0
        ..['unitCost'] = previous['unitCost'] ?? 0
        ..['goodQuantity'] = previous['goodQuantity'];
      return;
    }
    List<dynamic> recipe = const [];
    if (!generic) {
      final decoded = jsonDecode(product['recipe'] as String? ?? '');
      if (decoded is! List || decoded.isEmpty) {
        throw StateError('El producto no tiene una receta válida.');
      }
      recipe = decoded;
    }
    if (!generic && recipe.isEmpty) {
      throw StateError('El producto no tiene una receta válida.');
    }
    final newGood = newQuantity - newDefective - newLost;
    final ipbRef = previous['ipbRef'] as String? ?? productionId;
    final adjustmentRef = '$ipbRef-$now';

    final oldUsed = <String, double>{};
    for (final entry in oldConsumption) {
      if (entry is! Map || entry['itemId'] is! String) {
        throw StateError(
          'El historial de consumo de esta producción no es válido.',
        );
      }
      final itemId = entry['itemId']! as String;
      oldUsed[itemId] = (oldUsed[itemId] ?? 0) + _number(entry['quantity']);
    }
    final newUsed = <String, double>{};
    final itemById = <String, Map<String, Object?>>{};
    for (final entry in recipe) {
      if (entry is! Map) {
        throw StateError('La receta contiene un ingrediente inválido.');
      }
      final name = (entry['name'] as String? ?? '').trim();
      final amount =
          _recipeQuantityPerUnit(product, entry['quantity']) * newQuantity;
      final rows = await txn.query(
        'records',
        where: 'module = ? AND title = ? COLLATE NOCASE',
        whereArgs: ['inventory', name],
        limit: 1,
      );
      if (rows.isEmpty || amount <= 0) {
        throw StateError('No se encuentra un insumo de la receta: $name.');
      }
      final item = _decodeRecord(rows.first);
      final itemId = item['id']! as String;
      itemById[itemId] = item;
      newUsed[itemId] = (newUsed[itemId] ?? 0) + amount;
    }

    var totalCost = generic ? _number(product['unitCost']) * newGood : 0.0;
    final consumption = <Map<String, Object?>>[];
    for (final itemId in {...oldUsed.keys, ...newUsed.keys}) {
      final item =
          itemById[itemId] ?? await _loadRecord(txn, itemId, 'inventory');
      final quantity =
          _number(item['quantity']) +
          (oldUsed[itemId] ?? 0) -
          (newUsed[itemId] ?? 0);
      if (quantity < 0) {
        throw StateError(
          'Existencias insuficientes para ajustar la producción de ${item['title']}.',
        );
      }
      final used = newUsed[itemId] ?? 0;
      final itemCost = await inventory.effectiveUnitCost(
        itemType: 'inventory',
        itemId: itemId,
        fallback: _number(item['unitCost']),
        txn: txn,
      );
      totalCost += used * itemCost;
      if (used > 0) {
        consumption.add({
          'itemId': itemId,
          'name': item['title'],
          'quantity': used,
          'unit': item['unit'] ?? '',
          'remaining': quantity,
        });
      }
      final updated = Map<String, Object?>.from(item)..['quantity'] = quantity;
      await _updateRecord(txn, itemId, 'inventory', updated, now);
      final returned = oldUsed[itemId] ?? 0;
      if (returned > 0) {
        await inventory.recordMovement(
          itemType: 'inventory',
          itemId: itemId,
          itemName: item['title'] as String? ?? 'Insumo',
          direction: 'in',
          quantity: returned,
          unitCost: itemCost,
          module: 'production',
          recordId: adjustmentRef,
          reason: 'Devolución de producción editada',
          actor: actor,
          txn: txn,
        );
      }
      if (used > 0) {
        await inventory.recordMovement(
          itemType: 'inventory',
          itemId: itemId,
          itemName: item['title'] as String? ?? 'Insumo',
          direction: 'out',
          quantity: used,
          unitCost: itemCost,
          module: 'production',
          recordId: adjustmentRef,
          reason: 'Ajuste de producción',
          actor: actor,
          txn: txn,
        );
      }
    }
    final effectiveCost = _productionUnitCost(values, totalCost, newGood);
    values
      ..['totalCost'] = totalCost
      ..['unitCost'] = effectiveCost
      ..['consumption'] = consumption
      ..['ipbRef'] = ipbRef;
    final oldGood = previous['goodQuantity'] == null
        ? oldQuantity - oldDefective - oldLost
        : _number(previous['goodQuantity']);
    final oldProductName = (previous['productName'] as String? ?? '').trim();
    final productionMinimum = values.containsKey('minimum')
        ? _number(values['minimum'])
        : null;
    if (oldProductName.toLowerCase() == productName.toLowerCase()) {
      await _adjustFinishedStock(
        txn,
        productName,
        newGood - oldGood,
        now,
        actor: actor,
        unitCost: effectiveCost,
        minimum: productionMinimum,
        recipeProduct: product,
        movementModule: 'production',
        movementRefId: adjustmentRef,
        movementReason: 'Ajuste de producción',
      );
    } else {
      await _adjustFinishedStock(
        txn,
        oldProductName,
        -oldGood,
        now,
        actor: actor,
        movementModule: 'production',
        movementRefId: adjustmentRef,
        movementReason: 'Ajuste de producción (producto anterior)',
      );
      await _adjustFinishedStock(
        txn,
        productName,
        newGood,
        now,
        actor: actor,
        unitCost: effectiveCost,
        minimum: productionMinimum,
        recipeProduct: product,
        movementModule: 'production',
        movementRefId: adjustmentRef,
        movementReason: 'Ajuste de producción',
      );
    }
    values['goodQuantity'] = newGood;
  }

  Future<void> _adjustFinishedStock(
    DatabaseExecutor txn,
    String name,
    double delta,
    String now, {
    required String actor,
    double? unitCost,
    double? minimum,
    Map<String, Object?>? recipeProduct,
    String movementModule = 'stock',
    String? movementRefId,
    String movementReason = 'Movimiento de existencias',
  }) async {
    if (delta == 0 &&
        minimum == null &&
        unitCost == null &&
        recipeProduct == null) {
      return;
    }
    final cleanName = name.trim();
    final rows = await txn.query(
      'records',
      where: 'module = ? AND title = ? COLLATE NOCASE',
      whereArgs: ['finished_products', cleanName],
      limit: 1,
    );
    if (rows.isEmpty) {
      if (delta < 0) {
        throw StateError(
          'No existe inventario del producto "$cleanName" para devolver o descontar sus unidades.',
        );
      }
      final created = await _insertRecord(
        txn,
        'finished_products',
        {
          'name': cleanName,
          'unit': 'unidad',
          'quantity': delta,
          'unitCost': unitCost ?? 0,
          'sellingPrice': recipeProduct?['sellingPrice'] ?? 0,
          'minimum': minimum ?? _number(recipeProduct?['minimum']),
          'imageData': ?_imageValue(recipeProduct?['imageData']),
          'sku': recipeProduct?['sku'] ?? '',
          'productType': recipeProduct?['productType'] ?? 'elaborado',
          'variants': recipeProduct?['variants'] ?? '',
          'priceBreakdown': recipeProduct?['priceBreakdown'] ?? '',
          'date': DateFormat('yyyy-MM-dd').format(DateTime.now()),
        },
        actor,
        now,
      );
      await _recordFinishedMovement(
        txn,
        created['id']! as String,
        cleanName,
        delta,
        now,
        actor: actor,
        unitCost: unitCost,
        module: movementModule,
        refId: movementRefId,
        reason: movementReason,
      );
      return;
    }
    final item = _decodeRecord(rows.first);
    final quantity = _number(item['quantity']) + delta;
    if (quantity < 0) {
      throw StateError(
        'No hay existencias suficientes de "$cleanName" para completar la operación.',
      );
    }
    final updated = Map<String, Object?>.from(item)..['quantity'] = quantity;
    if (unitCost != null) updated['unitCost'] = unitCost;
    if (minimum != null) updated['minimum'] = minimum;
    if (recipeProduct != null) {
      updated['sellingPrice'] = _number(recipeProduct['sellingPrice']);
      updated['priceBreakdown'] = recipeProduct['priceBreakdown'] ?? '';
    }
    // La foto de «Productos, recetas y costos» es la fuente de verdad: si la
    // receta tiene imagen, se copia al producto terminado aunque antes tuviera
    // una foto antigua. VShop y Producción muestran siempre la misma foto.
    final recipeImage = _imageValue(recipeProduct?['imageData']);
    if (recipeImage != null) {
      updated['imageData'] = recipeImage;
    }
    await _updateRecord(
      txn,
      item['id']! as String,
      'finished_products',
      updated,
      now,
    );
    await _recordFinishedMovement(
      txn,
      item['id']! as String,
      cleanName,
      delta,
      now,
      actor: actor,
      unitCost: unitCost,
      module: movementModule,
      refId: movementRefId,
      reason: movementReason,
    );
  }

  /// Copia la foto de la receta a sus productos terminados (incluidas las
  /// variantes) para que la tienda conserve una única imagen visible.
  Future<void> _syncRecipeImageToFinishedStock(
    DatabaseExecutor txn,
    String productName,
    String imageData,
    String now,
  ) async {
    final normalized = productName.trim().toLowerCase();
    if (normalized.isEmpty) return;
    final variantPrefix = '$normalized · ';
    final rows = await txn.query(
      'records',
      where: 'module = ?',
      whereArgs: ['finished_products'],
    );
    for (final row in rows) {
      final item = _decodeRecord(row);
      final title = (item['name'] as String? ?? '').trim().toLowerCase();
      if (title != normalized && !title.startsWith(variantPrefix)) continue;
      if (_imageValue(item['imageData']) == imageData) continue;
      await _updateRecord(txn, row['id']! as String, 'finished_products', {
        ...item,
        'imageData': imageData,
      }, now);
    }
  }

  Future<void> _recordFinishedMovement(
    DatabaseExecutor txn,
    String itemId,
    String itemName,
    double delta,
    String now, {
    required String actor,
    double? unitCost,
    required String module,
    String? refId,
    required String reason,
  }) async {
    if (delta == 0) return;
    await inventory.recordMovement(
      itemType: 'finished_products',
      itemId: itemId,
      itemName: itemName,
      direction: delta > 0 ? 'in' : 'out',
      quantity: delta.abs(),
      unitCost: delta > 0 ? unitCost : null,
      module: module,
      recordId: refId ?? itemId,
      reason: reason,
      actor: actor,
      txn: txn,
    );
  }

  /// Concilia las filas terminadas de un producto genérico al editarlo. Los
  /// precios se sobrescriben y la diferencia de existencia se registra en el
  /// kardex. Las variantes eliminadas se conservan para no perder historial.
  Future<void> _reconcileGenericVariants(
    DatabaseExecutor txn,
    String productId,
    Map<String, Object?> previous,
    Map<String, Object?> values,
    String now, {
    required String actor,
  }) async {
    final previousName = (previous['name'] as String? ?? '').trim();
    final newName = (values['name'] as String? ?? '').trim();
    final unitCost = _number(values['unitCost']);
    final defaultQuantity = _number(values['openingQuantity']);
    final defaultPrice = _number(values['sellingPrice']);
    final adjustmentRef = '$productId-$now';

    for (final variant in _variantCombinations(values['variants'])) {
      final label = variant['label']! as String;
      final name = label.isEmpty ? newName : '$newName · $label';
      final previousVariantName = label.isEmpty
          ? previousName
          : '$previousName · $label';
      final stock = variant['hasStock'] == true
          ? _number(variant['stock'])
          : defaultQuantity;
      final price = variant['hasPrice'] == true
          ? _number(variant['price'])
          : defaultPrice;

      final rows = await txn.query(
        'records',
        where: 'module = ? AND title = ? COLLATE NOCASE',
        whereArgs: ['finished_products', name],
        limit: 1,
      );
      final existing = rows.isEmpty
          ? await txn.query(
              'records',
              where: 'module = ? AND title = ? COLLATE NOCASE',
              whereArgs: ['finished_products', previousVariantName],
              limit: 1,
            )
          : rows;

      if (existing.isEmpty) {
        await _adjustFinishedStock(
          txn,
          name,
          stock,
          now,
          actor: actor,
          unitCost: unitCost,
          recipeProduct: {
            ...values,
            'name': name,
            'sellingPrice': price,
            if (variant['hasBreakdown'] == true)
              'priceBreakdown': variant['priceBreakdown'],
          },
          movementModule: 'products',
          movementRefId: adjustmentRef,
          movementReason: 'Alta de variante al editar producto',
        );
        continue;
      }

      final item = _decodeRecord(existing.first);
      final itemId = item['id']! as String;
      final delta = stock - _number(item['quantity']);
      final updated = Map<String, Object?>.from(item)
        ..['name'] = name
        ..['quantity'] = stock
        ..['unitCost'] = unitCost
        ..['sellingPrice'] = price
        ..['productType'] = 'generico'
        ..['variants'] = values['variants'] ?? ''
        ..['priceBreakdown'] = variant['hasBreakdown'] == true
            ? variant['priceBreakdown']
            : values['priceBreakdown'] ?? '';
      await _updateRecord(txn, itemId, 'finished_products', updated, now);
      if (delta == 0) continue;
      await inventory.recordMovement(
        itemType: 'finished_products',
        itemId: itemId,
        itemName: name,
        direction: delta > 0 ? 'in' : 'out',
        quantity: delta.abs(),
        unitCost: delta > 0 ? unitCost : null,
        module: 'products',
        recordId: adjustmentRef,
        reason: 'Ajuste al editar producto genérico',
        actor: actor,
        txn: txn,
      );
    }
  }

  Future<Map<String, Object?>> _loadRecord(
    DatabaseExecutor txn,
    String id,
    String module,
  ) async {
    final rows = await txn.query(
      'records',
      where: 'id = ? AND module = ?',
      whereArgs: [id, module],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw StateError('No se encuentra un insumo utilizado anteriormente.');
    }
    return _decodeRecord(rows.first);
  }

  Future<void> _reverseProduction(
    DatabaseExecutor txn,
    Map<String, Object?> production,
    String now,
    String actor,
  ) async {
    final consumption = production['consumption'];
    if (consumption is! List) {
      throw StateError(
        'Esta producción antigua no guarda el consumo detallado y no se puede eliminar de forma segura.',
      );
    }
    for (final entry in consumption) {
      if (entry is! Map || entry['itemId'] is! String) {
        throw StateError(
          'El historial de consumo de esta producción no es válido.',
        );
      }
      final id = entry['itemId']! as String;
      final item = await _loadRecord(txn, id, 'inventory');
      final updated = Map<String, Object?>.from(item)
        ..['quantity'] = _number(item['quantity']) + _number(entry['quantity']);
      await _updateRecord(txn, id, 'inventory', updated, now);
    }
    final goodQuantity = production['goodQuantity'];
    if (goodQuantity == null) {
      throw StateError(
        'Esta producción no guarda las unidades ingresadas al inventario.',
      );
    }
    await _adjustFinishedStock(
      txn,
      production['productName'] as String? ?? '',
      -_number(goodQuantity),
      now,
      actor: actor,
    );
  }

  /// Asienta (o corrige) el cierre diario dentro de `cash` para poder filtrarlo
  /// por fecha desde Finanzas y desde Reportes. Es un registro informativo:
  /// su tipo `Cierre` no cuenta como ingreso ni como gasto.
  Future<void> _syncCashClosingRecord(
    DatabaseExecutor txn,
    Map<String, Object?> session,
    String actor,
    String now,
  ) async {
    final sessionId = session['id']! as String;
    final date = session['date'] as String? ?? dateKey();
    final rows = await txn.query(
      'records',
      where: 'module = ?',
      whereArgs: ['cash'],
    );
    final existing = rows
        .map(_decodeRecord)
        .where((row) => row['cashSessionId'] == sessionId)
        .firstOrNull;
    final closing = session['closingAmount'];
    if (closing == null) {
      if (existing != null) {
        await txn.delete(
          'records',
          where: 'id = ? AND module = ?',
          whereArgs: [existing['id'], 'cash'],
        );
      }
      return;
    }
    final expected = _number(session['expectedAmount']);
    final difference = _number(session['difference']);
    final values = <String, Object?>{
      'name': 'Cierre de caja $date',
      'type': cashClosingType,
      'category': cashClosingCategory,
      'amount': closing,
      'date': date,
      'paymentMethod': 'Efectivo',
      'responsible': actor,
      'cashSessionId': sessionId,
      'openingAmount': _number(session['openingAmount']),
      'expectedAmount': expected,
      'difference': difference,
      'dailySales': _number(session['dailySales']),
      'notes':
          'Cierre del $date · esperado ${expected.toStringAsFixed(2)} · '
          'contado ${_number(closing).toStringAsFixed(2)} · '
          'diferencia ${difference.toStringAsFixed(2)} CUP',
    };
    if (existing == null) {
      await _insertRecord(txn, 'cash', values, actor, now);
    } else {
      await _updateRecord(txn, existing['id']! as String, 'cash', values, now);
    }
  }

  bool _isAutomaticCashMovement(Map<String, Object?> movement) {
    final category = movement['category'];
    final notes = movement['notes'] as String? ?? '';
    return movement['type'] == cashClosingType ||
        movement['cashSessionId'] != null ||
        category == cashClosingCategory ||
        category == 'Compra de inventario' ||
        category == 'Cobro de pedido' ||
        category == 'Cobro de pedido web' ||
        category == 'Cobro POS' ||
        category == 'Retiro de ganancias' ||
        notes.contains('Pago de pedido') ||
        notes.contains('Pedido web') ||
        notes.contains('Pago registrado desde la compra');
  }

  Future<void> _ensureInventoryItemIsUnused(
    DatabaseExecutor txn,
    Map<String, Object?> item,
  ) async {
    final products = await txn.query(
      'records',
      where: 'module = ?',
      whereArgs: ['products'],
    );
    for (final row in products) {
      final product = _decodeRecord(row);
      final recipe = jsonDecode(product['recipe'] as String? ?? '[]');
      if (recipe is List &&
          recipe.any(
            (entry) =>
                entry is Map &&
                (entry['name'] as String? ?? '').toLowerCase() ==
                    (item['name'] as String? ?? '').toLowerCase(),
          )) {
        throw StateError(
          'Este insumo forma parte de una receta. Actualiza primero las recetas que lo utilizan.',
        );
      }
    }
  }

  Future<void> _ensureProductIsUnused(
    DatabaseExecutor txn,
    Map<String, Object?> product,
  ) async {
    final finishedRows = await txn.query(
      'records',
      where: 'module = ? AND title = ? COLLATE NOCASE',
      whereArgs: ['finished_products', product['name']],
      limit: 1,
    );
    if (finishedRows.isNotEmpty &&
        _number(_decodeRecord(finishedRows.first)['quantity']) > 0) {
      throw StateError(
        'El producto todavía tiene existencias. Ajusta el inventario antes de cambiarlo o eliminarlo.',
      );
    }
    for (final module in ['production', 'orders']) {
      final rows = await txn.query(
        'records',
        where: 'module = ?',
        whereArgs: [module],
      );
      if (rows.any(
        (row) =>
            (_decodeRecord(row)['productName'] as String? ?? '')
                .toLowerCase() ==
            (product['name'] as String? ?? '').toLowerCase(),
      )) {
        throw StateError(
          'Este producto ya aparece en producciones o pedidos y debe conservarse para el historial.',
        );
      }
    }
  }

  Future<void> _ensureFinishedProductIsUnused(
    DatabaseExecutor txn,
    Map<String, Object?> product,
  ) async {
    if (_number(product['quantity']) != 0) {
      throw StateError(
        'Ajusta primero las existencias a cero para no perder productos registrados.',
      );
    }
    await _ensureProductIsUnused(txn, product);
  }

  static bool _orderStockDeducted(Map<String, Object?> order) {
    final flag = order['stockDeducted'];
    if (flag is bool) return flag;
    // Los pedidos antiguos no guardaban la marca; si ya estaban preparados o
    // entregados, sus unidades ya debían estar descontadas.
    return ['Preparado', 'Entregado'].contains(order['status']);
  }

  /// Estado que se envía a VShop cuando cambia un pedido web en la app.
  static String vshopStatusForLocal(String status) => switch (status) {
    'Preparado' => 'preparing',
    'Entregado' => 'delivered',
    'Cancelado' => 'cancelled',
    _ => 'pending',
  };

  /// Líneas reales de un pedido. Los pedidos web guardan `items` (varios
  /// productos); los pedidos manuales antiguos se normalizan a una línea.
  static List<Map<String, Object?>> orderLines(Map<String, Object?> order) {
    final raw = order['items'];
    if (raw is List && raw.isNotEmpty) {
      final lines = <Map<String, Object?>>[];
      for (final entry in raw) {
        if (entry is! Map) continue;
        final line = Map<String, Object?>.from(entry);
        final name = (line['productName'] as String? ?? '').trim();
        final quantity = _number(line['quantity']);
        if (name.isEmpty || quantity <= 0) continue;
        line
          ..['productName'] = name
          ..['quantity'] = quantity
          ..['unitPrice'] = _number(line['unitPrice']);
        lines.add(line);
      }
      if (lines.isNotEmpty) return lines;
    }
    final name = (order['productName'] as String? ?? '').trim();
    final quantity = _number(order['quantity']);
    if (name.isEmpty || quantity <= 0) return const [];
    return [
      {
        'productName': name,
        'quantity': quantity,
        'unitPrice': _number(order['unitPrice']),
      },
    ];
  }

  /// Valida existencias sumando todas las líneas del mismo producto antes de
  /// descontar, para que dos líneas pequeñas no se comprueben por separado.
  Future<void> _ensureOrderStockForLines(
    DatabaseExecutor db,
    List<Map<String, Object?>> lines,
  ) async {
    final needed = <String, double>{};
    final names = <String, String>{};
    for (final line in lines) {
      final name = (line['productName'] as String? ?? '').trim();
      final quantity = _number(line['quantity']);
      if (name.isEmpty || quantity <= 0) continue;
      final key = name.toLowerCase();
      needed[key] = (needed[key] ?? 0) + quantity;
      names[key] = name;
    }
    for (final entry in needed.entries) {
      await _ensureOrderStockAvailable(db, names[entry.key]!, entry.value);
    }
  }

  Future<double> _finishedStockFor(
    DatabaseExecutor db,
    String productName,
  ) async {
    final name = productName.trim();
    if (name.isEmpty) return 0;
    final rows = await db.query(
      'records',
      where: 'module = ? AND title = ? COLLATE NOCASE',
      whereArgs: ['finished_products', name],
      limit: 1,
    );
    return rows.isEmpty ? 0 : _number(_decodeRecord(rows.first)['quantity']);
  }

  Future<void> _ensureOrderStockAvailable(
    DatabaseExecutor db,
    String productName,
    double quantity,
  ) async {
    final name = productName.trim();
    final available = await _finishedStockFor(db, name);
    if (quantity > available + 0.000001) {
      throw StateError(
        'No hay existencias suficientes de "$name": disponible '
        '${available.toStringAsFixed(2)}, se necesitan '
        '${quantity.toStringAsFixed(2)}. '
        'No se registró la venta ni cambió el estado del pedido.',
      );
    }
  }

  Future<void> _reconcileOrderStock(
    DatabaseExecutor txn,
    Map<String, Object?> previous,
    Map<String, Object?> values,
    String now,
    String actor, {
    String movementModule = 'orders',
    String? movementRefId,
    String movementReason = 'Venta',
  }) async {
    final oldDeducted = _orderStockDeducted(previous);
    final newDeducted = ['Preparado', 'Entregado'].contains(values['status']);
    final oldLines = oldDeducted
        ? orderLines(previous)
        : const <Map<String, Object?>>[];
    final newLines = newDeducted
        ? orderLines(values)
        : const <Map<String, Object?>>[];
    final changes = <String, double>{};
    final names = <String, String>{};
    for (final line in oldLines) {
      final name = (line['productName'] as String? ?? '').trim();
      final quantity = _number(line['quantity']);
      if (name.isEmpty || quantity <= 0) continue;
      final key = name.toLowerCase();
      changes[key] = (changes[key] ?? 0) + quantity;
      names[key] = name;
    }
    for (final line in newLines) {
      final name = (line['productName'] as String? ?? '').trim();
      final quantity = _number(line['quantity']);
      if (name.isEmpty || quantity <= 0) continue;
      final key = name.toLowerCase();
      changes[key] = (changes[key] ?? 0) - quantity;
      names[key] = name;
    }
    // Cada reconciliación es una revisión distinta: si un pedido vuelve a
    // Entregado después de haberse devuelto, su salida no debe colisionar con
    // la salida original por la clave de idempotencia del kardex.
    final movementRef = '${movementRefId ?? 'order'}-$now';
    for (final entry in changes.entries) {
      if (entry.value == 0) continue;
      final name = names[entry.key]!;
      if (entry.value < 0) {
        await _ensureOrderStockAvailable(txn, name, -entry.value);
      }
      await _adjustFinishedStock(
        txn,
        name,
        entry.value,
        now,
        actor: actor,
        movementModule: movementModule,
        movementRefId: movementRef,
        movementReason: entry.value < 0
            ? movementReason
            : 'Devolución de $movementReason',
      );
    }
    values['stockDeducted'] = newDeducted;
  }

  Future<int> count(String module) async {
    await _ready();
    final result = await _db.rawQuery(
      'SELECT COUNT(*) AS count FROM records WHERE module = ?',
      [module],
    );
    return Sqflite.firstIntValue(result) ?? 0;
  }

  // ---------------------------------------------------------------------------
  // Apertura y cierre diario de caja
  // ---------------------------------------------------------------------------

  static const cashSessionsModule = 'cash_sessions';

  static String dateKey([DateTime? at]) {
    final date = at ?? DateTime.now();
    return '${date.year.toString().padLeft(4, '0')}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
  }

  /// El cierre se asienta en `cash` con este tipo para que pueda filtrarse por
  /// fecha como cualquier otro movimiento, sin sumarse como ingreso ni gasto.
  static const cashClosingType = 'Cierre';
  static const cashClosingCategory = 'Cierre de caja';

  bool _isPhysicalCashMovement(Map<String, Object?> movement) {
    final method = (movement['paymentMethod'] as String? ?? '')
        .trim()
        .toLowerCase();
    return method.isEmpty || method == 'efectivo' || method == 'cash';
  }

  bool _isParticipantExpense(Map<String, Object?> movement) {
    final participant = (movement['dividendParticipant'] as String? ?? '')
        .trim();
    return movement['type'] == 'Gasto' &&
        participant.isNotEmpty &&
        participant.toLowerCase() != 'general';
  }

  Future<void> _validateDividendExpenseParticipant(
    DatabaseExecutor txn,
    Map<String, Object?> movement,
  ) async {
    if (!_isParticipantExpense(movement)) return;
    final participant = (movement['dividendParticipant'] as String? ?? '')
        .trim();
    final rows = await txn.query(
      'records',
      where: 'module = ?',
      whereArgs: ['dividends'],
      orderBy: 'created_at DESC',
    );
    if (rows.isEmpty) {
      throw StateError('Configura primero los porcentajes de dividendos.');
    }
    final shares = _decodeRecord(rows.first)['shares'];
    if (shares is! List ||
        !shares.whereType<Map>().any(
          (share) =>
              (share['name'] as String? ?? '').trim().toLowerCase() ==
              participant.toLowerCase(),
        )) {
      throw StateError(
        'La persona seleccionada no pertenece a la distribución de dividendos actual.',
      );
    }
  }

  void _validateCashMovement(Map<String, Object?> movement) {
    final type = movement['type'];
    final amount = _number(movement['amount']);
    if (type != 'Ingreso' && type != 'Gasto') {
      throw ArgumentError('Selecciona si el movimiento es ingreso o gasto.');
    }
    if (!amount.isFinite || amount <= 0) {
      throw ArgumentError(
        'El importe del movimiento debe ser mayor que cero y no llevar signo; '
        'selecciona Ingreso o Gasto para indicar el sentido.',
      );
    }
  }

  /// Totales de un único día. Nunca acumula días anteriores: es la base tanto
  /// del cierre como del resumen diario de reportes.
  Future<Map<String, Object?>> dailyCashSummary(String date) async {
    await _ready();
    final movements = (await list('cash'))
        .where((movement) => (movement['date'] as String? ?? '') == date)
        .toList(growable: false);

    // Efectivo que entra/sale en caja. Las transferencias no cuentan para el
    // conteo físico, pero sí para las ventas y la ganancia del día.
    final cashMovements = movements.where(_isPhysicalCashMovement).fold<double>(
      0,
      (sum, movement) {
        final amount = _number(movement['amount']).abs();
        if (movement['type'] == 'Ingreso') return sum + amount;
        if (movement['type'] == 'Gasto') return sum - amount;
        return sum; // Los registros de cierre son informativos.
      },
    );

    final sales = movements
        .where((movement) => movement['type'] == 'Ingreso')
        .fold<double>(
          0,
          (sum, movement) => sum + _number(movement['amount']).abs(),
        );
    final cashSales = movements
        .where(
          (movement) =>
              movement['type'] == 'Ingreso' &&
              _isPhysicalCashMovement(movement),
        )
        .fold<double>(
          0,
          (sum, movement) => sum + _number(movement['amount']).abs(),
        );
    final nonCashSales = sales - cashSales;
    final cashExpenses = movements
        .where(
          (movement) =>
              movement['type'] == 'Gasto' && _isPhysicalCashMovement(movement),
        )
        .fold<double>(
          0,
          (sum, movement) => sum + _number(movement['amount']).abs(),
        );

    final operatingExpenses = movements
        .where(
          (movement) =>
              movement['type'] == 'Gasto' &&
              !_isParticipantExpense(movement) &&
              movement['category'] != 'Compra de inventario' &&
              movement['category'] != 'Retiro de ganancias',
        )
        .fold<double>(
          0,
          (sum, movement) => sum + _number(movement['amount']).abs(),
        );

    final productionCost = (await list('production'))
        .where((row) => (row['date'] as String? ?? '') == date)
        .fold<double>(0, (sum, row) => sum + _number(row['totalCost']));

    return {
      'date': date,
      'sales': sales,
      'cashSales': cashSales,
      'nonCashSales': nonCashSales,
      'cashExpenses': cashExpenses,
      'cashMovements': cashMovements,
      'operatingExpenses': operatingExpenses,
      'productionCost': productionCost,
      'netProfit': sales - operatingExpenses - productionCost,
    };
  }

  Future<List<Map<String, Object?>>> cashSessions() async {
    await _ready();
    final rows = await _db.query(
      'records',
      where: 'module = ?',
      whereArgs: [cashSessionsModule],
      orderBy: 'created_at DESC',
    );
    return rows.map(_decodeRecord).toList(growable: false);
  }

  Future<Map<String, Object?>?> activeCashSession() async {
    final sessions = await cashSessions();
    for (final session in sessions) {
      if (session['status'] == 'Abierta') return session;
    }
    return null;
  }

  Future<bool> isCashOpen([DateTime? at]) async {
    final session = await activeCashSession();
    if (session == null) return false;
    return session['date'] == dateKey(at);
  }

  /// Impide crear o modificar ventas mientras no se haya abierto la caja hoy.
  Future<void> ensureCashOpen() async {
    if (await isCashOpen()) return;
    throw StateError(
      'La caja no está abierta hoy. Registra la apertura desde el acceso de Caja en la barra superior o el menú antes de gestionar ventas.',
    );
  }

  Future<Map<String, Object?>> openCash({
    required double amount,
    required String actor,
    String? notes,
    DateTime? at,
  }) async {
    await _ready();
    if (!amount.isFinite || amount < 0) {
      throw ArgumentError(
        'Indica un efectivo inicial válido (mayor o igual que cero).',
      );
    }
    final now = DateTime.now().toUtc().toIso8601String();
    late final Map<String, Object?> session;
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'records',
        where: 'module = ?',
        whereArgs: [cashSessionsModule],
      );
      final decoded = rows.map(_decodeRecord).toList();
      final active = decoded
          .where((row) => row['status'] == 'Abierta')
          .firstOrNull;
      if (active != null) {
        throw StateError(
          'Ya existe una caja abierta del ${active['date']}. Ciérrala antes de abrir otra.',
        );
      }
      final targetDate = dateKey(at);
      final sameDay = decoded
          .where((row) => row['date'] == targetDate)
          .firstOrNull;
      if (sameDay != null) {
        throw StateError(
          'La caja del $targetDate ya fue abierta. Corrige esa sesión desde el historial '
          'en lugar de crear otra: cada día se registra una sola apertura y un solo cierre.',
        );
      }
      session = await _insertRecord(
        txn,
        cashSessionsModule,
        {
          'name': 'Apertura de caja ${dateKey(at)}',
          'date': dateKey(at),
          'openedAt': now,
          'openedBy': actor,
          'openingAmount': amount,
          'status': 'Abierta',
          'notes': notes?.trim() ?? '',
        },
        actor,
        now,
      );
    });
    return session;
  }

  Future<Map<String, Object?>> closeCash({
    required double countedAmount,
    required String actor,
    String? notes,
    DateTime? at,
  }) async {
    if (!countedAmount.isFinite || countedAmount < 0) {
      throw ArgumentError(
        'Indica un efectivo final válido (mayor o igual que cero).',
      );
    }
    final session = await activeCashSession();
    if (session == null) {
      throw StateError('No hay ninguna caja abierta que se pueda cerrar.');
    }
    final sessionDate = session['date'] as String? ?? dateKey(at);
    //expected final del día=apertura+movimientos del día
    final summary = await dailyCashSummary(sessionDate);
    final expected =
        _number(session['openingAmount']) + _number(summary['cashMovements']);
    final netProfitCents = (_number(summary['netProfit']) * 100).round();
    final storedProcessedProfitCents = await _storedProcessedProfitCents(
      sessionDate,
    );
    final previouslyProcessedProfitCents = max(
      (session['profitProcessedNetCents'] as num?)?.round() ?? 0,
      storedProcessedProfitCents,
    );
    final positiveNetProfitCents = netProfitCents > 0 ? netProfitCents : 0;
    final addedProfitCents =
        positiveNetProfitCents > previouslyProcessedProfitCents
        ? positiveNetProfitCents - previouslyProcessedProfitCents
        : 0;
    final previousNotes = (session['notes'] as String? ?? '').trim();
    final newNotes = notes?.trim() ?? '';
    final updated = Map<String, Object?>.from(session)
      ..['status'] = 'Cerrada'
      ..['closedAt'] = DateTime.now().toUtc().toIso8601String()
      ..['closedBy'] = actor
      ..['closingAmount'] = countedAmount
      ..['expectedAmount'] = expected
      ..['difference'] = countedAmount - expected
      ..['dailySales'] = summary['sales']
      ..['dailyCashSales'] = summary['cashSales']
      ..['dailyNonCashSales'] = summary['nonCashSales']
      ..['dailyCashExpenses'] = summary['cashExpenses']
      ..['dailyOperatingExpenses'] = summary['operatingExpenses']
      ..['dailyNetProfit'] = summary['netProfit']
      ..['profitProcessedNetCents'] =
          positiveNetProfitCents > previouslyProcessedProfitCents
          ? positiveNetProfitCents
          : previouslyProcessedProfitCents
      ..['notes'] = [
        if (previousNotes.isNotEmpty) previousNotes,
        if (newNotes.isNotEmpty) 'Cierre: $newNotes',
      ].join(' · ');
    await updateRecord(
      session['id']! as String,
      cashSessionsModule,
      updated,
      actor: actor,
    );
    // El cierre queda asentado en `cash` con la fecha del día que se cerró.
    await _db.transaction((txn) async {
      await _syncCashClosingRecord(
        txn,
        updated,
        actor,
        DateTime.now().toUtc().toIso8601String(),
      );
    });
    var profitHandled = false;
    try {
      final configurations = await list('dividends');
      if (configurations.isNotEmpty) {
        final config = configurations.first;
        final automatic =
            (config['autoCutByProfit'] == true &&
                _number(config['autoCutProfitThreshold']) > 0) ||
            (config['autoCutByProduction'] == true &&
                _number(config['autoCutProductionThreshold']) > 0);
        if (automatic) {
          profitHandled = true;
          // Se evalúa en cada cierre, incluso si el día no aportó ganancia
          // nueva: así un umbral de producción ya alcanzado se aplica en
          // cuanto exista ganancia acumulada de cierres anteriores.
          final outcome = await _db.transaction((txn) async {
            final outcome = await _accrueAutomaticDividendCut(
              txn,
              periodId: sessionDate,
              addedProfitCents: addedProfitCents,
              addedProductionUnits: 0,
              actor: actor,
              now: DateTime.now().toUtc().toIso8601String(),
            );
            await _storeProcessedProfitCents(
              txn,
              sessionDate,
              positiveNetProfitCents > previouslyProcessedProfitCents
                  ? positiveNetProfitCents
                  : previouslyProcessedProfitCents,
            );
            return outcome;
          });
          final cut = outcome?.distribution;
          final pendingReason = outcome?.pendingReason;
          if (cut != null) {
            updated['profitDistribution'] = await _notifyAutomaticDividendCut(
              cut,
            );
          } else if (pendingReason != null) {
            updated['profitDistributionMessage'] = pendingReason;
          } else if (addedProfitCents > 0) {
            updated['profitDistributionMessage'] =
                'Ganancia acumulada para el próximo corte automático.';
          } else {
            updated['profitDistributionMessage'] =
                'No hubo ganancia neta positiva que distribuir en este cierre.';
          }
        } else if (addedProfitCents > 0) {
          profitHandled = true;
          final distribution = await createProfitDistribution(
            configId: config['id']! as String,
            periodId: sessionDate,
            netCents: addedProfitCents,
            actor: actor,
            metadata: {
              if (session['reopenedAt'] != null) 'reopenedSession': true,
            },
          );
          updated['profitDistribution'] = distribution;
        }
      } else if (addedProfitCents > 0) {
        profitHandled = true;
        updated['profitDistributionError'] =
            'No hay una distribución de participantes configurada.';
        updated['profitProcessedNetCents'] = previouslyProcessedProfitCents;
        await updateRecord(
          session['id']! as String,
          cashSessionsModule,
          updated,
          actor: actor,
        );
      }
    } catch (error) {
      profitHandled = true;
      updated['profitDistributionError'] = error.toString();
      updated['profitProcessedNetCents'] = previouslyProcessedProfitCents;
      await updateRecord(
        session['id']! as String,
        cashSessionsModule,
        updated,
        actor: actor,
      );
    }
    try {
      final processedProfitCents =
          (updated['profitProcessedNetCents'] as num?)?.round() ??
          previouslyProcessedProfitCents;
      await _db.transaction(
        (txn) =>
            _storeProcessedProfitCents(txn, sessionDate, processedProfitCents),
      );
    } catch (error) {
      debugPrint('No se pudo guardar la ganancia procesada del cierre: $error');
    }
    if (!profitHandled) {
      updated['profitDistributionMessage'] = positiveNetProfitCents == 0
          ? 'No hubo ganancia neta positiva que distribuir en este cierre.'
          : 'La ganancia de este cierre ya fue procesada; no se duplicó el reparto.';
    }
    return updated;
  }

  /// Reabre únicamente la sesión cerrada de hoy para corregir un cierre
  /// accidental. Conserva en la auditoría los datos del cierre retirado.
  Future<Map<String, Object?>> reopenCashSession(
    String id, {
    required String actor,
  }) async {
    await _ready();
    final now = DateTime.now().toUtc().toIso8601String();
    late final Map<String, Object?> reopened;
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'records',
        where: 'module = ?',
        whereArgs: [cashSessionsModule],
      );
      final sessions = rows.map(_decodeRecord).toList(growable: false);
      final session = sessions.where((row) => row['id'] == id).firstOrNull;
      if (session == null) {
        throw StateError('No se encontró la sesión de caja indicada.');
      }
      if (session['status'] != 'Cerrada') {
        throw StateError('Sólo se puede reabrir una caja que esté cerrada.');
      }
      if (session['date'] != dateKey()) {
        throw StateError('Sólo se puede reabrir el cierre del día de hoy.');
      }
      if (sessions.any((row) => row['status'] == 'Abierta')) {
        throw StateError('Ya existe una caja abierta.');
      }

      final previousProfit =
          (session['profitProcessedNetCents'] as num?)?.round() ??
          ((_number(session['dailyNetProfit']) * 100).round() > 0
              ? (_number(session['dailyNetProfit']) * 100).round()
              : 0);
      reopened = Map<String, Object?>.from(session)
        ..['status'] = 'Abierta'
        ..['reopenedAt'] = now
        ..['reopenedBy'] = actor
        ..['profitProcessedNetCents'] = previousProfit
        ..['reopenedFrom'] = {
          'closedAt': session['closedAt'],
          'closingAmount': session['closingAmount'],
          'expectedAmount': session['expectedAmount'],
          'difference': session['difference'],
        };
      for (final key in [
        'closedAt',
        'closedBy',
        'closingAmount',
        'expectedAmount',
        'difference',
        'dailySales',
        'dailyCashSales',
        'dailyNonCashSales',
        'dailyCashExpenses',
        'dailyOperatingExpenses',
        'dailyNetProfit',
      ]) {
        reopened.remove(key);
      }
      await _updateRecord(txn, id, cashSessionsModule, reopened, now);
      await _audit(txn, actor, 'reabrir caja', cashSessionsModule, id, {
        'date': session['date'],
        'previousClosingAmount': session['closingAmount'],
        'previousExpectedAmount': session['expectedAmount'],
        'previousDifference': session['difference'],
      });
      await _syncCashClosingRecord(txn, reopened, actor, now);
    });
    return reopened;
  }

  /// Corrige una apertura o un cierre registrado con datos erróneos.
  ///
  /// Recalcula el efectivo esperado y la diferencia con los movimientos de
  /// actuales sin volver a distribuir ganancias ni tocar los movimientos de
  /// caja automáticos.
  Future<Map<String, Object?>> updateCashSession(
    String id, {
    double? openingAmount,
    double? closingAmount,
    String? notes,
    required String actor,
  }) async {
    final session = (await cashSessions())
        .where((row) => row['id'] == id)
        .firstOrNull;
    if (session == null) {
      throw StateError('No se encontró la sesión de caja indicada.');
    }
    final newOpening = openingAmount ?? _number(session['openingAmount']);
    final hadClosing = session['closingAmount'] != null;
    final newClosing =
        closingAmount ??
        (hadClosing ? _number(session['closingAmount']) : null);
    if (!newOpening.isFinite || newOpening < 0) {
      throw ArgumentError(
        'El efectivo inicial debe ser válido y mayor o igual que cero.',
      );
    }
    if (newClosing != null && (!newClosing.isFinite || newClosing < 0)) {
      throw ArgumentError(
        'El efectivo contado debe ser válido y mayor o igual que cero.',
      );
    }
    if (!hadClosing &&
        closingAmount != null &&
        session['status'] == 'Abierta') {
      throw StateError(
        'Registra el cierre desde la operación de cierre de caja.',
      );
    }
    final sessionDate = session['date'] as String? ?? '';
    final summary = await dailyCashSummary(sessionDate);
    final expected = newOpening + _number(summary['cashMovements']);
    final updated = Map<String, Object?>.from(session)
      ..['openingAmount'] = newOpening
      ..['expectedAmount'] = expected
      ..['difference'] = newClosing == null ? null : newClosing - expected
      ..['dailySales'] = summary['sales']
      ..['dailyCashSales'] = summary['cashSales']
      ..['dailyNonCashSales'] = summary['nonCashSales']
      ..['dailyCashExpenses'] = summary['cashExpenses']
      ..['dailyOperatingExpenses'] = summary['operatingExpenses']
      ..['dailyNetProfit'] = summary['netProfit'];
    if (newClosing != null) updated['closingAmount'] = newClosing;
    if (notes != null) updated['notes'] = notes.trim();
    await updateRecord(id, cashSessionsModule, updated, actor: actor);
    await _db.transaction((txn) async {
      await _syncCashClosingRecord(
        txn,
        updated,
        actor,
        DateTime.now().toUtc().toIso8601String(),
      );
    });
    return updated;
  }

  Future<int> lowStockCount() async {
    await _ready();
    final inventory = await list('inventory');
    final finished = await list('finished_products');
    return [...inventory, ...finished].where((item) {
      final quantity = _number(item['quantity']);
      final minimum = _number(item['minimum']);
      return minimum > 0 && quantity <= minimum;
    }).length;
  }

  Future<double> cashBalance() async {
    await _ready();
    final sessions = await cashSessions();
    Map<String, Object?>? latest;
    for (final session in sessions) {
      if (session['status'] == 'Abierta') {
        return _cashBalanceForSession(session, await list('cash'));
      }
      latest ??= session;
    }
    if (latest != null) {
      return _number(latest['closingAmount'] ?? latest['openingAmount']);
    }
    // Sin sesión abierta se informa sólo el día en curso: nunca se arrastran
    // movimientos de días anteriores al saldo de hoy.
    final openingCash =
        double.tryParse(await getSetting('opening_cash') ?? '') ?? 0;
    final today = await dailyCashSummary(dateKey());
    return openingCash + _number(today['cashMovements']);
  }

  double _cashBalanceForSession(
    Map<String, Object?> session,
    List<Map<String, Object?>> movements,
  ) {
    final sessionDate = session['date'] as String? ?? '';
    return _number(session['openingAmount']) +
        movements
            .where(
              (movement) =>
                  movement['date'] == sessionDate &&
                  _isPhysicalCashMovement(movement),
            )
            .fold<double>(0, (sum, movement) {
              final amount = _number(movement['amount']).abs();
              if (movement['type'] == 'Ingreso') return sum + amount;
              if (movement['type'] == 'Gasto') return sum - amount;
              return sum; // Cierre informativo: no altera el saldo.
            });
  }

  Future<double> unitCostForProduct(String name) async {
    await _ready();
    return _unitCostForProduct(_db, name);
  }

  Future<double> sellingPriceForProduct(String name) async {
    await _ready();
    return _sellingPriceForProduct(_db, name);
  }

  Future<double> _sellingPriceForProduct(
    DatabaseExecutor db,
    String name,
  ) async {
    final clean = name.trim();
    if (clean.isEmpty) return 0;
    final rows = await db.query(
      'records',
      where: 'module = ? AND title = ? COLLATE NOCASE',
      whereArgs: ['finished_products', clean],
      limit: 1,
    );
    if (rows.isEmpty) return 0;
    return _number(_decodeRecord(rows.first)['sellingPrice']);
  }

  Future<double> _unitCostForProduct(DatabaseExecutor db, String name) async {
    final clean = name.trim();
    if (clean.isEmpty) return 0;
    final rows = await db.query(
      'records',
      where: 'module = ? AND title = ? COLLATE NOCASE',
      whereArgs: ['finished_products', clean],
      limit: 1,
    );
    if (rows.isEmpty) return 0;
    return _number(_decodeRecord(rows.first)['unitCost']);
  }

  Future<void> addUser({
    required String name,
    required String role,
    required String password,
    String actor = 'configuración inicial',
  }) async {
    await _ready();
    final duplicate = await _db.query(
      'users',
      where: 'name = ? COLLATE NOCASE',
      whereArgs: [name.trim()],
      limit: 1,
    );
    if (duplicate.isNotEmpty) {
      throw StateError('Ya existe un usuario con ese nombre.');
    }
    final salt = _newId();
    final id = _newId();
    await _db.transaction((txn) async {
      await txn.insert('users', {
        'id': id,
        'name': name.trim(),
        'role': role,
        'salt': salt,
        'password_hash': _hash(password, salt),
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
      await _audit(txn, actor, 'crear usuario', 'users', id, {
        'name': name.trim(),
        'role': role,
      });
    });
  }

  Future<void> setSetting(
    String key,
    String value, {
    String actor = 'configuración',
  }) async {
    await _ready();
    await _db.transaction((txn) async {
      await txn.insert('settings', {
        'key': key,
        'value': value,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await _audit(txn, actor, 'actualizar configuración', 'settings', key, {});
    });
  }

  Future<String?> getSetting(String key) async {
    await _ready();
    final rows = await _db.query(
      'settings',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['value']! as String;
  }

  Future<List<Map<String, Object?>>> users() async {
    await _ready();
    return _db.query(
      'users',
      columns: ['id', 'name', 'role', 'created_at'],
      orderBy: 'created_at',
    );
  }

  Future<bool> hasUsers() async {
    await _ready();
    final result = await _db.rawQuery('SELECT COUNT(*) AS count FROM users');
    return (Sqflite.firstIntValue(result) ?? 0) > 0;
  }

  Future<Map<String, Object?>?> authenticate(
    String name,
    String password,
  ) async {
    await _ready();
    final rows = await _db.query(
      'users',
      where: 'name = ? COLLATE NOCASE',
      whereArgs: [name.trim()],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final user = rows.first;
    if (_hash(password, user['salt']! as String) !=
        user['password_hash'] as String) {
      return null;
    }
    return {'id': user['id'], 'name': user['name'], 'role': user['role']};
  }

  Future<Map<String, Object?>> dashboardSummary() async {
    await _ready();
    final inventory = await list('inventory');
    final finishedProducts = await list('finished_products');
    final cash = await list('cash');
    final orders = await list('orders');
    final production = await list('production');
    final lowStockItems = [...inventory, ...finishedProducts].where((item) {
      final quantity = _number(item['quantity']);
      final minimum = _number(item['minimum']);
      return minimum > 0 && quantity <= minimum;
    }).toList();
    final lowStock = lowStockItems.length;
    final pendingOrders = orders.where((order) {
      final status = order['status'] as String? ?? 'Pendiente';
      return status == 'Pendiente' || status == 'Preparado';
    }).length;
    final today = DateTime.now();
    final todayCash = cash.where((movement) {
      final date = DateTime.tryParse(movement['date'] as String? ?? '');
      return date != null &&
          date.year == today.year &&
          date.month == today.month &&
          date.day == today.day;
    });
    final income = todayCash
        .where((m) => m['type'] == 'Ingreso')
        .fold<double>(0, (sum, m) => sum + _number(m['amount']));
    final expenses = todayCash
        .where((m) => m['type'] == 'Gasto')
        .fold<double>(0, (sum, m) => sum + _number(m['amount']));
    final todayProduction = production.where((row) {
      final date = DateTime.tryParse(row['date'] as String? ?? '');
      return date != null &&
          date.year == today.year &&
          date.month == today.month &&
          date.day == today.day;
    });
    final produced = todayProduction.fold<double>(
      0,
      (sum, row) => sum + _number(row['quantity']),
    );
    final productionCost = todayProduction.fold<double>(
      0,
      (sum, row) => sum + _number(row['totalCost']),
    );
    final operatingExpenses = todayCash
        .where(
          (m) =>
              m['type'] == 'Gasto' &&
              !_isParticipantExpense(m) &&
              m['category'] != 'Compra de inventario' &&
              m['category'] != 'Retiro de ganancias',
        )
        .fold<double>(0, (sum, m) => sum + _number(m['amount']));
    final result = <String, Object?>{
      'income': income,
      'expenses': expenses,
      'pendingOrders': pendingOrders,
      'lowStock': lowStock,
      'lowStockItems': lowStockItems
          .map(
            (item) =>
                item['name'] as String? ?? item['title'] as String? ?? 'Insumo',
          )
          .toList(),
      'produced': produced,
      'productionCost': productionCost,
      'netToday': income - operatingExpenses - productionCost,
    };
    if (ipbEnabled) {
      result['ipbValuation'] = await this.inventory.valuation();
    }
    return result;
  }

  /// Normaliza un desglose de precio guardado (o ausente) sin lanzar nunca.
  /// [expectedTotal] es el precio de venta de referencia; la comparación es
  /// informativa para no bloquear fichas antiguas que no tengan desglose.
  static Map<String, Object?> normalizePriceBreakdown(
    Object? raw, {
    double expectedTotal = 0,
  }) {
    List<dynamic> entries = const [];
    String? warning;
    if (raw is List) {
      entries = raw;
    } else if (raw is Map) {
      entries = raw['components'] is List
          ? raw['components']! as List
          : const [];
    } else if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          entries = decoded;
        } else if (decoded is Map && decoded['components'] is List) {
          entries = decoded['components']! as List;
        } else {
          warning = 'El desglose guardado no tiene un formato reconocido.';
        }
      } on FormatException {
        warning = 'El desglose guardado no se pudo leer.';
      }
    }
    final components = <Map<String, Object?>>[];
    for (final entry in entries) {
      if (entry is! Map) continue;
      final label = (entry['label'] ?? entry['name'] ?? '').toString().trim();
      final amount = _number(entry['amount']);
      if (label.isEmpty || amount <= 0) continue;
      final kind = (entry['kind'] ?? 'otro').toString().trim().isEmpty
          ? 'otro'
          : '${entry['kind']}';
      components.add({
        'id': entry['id'] ?? 'c${components.length + 1}',
        'label': label,
        'kind': kind,
        'refName': (entry['refName'] ?? entry['productName'] ?? label)
            .toString(),
        'quantity': _number(entry['quantity']) == 0
            ? 1.0
            : _number(entry['quantity']),
        'unit': (entry['unit'] ?? 'unidad').toString(),
        'amount': amount,
        'note': (entry['note'] ?? '').toString(),
      });
    }
    final sum = components.fold<double>(
      0,
      (total, component) => total + _number(component['amount']),
    );
    const tolerance = 0.01;
    final hasReference = expectedTotal > 0;
    final difference = hasReference ? expectedTotal - sum : 0.0;
    return {
      'version': 1,
      'currency': 'CUP',
      'mode': 'manual',
      'total': hasReference ? expectedTotal : sum,
      'components': components,
      'sum': sum,
      'difference': difference,
      'balanced': !hasReference || difference.abs() <= tolerance,
      'warning': ?warning,
    };
  }

  /// Desglose resuelto para un producto, con su precio de venta actual.
  Future<Map<String, Object?>> priceBreakdownFor(String productName) async {
    await _ready();
    final rows = await _db.query(
      'records',
      columns: ['payload'],
      where: 'module = ? AND title = ? COLLATE NOCASE',
      whereArgs: ['products', productName.trim()],
      limit: 1,
    );
    final raw = rows.isEmpty
        ? null
        : _decodeRecord(rows.first)['priceBreakdown'];
    final price = await sellingPriceForProduct(productName);
    return normalizePriceBreakdown(raw, expectedTotal: price);
  }

  /// Adjunta a cada línea un desglose resuelto. La instantánea viaja con el
  /// pedido, así que el PDF sigue justificando el precio aunque luego cambie
  /// la ficha del producto.
  Future<List<Map<String, Object?>>> _attachPriceBreakdowns(
    List<Map<String, Object?>> lines,
  ) async {
    final result = <Map<String, Object?>>[];
    for (final line in lines) {
      final name = (line['productName'] as String? ?? '').trim();
      final enriched = Map<String, Object?>.from(line);
      if (name.isNotEmpty && enriched['priceBreakdown'] == null) {
        enriched['priceBreakdown'] = await priceBreakdownFor(name);
      }
      result.add(enriched);
    }
    return result;
  }

  Future<Map<String, Object?>> productCost(Map<String, Object?> product) async {
    await _ready();
    final recipeText = product['recipe'] as String? ?? '';
    if (recipeText.trim().isEmpty || product['productType'] == 'generico') {
      final unitCost = _number(product['unitCost']);
      final sellingPrice = _number(product['sellingPrice']);
      return {
        'ingredients': <Map<String, Object?>>[],
        'totalCost': unitCost,
        'unitCost': unitCost,
        'sellingPrice': sellingPrice,
        'unitProfit': sellingPrice - unitCost,
        'margin': sellingPrice <= 0
            ? 0
            : (sellingPrice - unitCost) / sellingPrice,
        'complete': true,
        'productType': 'generico',
        'priceBreakdown': normalizePriceBreakdown(
          product['priceBreakdown'],
          expectedTotal: sellingPrice,
        ),
      };
    }
    final decoded = jsonDecode(recipeText);
    if (decoded is! List) {
      throw const FormatException('La receta del producto no es válida.');
    }
    final inventory = await list('inventory');
    final ingredients = <Map<String, Object?>>[];
    var totalCost = 0.0;
    var complete = true;
    for (final entry in decoded) {
      if (entry is! Map) {
        throw const FormatException(
          'Hay un ingrediente inválido en la receta.',
        );
      }
      final name = entry['name']?.toString().trim() ?? '';
      final quantity = _recipeQuantityPerUnit(product, entry['quantity']);
      final item = inventory
          .where(
            (row) =>
                (row['name'] as String? ?? '').toLowerCase() ==
                name.toLowerCase(),
          )
          .firstOrNull;
      if (name.isEmpty || !quantity.isFinite || quantity <= 0) {
        throw const FormatException(
          'Cada ingrediente debe tener un nombre y una cantidad válida.',
        );
      }
      if (item == null) complete = false;
      final unitCost = item == null ? 0.0 : _number(item['unitCost']);
      final ingredientCost = quantity * unitCost;
      totalCost += ingredientCost;
      ingredients.add({
        'name': name,
        'quantity': quantity,
        'unit': item?['unit'] ?? '',
        'unitCost': unitCost,
        'totalCost': ingredientCost,
        'available': item != null,
      });
    }
    final unitCost = totalCost;
    final sellingPrice = _number(product['sellingPrice']);
    return {
      'ingredients': ingredients,
      'totalCost': totalCost,
      'unitCost': unitCost,
      'sellingPrice': sellingPrice,
      'unitProfit': sellingPrice - unitCost,
      'margin': sellingPrice <= 0
          ? 0
          : (sellingPrice - unitCost) / sellingPrice,
      'complete': complete,
      'priceBreakdown': normalizePriceBreakdown(
        product['priceBreakdown'],
        expectedTotal: sellingPrice,
      ),
    };
  }

  double _recipeQuantityPerUnit(
    Map<String, Object?> product,
    Object? quantity,
  ) {
    final legacyYield = _number(product['yieldCount']);
    final divisor = legacyYield.isFinite && legacyYield > 0 ? legacyYield : 1;
    return _number(quantity) / divisor;
  }

  Future<void> createPurchase(
    Map<String, Object?> values, {
    required String actor,
  }) async {
    await _ready();
    final itemName = (values['itemName'] as String? ?? '').trim();
    final quantity = _number(values['quantity']);
    var unitCost = _number(values['unitCost']);
    if (itemName.isEmpty ||
        !quantity.isFinite ||
        quantity <= 0 ||
        !unitCost.isFinite ||
        unitCost < 0) {
      throw ArgumentError('Indica insumo, cantidad y un costo válido.');
    }
    final paid = _number(values['paidAmount']);
    if (!paid.isFinite || paid < 0) {
      throw ArgumentError(
        'El importe pagado debe ser válido y mayor o igual que cero.',
      );
    }
    final now = DateTime.now().toUtc().toIso8601String();
    String? inventoryId;
    await _db.transaction((txn) async {
      final itemRows = await txn.query(
        'records',
        where: 'module = ? AND title = ? COLLATE NOCASE',
        whereArgs: ['inventory', itemName],
        limit: 1,
      );
      if (itemRows.isEmpty) {
        if (unitCost <= 0) {
          throw StateError(
            'No hay un costo anterior para este insumo. Indica el costo unitario.',
          );
        }
        final unit = (values['unit'] as String? ?? 'unidad').trim();
        final inventory = {
          'name': itemName,
          'unit': unit.isEmpty ? 'unidad' : unit,
          'quantity': quantity,
          'unitCost': unitCost,
          'minimum': _number(values['minimum']),
          'supplier': values['supplier'] ?? '',
          'date': values['date'] ?? '',
        };
        final insertedItem = await _insertRecord(
          txn,
          'inventory',
          inventory,
          actor,
          now,
        );
        inventoryId = insertedItem['id'] as String?;
      } else {
        final current = _decodeRecord(itemRows.first);
        inventoryId = current['id'] as String?;
        final unit = current['unit'] as String? ?? 'unidad';
        final suppliedUnit = (values['unit'] as String?)?.trim();
        if (suppliedUnit != null &&
            suppliedUnit.isNotEmpty &&
            unit != suppliedUnit) {
          throw StateError(
            'La unidad indicada no coincide con la unidad registrada del insumo.',
          );
        }
        if (unitCost <= 0) unitCost = _number(current['unitCost']);
        if (!unitCost.isFinite || unitCost <= 0) {
          throw StateError(
            'El insumo no tiene un costo válido. Indica el costo unitario en la compra.',
          );
        }
        values
          ..['unit'] = unit
          ..['unitCost'] = unitCost
          ..['totalCost'] = quantity * unitCost;
        if (paid > quantity * unitCost) {
          throw ArgumentError(
            'El importe pagado no puede superar el total de la compra.',
          );
        }
        final data = Map<String, Object?>.from(current);
        data['quantity'] = _number(data['quantity']) + quantity;
        data['unitCost'] = unitCost;
        data['supplier'] = values['supplier'] ?? data['supplier'];
        await _updateRecord(
          txn,
          current['id']! as String,
          'inventory',
          data,
          now,
        );
      }
      if (itemRows.isEmpty) {
        values
          ..['unit'] = values['unit'] ?? 'unidad'
          ..['totalCost'] = quantity * unitCost;
        if (paid > quantity * unitCost) {
          throw ArgumentError(
            'El importe pagado no puede superar el total de la compra.',
          );
        }
      }
      final purchase = await _insertRecord(
        txn,
        'purchases',
        values,
        actor,
        now,
      );
      if (inventoryId != null) {
        await inventory.recordMovement(
          itemType: 'inventory',
          itemId: inventoryId!,
          itemName: itemName,
          direction: 'in',
          quantity: quantity,
          unitCost: unitCost,
          module: 'purchases',
          recordId: purchase['id']! as String,
          reason: 'Compra',
          actor: actor,
          txn: txn,
        );
      }
      if (paid > 0) {
        await _insertRecord(
          txn,
          'cash',
          {
            'name': 'Pago de compra: $itemName',
            'type': 'Gasto',
            'category': 'Compra de inventario',
            'amount': paid,
            'date': values['date'] ?? '',
            'paymentMethod': values['paymentMethod'] ?? 'Efectivo',
            'notes': 'Pago registrado desde la compra ${purchase['id']}',
          },
          actor,
          now,
        );
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Tienda virtual (VShop)
  // ---------------------------------------------------------------------------

  /// Cola local de cambios de estado que todavía no se enviaron a VShop.
  Future<void> _queueVShopOrderStatus(
    DatabaseExecutor txn,
    String orderId,
    Map<String, Object?> order,
    String actor,
    String now,
  ) async {
    final rows = await txn.query(
      'records',
      where: 'module = ?',
      whereArgs: ['vshop_sync_queue'],
    );
    final existing = rows
        .map(_decodeRecord)
        .where(
          (item) => item['entity'] == 'order' && item['entityId'] == orderId,
        )
        .firstOrNull;
    final values = <String, Object?>{
      'name': 'Estado de pedido web ${order['vshopOrderNumber'] ?? orderId}',
      'entity': 'order',
      'entityId': orderId,
      'vshopOrderId': order['vshopOrderId'] ?? '',
      'status': vshopStatusForLocal('${order['status'] ?? 'Pendiente'}'),
      'attempts': 0,
      'date': now,
    };
    if (existing == null) {
      await _insertRecord(txn, 'vshop_sync_queue', values, actor, now);
    } else {
      await _updateRecord(
        txn,
        existing['id']! as String,
        'vshop_sync_queue',
        values,
        now,
      );
    }
  }

  /// Importa (o actualiza) un pedido de VShop sin tocar existencias ni caja.
  /// El stock local se descuenta más adelante, al pasar el pedido a
  /// Preparado/Entregado, y VShop ya descontó su propio catálogo al crearlo.
  Future<WebOrderImport> upsertWebOrder(
    Map<String, Object?> data, {
    required String actor,
  }) async {
    await _ready();
    final externalId = (data['vshopOrderId'] ?? '').toString().trim();
    if (externalId.isEmpty) {
      throw ArgumentError('El pedido web no tiene identificador.');
    }
    final lines = await _attachPriceBreakdowns(orderLines(data));
    final now = DateTime.now().toUtc().toIso8601String();
    late Map<String, Object?> local;
    late bool isNew;
    await _db.transaction((txn) async {
      if (lines.isEmpty) {
        throw StateError('El pedido web no tiene líneas válidas.');
      }
      final total = _number(data['total']);
      final quantity = lines.fold<double>(
        0,
        (sum, line) => sum + _number(line['quantity']),
      );
      final productName = (lines.first['productName'] as String?) ?? '';
      final rows = await txn.query(
        'records',
        where: 'module = ?',
        whereArgs: ['orders'],
      );
      final existingRow = rows
          .map(_decodeRecord)
          .where(
            (order) => (order['vshopOrderId'] ?? '').toString() == externalId,
          )
          .firstOrNull;
      if (existingRow != null) {
        final previous = existingRow;
        final paid = _number(previous['paidAmount']);
        final oldOutstanding = previous['status'] == 'Cancelado'
            ? 0.0
            : _number(previous['total']) - paid;
        final updated = Map<String, Object?>.from(previous)
          ..['origin'] = 'web'
          ..['vshopOrderId'] = externalId
          ..['vshopOrderNumber'] =
              data['vshopOrderNumber'] ?? previous['vshopOrderNumber']
          ..['vshopStatus'] = data['vshopStatus'] ?? previous['vshopStatus']
          ..['customerName'] = data['customerName'] ?? previous['customerName']
          ..['phone'] = data['phone'] ?? previous['phone']
          ..['address'] = data['address'] ?? previous['address']
          ..['deliveryCity'] = data['deliveryCity'] ?? previous['deliveryCity']
          ..['customerEmail'] =
              data['customerEmail'] ?? previous['customerEmail']
          ..['deliveryFee'] = data['deliveryFee'] ?? previous['deliveryFee']
          ..['currency'] = data['currency'] ?? previous['currency']
          ..['items'] = lines
          ..['lastSyncedAt'] = now;
        if (paid <= 0) {
          updated
            ..['total'] = total
            ..['quantity'] = quantity
            ..['productName'] = productName
            ..['unitPrice'] = quantity > 0 ? total / quantity : 0.0;
        }
        final remoteCancelled = data['vshopStatus'] == 'cancelled';
        if (remoteCancelled && previous['status'] != 'Cancelado' && paid <= 0) {
          updated['status'] = 'Cancelado';
          await _reconcileOrderStock(
            txn,
            previous,
            updated,
            now,
            actor,
            movementModule: 'orders',
            movementRefId:
                previous['ipbRef'] as String? ??
                previous['id'] as String? ??
                externalId,
            movementReason: 'Venta web',
          );
        }
        final newOutstanding = updated['status'] == 'Cancelado'
            ? 0.0
            : _number(updated['total']) - paid;
        if ((newOutstanding - oldOutstanding).abs() > 0.001) {
          await _changeCustomerBalance(
            txn,
            (updated['customerName'] as String? ?? '').trim(),
            newOutstanding - oldOutstanding,
            actor,
            now,
            createIfMissing: newOutstanding > oldOutstanding,
            phone: updated['phone'] as String?,
            address: updated['address'] as String?,
          );
        }
        await _updateRecord(
          txn,
          previous['id']! as String,
          'orders',
          updated,
          now,
        );
        local = {...updated, 'id': previous['id']};
        isNew = false;
      } else {
        final status = data['vshopStatus'] == 'cancelled'
            ? 'Cancelado'
            : 'Pendiente';
        final orderValues = Map<String, Object?>.from(data)
          ..['origin'] = 'web'
          ..['vshopOrderId'] = externalId
          ..['status'] = status
          ..['paidAmount'] = 0.0
          ..['stockDeducted'] = false
          ..['items'] = lines
          ..['total'] = total
          ..['quantity'] = quantity
          ..['productName'] = productName
          ..['unitPrice'] = quantity > 0 ? total / quantity : 0.0
          ..['requestedDate'] = data['requestedDate'] ?? dateKey()
          ..['deliveryDate'] = data['deliveryDate'] ?? dateKey()
          ..['lastSyncedAt'] = now;
        local = await _insertRecord(txn, 'orders', orderValues, actor, now);
        await _insertRecord(
          txn,
          'delivery',
          {
            'name': orderValues['customerName'] ?? 'Entrega web',
            'date': orderValues['deliveryDate'] ?? '',
            'customerName': orderValues['customerName'] ?? '',
            'productName': productName,
            'quantity': quantity,
            'items': orderValues['items'],
            'address': orderValues['address'] ?? '',
            'phone': orderValues['phone'] ?? '',
            'amount': total,
            'status': status,
            'orderId': local['id'],
            'origin': 'web',
          },
          actor,
          now,
        );
        final customer = (orderValues['customerName'] ?? '').toString().trim();
        if (customer.isNotEmpty && status != 'Cancelado') {
          await _changeCustomerBalance(
            txn,
            customer,
            total,
            actor,
            now,
            createIfMissing: true,
            phone: orderValues['phone'] as String?,
            address: orderValues['address'] as String?,
          );
        }
        isNew = true;
      }
    });
    return WebOrderImport(order: local, isNew: isNew);
  }

  Future<List<Map<String, Object?>>> webOrders() async {
    await _ready();
    final rows = await _db.query(
      'records',
      where: 'module = ?',
      whereArgs: ['orders'],
    );
    return rows
        .map(_decodeRecord)
        .where((order) => order['origin'] == 'web')
        .toList(growable: false);
  }

  Future<int> countWebOrders() async => (await webOrders()).length;

  /// Stock que se puede publicar: existencia local menos pedidos web aún no
  /// descontados. Así VShop no devuelve unidades que ya reservó al crear el
  /// pedido y la app no descuenta dos veces.
  Future<Map<String, Map<String, Object?>>> publishedStock() async {
    await _ready();
    final rows = await _db.query(
      'records',
      where: 'module = ?',
      whereArgs: ['finished_products'],
    );
    final reservedOrders = (await webOrders()).where(
      (order) => order['status'] != 'Cancelado' && !_orderStockDeducted(order),
    );
    final result = <String, Map<String, Object?>>{};
    for (final row in rows) {
      final item = _decodeRecord(row);
      final name = (item['name'] as String? ?? '').trim();
      if (name.isEmpty) continue;
      var reserved = 0.0;
      for (final order in reservedOrders) {
        for (final line in orderLines(order)) {
          if ((line['productName'] as String? ?? '').trim().toLowerCase() ==
              name.toLowerCase()) {
            reserved += _number(line['quantity']);
          }
        }
      }
      final stock = _number(item['quantity']);
      result[name] = {
        'item': item,
        'stock': stock,
        'reserved': reserved,
        'quantity': (stock - reserved).clamp(0.0, double.infinity).toDouble(),
      };
    }
    return result;
  }

  Future<List<Map<String, Object?>>> vshopProductMaps() =>
      list('vshop_product_map');

  Future<void> saveVShopProductMap(Map<String, Object?> values) async {
    final name = (values['localName'] as String? ?? '').trim();
    if (name.isEmpty) throw ArgumentError('Falta el producto local.');
    final existing = (await vshopProductMaps())
        .where(
          (map) =>
              (map['localName'] as String? ?? '').trim().toLowerCase() ==
              name.toLowerCase(),
        )
        .firstOrNull;
    if (existing == null) {
      await createRecord('vshop_product_map', values, actor: 'sistema');
    } else {
      await updateRecord(existing['id']! as String, 'vshop_product_map', {
        ...existing,
        ...values,
      }, actor: 'sistema');
    }
  }

  Future<void> removeVShopProductMap(String id) =>
      deleteRecord(id, 'vshop_product_map', actor: 'sistema');

  Future<List<Map<String, Object?>>> pendingVShopOrderStatusUpdates() async {
    await _ready();
    final rows = await _db.query(
      'records',
      where: 'module = ?',
      whereArgs: ['vshop_sync_queue'],
    );
    return rows
        .map(_decodeRecord)
        .where((item) => item['entity'] == 'order')
        .toList(growable: false);
  }

  Future<void> removeVShopSyncQueue(String id) =>
      deleteRecord(id, 'vshop_sync_queue', actor: 'sistema');

  Future<Map<String, Object?>> createOrder(
    Map<String, Object?> values, {
    required String actor,
  }) async {
    await _ready();
    final paid = _number(values['paidAmount']);
    if (!paid.isFinite || paid < 0) {
      throw ArgumentError('El pago recibido no es válido.');
    }
    final rawLines = values['items'];
    var lines = <Map<String, Object?>>[];
    if (rawLines is List && rawLines.isNotEmpty) {
      for (final entry in rawLines) {
        if (entry is! Map) continue;
        final name = (entry['productName'] as String? ?? '').trim();
        final quantity = _number(entry['quantity']);
        if (name.isEmpty || quantity <= 0) continue;
        final price = await sellingPriceForProduct(name);
        if (!price.isFinite || price <= 0) {
          throw StateError(
            'El producto "$name" no tiene un precio de venta válido. Revisa su receta antes de crear el pedido.',
          );
        }
        lines.add({
          'productName': name,
          'quantity': quantity,
          'unitPrice': price,
          'lineTotal': quantity * price,
        });
      }
    } else {
      final name = (values['productName'] as String? ?? '').trim();
      final quantity = _number(values['quantity']);
      if (name.isEmpty || quantity <= 0) {
        throw ArgumentError(
          'Indica un producto y una cantidad válidos para el pedido.',
        );
      }
      final price = await sellingPriceForProduct(name);
      if (!price.isFinite || price <= 0) {
        throw StateError(
          'El producto no tiene un precio de venta válido. Revisa su receta antes de crear el pedido.',
        );
      }
      lines.add({
        'productName': name,
        'quantity': quantity,
        'unitPrice': price,
        'lineTotal': quantity * price,
      });
    }
    if (lines.isEmpty) {
      throw ArgumentError('El pedido necesita al menos un producto válido.');
    }
    lines = await _attachPriceBreakdowns(lines);
    final productName = lines.first['productName']! as String;
    final quantity = lines.fold<double>(
      0,
      (sum, line) => sum + _number(line['quantity']),
    );
    final total = lines.fold<double>(
      0,
      (sum, line) => sum + _number(line['lineTotal']),
    );
    final unitPrice = quantity > 0 ? total / quantity : 0.0;
    if (!total.isFinite || paid > total) {
      throw ArgumentError(
        'El pago recibido no puede superar el importe del pedido.',
      );
    }
    if (values['status'] == 'Cancelado' && paid > 0) {
      throw ArgumentError(
        'Un pedido con pagos no se puede cancelar hasta registrar su devolución.',
      );
    }
    if (values['status'] == 'Entregado' && paid < total - 0.01) {
      throw ArgumentError(
        'No se puede marcar como entregado: el pedido debe estar pagado por completo.',
      );
    }
    final now = DateTime.now().toUtc().toIso8601String();
    final orderRef = _newId();
    Map<String, Object?> order = {};
    await _db.transaction((txn) async {
      final orderValues = Map<String, Object?>.from(values)
        ..['total'] = total
        ..['unitPrice'] = unitPrice
        ..['origin'] = 'manual'
        ..['ipbRef'] = orderRef
        ..['items'] = lines
        ..['productName'] = productName
        ..['quantity'] = quantity;
      final customerName = (values['customerName'] as String? ?? '').trim();
      if (customerName.isEmpty) {
        throw ArgumentError('El pedido necesita el nombre del cliente.');
      }
      orderValues['customerName'] = customerName;
      final deductsStock = [
        'Preparado',
        'Entregado',
      ].contains(orderValues['status']);
      final paidForOrder = _number(orderValues['paidAmount']);
      if (paidForOrder > 0 && !deductsStock) {
        await _ensureOrderStockForLines(txn, lines);
      }
      await _reconcileOrderStock(
        txn,
        const {},
        orderValues,
        now,
        actor,
        movementModule: 'orders',
        movementRefId: orderRef,
        movementReason: 'Venta',
      );
      await _changeCustomerBalance(
        txn,
        customerName,
        values['status'] == 'Cancelado' ? 0 : total - paid,
        actor,
        now,
        createIfMissing: true,
        phone: values['phone'] as String?,
        address: values['address'] as String?,
      );
      order = await _insertRecord(txn, 'orders', orderValues, actor, now);
      final status = values['status'] == 'Entregado'
          ? 'Entregado'
          : values['status'] == 'Cancelado'
          ? 'Cancelado'
          : values['status'] == 'Preparado'
          ? 'Preparado'
          : 'Pendiente';
      await _insertRecord(
        txn,
        'delivery',
        {
          'name': values['customerName'] ?? 'Entrega',
          'date': values['deliveryDate'] ?? '',
          'customerName': customerName,
          'productName': productName,
          'quantity': quantity,
          'items': lines,
          'address': values['address'] ?? '',
          'phone': values['phone'] ?? '',
          'amount': total,
          'status': status,
          'orderId': order['id'],
          'origin': 'manual',
        },
        actor,
        now,
      );
      if (paid > 0) {
        await _insertRecord(
          txn,
          'cash',
          {
            'name': 'Pago de pedido: ${values['customerName'] ?? ''}',
            'type': 'Ingreso',
            'category': 'Cobro de pedido',
            'amount': paid,
            'date': values['requestedDate'] ?? '',
            'notes': 'Pago inicial del pedido ${order['id']}',
          },
          actor,
          now,
        );
      }
    });
    return order;
  }

  /// Venta directa en mostrador. Se registra como pedido POS entregado y
  /// pagado, reutilizando caja, entregas, stock y kardex IPB.
  Future<Map<String, Object?>> createPosSale({
    required List<Map<String, Object?>> lines,
    required String paymentMethod,
    required String actor,
    String? customerName,
    String? notes,
    DateTime? at,
  }) async {
    await _ready();
    final normalized = orderLines({'items': lines});
    if (normalized.isEmpty) {
      throw ArgumentError('Añade al menos un producto a la venta POS.');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    final date = dateKey(at);
    final orderRef = _newId();
    Map<String, Object?> order = {};
    await _db.transaction((txn) async {
      final enriched = <Map<String, Object?>>[];
      var total = 0.0;
      var totalUnits = 0.0;
      for (final line in normalized) {
        final name = (line['productName'] as String? ?? '').trim();
        final quantity = _number(line['quantity']);
        final price = await _sellingPriceForProduct(txn, name);
        if (price <= 0) {
          throw StateError('El producto "$name" no tiene precio de venta.');
        }
        enriched.add({...line, 'productName': name, 'unitPrice': price});
        total += quantity * price;
        totalUnits += quantity;
      }
      final customer = (customerName ?? '').trim().isEmpty
          ? 'Mostrador'
          : customerName!.trim();
      final orderValues = <String, Object?>{
        'customerName': customer,
        'productName': (enriched.first['productName'] as String?) ?? '',
        'quantity': totalUnits,
        'items': enriched,
        'unitPrice': totalUnits > 0 ? total / totalUnits : 0.0,
        'total': total,
        'paidAmount': total,
        'status': 'Entregado',
        'origin': 'pos',
        'ipbRef': orderRef,
        'requestedDate': date,
        'deliveryDate': date,
        'address': '',
        'phone': '',
        'paymentMethod': paymentMethod,
        'notes': notes?.trim() ?? '',
      };
      await _ensureOrderStockForLines(txn, enriched);
      await _reconcileOrderStock(
        txn,
        const {},
        orderValues,
        now,
        actor,
        movementModule: 'pos',
        movementRefId: orderRef,
        movementReason: 'Venta POS',
      );
      order = await _insertRecord(txn, 'orders', orderValues, actor, now);
      await _insertRecord(
        txn,
        'delivery',
        {
          'name': customer,
          'date': date,
          'customerName': customer,
          'productName': orderValues['productName'],
          'quantity': totalUnits,
          'address': '',
          'phone': '',
          'amount': total,
          'status': 'Entregado',
          'orderId': order['id'],
          'origin': 'pos',
        },
        actor,
        now,
      );
      await _insertRecord(
        txn,
        'cash',
        {
          'name': 'Cobro POS: $customer',
          'type': 'Ingreso',
          'category': 'Cobro POS',
          'amount': total,
          'date': date,
          'paymentMethod': paymentMethod,
          'notes': 'Venta POS ${order['id']}',
        },
        actor,
        now,
      );
    });
    return order;
  }

  Future<void> recordOrderPayment(
    String orderId,
    double amount, {
    required String date,
    required String actor,
  }) async {
    await _ready();
    if (!amount.isFinite || amount <= 0) {
      throw ArgumentError('El pago debe ser mayor que cero.');
    }
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'records',
        where: 'id = ? AND module = ?',
        whereArgs: [orderId, 'orders'],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('No se encontró el pedido.');
      final order = _decodeRecord(rows.first);
      if (order['status'] == 'Cancelado') {
        throw StateError(
          'No se pueden registrar pagos en un pedido cancelado.',
        );
      }
      if (order['origin'] == 'web') {
        throw StateError(
          'Los pedidos web se cobran automáticamente al marcarlos como entregados.',
        );
      }
      if (order['status'] != 'Entregado' && !_orderStockDeducted(order)) {
        await _ensureOrderStockForLines(txn, orderLines(order));
      }
      final total = _number(order['total']) > 0
          ? _number(order['total'])
          : _number(order['quantity']) * _number(order['unitPrice']);
      final paid = _number(order['paidAmount']);
      if (order['status'] == 'Entregado' && paid + amount < total - 0.01) {
        throw StateError(
          'El pedido está marcado como entregado. Registra el pago restante completo '
          '(${(total - paid).toStringAsFixed(2)} CUP) o corrige el estado antes de agregar un abono parcial.',
        );
      }
      if (amount > total - paid) {
        throw StateError('El pago supera el saldo pendiente del pedido.');
      }
      final updated = Map<String, Object?>.from(order)
        ..['paidAmount'] = paid + amount;
      final now = DateTime.now().toUtc().toIso8601String();
      await _changeCustomerBalance(
        txn,
        (order['customerName'] as String? ?? '').trim(),
        -amount,
        actor,
        now,
        createIfMissing: false,
      );
      await _updateRecord(txn, orderId, 'orders', updated, now);
      await _insertRecord(
        txn,
        'cash',
        {
          'name': 'Pago de pedido: ${order['customerName'] ?? ''}',
          'type': 'Ingreso',
          'category': 'Cobro de pedido',
          'amount': amount,
          'date': date,
          'notes': 'Pago parcial del pedido $orderId',
        },
        actor,
        now,
      );
      await _audit(txn, actor, 'registrar pago', 'orders', orderId, {
        'amount': amount,
        'paidTotal': paid + amount,
      });
    });
  }

  Future<Map<String, Object?>> createProduction(
    Map<String, Object?> values, {
    required String actor,
  }) async {
    await _ready();
    final productName = (values['productName'] as String? ?? '').trim();
    final requestedBatches =
        !values.containsKey('quantity') && values.containsKey('batchCount')
        ? _number(values['batchCount'])
        : null;
    var quantity = requestedBatches ?? _number(values['quantity']);
    final defective = _number(values['defective']);
    final lost = _number(values['lost']);
    if (!quantity.isFinite || quantity <= 0) {
      throw ArgumentError(
        requestedBatches == null
            ? 'La cantidad debe ser mayor que cero.'
            : 'La cantidad de tandas debe ser mayor que cero.',
      );
    }
    if (!defective.isFinite || !lost.isFinite || defective < 0 || lost < 0) {
      throw ArgumentError('Defectos y pérdidas deben ser válidos.');
    }
    if (_number(values['lost']) > 0 &&
        (values['notes'] as String? ?? '').trim().isEmpty) {
      throw ArgumentError('Indica el motivo de la pérdida de producción.');
    }
    final productRows = await _db.query(
      'records',
      where: 'module = ? AND title = ? COLLATE NOCASE',
      whereArgs: ['products', productName],
      limit: 1,
    );
    if (productRows.isEmpty) {
      throw StateError('Primero registra el producto y su receta autorizada.');
    }
    final product = _decodeRecord(productRows.first);
    final productId = productRows.first['id']! as String;
    final generic = product['productType'] == 'generico';
    final recipeText = product['recipe'] as String? ?? '';
    List<dynamic> recipe = const [];
    if (!generic && recipeText.trim().isNotEmpty) {
      try {
        recipe = jsonDecode(recipeText) as List<dynamic>;
      } on FormatException {
        throw StateError(
          'La receta del producto debe ser una lista JSON válida.',
        );
      }
    }
    if (!generic && recipe.isEmpty) {
      throw StateError(
        'El producto necesita al menos un ingrediente en su receta.',
      );
    }
    if (requestedBatches != null) {
      final legacyYield = _number(product['yieldCount']);
      quantity =
          requestedBatches *
          (legacyYield.isFinite && legacyYield > 0 ? legacyYield : 1);
    }
    if (!quantity.isFinite ||
        !defective.isFinite ||
        !lost.isFinite ||
        defective + lost > quantity) {
      throw ArgumentError(
        'Defectos y pérdidas no pueden superar la cantidad producida.',
      );
    }
    final now = DateTime.now().toUtc().toIso8601String();
    final goodQuantity = quantity - defective - lost;
    var totalCost = generic ? _number(product['unitCost']) * goodQuantity : 0.0;
    final consumption = <Map<String, Object?>>[];
    final bomLines = <Map<String, Object?>>[];
    final ipbRef = _newId();
    _AutomaticCutOutcome? cutOutcome;
    await _db.transaction((txn) async {
      for (final entry in recipe) {
        if (entry is! Map<String, dynamic>) {
          throw StateError('La receta contiene un ingrediente inválido.');
        }
        final ingredientName = (entry['name'] as String? ?? '').trim();
        final perUnit = _recipeQuantityPerUnit(product, entry['quantity']);
        if (ingredientName.isEmpty || !perUnit.isFinite || perUnit <= 0) {
          throw StateError(
            'Cada ingrediente necesita nombre y cantidad positiva.',
          );
        }
        final rows = await txn.query(
          'records',
          where: 'module = ? AND title = ? COLLATE NOCASE',
          whereArgs: ['inventory', ingredientName],
          limit: 1,
        );
        if (rows.isEmpty) {
          throw StateError('Falta el insumo "$ingredientName".');
        }
        final item = _decodeRecord(rows.first);
        final used = perUnit * quantity;
        final available = _number(item['quantity']);
        if (available < used) {
          throw StateError(
            'Existencia insuficiente de $ingredientName: '
            '${available.toStringAsFixed(2)} disponible, ${used.toStringAsFixed(2)} requerido.',
          );
        }
        final itemCost = await inventory.effectiveUnitCost(
          itemType: 'inventory',
          itemId: item['id']! as String,
          fallback: _number(item['unitCost']),
          txn: txn,
        );
        totalCost += used * itemCost;
        consumption.add({
          'itemId': item['id'],
          'name': item['title'],
          'quantity': used,
          'unit': item['unit'] ?? '',
          'remaining': available - used,
        });
        bomLines.add({
          'childType': 'inventory',
          'childId': item['id'],
          'childName': item['title'],
          'quantity': perUnit,
        });
        final updated = Map<String, Object?>.from(item)
          ..['quantity'] = available - used;
        await _updateRecord(
          txn,
          item['id']! as String,
          'inventory',
          updated,
          now,
        );
        await inventory.recordMovement(
          itemType: 'inventory',
          itemId: item['id']! as String,
          itemName: item['title'] as String? ?? ingredientName,
          direction: 'out',
          quantity: used,
          unitCost: itemCost,
          module: 'production',
          recordId: ipbRef,
          reason: 'Consumo de producción',
          actor: actor,
          txn: txn,
        );
      }
      if (!generic) {
        await inventory.syncBom(productId, bomLines, txn: txn);
      }
      final effectiveCost = _productionUnitCost(
        {
          ...values,
          'unitCost': _number(values['unitCost']) > 0
              ? _number(values['unitCost'])
              : _number(product['unitCost']),
        },
        totalCost,
        goodQuantity,
      );
      final production = {
        ...values,
        'quantity': quantity,
        'totalCost': totalCost,
        'unitCost': effectiveCost,
        'priceBreakdown': product['priceBreakdown'] ?? '',
        'consumption': consumption,
        'goodQuantity': goodQuantity,
        'ipbRef': ipbRef,
      };
      production
        ..remove('yieldCount')
        ..remove('batchCount');
      await _adjustFinishedStock(
        txn,
        productName,
        goodQuantity,
        now,
        actor: actor,
        unitCost: effectiveCost,
        minimum: values.containsKey('minimum')
            ? _number(values['minimum'])
            : null,
        recipeProduct: product,
        movementModule: 'production',
        movementRefId: ipbRef,
        movementReason: 'Producción',
      );
      final saved = await _insertRecord(
        txn,
        'production',
        production,
        actor,
        now,
      );
      await _audit(
        txn,
        actor,
        'registrar producción',
        'production',
        saved['id']! as String,
        {'product': productName, 'quantity': quantity},
      );
      cutOutcome = await _accrueAutomaticDividendCut(
        txn,
        periodId: (production['date'] as String? ?? '').trim().isEmpty
            ? dateKey()
            : production['date']! as String,
        addedProfitCents: 0,
        addedProductionUnits: goodQuantity,
        actor: actor,
        now: now,
      );
    });
    final automaticCut = cutOutcome?.distribution;
    final pendingCutReason = cutOutcome?.pendingReason;
    final notifiedCut = automaticCut == null
        ? null
        : await _notifyAutomaticDividendCut(automaticCut);
    final declaredCost = _number(values['unitCost']) > 0
        ? _number(values['unitCost'])
        : _number(product['unitCost']);
    return {
        ...values,
        'quantity': quantity,
        'totalCost': totalCost,
        'unitCost': _productionUnitCost(
          {...values, 'unitCost': declaredCost},
          totalCost,
          goodQuantity,
        ),
        'goodQuantity': goodQuantity,
        'automaticProfitDistribution': notifiedCut,
        'automaticProfitDistributionPending': ?pendingCutReason,
      }
      ..remove('yieldCount')
      ..remove('batchCount');
  }

  Future<Map<String, int>> distributeProfit(
    String periodId,
    int netCents, {
    required String actor,
  }) async {
    await _ready();
    final period = periodId.trim();
    if (period.isEmpty || netCents < 0) {
      throw ArgumentError('Período y ganancia neta válida son obligatorios.');
    }
    final owner = netCents * 45 ~/ 100;
    final investor = netCents * 45 ~/ 100;
    final reserve = netCents - owner - investor;
    await _db.transaction((txn) async {
      final existing = await txn.query(
        'distributions',
        where: 'period_id = ?',
        whereArgs: [period],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        throw StateError('Ese período ya fue cerrado y distribuido.');
      }
      await txn.insert('distributions', {
        'period_id': period,
        'net_cents': netCents,
        'owner_cents': owner,
        'investor_cents': investor,
        'reserve_cents': reserve,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
      await _audit(txn, actor, 'distribuir ganancias', 'wallets', period, {
        'netCents': netCents,
        'ownerCents': owner,
        'investorCents': investor,
        'reserveCents': reserve,
      });
    });
    return {'owner': owner, 'investor': investor, 'reserve': reserve};
  }

  Future<Map<String, Object?>> createProfitDistribution({
    required String configId,
    required String periodId,
    required int netCents,
    required String actor,
    bool automatic = false,
    Map<String, Object?> metadata = const {},
  }) async {
    await _ready();
    final period = periodId.trim();
    if (period.isEmpty || netCents < 0) {
      throw ArgumentError('Período y ganancia neta válida son obligatorios.');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    return _db.transaction(
      (txn) => _createProfitDistributionInTransaction(
        txn,
        configId: configId,
        periodId: period,
        netCents: netCents,
        actor: actor,
        now: now,
        automatic: automatic,
        metadata: metadata,
      ),
    );
  }

  Future<Map<String, Object?>> _createProfitDistributionInTransaction(
    DatabaseExecutor txn, {
    required String configId,
    required String periodId,
    required int netCents,
    required String actor,
    required String now,
    required bool automatic,
    required Map<String, Object?> metadata,
  }) async {
    final configRows = await txn.query(
      'records',
      where: 'id = ? AND module = ?',
      whereArgs: [configId, 'dividends'],
      limit: 1,
    );
    if (configRows.isEmpty) {
      throw StateError('No se encuentra la distribución seleccionada.');
    }
    final config = _decodeRecord(configRows.first);
    final rawShares = config['shares'];
    if (rawShares is! List || rawShares.isEmpty) {
      throw StateError('La distribución no tiene participantes.');
    }
    final shares = <Map<String, Object?>>[];
    final names = <String>{};
    var percentageTotal = 0.0;
    for (final rawShare in rawShares) {
      if (rawShare is! Map) {
        throw StateError('La distribución contiene un participante inválido.');
      }
      final name = (rawShare['name'] as String? ?? '').trim();
      final percentage = _number(rawShare['percentage']);
      if (name.isEmpty ||
          !percentage.isFinite ||
          percentage <= 0 ||
          percentage > 100 ||
          !names.add(name.toLowerCase())) {
        throw StateError(
          'Cada participante debe tener un nombre único y un porcentaje válido.',
        );
      }
      percentageTotal += percentage;
      shares.add({'name': name, 'percentage': percentage});
    }
    if ((percentageTotal - 100).abs() >= 0.01) {
      throw StateError('Los porcentajes deben sumar exactamente 100%.');
    }
    if (!automatic) {
      final previous = await txn.query(
        'records',
        where: 'module = ?',
        whereArgs: ['profit_distributions'],
      );
      if (metadata['reopenedSession'] != true &&
          previous.any((row) {
            final saved = _decodeRecord(row);
            return saved['periodId'] == periodId &&
                saved['configId'] == configId;
          })) {
        throw StateError(
          'Ese período ya fue distribuido con esta configuración.',
        );
      }
    }
    var assignedCents = 0;
    final allocations = <Map<String, Object?>>[];
    for (var index = 0; index < shares.length; index++) {
      final share = shares[index];
      final amountCents = index == shares.length - 1
          ? netCents - assignedCents
          : (netCents * _number(share['percentage']) / 100).round();
      assignedCents += amountCents;
      allocations.add({...share, 'amountCents': amountCents});
    }
    final saved = await _insertRecord(
      txn,
      'profit_distributions',
      {
        'name': automatic ? 'Corte automático $periodId' : 'Reparto $periodId',
        'periodId': periodId,
        'configId': configId,
        'configName': config['name'] ?? '',
        'netCents': netCents,
        'allocations': allocations,
        'automatic': automatic,
        ...metadata,
      },
      actor,
      now,
    );
    await _saveReportSnapshotForCut(
      txn,
      periodId: periodId,
      distributionId: saved['id']! as String,
      actor: actor,
      now: now,
      automatic: automatic,
      netCents: netCents,
      triggerReason: metadata['triggerReason'] as String?,
    );
    await _audit(
      txn,
      actor,
      automatic ? 'corte automático de dividendos' : 'distribuir ganancias',
      'profit_distributions',
      saved['id']! as String,
      {
        'periodId': periodId,
        'netCents': netCents,
        'automatic': automatic,
        ...metadata,
      },
    );
    return saved;
  }

  /// Resultado de evaluar los umbrales automáticos: o se reparte una
  /// distribución, o el umbral quedó pendiente porque aún no hay ganancia.
  static String reportSnapshotModule = 'report_snapshots';
  static String reportSnapshotCutSettingKey(String distributionId) =>
      'reportSnapshotCut:$distributionId';
  static String reportSnapshotLastCutKey = 'reportSnapshot:lastCutAt';

  Future<Map<String, Object?>> _reportSnapshotData({
    required DateTime from,
    required DateTime to,
    DatabaseExecutor? executor,
  }) async {
    Future<List<Map<String, Object?>>> readModule(String module) async {
      final db = executor ?? _db;
      final rows = await db.query(
        'records',
        where: 'module = ?',
        whereArgs: [module],
        orderBy: 'created_at DESC',
      );
      return rows.map(_decodeRecord).toList(growable: false);
    }

    final cash = await readModule('cash');
    final production = await readModule('production');
    final purchases = await readModule('purchases');
    bool within(Map<String, Object?> row, String dateKey) {
      final date = DateTime.tryParse(row[dateKey] as String? ?? '');
      return date != null && !date.isBefore(from) && !date.isAfter(to);
    }

    final periodCash = cash.where((row) => within(row, 'date')).toList();
    final income = periodCash
        .where((row) => row['type'] == 'Ingreso')
        .fold<double>(0, (sum, row) => sum + _number(row['amount']));
    final expenses = periodCash
        .where((row) {
          return row['type'] == 'Gasto' &&
              row['category'] != 'Compra de inventario' &&
              row['category'] != 'Retiro de ganancias';
        })
        .fold<double>(0, (sum, row) => sum + _number(row['amount']));
    final participantExpenses = periodCash
        .where(
          (row) =>
              row['type'] == 'Gasto' &&
              (row['dividendParticipant'] as String? ?? '').trim().isNotEmpty &&
              (row['dividendParticipant'] as String).toLowerCase() !=
                  'general' &&
              row['category'] != 'Compra de inventario' &&
              row['category'] != 'Retiro de ganancias',
        )
        .fold<double>(0, (sum, row) => sum + _number(row['amount']));
    final periodProduction = production
        .where((row) => within(row, 'date'))
        .toList();
    final productionCost = periodProduction.fold<double>(
      0,
      (sum, row) => sum + _number(row['totalCost']),
    );
    final periodPurchases = purchases
        .where((row) => within(row, 'date'))
        .toList();
    final paidPurchases = periodPurchases.fold<double>(
      0,
      (sum, row) => sum + _number(row['paidAmount']),
    );
    final cashPurchases = periodPurchases
        .where((row) => row['paymentMethod'] == 'Efectivo')
        .fold<double>(0, (sum, row) => sum + _number(row['paidAmount']));
    final transferPurchases = periodPurchases
        .where((row) => row['paymentMethod'] == 'Transferencia')
        .fold<double>(0, (sum, row) => sum + _number(row['paidAmount']));
    final net = income - (expenses - participantExpenses) - productionCost;
    return {
      'from': DateFormat('yyyy-MM-dd').format(from),
      'to': DateFormat('yyyy-MM-dd').format(to),
      'income': income,
      'productionCost': productionCost,
      'expenses': expenses,
      'participantExpenses': participantExpenses,
      'net': net,
      'paidPurchases': paidPurchases,
      'cashPurchases': cashPurchases,
      'transferPurchases': transferPurchases,
    };
  }

  Future<DateTime> lastReportCutDate() => _lastReportCutDate();

  Future<DateTime> _lastReportCutDate() async {
    final raw = await getSetting(reportSnapshotLastCutKey);
    final parsed = DateTime.tryParse((raw ?? '').trim());
    if (parsed != null) {
      return DateTime(parsed.year, parsed.month, parsed.day);
    }
    // Compatibilidad: si no hay marcador pero sí snapshots previos, usa el
    // último corte guardado para no mostrar reportes viejos como actuales.
    final snapshots = await list(reportSnapshotModule);
    DateTime? latest;
    for (final row in snapshots) {
      final date = DateTime.tryParse((row['cutAt'] as String? ?? '').trim());
      if (date == null) continue;
      final normalized = DateTime(date.year, date.month, date.day);
      if (latest == null || normalized.isAfter(latest)) latest = normalized;
    }
    return latest ?? DateTime(2000);
  }

  Future<void> markReportCut({
    required String actor,
    DateTime? at,
  }) async {
    await _ready();
    final cutAt = (at ?? DateTime.now()).toUtc().toIso8601String();
    await _db.transaction((txn) async {
      await txn.insert('settings', {
        'key': reportSnapshotLastCutKey,
        'value': cutAt,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await _audit(txn, actor, 'corte de reportes', 'settings', reportSnapshotLastCutKey, {
        'cutAt': cutAt,
      });
    });
  }

  Future<DateTime> _lastReportCutDateInTxn(DatabaseExecutor txn) async {
    final rows = await txn.query(
      'settings',
      where: 'key = ?',
      whereArgs: [reportSnapshotLastCutKey],
      limit: 1,
    );
    final raw = rows.isEmpty ? null : rows.first['value'] as String?;
    final parsed = DateTime.tryParse((raw ?? '').trim());
    if (parsed != null) {
      return DateTime(parsed.year, parsed.month, parsed.day);
    }
    final snapshots = await txn.query(
      'records',
      where: 'module = ?',
      whereArgs: [reportSnapshotModule],
    );
    DateTime? latest;
    for (final row in snapshots) {
      final saved = _decodeRecord(row);
      final date = DateTime.tryParse((saved['cutAt'] as String? ?? '').trim());
      if (date == null) continue;
      final normalized = DateTime(date.year, date.month, date.day);
      if (latest == null || normalized.isAfter(latest)) latest = normalized;
    }
    return latest ?? DateTime(2000);
  }

  Future<void> _saveReportSnapshotForCut(
    DatabaseExecutor txn, {
    required String periodId,
    required String distributionId,
    required String actor,
    required String now,
    required bool automatic,
    required int netCents,
    String? triggerReason,
  }) async {
    final lastCut = await _lastReportCutDateInTxn(txn);
    final cutAt = DateTime.tryParse(now)?.toLocal() ?? DateTime.now();
    final from = DateTime(lastCut.year, lastCut.month, lastCut.day);
    final to = DateTime(cutAt.year, cutAt.month, cutAt.day, 23, 59, 59);
    // Evita duplicar el snapshot del mismo corte si se reintenta.
    final existing = await txn.query(
      'records',
      where: 'module = ?',
      whereArgs: [reportSnapshotModule],
    );
    final alreadySaved = existing.any((row) {
      final saved = _decodeRecord(row);
      return saved['distributionId'] == distributionId;
    });
    if (!alreadySaved) {
      final report = await _reportSnapshotData(from: from, to: to, executor: txn);
      await _insertRecord(
        txn,
        reportSnapshotModule,
        {
          'name': 'Corte ${DateFormat('dd/MM/yyyy').format(cutAt)}',
          'distributionId': distributionId,
          'periodId': periodId,
          'cutAt': now,
          'from': report['from'],
          'to': report['to'],
          'automatic': automatic,
          'netCents': netCents,
          'triggerReason': triggerReason,
          'report': report,
        },
        actor,
        now,
      );
    }
    await txn.insert('settings', {
      'key': reportSnapshotLastCutKey,
      'value': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<Map<String, Object?>>> listReportSnapshots() async {
    await _ready();
    final rows = await list(reportSnapshotModule);
    rows.sort((a, b) {
      final da = DateTime.tryParse((a['cutAt'] as String? ?? '')) ?? DateTime(2000);
      final db = DateTime.tryParse((b['cutAt'] as String? ?? '')) ?? DateTime(2000);
      return db.compareTo(da);
    });
    return rows;
  }

  Future<_AutomaticCutOutcome?> _accrueAutomaticDividendCut(
    DatabaseExecutor txn, {
    required String periodId,
    required int addedProfitCents,
    required double addedProductionUnits,
    required String actor,
    required String now,
  }) async {
    final configurations = await txn.query(
      'records',
      where: 'module = ?',
      whereArgs: ['dividends'],
      orderBy: 'created_at DESC',
    );
    if (configurations.isEmpty) return null;
    final configRow = configurations.first;
    final config = _decodeRecord(configRow);
    final profitThreshold = _number(config['autoCutProfitThreshold']);
    final productionThreshold = _number(config['autoCutProductionThreshold']);
    final byProfit =
        config['autoCutByProfit'] == true &&
        profitThreshold.isFinite &&
        profitThreshold > 0;
    final byProduction =
        config['autoCutByProduction'] == true &&
        productionThreshold.isFinite &&
        productionThreshold > 0;
    if (!byProfit && !byProduction) return null;

    final accruedProfit =
        (config['accumulatedProfitCents'] as num?)?.round() ?? 0;
    final accruedProduction =
        _number(config['accumulatedProductionUnits']) + addedProductionUnits;
    final totalProfit = accruedProfit + addedProfitCents;
    final profitReached =
        byProfit && totalProfit >= (profitThreshold * 100).round();
    final productionReached =
        byProduction && accruedProduction >= productionThreshold;
    final triggerReached = profitReached || productionReached;
    // Un corte reparte ganancia: si todavía no hay ganancia acumulada (por
    // ejemplo, se alcanzó el umbral de producción antes de vender), el corte
    // queda pendiente y se ejecuta en cuanto exista ganancia, conservando lo
    // producido en `accumulatedProductionUnits`.
    final cutNow = triggerReached && totalProfit > 0;
    final updatedConfig = Map<String, Object?>.from(config)
      ..['accumulatedProfitCents'] = cutNow ? 0 : totalProfit
      ..['accumulatedProductionUnits'] = cutNow ? 0 : accruedProduction;
    await _updateRecord(
      txn,
      configRow['id']! as String,
      'dividends',
      updatedConfig,
      now,
    );
    if (!cutNow) {
      if (!triggerReached) return null;
      return const _AutomaticCutOutcome.pending(
        'Umbral de producción alcanzado; el corte de dividendos se aplicará '
        'en cuanto se acumule ganancia (al vender o al cerrar la caja).',
      );
    }

    final reasons = [
      if (profitReached) 'monto',
      if (productionReached) 'producción',
    ];
    final distribution = await _createProfitDistributionInTransaction(
      txn,
      configId: configRow['id']! as String,
      periodId: periodId,
      netCents: totalProfit,
      actor: actor,
      now: now,
      automatic: true,
      metadata: {
        'triggerReason': reasons.join(' y '),
        'producedUnits': accruedProduction,
        if (byProfit) 'profitThresholdCents': (profitThreshold * 100).round(),
        if (byProduction) 'productionThreshold': productionThreshold,
      },
    );
    return _AutomaticCutOutcome.distribution(distribution);
  }

  /// Evalúa el corte automático de dividendos para un período (día) y devuelve
  /// el resultado con la ganancia neta y el estado del umbral. Se usa tanto en
  /// el cierre de caja como en el registro de ingresos para que el corte no
  /// dependa de que el usuario cierre la caja manualmente.
  Future<_AutomaticDividendEvaluation> _evaluateAutomaticDividendPeriod({
    required String periodDate,
    required String actor,
  }) async {
    final summary = await dailyCashSummary(periodDate);
    final netProfitCents = (_number(summary['netProfit']) * 100).round();
    final sessions = await cashSessions();
    final session = sessions
        .where((item) => (item['date'] as String? ?? '') == periodDate)
        .firstOrNull;
    final sessionProcessedProfitCents =
        (session?['profitProcessedNetCents'] as num?)?.round() ?? 0;
    final storedProcessedProfitCents = await _storedProcessedProfitCents(
      periodDate,
    );
    // La ganancia ya evaluada puede venir de la sesión de caja o del registro
    // independiente que cubre también las ventas hechas sin caja abierta.
    final previouslyProcessedProfitCents = max(
      sessionProcessedProfitCents,
      storedProcessedProfitCents,
    );
    final positiveNetProfitCents = netProfitCents > 0 ? netProfitCents : 0;
    final addedProfitCents =
        positiveNetProfitCents > previouslyProcessedProfitCents
        ? positiveNetProfitCents - previouslyProcessedProfitCents
        : 0;
    final processedProfitCents = max(
      positiveNetProfitCents,
      previouslyProcessedProfitCents,
    );
    final configurations = await list('dividends');
    final automatic =
        configurations.isNotEmpty &&
        _automaticDividendEnabled(configurations.first);
    final outcome = await _db.transaction((txn) async {
      final outcome = await _accrueAutomaticDividendCut(
        txn,
        periodId: periodDate,
        addedProfitCents: addedProfitCents,
        addedProductionUnits: 0,
        actor: actor,
        now: DateTime.now().toUtc().toIso8601String(),
      );
      // El registro independiente sólo aplica al corte automático. Con el
      // reparto manual el cierre debe seguir viendo la ganancia sin procesar.
      if (automatic) {
        await _storeProcessedProfitCents(txn, periodDate, processedProfitCents);
      }
      return outcome;
    });
    return _AutomaticDividendEvaluation(
      netProfitCents: netProfitCents,
      positiveNetProfitCents: positiveNetProfitCents,
      addedProfitCents: addedProfitCents,
      previouslyProcessedProfitCents: previouslyProcessedProfitCents,
      outcome: outcome,
      sessionId: session?['id'] as String?,
      automatic: automatic,
    );
  }

  /// Evalúa y aplica el corte automático de un período, guardando la ganancia
  /// procesada en la sesión de caja (si existe) y notificando cuando se crea
  /// una distribución.
  Future<_AutomaticDividendEvaluation> _applyAutomaticDividendForPeriod({
    required String periodDate,
    required String actor,
  }) async {
    final evaluation = await _evaluateAutomaticDividendPeriod(
      periodDate: periodDate,
      actor: actor,
    );
    final cut = evaluation.outcome?.distribution;
    if (evaluation.automatic && evaluation.sessionId != null) {
      final processedProfitCents = max(
        evaluation.positiveNetProfitCents,
        evaluation.previouslyProcessedProfitCents,
      );
      await updateRecord(evaluation.sessionId!, cashSessionsModule, {
        'profitProcessedNetCents': processedProfitCents,
        'dailyNetProfit': evaluation.netProfitCents / 100,
      }, actor: actor);
    }
    if (cut != null) await _notifyAutomaticDividendCut(cut);
    return evaluation;
  }

  static String _processedProfitSettingKey(String periodDate) =>
      'autoCutProcessedProfit:$periodDate';

  static bool _automaticDividendEnabled(Map<String, Object?> config) {
    final profitThreshold = _number(config['autoCutProfitThreshold']);
    final productionThreshold = _number(config['autoCutProductionThreshold']);
    return (config['autoCutByProfit'] == true && profitThreshold > 0) ||
        (config['autoCutByProduction'] == true && productionThreshold > 0);
  }

  Future<int> _storedProcessedProfitCents(String periodDate) async {
    final raw = await getSetting(_processedProfitSettingKey(periodDate));
    return int.tryParse((raw ?? '').trim()) ?? 0;
  }

  Future<void> _storeProcessedProfitCents(
    DatabaseExecutor txn,
    String periodDate,
    int cents,
  ) => txn.insert('settings', {
    'key': _processedProfitSettingKey(periodDate),
    'value': '$cents',
  }, conflictAlgorithm: ConflictAlgorithm.replace);

  /// Tras restaurar una copia, aplica el corte automático pendiente: una base
  /// con ventas por encima del umbral que se restauró sin haber cortado debe
  /// quedar al día sin esperar a que el usuario cierre la caja o vuelva a
  /// vender.
  Future<void> _applyAutomaticCutAfterRestore({required String actor}) async {
    try {
      final configurations = await list('dividends');
      if (configurations.isEmpty) return;
      final config = configurations.first;
      if (!_automaticDividendEnabled(config)) return;

      final cashRows = await list('cash');
      final dates = <String>{};
      for (final row in cashRows) {
        if (row['type'] != 'Ingreso') continue;
        final date = (row['date'] as String? ?? '').trim();
        if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date)) dates.add(date);
      }

      final accumulatedProfitCents =
          (config['accumulatedProfitCents'] as num?)?.round() ?? 0;
      if (accumulatedProfitCents > 0) {
        // Ya hay ganancia acumulada en la copia: se evalúa el umbral con esa
        // ganancia sin volver a sumar las ventas históricas.
        final orderedDates = dates.toList()..sort();
        final periodDate = orderedDates.isNotEmpty
            ? orderedDates.last
            : dateKey();
        final outcome = await _db.transaction(
          (txn) => _accrueAutomaticDividendCut(
            txn,
            periodId: periodDate,
            addedProfitCents: 0,
            addedProductionUnits: 0,
            actor: actor,
            now: DateTime.now().toUtc().toIso8601String(),
          ),
        );
        final cut = outcome?.distribution;
        if (cut != null) await _notifyAutomaticDividendCut(cut);
        return;
      }

      if (dates.isEmpty) return;
      final distributions = await list('profit_distributions');
      String? lastDistributedPeriod;
      for (final distribution in distributions) {
        final period = (distribution['periodId'] as String? ?? '').trim();
        if (period.isEmpty) continue;
        if (lastDistributedPeriod == null ||
            period.compareTo(lastDistributedPeriod) > 0) {
          lastDistributedPeriod = period;
        }
      }
      final orderedDates = dates.toList()..sort();
      for (final date in orderedDates) {
        if (lastDistributedPeriod != null &&
            date.compareTo(lastDistributedPeriod) <= 0) {
          continue;
        }
        await _applyAutomaticDividendForPeriod(periodDate: date, actor: actor);
      }
    } catch (error) {
      debugPrint(
        'No se pudo aplicar el corte automático tras restaurar: $error',
      );
    }
  }

  Future<Map<String, Object?>> _notifyAutomaticDividendCut(
    Map<String, Object?> distribution,
  ) async {
    try {
      await NotificationService.show(
        id: DateTime.now().microsecondsSinceEpoch & 0x7fffffff,
        title: 'Corte automático de dividendos',
        body:
            'Se repartieron ${(_number(distribution['netCents']) / 100).toStringAsFixed(2)} CUP '
            'por ${distribution['triggerReason'] ?? 'el límite configurado'}.',
        payload: 'dividends',
      );
      return distribution;
    } catch (error) {
      debugPrint('No se pudo notificar el corte automático: $error');
      return {...distribution, 'notificationError': error.toString()};
    }
  }

  Future<Map<String, int>> walletBalance(String participant) async {
    await _ready();
    final column = switch (participant) {
      'owner' => 'owner_cents',
      'investor' => 'investor_cents',
      _ => throw ArgumentError.value(participant, 'participant'),
    };
    final distributionRows = await _db.rawQuery(
      'SELECT COALESCE(SUM($column), 0) AS total FROM distributions',
    );
    final earned = Sqflite.firstIntValue(distributionRows) ?? 0;
    final module = participant == 'owner' ? 'owner_wallet' : 'investor_wallet';
    final withdrawals = await list(module);
    final withdrawn = withdrawals.fold<int>(
      0,
      (sum, row) => sum + (_number(row['amount']) * 100).round(),
    );
    return {
      'earned': earned,
      'withdrawn': withdrawn,
      'available': earned - withdrawn,
    };
  }

  Future<List<Map<String, Object?>>> distributions() async {
    await _ready();
    return _db.query('distributions', orderBy: 'created_at DESC');
  }

  Future<List<Map<String, Object?>>> dividendParticipantBalances() async {
    final configurations = await list('dividends');
    final profitDistributions = await list('profit_distributions');
    final expenses = await list('cash');
    final participants = <String, Map<String, Object?>>{};

    void addParticipant(String name, {Object? percentage}) {
      final normalized = name.trim().toLowerCase();
      if (normalized.isEmpty) return;
      final current = participants.putIfAbsent(
        normalized,
        () => {
          'name': name.trim(),
          'percentage': percentage ?? 0,
          'earnedCents': 0,
          'expenseCents': 0,
        },
      );
      if (percentage != null) current['percentage'] = percentage;
    }

    final configuredShares = configurations.firstOrNull?['shares'];
    if (configuredShares is List) {
      for (final share in configuredShares.whereType<Map>()) {
        addParticipant(
          share['name'] as String? ?? '',
          percentage: share['percentage'],
        );
      }
    }
    for (final distribution in profitDistributions) {
      final allocations = distribution['allocations'];
      if (allocations is! List) continue;
      for (final allocation in allocations.whereType<Map>()) {
        final name = allocation['name'] as String? ?? '';
        addParticipant(name, percentage: allocation['percentage']);
        final participant = participants[name.trim().toLowerCase()];
        participant!['earnedCents'] =
            (participant['earnedCents'] as int) +
            ((allocation['amountCents'] as num?)?.round() ?? 0);
      }
    }
    for (final expense in expenses) {
      if (!_isParticipantExpense(expense)) continue;
      final name = expense['dividendParticipant'] as String? ?? '';
      addParticipant(name);
      final participant = participants[name.trim().toLowerCase()];
      participant!['expenseCents'] =
          (participant['expenseCents'] as int) +
          (_number(expense['amount']) * 100).round();
    }

    final balances =
        participants.values.map((participant) {
          final earned = participant['earnedCents']! as int;
          final charged = participant['expenseCents']! as int;
          return {...participant, 'balanceCents': earned - charged};
        }).toList()..sort(
          (left, right) =>
              (left['name'] as String).compareTo(right['name'] as String),
        );
    return balances;
  }

  Future<void> withdraw(
    String participant,
    int amountCents, {
    required String actor,
    required String date,
    required String concept,
  }) async {
    await _ready();
    if (amountCents <= 0) {
      throw ArgumentError('El retiro debe ser mayor que cero.');
    }
    final module = switch (participant) {
      'owner' => 'owner_wallet',
      'investor' => 'investor_wallet',
      _ => throw ArgumentError.value(participant, 'participant'),
    };
    await _db.transaction((txn) async {
      final col = participant == 'owner' ? 'owner_cents' : 'investor_cents';
      final earnedRows = await txn.rawQuery(
        'SELECT COALESCE(SUM($col), 0) AS total FROM distributions',
      );
      final earned = Sqflite.firstIntValue(earnedRows) ?? 0;
      final spentRows = await txn.query(
        'records',
        where: 'module = ?',
        whereArgs: [module],
      );
      final withdrawn = spentRows.fold<int>(0, (total, row) {
        final movement = _decodeRecord(row);
        return total + (_number(movement['amount']) * 100).round();
      });
      if (amountCents > earned - withdrawn) {
        throw StateError(
          'El retiro supera el saldo disponible de esta billetera.',
        );
      }
      final amount = amountCents / 100;
      final now = DateTime.now().toUtc().toIso8601String();
      final displayConcept = concept.trim().isEmpty
          ? 'Retiro de ganancias'
          : concept.trim();
      await _insertRecord(
        txn,
        module,
        {
          'name': displayConcept,
          'amount': amount,
          'date': date,
          'concept': displayConcept,
        },
        actor,
        now,
      );
      await _insertRecord(
        txn,
        'cash',
        {
          'name': 'Retiro de ganancias: $participant',
          'type': 'Gasto',
          'category': 'Retiro de ganancias',
          'amount': amount,
          'date': date,
          'notes': displayConcept,
        },
        actor,
        now,
      );
    });
  }

  Future<Map<String, Object?>> exportData() async {
    await _ready();
    await _ensurePayloadsFitCursor();
    final records = await _db.query('records');
    final users = await _db.query('users');
    final audit = await _db.query('audit_log');
    final distributions = await _db.query('distributions');
    final settings = await _db.query('settings');
    final ipbBalances = await _db.query('ipb_balances');
    final ipbMovements = await _db.query('ipb_movements');
    final ipbBom = await _db.query('ipb_bom');
    return {
      'format': 'golden-foods-backup',
      // El formato sigue siendo 1 para poder leer copias antiguas; la versión
      // del esquema viaja aparte y permite decidir la migración.
      'version': 1,
      'schemaVersion': SchemaContract.currentVersion,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'records': records,
      'users': users,
      'audit': audit,
      'distributions': distributions,
      'settings': settings,
      'ipbBalances': ipbBalances,
      'ipbMovements': ipbMovements,
      'ipbBom': ipbBom,
    };
  }

  Future<File> exportSqliteDatabase(File destination) async {
    await _ready();
    final journalMode = await _db.rawQuery('PRAGMA journal_mode');
    if (journalMode.isNotEmpty &&
        '${journalMode.first.values.first}'.toLowerCase() == 'wal') {
      await _db.rawQuery('PRAGMA wal_checkpoint(FULL)');
    }
    return File(_database.path).copy(destination.path);
  }

  Future<BackupPreflightReport> preflightJsonBackup(
    Map<String, Object?> data,
  ) async {
    await _ready();
    return preflightJson(data);
  }

  Future<BackupPreflightReport> preflightSqliteBackup(String sourcePath) async {
    await _ready();
    return preflightSqlite(_db, sourcePath);
  }

  /// Copia de emergencia creada **antes** de borrar cualquier fila.
  Future<File> createPreRestoreSafetyBackup() async {
    final directory = Directory(
      p.join((await _supportDirectory()).path, 'safety_backups'),
    );
    await directory.create(recursive: true);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final path = _database.path;
    final inMemory =
        path == inMemoryDatabasePath ||
        path.startsWith(':memory:') ||
        path.startsWith('file::memory:');
    final file = inMemory
        ? File(p.join(directory.path, 'golden_foods_pre_restore_$stamp.json'))
        : File(p.join(directory.path, 'golden_foods_pre_restore_$stamp.db'));
    final copied = inMemory
        ? await file.writeAsString(
            const JsonEncoder.withIndent('  ').convert(await exportData()),
            flush: true,
          )
        : await exportSqliteDatabase(file);
    if (!await copied.exists() || await copied.length() == 0) {
      throw StateError(
        'No se pudo crear la copia de seguridad previa a la importación.',
      );
    }
    return copied;
  }

  Future<Directory> _stagingDirectory() async {
    try {
      return await getTemporaryDirectory();
    } catch (_) {
      return Directory.systemTemp;
    }
  }

  Future<Set<String>> _attachedTables(String alias) async {
    final rows = await _db.rawQuery(
      "SELECT name FROM $alias.sqlite_master WHERE type = 'table'",
    );
    return rows.map((row) => '${row['name']}').toSet();
  }

  /// Selecciona sólo las columnas presentes: las copias antiguas pueden no
  /// tener `title` o fechas, y `normalizeImportedRow` ya las completa.
  Future<List<Map<String, Object?>>> _readAttachedRecords(
    String sourceAlias,
  ) async {
    final info = await _db.rawQuery('PRAGMA $sourceAlias.table_info(records)');
    final available = info.map((row) => '${row['name']}').toSet();
    final columns = SchemaContract.coreTables['records']!
        .where(available.contains)
        .toList();
    return _db.rawQuery(
      'SELECT ${columns.join(', ')}, length(payload) AS payload_chars '
      'FROM $sourceAlias.records',
    );
  }

  Future<void> _copyStageTable(String table, String sourceAlias) async {
    // `records` se lee en trozos: una copia antigua puede contener fotos en
    // base64 más grandes que el CursorWindow y `SELECT *` fallaría aquí.
    final rows = table == 'records'
        ? await _readAttachedRecords(sourceAlias)
        : await _db.rawQuery('SELECT * FROM $sourceAlias.$table');
    final migratedAt = DateTime.now().toUtc().toIso8601String();
    for (final row in rows) {
      Map<String, Object?> values = Map<String, Object?>.from(row);
      if (table == 'records') {
        final id = '${row['id']}';
        final length = (row['payload_chars'] as num?)?.toInt() ?? 0;
        values['payload'] = await RecordPayloadGuard.readCompactedPayload(
          _db,
          '$sourceAlias.records',
          id: id,
          length: length,
        );
      }
      values.remove('payload_chars');
      await _db.insert(
        'gf_stage.$table',
        SchemaContract.normalizeImportedRow(
          table,
          values,
          migratedAt: migratedAt,
        ),
      );
    }
  }

  Future<void> _validateStage() async {
    final integrity = await _db.rawQuery('PRAGMA gf_stage.integrity_check');
    if (integrity.isEmpty || integrity.first.values.first != 'ok') {
      throw const FormatException(
        'La copia migrada no pasó la comprobación de integridad.',
      );
    }
    final rows = await _db.query('gf_stage.records', columns: ['payload']);
    for (final row in rows) {
      try {
        jsonDecode(row['payload']! as String);
      } on FormatException {
        throw const FormatException(
          'La copia contiene registros con datos dañados.',
        );
      }
    }
  }

  Future<void> _swapFromStage(
    Iterable<String> tables, {
    Iterable<String> mergeTables = const [],
  }) async {
    await _db.transaction((txn) async {
      for (final table in tables) {
        await txn.delete(table);
        final columns = SchemaContract.allTables[table]!.join(', ');
        await txn.execute(
          'INSERT INTO main.$table ($columns) '
          'SELECT $columns FROM gf_stage.$table',
        );
      }
      for (final table in mergeTables) {
        final columns = SchemaContract.allTables[table]!.join(', ');
        await txn.execute(
          'INSERT OR IGNORE INTO main.$table ($columns) '
          'SELECT $columns FROM gf_stage.$table',
        );
      }
    });
  }

  /// Importa una copia SQLite tras preflight, safety backup y migración en un
  /// archivo de staging. La base actual sólo se toca cuando el staging ya es
  /// válido, y siempre dentro de una transacción.
  Future<File> importSqliteDatabase(String sourcePath) async {
    await _ready();
    final file = File(sourcePath);
    if (!await file.exists()) {
      throw const FormatException(
        'No se encontró el archivo de base de datos.',
      );
    }
    final report = await preflightSqlite(_db, sourcePath);
    if (!report.canRestore) {
      throw FormatException(report.summary);
    }
    final safety = await createPreRestoreSafetyBackup();
    final temporary = await _stagingDirectory();
    final stagePath = p.join(
      temporary.path,
      'gf_stage_${DateTime.now().microsecondsSinceEpoch}.db',
    );
    final stageFile = File(stagePath);
    var importedAttached = false;
    var stageAttached = false;
    try {
      if (await stageFile.exists()) await stageFile.delete();
      await _db.execute('ATTACH DATABASE ? AS imported_golden_foods', <Object?>[
        sourcePath,
      ]);
      importedAttached = true;
      await _db.execute('ATTACH DATABASE ? AS gf_stage', <Object?>[stagePath]);
      stageAttached = true;

      await SchemaContract.createSchema(_db, prefix: 'gf_stage');
      final sourceTables = await _attachedTables('imported_golden_foods');
      final importedCoreTables = SchemaContract.coreTables.keys
          .where(sourceTables.contains)
          .toList();
      for (final table in importedCoreTables) {
        await _copyStageTable(table, 'imported_golden_foods');
      }
      final includedIpb = <String>[];
      for (final table in SchemaContract.ipbTables.keys) {
        if (!sourceTables.contains(table)) continue;
        await _copyStageTable(table, 'imported_golden_foods');
        includedIpb.add(table);
      }
      await SchemaContract.migrate(
        _db,
        report.sourceSchemaVersion,
        prefix: 'gf_stage',
      );
      await _validateStage();
      await _swapFromStage(
        [...importedCoreTables, ...includedIpb],
        mergeTables: sourceTables.contains('settings')
            ? const []
            : const ['settings'],
      );
      await reloadAfterRestore();
      await _applyAutomaticCutAfterRestore(actor: 'restauración');
      return safety;
    } finally {
      if (stageAttached) {
        await _db.execute('DETACH DATABASE gf_stage');
      }
      if (importedAttached) {
        await _db.execute('DETACH DATABASE imported_golden_foods');
      }
      if (await stageFile.exists()) await stageFile.delete();
    }
  }

  /// Copia automática diaria: se guarda como SQLite (`.db`), igual que la
  /// manual, para poder restaurarla sin depender de un formato intermedio.
  Future<File> writeAutomaticBackup() async {
    await _ready();
    final directory = await _supportDirectory();
    final backupDirectory = Directory(
      p.join(directory.path, 'automatic_backups'),
    );
    await backupDirectory.create(recursive: true);
    final now = DateTime.now();
    final filename =
        'golden_foods_${dateKey(now)}_'
        '${now.hour.toString().padLeft(2, '0')}'
        '${now.minute.toString().padLeft(2, '0')}'
        '${now.second.toString().padLeft(2, '0')}.db';
    final backup = File(p.join(backupDirectory.path, filename));
    await exportSqliteDatabase(backup);
    // Se conservan también las copias JSON creadas por versiones anteriores.
    final previous = <File>[];
    await for (final entity in backupDirectory.list()) {
      if (entity is! File) continue;
      if (entity.path.endsWith('.db') || entity.path.endsWith('.json')) {
        previous.add(entity);
      }
    }
    previous.sort((a, b) => b.path.compareTo(a.path));
    for (final stale in previous.skip(30)) {
      await stale.delete();
    }
    return backup;
  }

  /// `path_provider` no está disponible en algunos entornos de prueba; en ese
  /// caso se usa la carpeta temporal del sistema para no abortar un respaldo.
  Future<Directory> _supportDirectory() async {
    try {
      return await getApplicationSupportDirectory();
    } catch (_) {
      return Directory.systemTemp;
    }
  }

  Future<Directory> _backupDirectory({bool manual = false}) async {
    final directory = await _supportDirectory();
    return Directory(
      p.join(directory.path, manual ? 'manual_backups' : 'automatic_backups'),
    );
  }

  /// Lista todas las copias guardadas por la app, automáticas y manuales.
  Future<List<BackupFileInfo>> listBackups() async {
    final result = <BackupFileInfo>[];
    for (final manual in [false, true]) {
      final directory = await _backupDirectory(manual: manual);
      if (!await directory.exists()) continue;
      await for (final entity in directory.list()) {
        if (entity is! File) continue;
        final kind = switch (p.extension(entity.path).toLowerCase()) {
          '.db' || '.sqlite' || '.sqlite3' => 'db',
          '.json' => 'json',
          _ => null,
        };
        if (kind == null) continue;
        final stat = await entity.stat();
        result.add(
          BackupFileInfo(
            name: p.basename(entity.path),
            path: entity.path,
            kind: kind,
            size: stat.size,
            modified: stat.modified,
          ),
        );
      }
    }
    result.sort((a, b) => b.modified.compareTo(a.modified));
    return result;
  }

  /// Crea una copia SQLite conservándola en la carpeta de respaldos.
  Future<File> createManualBackup() async {
    final directory = await _backupDirectory(manual: true);
    await directory.create(recursive: true);
    final now = DateTime.now();
    final filename =
        'golden_foods_${dateKey(now)}_'
        '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}.db';
    return exportSqliteDatabase(File(p.join(directory.path, filename)));
  }

  Future<Map<String, Object?>?> readBackup(BackupFileInfo backup) async {
    if (backup.kind != 'json') return null;
    final file = File(backup.path);
    if (!await file.exists()) return null;
    try {
      final decoded = jsonDecode(await file.readAsString());
      return decoded is Map ? Map<String, Object?>.from(decoded) : null;
    } on FormatException {
      return null;
    }
  }

  Future<void> deleteBackup(BackupFileInfo backup) async {
    final file = File(backup.path);
    if (await file.exists()) await file.delete();
  }

  /// Restaura una copia listada. Las SQLite se copian antes para no adjuntar
  /// el mismo archivo que se está restaurando.
  Future<void> restoreBackup(BackupFileInfo backup) async {
    if (backup.kind == 'json') {
      final data = await readBackup(backup);
      if (data == null) {
        throw const FormatException('El respaldo no contiene datos válidos.');
      }
      await importData(data);
      return;
    }
    final temporary = await _stagingDirectory();
    final copy = File(
      p.join(
        temporary.path,
        'golden_foods_restore_${DateTime.now().microsecondsSinceEpoch}.db',
      ),
    );
    try {
      await File(backup.path).copy(copy.path);
      await importSqliteDatabase(copy.path);
    } finally {
      if (await copy.exists()) await copy.delete();
    }
  }

  /// Importa una copia JSON con el mismo esquema de seguridad que la SQLite:
  /// preflight, copia previa, staging migrado y swap transaccional.
  Future<File> importData(Map<String, Object?> data) async {
    await _ready();
    final report = preflightJson(data);
    if (!report.canRestore) {
      throw FormatException(report.summary);
    }
    final safety = await createPreRestoreSafetyBackup();
    final temporary = await _stagingDirectory();
    final stagePath = p.join(
      temporary.path,
      'gf_stage_${DateTime.now().microsecondsSinceEpoch}.db',
    );
    final stageFile = File(stagePath);
    var attached = false;
    try {
      if (await stageFile.exists()) await stageFile.delete();
      await _db.execute('ATTACH DATABASE ? AS gf_stage', <Object?>[stagePath]);
      attached = true;
      await SchemaContract.createSchema(_db, prefix: 'gf_stage');

      final jsonRecords = _mapList(data['records']);
      for (final row in jsonRecords) {
        final payload = row['payload'];
        if (payload is String) {
          row['payload'] = await RecordPayloadGuard.compactPayloadString(
            payload,
          );
        }
      }
      final jsonTables = <String, List<Map<String, Object?>>>{
        'records': jsonRecords,
        if (data['users'] is List) 'users': _mapList(data['users']),
        if (data['audit'] is List) 'audit_log': _mapList(data['audit']),
        if (data['distributions'] is List)
          'distributions': _mapList(data['distributions']),
        if (data['settings'] is List) 'settings': _mapList(data['settings']),
        if (data.containsKey('ipbBalances'))
          'ipb_balances': _mapList(data['ipbBalances']),
        if (data.containsKey('ipbMovements'))
          'ipb_movements': _mapList(data['ipbMovements']),
        if (data.containsKey('ipbBom')) 'ipb_bom': _mapList(data['ipbBom']),
      };
      for (final entry in jsonTables.entries) {
        for (final row in entry.value) {
          await _db.insert(
            'gf_stage.${entry.key}',
            SchemaContract.normalizeImportedRow(
              entry.key,
              row,
              migratedAt: DateTime.now().toUtc().toIso8601String(),
            ),
          );
        }
      }
      await SchemaContract.migrate(
        _db,
        report.sourceSchemaVersion,
        prefix: 'gf_stage',
      );
      await _validateStage();
      await _swapFromStage(
        jsonTables.keys,
        mergeTables: jsonTables.containsKey('settings')
            ? const []
            : const ['settings'],
      );
      await reloadAfterRestore();
      await _applyAutomaticCutAfterRestore(actor: 'restauración');
      return safety;
    } finally {
      if (attached) await _db.execute('DETACH DATABASE gf_stage');
      if (await stageFile.exists()) await stageFile.delete();
    }
  }

  Future<List<Map<String, Object?>>> auditLog({int limit = 100}) async {
    await _ready();
    return _db.query('audit_log', orderBy: 'id DESC', limit: limit);
  }

  Future<void> _changeCustomerBalance(
    DatabaseExecutor db,
    String name,
    double difference,
    String actor,
    String now, {
    required bool createIfMissing,
    String? phone,
    String? address,
  }) async {
    if (name.isEmpty) {
      if (difference == 0) return;
      throw StateError('El saldo del pedido no tiene un cliente asociado.');
    }
    final rows = await db.query(
      'records',
      where: 'module = ? AND title = ? COLLATE NOCASE',
      whereArgs: ['customers', name],
      limit: 1,
    );
    if (rows.isEmpty) {
      if (!createIfMissing || difference < 0) {
        throw StateError(
          'No se encontró el cliente "$name" para actualizar su saldo.',
        );
      }
      await _insertRecord(
        db,
        'customers',
        {
          'customerName': name,
          'phone': phone ?? '',
          'address': address ?? '',
          'balance': difference,
          'notes': '',
        },
        actor,
        now,
      );
      return;
    }
    final customer = _decodeRecord(rows.first);
    final balance = _number(customer['balance']) + difference;
    if (balance < -0.005) {
      throw StateError('El ajuste dejaría un saldo de cliente negativo.');
    }
    final updated = Map<String, Object?>.from(customer)
      ..['balance'] = balance < 0 ? 0.0 : balance;
    if ((updated['phone'] as String? ?? '').isEmpty && phone != null) {
      updated['phone'] = phone;
    }
    if ((updated['address'] as String? ?? '').isEmpty && address != null) {
      updated['address'] = address;
    }
    await _updateRecord(
      db,
      customer['id']! as String,
      'customers',
      updated,
      now,
    );
    await _audit(
      db,
      actor,
      'actualizar saldo de cliente',
      'customers',
      customer['id']! as String,
      {'balance': updated['balance']},
    );
  }

  Future<void> _audit(
    DatabaseExecutor db,
    String actor,
    String action,
    String module,
    String? recordId,
    Map<String, Object?> details,
  ) async {
    await db.insert('audit_log', {
      'actor': actor,
      'action': action,
      'module': module,
      'record_id': recordId,
      'happened_at': DateTime.now().toUtc().toIso8601String(),
      'details': jsonEncode(details),
    });
  }

  Future<Map<String, Object?>> _insertRecord(
    DatabaseExecutor db,
    String module,
    Map<String, Object?> values,
    String actor,
    String now,
  ) async {
    values = await _cleanRecordValues(values);
    final id = _newId();
    final title = _titleOf(values);
    await db.insert('records', {
      'id': id,
      'module': module,
      'title': title,
      'payload': jsonEncode(values),
      'created_at': now,
      'updated_at': now,
    });
    await _audit(db, actor, 'crear', module, id, {'title': title});
    return {...values, 'id': id, 'title': title};
  }

  Future<void> _updateRecord(
    DatabaseExecutor db,
    String id,
    String module,
    Map<String, Object?> values,
    String now,
  ) async {
    values = await _cleanRecordValues(values);
    await db.update(
      'records',
      {
        'title': _titleOf(values),
        'payload': jsonEncode(values),
        'updated_at': now,
      },
      where: 'id = ? AND module = ?',
      whereArgs: [id, module],
    );
  }

  Map<String, Object?> _decodeRecord(Map<String, Object?> row) {
    final payload = Map<String, Object?>.from(
      jsonDecode(row['payload']! as String) as Map<String, dynamic>,
    );
    return {...payload, 'id': row['id'], 'title': row['title']};
  }

  static Future<Map<String, Object?>> _cleanRecordValues(
    Map<String, Object?> values,
  ) => RecordPayloadGuard.compact(values);

  static List<Map<String, Object?>> _mapList(Object? value) {
    if (value is! List) {
      throw const FormatException('Copia de seguridad incompleta.');
    }
    return value.map((row) {
      if (row is! Map) {
        throw const FormatException('Registro de copia inválido.');
      }
      return Map<String, Object?>.from(row);
    }).toList();
  }

  static String _titleOf(Map<String, Object?> values) {
    for (final key in [
      'name',
      'itemName',
      'customerName',
      'productName',
      'concept',
    ]) {
      final value = values[key];
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    return 'Registro ${DateTime.now().toLocal().toString().substring(0, 16)}';
  }

  static double _number(Object? value) =>
      value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

  /// Convierte la definición de variantes en combinaciones con etiqueta, precio
  /// y existencia propios. El formato guardado es una lista JSON de grupos con
  /// `name` y `values`; cada valor puede ser texto o un objeto con `label`,
  /// `price` y `stock` para fijar precio/existencia de esa variante.
  static List<Map<String, Object?>> _variantCombinations(Object? raw) {
    final text = raw is String ? raw.trim() : '';
    if (text.isEmpty) {
      return [
        {
          'label': '',
          'price': 0.0,
          'stock': 0.0,
          'hasPrice': false,
          'hasStock': false,
          'hasBreakdown': false,
          'priceBreakdown': null,
        },
      ];
    }
    final List<dynamic> groups;
    try {
      groups = jsonDecode(text) as List<dynamic>;
    } on FormatException {
      return [
        {
          'label': '',
          'price': 0.0,
          'stock': 0.0,
          'hasPrice': false,
          'hasStock': false,
          'hasBreakdown': false,
          'priceBreakdown': null,
        },
      ];
    }
    final normalized = <Map<String, Object?>>[];
    for (final group in groups) {
      if (group is! Map) continue;
      final name = (group['name'] as String? ?? '').trim();
      final values = <Map<String, Object?>>[];
      for (final rawValue in group['values'] as List? ?? const []) {
        final label = rawValue is Map
            ? (rawValue['label'] ?? rawValue['name'] ?? rawValue['value'] ?? '')
                  .toString()
                  .trim()
            : rawValue.toString().trim();
        if (label.isEmpty) continue;
        final hasPrice = rawValue is Map && rawValue['price'] != null;
        final hasStock = rawValue is Map && rawValue['stock'] != null;
        final hasBreakdown =
            rawValue is Map && rawValue['priceBreakdown'] != null;
        values.add({
          'label': label,
          'price': hasPrice ? _number(rawValue['price']) : 0.0,
          'stock': hasStock ? _number(rawValue['stock']) : 0.0,
          'hasPrice': hasPrice,
          'hasStock': hasStock,
          'hasBreakdown': hasBreakdown,
          'priceBreakdown': hasBreakdown ? rawValue['priceBreakdown'] : null,
        });
      }
      if (name.isEmpty || values.isEmpty) continue;
      normalized.add({'name': name, 'values': values});
    }
    if (normalized.isEmpty) {
      return [
        {
          'label': '',
          'price': 0.0,
          'stock': 0.0,
          'hasPrice': false,
          'hasStock': false,
          'hasBreakdown': false,
          'priceBreakdown': null,
        },
      ];
    }
    var combinations = <Map<String, Object?>>[
      {
        'label': '',
        'price': 0.0,
        'stock': 0.0,
        'hasPrice': false,
        'hasStock': false,
      },
    ];
    for (final group in normalized) {
      final name = group['name']! as String;
      final values = group['values']! as List<Map<String, Object?>>;
      combinations = [
        for (final prefix in combinations)
          for (final value in values)
            {
              'label': (prefix['label'] as String).isEmpty
                  ? '$name ${value['label']}'
                  : "${prefix['label']} / $name ${value['label']}",
              'price': value['hasPrice'] == true
                  ? value['price']!
                  : prefix['price']!,
              'stock': value['hasStock'] == true
                  ? value['stock']!
                  : prefix['stock']!,
              'hasPrice':
                  prefix['hasPrice'] == true || value['hasPrice'] == true,
              'hasStock':
                  prefix['hasStock'] == true || value['hasStock'] == true,
              'hasBreakdown':
                  prefix['hasBreakdown'] == true ||
                  value['hasBreakdown'] == true,
              'priceBreakdown': value['hasBreakdown'] == true
                  ? value['priceBreakdown']
                  : prefix['priceBreakdown'],
            },
      ];
    }
    return combinations;
  }

  /// Usa el costo indicado al elaborar; si no se indicó, calcula el de la receta.
  static double _productionUnitCost(
    Map<String, Object?> values,
    double totalCost,
    double goodQuantity,
  ) {
    final declared = _number(values['unitCost']);
    if (declared > 0) return declared;
    return goodQuantity <= 0 ? 0 : totalCost / goodQuantity;
  }

  static String _newId() {
    final random = Random.secure();
    return '${DateTime.now().microsecondsSinceEpoch}-'
        '${random.nextInt(0x7fffffff).toRadixString(16)}';
  }

  static String _hash(String password, String salt) =>
      sha256.convert(utf8.encode('$salt:$password')).toString();

  /// Siembra datos de ejemplo reales de Golden Foods en todos los módulos.
  Future<void> seedSampleData({required String actor}) async {
    await _ready();
    final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final yesterday = DateFormat('yyyy-MM-dd')
        .format(DateTime.now().subtract(const Duration(days: 1)));
    final now = DateTime.now().toUtc().toIso8601String();

    await _db.transaction((txn) async {
      // --- INVENTARIO (Insumos) ---
      final inventarios = [
        {
          'name': 'Harina de trigo',
          'unit': 'kg',
          'quantity': 50.0,
          'unitCost': 85.0,
          'minimum': 10.0,
          'supplier': 'Abastos La Esperanza',
          'date': today,
          'notes': '',
        },
        {
          'name': 'Azúcar blanca',
          'unit': 'kg',
          'quantity': 30.0,
          'unitCost': 120.0,
          'minimum': 5.0,
          'supplier': 'Distribuidora Central',
          'date': today,
          'notes': '',
        },
        {
          'name': 'Mantequilla',
          'unit': 'kg',
          'quantity': 15.0,
          'unitCost': 450.0,
          'minimum': 3.0,
          'supplier': 'Lácteos del Sur',
          'date': today,
          'notes': '',
        },
        {
          'name': 'Huevos',
          'unit': 'docena',
          'quantity': 40.0,
          'unitCost': 180.0,
          'minimum': 10.0,
          'supplier': 'Granja El Sol',
          'date': today,
          'notes': '',
        },
        {
          'name': 'Leche entera',
          'unit': 'litro',
          'quantity': 25.0,
          'unitCost': 95.0,
          'minimum': 5.0,
          'supplier': 'Lácteos del Sur',
          'date': today,
          'notes': '',
        },
        {
          'name': 'Huevo de codorniz',
          'unit': 'docena',
          'quantity': 20.0,
          'unitCost': 250.0,
          'minimum': 5.0,
          'supplier': 'Granja El Sol',
          'date': today,
          'notes': '',
        },
        {
          'name': 'Chocolate en polvo',
          'unit': 'kg',
          'quantity': 8.0,
          'unitCost': 380.0,
          'minimum': 2.0,
          'supplier': 'Abastos La Esperanza',
          'date': today,
          'notes': '',
        },
        {
          'name': 'Vainilla',
          'unit': 'litro',
          'quantity': 3.0,
          'unitCost': 520.0,
          'minimum': 0.5,
          'supplier': 'Distribuidora Central',
          'date': today,
          'notes': '',
        },
        {
          'name': 'Polvo para hornear',
          'unit': 'kg',
          'quantity': 5.0,
          'unitCost': 200.0,
          'minimum': 1.0,
          'supplier': 'Abastos La Esperanza',
          'date': today,
          'notes': '',
        },
        {
          'name': 'Sal fina',
          'unit': 'kg',
          'quantity': 10.0,
          'unitCost': 45.0,
          'minimum': 2.0,
          'supplier': 'Distribuidora Central',
          'date': today,
          'notes': '',
        },
      ];
      for (final item in inventarios) {
        await _insertRecord(txn, 'inventory', item, actor, now);
      }

      // --- PRODUCTOS (Recetas) ---
      final productos = [
        {
          'name': 'Pan de mantequilla',
          'yieldCount': 20.0,
          'sellingPrice': 150.0,
          'recipe': jsonEncode([
            {'name': 'Harina de trigo', 'quantity': 2.0},
            {'name': 'Mantequilla', 'quantity': 0.5},
            {'name': 'Huevos', 'quantity': 1.0},
            {'name': 'Azúcar blanca', 'quantity': 0.3},
            {'name': 'Leche entera', 'quantity': 0.8},
            {'name': 'Polvo para hornear', 'quantity': 0.05},
            {'name': 'Sal fina', 'quantity': 0.01},
          ]),
          'notes': 'Pan dulce clásico, ideal para desayunos.',
        },
        {
          'name': 'Torta de chocolate',
          'yieldCount': 1.0,
          'sellingPrice': 2800.0,
          'recipe': jsonEncode([
            {'name': 'Harina de trigo', 'quantity': 1.5},
            {'name': 'Chocolate en polvo', 'quantity': 0.5},
            {'name': 'Azúcar blanca', 'quantity': 1.0},
            {'name': 'Mantequilla', 'quantity': 0.4},
            {'name': 'Huevos', 'quantity': 2.0},
            {'name': 'Leche entera', 'quantity': 0.5},
            {'name': 'Vainilla', 'quantity': 0.02},
            {'name': 'Polvo para hornear', 'quantity': 0.02},
          ]),
          'notes': 'Torta redonda de 8 pulgadas.',
        },
        {
          'name': 'Cupcakes de vainilla',
          'yieldCount': 12.0,
          'sellingPrice': 180.0,
          'recipe': jsonEncode([
            {'name': 'Harina de trigo', 'quantity': 0.8},
            {'name': 'Azúcar blanca', 'quantity': 0.5},
            {'name': 'Mantequilla', 'quantity': 0.3},
            {'name': 'Huevos', 'quantity': 1.0},
            {'name': 'Leche entera', 'quantity': 0.4},
            {'name': 'Vainilla', 'quantity': 0.01},
            {'name': 'Polvo para hornear', 'quantity': 0.02},
          ]),
          'notes': 'Docena de cupcakes con cobertura.',
        },
        {
          'name': 'Galletas de mantequilla',
          'yieldCount': 30.0,
          'sellingPrice': 80.0,
          'recipe': jsonEncode([
            {'name': 'Harina de trigo', 'quantity': 1.0},
            {'name': 'Mantequilla', 'quantity': 0.5},
            {'name': 'Azúcar blanca', 'quantity': 0.4},
            {'name': 'Huevos', 'quantity': 0.5},
            {'name': 'Vainilla', 'quantity': 0.01},
            {'name': 'Sal fina', 'quantity': 0.005},
          ]),
          'notes': 'Galletas crujientes, paquete de 30 unidades.',
        },
        {
          'name': 'Pan de huevo codorniz',
          'yieldCount': 15.0,
          'sellingPrice': 220.0,
          'recipe': jsonEncode([
            {'name': 'Harina de trigo', 'quantity': 1.5},
            {'name': 'Huevo de codorniz', 'quantity': 2.0},
            {'name': 'Mantequilla', 'quantity': 0.3},
            {'name': 'Azúcar blanca', 'quantity': 0.2},
            {'name': 'Leche entera', 'quantity': 0.6},
            {'name': 'Polvo para hornear', 'quantity': 0.03},
          ]),
          'notes': 'Pan artesanal con huevo de codorniz, premium.',
        },
      ];
      for (final product in productos) {
        await _insertRecord(txn, 'products', product, actor, now);
      }

      // --- PRODUCTOS TERMINADOS (en inventario) ---
      final finishedProducts = [
        {
          'name': 'Pan de mantequilla',
          'unit': 'unidad',
          'quantity': 40.0,
          'unitCost': 95.0,
          'sellingPrice': 150.0,
          'minimum': 10.0,
          'supplier': '',
          'date': today,
          'notes': '',
        },
        {
          'name': 'Torta de chocolate',
          'unit': 'unidad',
          'quantity': 3.0,
          'unitCost': 1800.0,
          'sellingPrice': 2800.0,
          'minimum': 1.0,
          'supplier': '',
          'date': today,
          'notes': '',
        },
        {
          'name': 'Cupcakes de vainilla',
          'unit': 'unidad',
          'quantity': 24.0,
          'unitCost': 110.0,
          'sellingPrice': 180.0,
          'minimum': 6.0,
          'supplier': '',
          'date': today,
          'notes': '',
        },
        {
          'name': 'Galletas de mantequilla',
          'unit': 'unidad',
          'quantity': 60.0,
          'unitCost': 45.0,
          'sellingPrice': 80.0,
          'minimum': 15.0,
          'supplier': '',
          'date': today,
          'notes': '',
        },
      ];
      for (final fp in finishedProducts) {
        await _insertRecord(txn, 'finished_products', fp, actor, now);
      }

      // --- CLIENTES ---
      final clientes = [
        {
          'customerName': 'María González',
          'phone': '555-1234',
          'address': 'Calle 23 #45 e/ 4ta y 6ta, Vedado',
          'balance': 0.0,
          'notes': 'Cliente frecuente, pedidos semanales.',
        },
        {
          'customerName': 'Carlos Rodríguez',
          'phone': '555-5678',
          'address': 'Av. 27 #120, Miramar',
          'balance': 1500.0,
          'notes': 'Tienda de abarrotes, compra al por mayor.',
        },
        {
          'customerName': 'Restaurante El Paladar',
          'phone': '555-9012',
          'address': 'Calle G #78, Centro Habana',
          'balance': 3200.0,
          'notes': 'Pedido mensual de tortas y panes.',
        },
        {
          'customerName': 'Ana Pérez',
          'phone': '555-3456',
          'address': 'Av. 46 #55, Playa',
          'balance': 0.0,
          'notes': 'Eventos y celebraciones.',
        },
      ];
      for (final client in clientes) {
        await _insertRecord(txn, 'customers', client, actor, now);
      }

      // --- TRABAJADORES ---
      final trabajadores = [
        {
          'name': 'Luis Martínez',
          'position': 'Panadero principal',
          'salary': 8000.0,
          'paidAmount': 8000.0,
          'paymentDate': yesterday,
          'notes': 'Pago quincenal al día.',
        },
        {
          'name': 'Carmen López',
          'position': 'Repostera',
          'salary': 7000.0,
          'paidAmount': 7000.0,
          'paymentDate': yesterday,
          'notes': 'Especialista en tortas y cupcakes.',
        },
        {
          'name': 'Pedro Sánchez',
          'position': 'Repartidor',
          'salary': 5000.0,
          'paidAmount': 2500.0,
          'paymentDate': yesterday,
          'notes': 'Pendiente: 2500 CUP quincena 2.',
        },
      ];
      for (final worker in trabajadores) {
        await _insertRecord(txn, 'workers', worker, actor, now);
      }

      // --- APORTACIONES ---
      final aportaciones = [
        {
          'name': 'Horno industrial eléctrico',
          'participant': 'Propietario',
          'amount': 45000.0,
          'type': 'Equipamiento',
          'date': '2025-06-15',
          'notes': 'Horno de dos bandejas, marca local.',
        },
        {
          'name': 'Mesa de trabajo inoxidable',
          'participant': 'Inversor',
          'amount': 12000.0,
          'type': 'Mobiliario',
          'date': '2025-07-01',
          'notes': 'Mesa de 2x1m para preparación.',
        },
        {
          'name': 'Amasadora industrial',
          'participant': 'Empresa',
          'amount': 28000.0,
          'type': 'Equipamiento',
          'date': '2025-08-10',
          'notes': 'Amasadora de 30kg capacidad.',
        },
        {
          'name': 'Refrigerador comercial',
          'participant': 'Propietario',
          'amount': 18000.0,
          'type': 'Equipamiento',
          'date': '2025-09-05',
          'notes': 'Refrigerador vertical para insumos.',
        },
      ];
      for (final contrib in aportaciones) {
        await _insertRecord(txn, 'contributions', contrib, actor, now);
      }

      // --- CAJA (Efectivo inicial) ---
      await _insertRecord(
        txn,
        'cash',
        {
          'name': 'Efectivo inicial',
          'type': 'Ingreso',
          'category': 'Capital',
          'amount': 50000.0,
          'date': '2025-10-01',
          'responsible': actor,
          'notes': 'Capital de inicio de operaciones.',
        },
        actor,
        now,
      );

      // Ingresos de ventas
      await _insertRecord(
        txn,
        'cash',
        {
          'name': 'Venta panes y tortas',
          'type': 'Ingreso',
          'category': 'Ventas',
          'amount': 12500.0,
          'date': yesterday,
          'responsible': 'Luis Martínez',
          'notes': 'Ventas del día en panadería.',
        },
        actor,
        now,
      );
      await _insertRecord(
        txn,
        'cash',
        {
          'name': 'Venta cupcakes',
          'type': 'Ingreso',
          'category': 'Ventas',
          'amount': 4320.0,
          'date': today,
          'responsible': 'Carmen López',
          'notes': '24 cupcakes vendidos.',
        },
        actor,
        now,
      );

      // Gastos
      await _insertRecord(
        txn,
        'cash',
        {
          'name': 'Compra insumos semanales',
          'type': 'Gasto',
          'category': 'Insumos',
          'amount': 8500.0,
          'date': yesterday,
          'responsible': actor,
          'notes': 'Harina, azúcar, mantequilla, huevos.',
        },
        actor,
        now,
      );
      await _insertRecord(
        txn,
        'cash',
        {
          'name': 'Pago electricidad',
          'type': 'Gasto',
          'category': 'Servicios',
          'amount': 3200.0,
          'date': today,
          'responsible': actor,
          'notes': 'Factura ETESA mensual.',
        },
        actor,
        now,
      );
      await _insertRecord(
        txn,
        'cash',
        {
          'name': 'Transporte reparto',
          'type': 'Gasto',
          'category': 'Transporte',
          'amount': 1500.0,
          'date': today,
          'responsible': 'Pedro Sánchez',
          'notes': 'Combustible y peajes del día.',
        },
        actor,
        now,
      );

      // --- PRODUCCIÓN ---
      final producciones = [
        {
          'productName': 'Pan de mantequilla',
          'quantity': 40.0,
          'defective': 2.0,
          'lost': 0.0,
          'responsible': 'Luis Martínez',
          'date': yesterday,
          'notes': 'Producción matutina.',
          'consumption': [
            {'name': 'Harina de trigo', 'quantity': 4.0},
            {'name': 'Mantequilla', 'quantity': 1.0},
            {'name': 'Huevos', 'quantity': 2.0},
            {'name': 'Azúcar blanca', 'quantity': 0.6},
            {'name': 'Leche entera', 'quantity': 1.6},
            {'name': 'Polvo para hornear', 'quantity': 0.1},
            {'name': 'Sal fina', 'quantity': 0.02},
          ],
        },
        {
          'productName': 'Cupcakes de vainilla',
          'quantity': 24.0,
          'defective': 1.0,
          'lost': 0.0,
          'responsible': 'Carmen López',
          'date': today,
          'notes': 'Dos docenas para pedidos.',
          'consumption': [
            {'name': 'Harina de trigo', 'quantity': 1.6},
            {'name': 'Azúcar blanca', 'quantity': 1.0},
            {'name': 'Mantequilla', 'quantity': 0.6},
            {'name': 'Huevos', 'quantity': 2.0},
            {'name': 'Leche entera', 'quantity': 0.8},
            {'name': 'Vainilla', 'quantity': 0.02},
            {'name': 'Polvo para hornear', 'quantity': 0.04},
          ],
        },
        {
          'productName': 'Torta de chocolate',
          'quantity': 3.0,
          'defective': 0.0,
          'lost': 0.0,
          'responsible': 'Carmen López',
          'date': today,
          'notes': 'Tortas para Restaurante El Paladar.',
          'consumption': [
            {'name': 'Harina de trigo', 'quantity': 4.5},
            {'name': 'Chocolate en polvo', 'quantity': 1.5},
            {'name': 'Azúcar blanca', 'quantity': 3.0},
            {'name': 'Mantequilla', 'quantity': 1.2},
            {'name': 'Huevos', 'quantity': 6.0},
            {'name': 'Leche entera', 'quantity': 1.5},
            {'name': 'Vainilla', 'quantity': 0.06},
            {'name': 'Polvo para hornear', 'quantity': 0.06},
          ],
        },
      ];
      for (final prod in producciones) {
        final prodValues = Map<String, Object?>.from(prod);
        prodValues['consumption'] = jsonEncode(prod['consumption']);
        await _insertRecord(txn, 'production', prodValues, actor, now);
      }

      // --- PEDIDOS ---
      final pedidos = [
        {
          'customerName': 'María González',
          'productName': 'Pan de mantequilla',
          'quantity': 10.0,
          'unitPrice': 150.0,
          'total': 1500.0,
          'paidAmount': 1500.0,
          'requestedDate': yesterday,
          'deliveryDate': today,
          'status': 'Entregado',
          'address': 'Calle 23 #45 e/ 4ta y 6ta, Vedado',
          'phone': '555-1234',
          'notes': 'Pedido semanal regular.',
        },
        {
          'customerName': 'Restaurante El Paladar',
          'productName': 'Torta de chocolate',
          'quantity': 2.0,
          'unitPrice': 2800.0,
          'total': 5600.0,
          'paidAmount': 2400.0,
          'requestedDate': today,
          'deliveryDate': today,
          'status': 'Preparado',
          'address': 'Calle G #78, Centro Habana',
          'phone': '555-9012',
          'notes': 'Evento especial, entrega antes de 6pm.',
        },
        {
          'customerName': 'Ana Pérez',
          'productName': 'Cupcakes de vainilla',
          'quantity': 12.0,
          'unitPrice': 180.0,
          'total': 2160.0,
          'paidAmount': 0.0,
          'requestedDate': today,
          'deliveryDate': today,
          'status': 'Pendiente',
          'address': 'Av. 46 #55, Playa',
          'phone': '555-3456',
          'notes': 'Cumpleaños, necesita entrega a las 3pm.',
        },
      ];
      for (final order in pedidos) {
        await _insertRecord(txn, 'orders', order, actor, now);
      }

      // --- REPARTO ---
      final repartos = [
        {
          'date': today,
          'customerName': 'María González',
          'productName': 'Pan de mantequilla',
          'quantity': 10.0,
          'address': 'Calle 23 #45 e/ 4ta y 6ta, Vedado',
          'phone': '555-1234',
          'amount': 1500.0,
          'status': 'Entregado',
          'notes': 'Entregado a las 9am.',
        },
        {
          'date': today,
          'customerName': 'Restaurante El Paladar',
          'productName': 'Torta de chocolate',
          'quantity': 2.0,
          'address': 'Calle G #78, Centro Habana',
          'phone': '555-9012',
          'amount': 5600.0,
          'status': 'Preparado',
          'notes': 'Pendiente de entrega, antes de 6pm.',
        },
        {
          'date': today,
          'customerName': 'Ana Pérez',
          'productName': 'Cupcakes de vainilla',
          'quantity': 12.0,
          'address': 'Av. 46 #55, Playa',
          'phone': '555-3456',
          'amount': 2160.0,
          'status': 'Pendiente',
          'notes': 'Entrega a las 3pm.',
        },
      ];
      for (final delivery in repartos) {
        await _insertRecord(txn, 'delivery', delivery, actor, now);
      }

      // --- CONFIGURACIÓN ---
      await _insertRecord(
        txn,
        'settings',
        {
          'key': 'opening_cash',
          'value': '50000.00',
          'notes': 'Efectivo inicial registrado.',
        },
        actor,
        now,
      );
    });
  }
}

/// Resultado de evaluar los umbrales automáticos de dividendos: o se reparte
/// una distribución, o el umbral quedó pendiente porque aún no hay ganancia.
class _AutomaticCutOutcome {
  const _AutomaticCutOutcome.distribution(
    Map<String, Object?> this.distribution,
  ) : pendingReason = null;

  const _AutomaticCutOutcome.pending(String this.pendingReason)
    : distribution = null;

  final Map<String, Object?>? distribution;
  final String? pendingReason;
}

/// Resultado de evaluar el corte automático de dividendos para un período.
class _AutomaticDividendEvaluation {
  const _AutomaticDividendEvaluation({
    required this.netProfitCents,
    required this.positiveNetProfitCents,
    required this.addedProfitCents,
    required this.previouslyProcessedProfitCents,
    required this.outcome,
    required this.sessionId,
    required this.automatic,
  });

  final int netProfitCents;
  final int positiveNetProfitCents;
  final int addedProfitCents;
  final int previouslyProcessedProfitCents;
  final _AutomaticCutOutcome? outcome;
  final String? sessionId;
  final bool automatic;
}
