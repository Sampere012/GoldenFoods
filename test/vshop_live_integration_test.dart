import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:golden_foods_control/core/data/app_database.dart';
import 'package:golden_foods_control/core/data/business_repository.dart';
import 'package:golden_foods_control/core/services/vshop_api_service.dart';
import 'package:golden_foods_control/core/services/vshop_sync_service.dart';
import 'package:http/http.dart' as http;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Pruebas de integración reales contra un VShop levantado en local.
///
/// Se ejecutan sólo con `VSHOP_LIVE=1` para que `flutter test` siga funcionando
/// sin servidor. Configuración:
///
///   VSHOP_LIVE=1 \
///   VSHOP_BASE_URL=http://127.0.0.1:8000 \
///   VSHOP_TOKEN='|vshop-demo-token' \
///   flutter test test/vshop_live_integration_test.dart
void main() {
  final live = Platform.environment['VSHOP_LIVE'] == '1';
  final baseUrl =
      Platform.environment['VSHOP_BASE_URL'] ?? 'http://127.0.0.1:8000';
  final storeSlug = Platform.environment['VSHOP_STORE_SLUG']?.trim();
  final token = Platform.environment['VSHOP_TOKEN'] ?? '|vshop-demo-token';
  final skipLive = live
      ? null
      : 'Exporta VSHOP_LIVE=1 para probar contra el servidor local.';

  late http.Client client;
  late BusinessRepository repo;
  late VShopApiService api;
  late VShopSyncService sync;

  setUpAll(() {
    // flutter_test instala HttpOverrides que devuelve 400 vacío para evitar
    // tráfico real. Estas pruebas son explícitamente en vivo: lo desactivamos.
    HttpOverrides.global = null;
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    client = http.Client();
  });

  tearDownAll(() {
    client.close();
  });

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({
      VShopApiService.tokenKey: token,
    });
    final db = await AppDatabase.openAtForTesting(
      databaseFactoryFfi,
      'vshop_live_${DateTime.now().microsecondsSinceEpoch}.db',
    );
    repo = BusinessRepository(db);
    await repo.openCash(amount: 1000, actor: 'live-test');
    await repo.setSetting('vshop_enabled', 'true', actor: 'live-test');
    await repo.setSetting(
      'vshop_base_url',
      storeSlug == null || storeSlug.isEmpty
          ? baseUrl
          : '$baseUrl/b/$storeSlug',
      actor: 'live-test',
    );
    await repo.setSetting('vshop_currency', 'MXN', actor: 'live-test');
    await repo.setSetting('vshop_currency_symbol', '\$', actor: 'live-test');
    await repo.setSetting('vshop_connected', 'true', actor: 'live-test');
    api = VShopApiService(repo);
    await api.saveToken(token);
    sync = VShopSyncService(repo, api: api);
  });

  Future<http.Response> send(
    String method,
    String path, {
    Object? body,
    String? authToken,
    Map<String, String>? query,
  }) {
    final uri = Uri.parse('$baseUrl$path').replace(queryParameters: query);
    final headers = <String, String>{
      'Accept': 'application/json',
      'X-API-Token': ?authToken,
      if (storeSlug != null && storeSlug.isNotEmpty) 'X-Store-Slug': storeSlug,
      if (body != null) 'Content-Type': 'application/json',
    };
    final encoded = body == null ? null : jsonEncode(body);
    switch (method.toUpperCase()) {
      case 'GET':
        return http.get(uri, headers: headers);
      case 'POST':
        return http.post(uri, headers: headers, body: encoded);
      case 'PUT':
        return http.put(uri, headers: headers, body: encoded);
      case 'PATCH':
        return http.patch(uri, headers: headers, body: encoded);
      case 'DELETE':
        return http.delete(uri, headers: headers, body: encoded);
      default:
        throw ArgumentError('Método no soportado: $method');
    }
  }

  Future<http.Response> check(
    String method,
    String path, {
    Object? body,
    String? authToken,
    Map<String, String>? query,
    required int expected,
  }) async {
    final response = await send(
      method,
      path,
      body: body,
      authToken: authToken,
      query: query,
    );
    expect(
      response.statusCode,
      expected,
      reason: '$method $path → HTTP ${response.statusCode}: ${response.body}',
    );
    return response;
  }

  Map<String, Object?> jsonMap(http.Response response) =>
      jsonDecode(response.body) as Map<String, Object?>;

  double number(Object? value) =>
      value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

  test(
    'todos los endpoints que usa la app responden con el código esperado',
    () async {
      final stamp = DateTime.now().microsecondsSinceEpoch;
      final storeResponse = await check('GET', '/api/store', expected: 200);
      final store = jsonMap(storeResponse)['store']! as Map<String, Object?>;
      final storeName = '${store['store_name']}';

      await check(
        'POST',
        '/api/auth/verify',
        body: const {},
        authToken: token,
        expected: 200,
      );
      await check('POST', '/api/auth/verify', body: const {}, expected: 401);
      await check('POST', '/api/orders/place', body: const {}, expected: 422);
      await check('GET', '/api/categories', expected: 200);
      await check('GET', '/api/products', expected: 200);

      // Endpoints protegidos: con token válido y sin él.
      for (final path in <String>[
        '/api/categories/all',
        '/api/products/all',
        '/api/orders',
        '/api/orders/stats',
      ]) {
        await check('GET', path, authToken: token, expected: 200);
        await check('GET', path, expected: 401);
      }
      await check(
        'GET',
        '/api/orders',
        authToken: '|token-invalido',
        expected: 401,
      );

      // Pedido propio para probar listado y cambios de estado sin depender de
      // datos demo en la base de datos.
      final statusProductResponse = await check(
        'POST',
        '/api/products',
        body: {
          'name': 'GF Live Status Product $stamp',
          'price': 3.5,
          'quantity': 20,
          'unit': 'unidad',
        },
        authToken: token,
        expected: 201,
      );
      final statusProduct =
          jsonMap(statusProductResponse)['product']! as Map<String, Object?>;
      final statusProductId = statusProduct['id'];
      addTearDown(() async {
        try {
          await send(
            'DELETE',
            '/api/products/$statusProductId',
            authToken: token,
          );
        } catch (_) {}
      });
      await check(
        'POST',
        '/api/orders/place',
        body: {
          'customer_name': 'GF Live Status',
          'customer_phone': '5550001',
          'delivery_address': 'Calle Estado 1',
          'items': [
            {'product_id': statusProductId, 'quantity': 1},
          ],
        },
        expected: 201,
      );

      final ordersResponse = await check(
        'GET',
        '/api/orders',
        authToken: token,
        query: const {'per_page': '1'},
        expected: 200,
      );
      final orders = jsonMap(ordersResponse)['data']! as List<dynamic>;
      final sampleOrder = orders.first as Map<String, Object?>;
      final sampleOrderId = sampleOrder['id'];
      final sampleStatus = '${sampleOrder['status']}';
      addTearDown(() async {
        try {
          await send(
            'PUT',
            '/api/orders/$sampleOrderId/status',
            body: {'status': sampleStatus},
            authToken: token,
          );
        } catch (_) {}
      });
      await check(
        'GET',
        '/api/orders/$sampleOrderId',
        authToken: token,
        expected: 200,
      );
      await check(
        'PUT',
        '/api/orders/$sampleOrderId/status',
        body: const {'status': 'confirmed'},
        authToken: token,
        expected: 200,
      );
      await check(
        'PATCH',
        '/api/orders/$sampleOrderId/status',
        body: {'status': sampleStatus},
        authToken: token,
        expected: 200,
      );

      await check(
        'PUT',
        '/api/store',
        body: {'store_name': storeName},
        authToken: token,
        expected: 200,
      );
      await check(
        'PATCH',
        '/api/store',
        body: {'store_name': storeName},
        authToken: token,
        expected: 200,
      );
      await check(
        'POST',
        '/api/store/business-info',
        body: {'store_name': storeName, 'phone': '${store['phone'] ?? ''}'},
        authToken: token,
        expected: 200,
      );

      // Tokens: emitir, verificar y revocar uno propio (nunca revocar todos,
      // eso dejaría sin servicio al token de demostración).
      final tempTokenName = 'gf-live-$stamp';
      final createdToken = await check(
        'POST',
        '/api/auth/token',
        body: {'name': tempTokenName, 'expires_days': 1},
        authToken: token,
        expected: 201,
      );
      final tempToken = '${jsonMap(createdToken)['token']}';
      int? tempTokenId;
      addTearDown(() async {
        if (tempTokenId == null) return;
        try {
          await send(
            'DELETE',
            '/api/auth/tokens/$tempTokenId',
            authToken: token,
          );
        } catch (_) {}
      });
      final tokens =
          jsonMap(
                await check(
                  'GET',
                  '/api/auth/tokens',
                  authToken: token,
                  expected: 200,
                ),
              )['tokens']!
              as List<dynamic>;
      tempTokenId =
          tokens.cast<Map<String, Object?>>().firstWhere(
                (item) => item['name'] == tempTokenName,
              )['id']
              as int;
      await check(
        'POST',
        '/api/auth/verify',
        body: const {},
        authToken: tempToken,
        expected: 200,
      );
      await check(
        'DELETE',
        '/api/auth/tokens/$tempTokenId',
        authToken: token,
        expected: 200,
      );
      tempTokenId = null;
      await check(
        'POST',
        '/api/auth/verify',
        body: const {},
        authToken: tempToken,
        expected: 401,
      );

      // Categorías: alta, edición por PUT y PATCH, baja.
      final categoryName = 'GF Live Cat $stamp';
      final createdCategory = await check(
        'POST',
        '/api/categories',
        body: {'name': categoryName, 'is_active': true},
        authToken: token,
        expected: 201,
      );
      final categoryId =
          (jsonMap(createdCategory)['category']! as Map<String, Object?>)['id'];
      addTearDown(() async {
        try {
          await send('DELETE', '/api/categories/$categoryId', authToken: token);
        } catch (_) {}
      });
      await check(
        'PUT',
        '/api/categories/$categoryId',
        body: {'name': categoryName, 'description': 'Prueba en vivo'},
        authToken: token,
        expected: 200,
      );
      await check(
        'PATCH',
        '/api/categories/$categoryId',
        body: {'name': categoryName, 'sort_order': 99},
        authToken: token,
        expected: 200,
      );
      await check(
        'DELETE',
        '/api/categories/$categoryId',
        authToken: token,
        expected: 200,
      );

      // Productos: alta, detalle, edición, bulk, pedido público y baja.
      final productName = 'GF Live Product $stamp';
      final createdProduct = await check(
        'POST',
        '/api/products',
        body: {
          'name': productName,
          'price': 11.5,
          'quantity': 5,
          'unit': 'unidad',
        },
        authToken: token,
        expected: 201,
      );
      final product =
          jsonMap(createdProduct)['product']! as Map<String, Object?>;
      final productId = product['id'];
      addTearDown(() async {
        try {
          await send('DELETE', '/api/products/$productId', authToken: token);
        } catch (_) {}
      });
      await check('GET', '/api/products/${product['slug']}', expected: 200);
      await check(
        'PUT',
        '/api/products/$productId',
        body: {'price': 12.5, 'quantity': 6},
        authToken: token,
        expected: 200,
      );
      await check(
        'PATCH',
        '/api/products/$productId',
        body: {'price': 13.5},
        authToken: token,
        expected: 200,
      );
      final bulk = await check(
        'POST',
        '/api/products/bulk',
        body: {
          'products': [
            {'id': productId, 'price': 14.5, 'quantity': 7},
          ],
        },
        authToken: token,
        expected: 200,
      );
      expect(jsonMap(bulk)['updated'], 1);

      final placed = await check(
        'POST',
        '/api/orders/place',
        body: {
          'customer_name': 'GF Live',
          'customer_phone': '5551234',
          'delivery_address': 'Calle de prueba 1',
          'items': [
            {'product_id': productId, 'quantity': 1},
          ],
        },
        expected: 201,
      );
      final placedId =
          (jsonMap(placed)['order']! as Map<String, Object?>)['id'];
      await check(
        'PATCH',
        '/api/orders/$placedId/status',
        body: const {'status': 'cancelled'},
        authToken: token,
        expected: 200,
      );
      await check(
        'DELETE',
        '/api/products/$productId',
        authToken: token,
        expected: 200,
      );
    },
    skip: skipLive,
  );

  test(
    'app y web sincronizan catálogo, pedidos, estados, caja e IPB sin duplicar',
    () async {
      // Pedido web real para probar la importación sin depender de datos demo.
      final orderStamp = DateTime.now().microsecondsSinceEpoch;
      final orderProductResponse = await check(
        'POST',
        '/api/products',
        body: {
          'name': 'GF Live Order Product $orderStamp',
          'price': 7.5,
          'quantity': 50,
          'unit': 'unidad',
        },
        authToken: token,
        expected: 201,
      );
      final orderProduct =
          jsonMap(orderProductResponse)['product']! as Map<String, Object?>;
      final orderProductId = orderProduct['id'];
      addTearDown(() async {
        try {
          await send(
            'DELETE',
            '/api/products/$orderProductId',
            authToken: token,
          );
        } catch (_) {}
      });
      final placedOrderResponse = await check(
        'POST',
        '/api/orders/place',
        body: {
          'customer_name': 'GF Live Sync',
          'customer_phone': '5550100',
          'delivery_address': 'Calle Sync 1',
          'items': [
            {'product_id': orderProductId, 'quantity': 2},
          ],
        },
        expected: 201,
      );
      final remoteOrderId =
          (jsonMap(placedOrderResponse)['order']! as Map<String, Object?>)['id'];
      final remoteOrders = await api.getOrders(perPage: 100);
      final remoteOrder = remoteOrders.firstWhere(
        (order) => '${order['id']}' == '$remoteOrderId',
      );
      final remoteStatus = '${remoteOrder['status']}';
      addTearDown(() async {
        try {
          await api.updateOrderStatus(remoteOrderId, remoteStatus);
        } catch (_) {}
      });

      final remoteItems = (remoteOrder['items'] as List)
          .cast<Map<String, Object?>>();
      for (final item in remoteItems) {
        final name = '${item['product_name']}';
        final price = number(item['price']);
        await repo.createRecord('finished_products', {
          'name': name,
          'unit': 'unidad',
          'quantity': 100,
          'sellingPrice': price,
        }, actor: 'live-test');
        await repo.createRecord('products', {
          'name': name,
          'yieldCount': 1,
          'sellingPrice': price,
        }, actor: 'live-test');
        await repo.saveVShopProductMap({
          'localName': name,
          'vshopProductId': item['product_id'],
          'isActive': false,
          'imageSynced': true,
        });
      }

      final uniqueName =
          'GF Live Sync ${DateTime.now().microsecondsSinceEpoch}';
      final syncCategory = await api.createCategory(
        'GF Live Sync Cat $orderStamp',
      );
      addTearDown(() async {
        try {
          await api.request('DELETE', '/api/categories/${syncCategory.id}');
        } catch (_) {}
      });
      final uniqueProduct = await repo.createRecord('finished_products', {
        'name': uniqueName,
        'unit': 'unidad',
        'quantity': 12,
        'sellingPrice': 25.5,
        'notes': 'Creado por la prueba en vivo',
      }, actor: 'live-test');
      await repo.createRecord('products', {
        'name': uniqueName,
        'yieldCount': 1,
        'sellingPrice': 25.5,
        'notes': 'Creado por la prueba en vivo',
      }, actor: 'live-test');
      await repo.saveVShopProductMap({
        'localName': uniqueName,
        'isActive': true,
        'vshopCategoryId': syncCategory.id,
      });

      // El kardex se abre con las existencias que ya existen; si se activara
      // antes, las altas posteriores no tendrían saldo y la venta fallaría.
      await repo.setIpbEnabled(true, actor: 'live-test');

      Object? publishedId;
      addTearDown(() async {
        if (publishedId == null) return;
        try {
          await api.request('DELETE', '/api/products/$publishedId');
        } catch (_) {}
      });

      final first = await sync.syncAll(notify: false);
      expect(first.errors, isEmpty, reason: '${first.errors}');
      expect(first.published, 1);
      expect(first.newOrders, greaterThan(0));

      final published = (await api.getProducts(perPage: 100))
          .where((product) => product['name'] == uniqueName)
          .toList();
      expect(published, hasLength(1));
      publishedId = published.single['id'];
      expect(number(published.single['price']), 25.5);
      expect(number(published.single['quantity']), 12);
      expect(published.single['category_id'], syncCategory.id);

      // Multipart: la foto se sube una vez y VShop la sirve por /storage.
      const png =
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';
      await api.updateProductImage(
        publishedId,
        base64Decode(png),
        filename: 'gf-live.png',
      );
      final withImage = (await api.getProducts(perPage: 100))
          .firstWhere((product) => product['id'] == publishedId);
      expect(withImage['image'], isNotNull);
      expect(withImage['image_url'], contains('/storage/'));

      // La segunda sincronización actualiza el mismo producto remoto.
      await repo.updateRecord(
        uniqueProduct['id']! as String,
        'finished_products',
        {...uniqueProduct, 'sellingPrice': 31.0, 'quantity': 20},
        actor: 'live-test',
      );
      final second = await sync.syncAll(notify: false);
      expect(second.errors, isEmpty, reason: '${second.errors}');
      final republished = (await api.getProducts(perPage: 100))
          .where((product) => product['name'] == uniqueName)
          .toList();
      expect(republished, hasLength(1));
      expect(number(republished.single['price']), 31.0);
      expect(number(republished.single['quantity']), 20);

      // Web → app: pedido importado sin descontar stock ni cobrar.
      final localOrder = (await repo.webOrders()).firstWhere(
        (order) => '${order['vshopOrderId']}' == '$remoteOrderId',
      );
      expect(localOrder['status'], 'Pendiente');
      expect(localOrder['stockDeducted'], isFalse);
      expect(number(localOrder['paidAmount']), 0);
      expect(
        BusinessRepository.orderLines(localOrder),
        hasLength(remoteItems.length),
      );

      final cashBefore = (await repo.list('cash')).length;
      await repo.updateRecord(localOrder['id']! as String, 'orders', {
        ...localOrder,
        'status': 'Entregado',
      }, actor: 'live-test');
      final delivered = (await repo.webOrders()).firstWhere(
        (order) => order['id'] == localOrder['id'],
      );
      expect(delivered['status'], 'Entregado');
      expect(number(delivered['paidAmount']), number(remoteOrder['total']));
      expect((await repo.list('cash')).length, cashBefore + 1);

      for (final item in remoteItems) {
        final finished = (await repo.list('finished_products'))
            .firstWhere((product) => product['name'] == item['product_name']);
        expect(number(finished['quantity']), 100 - number(item['quantity']));
      }
      final sales = (await repo.ipbMovements())
          .where((movement) => movement['reason'] == 'Venta')
          .toList();
      expect(sales, hasLength(remoteItems.length));

      // App → web: el cambio de estado viaja en la cola local.
      final third = await sync.syncAll(notify: false);
      expect(third.errors, isEmpty, reason: '${third.errors}');
      expect(third.statusPushed, 1);
      expect(await repo.pendingVShopOrderStatusUpdates(), isEmpty);
      final remoteDelivered = (await api.getOrders(perPage: 100))
          .firstWhere((order) => order['id'] == remoteOrderId);
      expect(remoteDelivered['status'], 'delivered');

      // Idempotencia: otra sincronización no duplica pedidos, catálogo ni cobro.
      final ordersBefore = (await repo.webOrders()).length;
      final fourth = await sync.syncAll(notify: false);
      expect(fourth.errors, isEmpty, reason: '${fourth.errors}');
      expect(fourth.newOrders, 0);
      expect((await repo.webOrders()).length, ordersBefore);
      await repo.updateRecord(localOrder['id']! as String, 'orders', {
        ...delivered,
        'status': 'Entregado',
      }, actor: 'live-test');
      expect((await repo.list('cash')).length, cashBefore + 1);
    },
    skip: skipLive,
    timeout: const Timeout(Duration(seconds: 180)),
  );
}
