import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:golden_foods_control/core/data/app_database.dart';
import 'package:golden_foods_control/core/data/business_repository.dart';
import 'package:golden_foods_control/core/services/vshop_api_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late BusinessRepository repository;
  late VShopApiService api;
  late List<http.Request> requests;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({
      VShopApiService.tokenKey: 'token-secreto',
    });
    final db = await AppDatabase.openAtForTesting(
      databaseFactoryFfi,
      'vshop_api_test_${DateTime.now().microsecondsSinceEpoch}.db',
    );
    repository = BusinessRepository(db);
    requests = [];
    final client = MockClient((request) async {
      requests.add(request);
      final path = request.url.path;
      if (path == '/api/store') {
        return http.Response(
          jsonEncode({
            'store': {
              'name': 'Tienda Golden',
              'currency': 'CUP',
              'currency_symbol': '\$',
              'whatsapp_number': '5555',
              'phone': '5556',
              'email': 'hola@example.com',
              'address': 'Calle 1',
              'city': 'Camagüey',
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path == '/api/store/business-info') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({'store': body}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path == '/api/categories') {
        return http.Response(
          jsonEncode({
            'categories': [
              {'id': 1, 'name': 'Panadería'},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path == '/api/products' && request.method == 'GET') {
        return http.Response(
          jsonEncode({
            'products': [
              {'id': 7, 'name': 'Pan', 'slug': 'pan'},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path == '/api/orders') {
        return http.Response(
          jsonEncode({
            'orders': [
              {
                'id': 55,
                'order_number': 'V-55',
                'customer_name': 'Cliente',
                'status': 'pending',
                'total': 350,
                'order_items': [
                  {'product_id': 7, 'quantity': 2, 'unit_price': 100},
                ],
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.endsWith('/status')) {
        return http.Response(
          jsonEncode({'success': true}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response(
        jsonEncode({'success': true}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    api = VShopApiService(repository, client: client);
  });

  Future<void> configure({bool enabled = true}) async {
    await repository.setSetting('vshop_enabled', '$enabled', actor: 'test');
    await repository.setSetting(
      'vshop_base_url',
      'https://tienda.example.com/api/',
      actor: 'test',
    );
  }

  test('loadConfig exige activación, URL y token', () async {
    expect(await api.loadConfig(), isNull);
    await configure(enabled: false);
    expect(await api.loadConfig(), isNull);
    await configure();
    final config = await api.loadConfig();
    expect(config, isNotNull);
    expect(config!.baseUrl, 'https://tienda.example.com');
    expect(config.token, 'token-secreto');
  });

  test('las peticiones autenticadas envían X-API-Token', () async {
    await configure();
    await api.getCategories();
    expect(requests, hasLength(1));
    expect(requests.single.headers['X-API-Token'], 'token-secreto');
    expect(requests.single.url.path, '/api/categories');
  });

  test('getStore lee el nombre, la moneda y los datos de contacto', () async {
    await configure();
    final store = await api.getStore();
    expect(store.name, 'Tienda Golden');
    expect(store.currency, 'CUP');
    expect(store.whatsappNumber, '5555');
    expect(store.phone, '5556');
    expect(store.email, 'hola@example.com');
    expect(store.address, 'Calle 1');
    expect(store.city, 'Camagüey');
    expect(requests.single.headers.containsKey('X-API-Token'), isFalse);
  });

  test('updateStoreInfo publica dirección y WhatsApp en VShop', () async {
    await configure();
    final store = await api.updateStoreInfo(
      storeName: 'Golden Foods',
      phone: '5556',
      email: 'hola@example.com',
      address: 'Calle 1',
      city: 'Camagüey',
      whatsappNumber: '5555',
    );
    expect(store.name, 'Golden Foods');
    expect(store.address, 'Calle 1');
    final request = requests.single;
    expect(request.method, 'POST');
    expect(request.url.path, '/api/store/business-info');
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    expect(body['store_name'], 'Golden Foods');
    expect(body['whatsapp_number'], '5555');
    expect(body['address'], 'Calle 1');
    expect(request.headers['X-API-Token'], 'token-secreto');
  });

  test('bulkUpsertProducts envía el arreglo de productos', () async {
    await configure();
    await api.bulkUpsertProducts([
      {'name': 'Pan', 'price': 100, 'quantity': 5},
    ]);
    final request = requests.single;
    expect(request.method, 'POST');
    expect(request.url.path, '/api/products/bulk');
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    final products = body['products'] as List<dynamic>;
    expect(products.first['name'], 'Pan');
  });

  test('updateProductImage envía la foto como multipart POST', () async {
    await configure();
    final uploaded = await api.updateProductImage(
      7,
      Uint8List.fromList(const [1, 2, 3]),
    );

    expect(uploaded, isTrue);
    final request = requests.single;
    expect(request.method, 'POST');
    expect(request.url.path, '/api/products/7');
    expect(request.headers['X-API-Token'], 'token-secreto');
    expect(request.headers['content-type'], contains('multipart/form-data'));
    expect(request.body, contains('name="_method"'));
    expect(request.body, contains('name="image"'));
  });

  test('updateProductImage no marca éxito si falta configuración', () async {
    final uploaded = await api.updateProductImage(
      7,
      Uint8List.fromList(const [1, 2, 3]),
    );
    expect(uploaded, isFalse);
    expect(requests, isEmpty);
  });

  test('updateOrderStatus envía PUT con el estado', () async {
    await configure();
    await api.updateOrderStatus(55, 'delivered');
    final request = requests.single;
    expect(request.method, 'PUT');
    expect(request.url.path, '/api/orders/55/status');
    expect(jsonDecode(request.body)['status'], 'delivered');
  });

  test('getOrders devuelve las líneas del pedido', () async {
    await configure();
    final orders = await api.getOrders();
    expect(orders, hasLength(1));
    expect(orders.single['order_number'], 'V-55');
    expect(orders.single['order_items'], isA<List>());
  });

  test('errores HTTP se convierten en VShopApiException', () async {
    await configure();
    final errorApi = VShopApiService(
      repository,
      client: MockClient((request) async {
        return http.Response(
          jsonEncode({'message': 'Token inválido'}),
          401,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    expect(
      () => errorApi.getCategories(),
      throwsA(
        isA<VShopApiException>().having(
          (error) => error.message,
          'message',
          'Token inválido',
        ),
      ),
    );
  });
}
