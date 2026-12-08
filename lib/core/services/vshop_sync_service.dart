import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart';

import '../data/business_repository.dart';
import 'notification_service.dart';
import 'vshop_api_service.dart';

class VShopSyncResult {
  const VShopSyncResult({
    this.published = 0,
    this.pulled = 0,
    this.newOrders = 0,
    this.statusPushed = 0,
    this.errors = const [],
  });

  final int published;
  final int pulled;
  final int newOrders;
  final int statusPushed;
  final List<String> errors;

  bool get ok => errors.isEmpty;
}

/// Sincronización de catálogo y pedidos con VShop.
///
/// GoldenFoods manda (precio y stock publicable) y trae pedidos; nunca impone
/// tipos de cambio ni vuelve a descontar existencias al importar.
class VShopSyncService {
  VShopSyncService(this.repository, {VShopApiService? api})
    : api = api ?? VShopApiService(repository);

  static VShopSyncService? _instance;

  final BusinessRepository repository;
  final VShopApiService api;

  StreamSubscription<Object?>? _connectivitySubscription;
  Timer? _debounce;
  bool _syncing = false;

  /// Se llama desde main(). Mantiene viva la suscripción y sincroniza en cuanto
  /// el dispositivo recupera conexión (además del arranque).
  static Future<VShopSyncService> start(BusinessRepository repository) async {
    final service = _instance ??= VShopSyncService(repository);
    await service.attachConnectivity();
    return service;
  }

  static VShopSyncService? get instance => _instance;

  Future<bool> isConfigured() async {
    if (await api.loadConfig() == null) return false;
    final connected = await repository.getSetting('vshop_connected');
    return connected == 'true';
  }

  Future<void> attachConnectivity() async {
    await _connectivitySubscription?.cancel();
    final autoSync = await repository.getSetting('vshop_auto_sync') != 'false';
    if (!autoSync) return;
    final connectivity = Connectivity();
    try {
      final current = await connectivity.checkConnectivity();
      if (_hasConnection(current) && await isConfigured()) {
        unawaited(syncAll(notify: false));
      }
    } catch (_) {
      // La conectividad puede fallar en emuladores; los botones manuales siguen
      // funcionando igual.
    }
    _connectivitySubscription = connectivity.onConnectivityChanged.listen((
      results,
    ) {
      if (!_hasConnection(results)) return;
      _debounce?.cancel();
      _debounce = Timer(const Duration(seconds: 2), () {
        unawaited(syncAll());
      });
    });
  }

  Future<void> dispose() async {
    _debounce?.cancel();
    await _connectivitySubscription?.cancel();
  }

  static bool _hasConnection(Object? results) {
    if (results is List) {
      return results.any((item) => item != ConnectivityResult.none);
    }
    return results is ConnectivityResult && results != ConnectivityResult.none;
  }

  /// Verifica token, guarda el estado y devuelve los datos de la tienda.
  Future<VStoreInfo> verifyConnection() async {
    await api.verifyToken();
    final info = await api.getStore();
    await repository.setSetting('vshop_connected', 'true', actor: 'sistema');
    await repository.setSetting(
      'vshop_store_name',
      info.name,
      actor: 'sistema',
    );
    await repository.setSetting(
      'vshop_store_currency',
      info.currency,
      actor: 'sistema',
    );
    await repository.setSetting('vshop_last_error', '', actor: 'sistema');
    return info;
  }

  Future<void> markDisconnected(Object error) async {
    await repository.setSetting('vshop_connected', 'false', actor: 'sistema');
    await repository.setSetting('vshop_last_error', '$error', actor: 'sistema');
  }

  Future<VShopSyncResult> syncAll({bool notify = true}) async {
    if (_syncing) return const VShopSyncResult();
    if (await api.loadConfig() == null) return const VShopSyncResult();
    _syncing = true;
    final errors = <String>[];
    var published = 0;
    var pulled = 0;
    var newOrders = 0;
    var statusPushed = 0;
    try {
      try {
        published = await pushCatalog();
      } catch (error) {
        errors.add('Catálogo: $error');
      }
      try {
        final result = await pullOrders(notify: notify);
        pulled = result.$1;
        newOrders = result.$2;
      } catch (error) {
        errors.add('Pedidos: $error');
      }
      try {
        statusPushed = await pushOrderStatuses();
      } catch (error) {
        errors.add('Estados: $error');
      }
      await repository.setSetting(
        'vshop_last_sync',
        DateTime.now().toIso8601String(),
        actor: 'sistema',
      );
      await repository.setSetting(
        'vshop_last_error',
        errors.join(' · '),
        actor: 'sistema',
      );
      await repository.setSetting(
        'vshop_connected',
        errors.isEmpty ? 'true' : 'false',
        actor: 'sistema',
      );
      if (notify && errors.isNotEmpty) {
        await NotificationService.show(
          id: 710,
          title: 'Sincronización de tienda pendiente',
          body: errors.join(' · '),
          payload: 'store',
        );
      }
      if (notify && newOrders > 0) {
        await NotificationService.show(
          id: 711,
          title: newOrders == 1 ? 'Pedido web nuevo' : 'Pedidos web nuevos',
          body: '$newOrders pedido(s) importado(s) desde la tienda.',
          payload: 'orders',
        );
      }
    } finally {
      _syncing = false;
    }
    return VShopSyncResult(
      published: published,
      pulled: pulled,
      newOrders: newOrders,
      statusPushed: statusPushed,
      errors: errors,
    );
  }

  /// Publica los productos seleccionados y devuelve cuántos se enviaron.
  ///
  /// Las fotos son opcionales para no bloquear la sincronización automática,
  /// pero quien publique manualmente puede pasar [imageErrors] para enterarse
  /// de que el catálogo subió y la imagen no.
  Future<int> pushCatalog({List<String>? imageErrors}) async {
    final maps = await repository.vshopProductMaps();
    final published = <String, Map<String, Object?>>{};
    for (final map in maps) {
      final name = (map['localName'] as String? ?? '').trim().toLowerCase();
      if (name.isEmpty || map['isActive'] == false) continue;
      published[name] = map;
    }
    final stock = await repository.publishedStock();
    final localProducts = await repository.list('finished_products');
    final recipes = <String, Map<String, Object?>>{};
    for (final product in await repository.list('products')) {
      final name = (product['name'] as String? ?? '').trim().toLowerCase();
      if (name.isNotEmpty) recipes[name] = product;
    }
    final payloads = <Map<String, Object?>>[];
    for (final item in localProducts) {
      final name = (item['name'] as String? ?? '').trim();
      if (name.isEmpty) continue;
      final map = published[name.toLowerCase()];
      if (map == null) continue;
      final recipe = _recipeFor(recipes, name);
      final categoryId = map['vshopCategoryId'];
      final body = <String, Object?>{
        'name': name,
        'description': recipe?['notes'] ?? item['notes'] ?? '',
        'price': _number(item['sellingPrice']),
        'quantity': (stock[name]?['quantity'] as num? ?? 0).toDouble(),
        'unit': item['unit'] ?? 'unidad',
        'is_active': true,
        if (categoryId != null) 'category_id': _asId(categoryId),
      };
      final remoteId = map['vshopProductId'];
      if (remoteId != null) body['id'] = _asId(remoteId);
      payloads.add(body);
    }
    if (payloads.isEmpty) return 0;
    await api.bulkUpsertProducts(payloads);

    // El bulk crea productos nuevos sin devolver IDs uniformes: se vuelve a
    // leer el catálogo para guardar el ID y no duplicarlos en la próxima sync.
    final remoteProducts = await api.getProducts(perPage: 200);
    final remoteByName = <String, Map<String, Object?>>{};
    for (final product in remoteProducts) {
      final name = ('${product['name'] ?? ''}').trim().toLowerCase();
      if (name.isNotEmpty) remoteByName[name] = product;
    }
    for (final body in payloads) {
      final name = ('${body['name'] ?? ''}').trim().toLowerCase();
      final remote = remoteByName[name];
      if (remote == null) continue;
      final existing = published[name];
      final savedMap = {
        ...?existing,
        'localName': body['name'],
        'vshopProductId': remote['id'],
        'slug': remote['slug'] ?? '',
        'categoryId': body['category_id'],
        'lastSyncedAt': DateTime.now().toIso8601String(),
        'imageSynced': existing?['imageSynced'] ?? false,
      };
      await repository.saveVShopProductMap(savedMap);
      // Se actualiza en memoria para que la subida de imagen de esta misma
      // sincronización ya tenga el ID remoto de los productos recién creados.
      published[name] = savedMap;
    }

    for (final item in localProducts) {
      final name = (item['name'] as String? ?? '').trim();
      final map = published[name.toLowerCase()];
      if (map == null) continue;
      final recipe = _recipeFor(recipes, name);
      // Misma foto que «Productos, recetas y costos»: producción y VShop
      // comparten la imagen. La receta manda sobre una foto antigua del
      // producto terminado; en variantes se busca también la receta base.
      final imageData =
          _nonEmptyImage(recipe?['imageData']) ??
          _nonEmptyImage(item['imageData']);
      if (imageData == null) continue;
      late final List<int> bytes;
      try {
        bytes = base64Decode(imageData);
      } on FormatException {
        continue;
      }
      final hash = sha256.convert(bytes).toString();
      if (map['imageSynced'] == true && map['imageHash'] == hash) continue;
      try {
        final uploadedOk = await api.updateProductImage(
          map['vshopProductId'],
          Uint8List.fromList(bytes),
        );
        if (!uploadedOk) continue;
        final savedMap = {
          ...map,
          'localName': name,
          'imageSynced': true,
          'imageHash': hash,
        };
        await repository.saveVShopProductMap(savedMap);
        published[name.toLowerCase()] = savedMap;
      } catch (error) {
        // La foto es opcional: se reintenta en la siguiente sincronización.
        imageErrors?.add('Imagen de «$name»: $error');
      }
    }
    return payloads.length;
  }

  /// Las variantes terminadas se llaman «Receta · Variante»; su ficha base
  /// conserva la descripción y la foto de la receta original.
  static Map<String, Object?>? _recipeFor(
    Map<String, Map<String, Object?>> recipes,
    String name,
  ) {
    final normalized = name.trim().toLowerCase();
    if (normalized.isEmpty) return null;
    return recipes[normalized] ?? recipes[normalized.split(' · ').first];
  }

  static String? _nonEmptyImage(Object? value) {
    if (value is String && value.trim().isNotEmpty) return value;
    return null;
  }

  /// Importa pedidos de VShop `(cantidad importada, pedidos nuevos)`.
  Future<(int, int)> pullOrders({bool notify = true}) async {
    final maps = await repository.vshopProductMaps();
    final byRemoteId = <String, Map<String, Object?>>{};
    for (final map in maps) {
      final id = map['vshopProductId'];
      if (id != null) byRemoteId['$id'] = map;
    }
    final currency = (await repository.getSetting('vshop_currency') ?? 'CUP')
        .trim();
    final remoteOrders = await api.getOrders(perPage: 100);
    var imported = 0;
    var created = 0;
    for (final order in remoteOrders) {
      final remoteId = order['id'];
      if (remoteId == null) continue;
      final lines = <Map<String, Object?>>[];
      final rawLines = order['order_items'] ?? order['items'] ?? const [];
      if (rawLines is List) {
        for (final entry in rawLines) {
          if (entry is! Map) continue;
          final map =
              byRemoteId['${entry['product_id'] ?? entry['vshop_product_id'] ?? ''}'];
          final name =
              ('${map?['localName'] ?? entry['product_name'] ?? entry['name'] ?? ''}')
                  .trim();
          if (name.isEmpty) continue;
          final quantity = _number(entry['quantity']);
          final unitPrice = _number(
            entry['unit_price'] ?? entry['price'] ?? entry['unitPrice'],
          );
          if (quantity <= 0) continue;
          lines.add({
            'vshopProductId': entry['product_id'],
            'productName': name,
            'quantity': quantity,
            'unitPrice': unitPrice,
            'lineTotal': quantity * unitPrice,
          });
        }
      }
      if (lines.isEmpty) continue;
      final fee = _number(order['delivery_fee']);
      final remoteTotal = order['total'] ?? order['total_amount'];
      final total = remoteTotal != null
          ? _number(remoteTotal)
          : lines.fold<double>(
                  0,
                  (sum, line) => sum + _number(line['lineTotal']),
                ) +
                fee;
      final createdAt = order['created_at']?.toString();
      final date = createdAt != null && createdAt.length >= 10
          ? createdAt.substring(0, 10)
          : BusinessRepository.dateKey();
      final result = await repository.upsertWebOrder({
        'vshopOrderId': remoteId,
        'vshopOrderNumber': order['order_number'] ?? 'VShop-$remoteId',
        'vshopStatus': order['status'] ?? 'pending',
        'customerName':
            ('${order['customer_name'] ?? 'Cliente web'}').trim().isEmpty
            ? 'Cliente web'
            : '${order['customer_name']}',
        'phone': order['customer_phone'] ?? '',
        'customerEmail': order['customer_email'] ?? '',
        'address': order['delivery_address'] ?? '',
        'deliveryCity': order['delivery_city'] ?? '',
        'deliveryFee': fee,
        'currency': currency,
        'notes': [
          'Pedido desde la tienda virtual',
          if ('${order['delivery_notes'] ?? ''}'.isNotEmpty)
            'Notas: ${order['delivery_notes']}',
        ].join(' · '),
        'items': lines,
        'total': total,
        'quantity': lines.fold<double>(
          0,
          (sum, line) => sum + _number(line['quantity']),
        ),
        'requestedDate': date,
        'deliveryDate': date,
      }, actor: 'sistema');
      imported++;
      if (result.isNew) created++;
    }
    return (imported, created);
  }

  /// Envía los cambios de estado pendientes y limpia la cola local.
  Future<int> pushOrderStatuses() async {
    final pending = await repository.pendingVShopOrderStatusUpdates();
    var pushed = 0;
    for (final item in pending) {
      try {
        await api.updateOrderStatus(
          item['vshopOrderId'],
          '${item['status'] ?? 'pending'}',
        );
        await repository.removeVShopSyncQueue(item['id']! as String);
        pushed++;
      } catch (_) {
        final attempts = _number(item['attempts']) + 1;
        if (attempts >= 8) {
          await repository.removeVShopSyncQueue(item['id']! as String);
        } else {
          await repository.updateRecord(
            item['id']! as String,
            'vshop_sync_queue',
            {...item, 'attempts': attempts},
            actor: 'sistema',
          );
        }
      }
    }
    return pushed;
  }

  static Object? _asId(Object? value) =>
      value is num ? value : int.tryParse('$value') ?? value;

  static double _number(Object? value) =>
      value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
}
