import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../data/business_repository.dart';

/// Configuración mínima para hablar con VShop.
class VShopConfig {
  const VShopConfig({
    required this.baseUrl,
    required this.token,
    this.storeSlug,
  });

  final String baseUrl;
  final String token;

  /// Negocio seleccionado cuando la URL termina en `/b/<slug>`; se envía como
  /// cabecera para que un mismo hosting atienda varias tiendas.
  final String? storeSlug;
}

class VStoreInfo {
  const VStoreInfo({
    required this.name,
    required this.currency,
    required this.currencySymbol,
    required this.whatsappNumber,
    this.phone = '',
    this.email = '',
    this.address = '',
    this.city = '',
    this.country = '',
    this.description = '',
  });

  final String name;
  final String currency;
  final String currencySymbol;
  final String whatsappNumber;
  final String phone;
  final String email;
  final String address;
  final String city;
  final String country;
  final String description;
}

class VShopCategory {
  const VShopCategory({required this.id, required this.name});

  final Object? id;
  final String name;

  String get idString => '$id';
}

class VShopApiException implements Exception {
  const VShopApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// Cliente HTTP de VShop. El token vive en Android Keystore (no en SQLite)
/// para que no salga en los respaldos que exporta la app.
class VShopApiService {
  VShopApiService(
    this.repository, {
    http.Client? client,
    FlutterSecureStorage? storage,
  }) : _client = client ?? http.Client(),
       _storage = storage ?? const FlutterSecureStorage();

  static const tokenKey = 'vshop_api_token';
  static const _timeout = Duration(seconds: 20);
  static const _secureStorageTimeout = Duration(milliseconds: 500);

  final BusinessRepository repository;
  final http.Client _client;
  final FlutterSecureStorage _storage;

  /// En plataformas sin almacén seguro (tests, escritorio sin D-Bus) la
  /// llamada puede bloquearse; un timeout corto mantiene la UI fluida.
  Future<String?> readToken() async {
    try {
      return await _storage.read(key: tokenKey).timeout(_secureStorageTimeout);
    } on TimeoutException {
      return null;
    }
  }

  Future<bool> hasToken() async {
    final token = await readToken();
    return token != null && token.trim().isNotEmpty;
  }

  Future<void> saveToken(String token) async {
    final clean = token.trim();
    if (clean.isEmpty) return;
    await _storage.write(key: tokenKey, value: clean);
  }

  Future<void> clearToken() => _storage.delete(key: tokenKey);

  /// Devuelve null cuando falta activation, URL o token. La interfaz usa esto
  /// para ocultar por completo la sección Tienda.
  Future<VShopConfig?> loadConfig() async {
    final enabled = await repository.getSetting('vshop_enabled');
    final rawUrl = (await repository.getSetting('vshop_base_url') ?? '').trim();
    if (enabled != 'true' || rawUrl.isEmpty) return null;
    final token = await readToken();
    if (token == null || token.trim().isEmpty) return null;
    final baseUrl = rawUrl.endsWith('/')
        ? rawUrl.substring(0, rawUrl.length - 1)
        : rawUrl;
    final uri = Uri.tryParse(baseUrl);
    String? storeSlug;
    var root = baseUrl;
    if (uri != null && uri.hasScheme && uri.host.isNotEmpty) {
      final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      final bIndex = segments.indexOf('b');
      if (bIndex != -1 && segments.length > bIndex + 1) {
        storeSlug = segments[bIndex + 1];
        final prefix = segments.take(bIndex).join('/');
        root =
            '${uri.scheme}://${uri.authority}'
            '${prefix.isEmpty ? '' : '/$prefix'}';
      }
    }
    if (storeSlug == null && root.endsWith('/api')) {
      root = root.substring(0, root.length - 4);
    }
    return VShopConfig(
      baseUrl: root,
      token: token.trim(),
      storeSlug: storeSlug,
    );
  }

  Future<VStoreInfo> getStore() async {
    final response = await request('GET', '/api/store', authenticated: false);
    final map = _asMap(response['store'] ?? response['data'] ?? response);
    return storeInfoFromMap(map);
  }

  /// Guarda en VShop los datos de negocio que ve el cliente (nombre, teléfono,
  /// WhatsApp, dirección...). Los productos se publican por separado.
  Future<VStoreInfo> updateStoreInfo({
    required String storeName,
    String? phone,
    String? email,
    String? address,
    String? city,
    String? country,
    String? whatsappNumber,
  }) async {
    final cleanName = storeName.trim();
    if (cleanName.isEmpty) {
      throw ArgumentError('Escribe el nombre de la tienda.');
    }
    final response = await request(
      'POST',
      '/api/store/business-info',
      body: {
        'store_name': cleanName,
        'phone': (phone ?? '').trim(),
        'email': (email ?? '').trim(),
        'address': (address ?? '').trim(),
        'city': (city ?? '').trim(),
        'country': (country ?? '').trim(),
        'whatsapp_number': (whatsappNumber ?? '').trim(),
      },
    );
    final map = _asMap(response['store'] ?? response['data'] ?? response);
    return storeInfoFromMap(map);
  }

  static VStoreInfo storeInfoFromMap(Map<String, Object?> map) => VStoreInfo(
    name: '${map['store_name'] ?? map['name'] ?? 'VShop'}',
    currency: '${map['currency'] ?? ''}',
    currencySymbol: '${map['currency_symbol'] ?? ''}',
    whatsappNumber: '${map['whatsapp_number'] ?? ''}',
    phone: '${map['phone'] ?? ''}',
    email: '${map['email'] ?? ''}',
    address: '${map['address'] ?? ''}',
    city: '${map['city'] ?? ''}',
    country: '${map['country'] ?? ''}',
    description: '${map['description'] ?? ''}',
  );

  /// Verifica el token consultando un endpoint protegido (lectura de pedidos).
  Future<void> verifyToken() async {
    await getOrders(perPage: 1);
  }

  Future<List<VShopCategory>> getCategories() async {
    final response = await request('GET', '/api/categories');
    return _asList(response, 'categories')
        .whereType<Map<String, Object?>>()
        .map(
          (map) => VShopCategory(
            id: map['id'],
            name: '${map['name'] ?? 'Sin nombre'}',
          ),
        )
        .toList();
  }

  Future<VShopCategory> createCategory(String name) async {
    final clean = name.trim();
    if (clean.isEmpty) {
      throw ArgumentError('Escribe el nombre de la categoría.');
    }
    final response = await request(
      'POST',
      '/api/categories',
      body: {'name': clean, 'is_active': true, 'sort_order': 0},
    );
    final map = _asMap(response['category'] ?? response['data'] ?? response);
    return VShopCategory(
      id: map['id'] ?? clean,
      name: '${map['name'] ?? clean}',
    );
  }

  Future<List<Map<String, Object?>>> getProducts({
    int perPage = 100,
    int page = 1,
  }) async {
    final response = await request(
      'GET',
      '/api/products',
      query: {'per_page': '$perPage', 'page': '$page'},
    );
    return _asList(
      response,
      'products',
    ).whereType<Map<String, Object?>>().toList();
  }

  Future<Map<String, Object?>> bulkUpsertProducts(
    List<Map<String, Object?>> products,
  ) async {
    if (products.isEmpty) return {};
    return request('POST', '/api/products/bulk', body: {'products': products});
  }

  /// VShop recibe la imagen por multipart; se usa solo cuando la foto local
  /// cambió para no volver a subirla en cada sincronización. Devuelve `false`
  /// si no hay producto remoto todavía: el llamador no debe marcar la imagen
  /// como sincronizada en ese caso.
  Future<bool> updateProductImage(
    Object? productId,
    Uint8List bytes, {
    String filename = 'producto.jpg',
  }) async {
    final config = await loadConfig();
    if (config == null || productId == null) return false;
    final uri = Uri.parse('${config.baseUrl}/api/products/$productId');
    // POST + _method=PUT: PHP sólo parsea multipart en POST (en PHP < 8.4 un
    // PUT multipart llega sin archivo). Laravel enruta igual al verbo PUT.
    final multipart = http.MultipartRequest('POST', uri)
      ..headers['Accept'] = 'application/json'
      ..headers['X-API-Token'] = config.token
      ..headers.addAll(
        config.storeSlug == null
            ? const <String, String>{}
            : {'X-Store-Slug': config.storeSlug!},
      )
      ..fields['_method'] = 'PUT'
      ..files.add(
        http.MultipartFile.fromBytes('image', bytes, filename: filename),
      );
    final streamed = await _client.send(multipart).timeout(_timeout);
    final response = await http.Response.fromStream(streamed);
    _decode(response, fallback: 'No se pudo subir la imagen del producto.');
    return true;
  }

  Future<List<Map<String, Object?>>> getOrders({
    String? status,
    String? from,
    String? to,
    int perPage = 100,
    int page = 1,
  }) async {
    final query = <String, String>{'per_page': '$perPage', 'page': '$page'};
    if (status != null && status.isNotEmpty) query['status'] = status;
    if (from != null && from.isNotEmpty) query['from'] = from;
    if (to != null && to.isNotEmpty) query['to'] = to;
    final response = await request('GET', '/api/orders', query: query);
    return _asList(
      response,
      'orders',
    ).whereType<Map<String, Object?>>().toList();
  }

  Future<void> updateOrderStatus(Object? orderId, String status) async {
    if (orderId == null) return;
    await request(
      'PUT',
      '/api/orders/$orderId/status',
      body: {'status': status},
    );
  }

  Future<Map<String, Object?>> request(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    bool authenticated = true,
  }) async {
    final config = await loadConfig();
    if (config == null) {
      throw const VShopApiException(
        'Configura la URL, el token y activa la tienda antes de sincronizar.',
      );
    }
    final uri = Uri.parse('${config.baseUrl}$path')
        .replace(queryParameters: query?.isEmpty ?? true ? null : query);
    final headers = <String, String>{
      'Accept': 'application/json',
      if (authenticated) 'X-API-Token': config.token,
      if (config.storeSlug != null) 'X-Store-Slug': config.storeSlug!,
      if (body != null) 'Content-Type': 'application/json',
    };
    late final http.Response response;
    switch (method.toUpperCase()) {
      case 'GET':
        response = await _client.get(uri, headers: headers).timeout(_timeout);
      case 'POST':
        response = await _client
            .post(uri, headers: headers, body: jsonEncode(body))
            .timeout(_timeout);
      case 'PUT':
        response = await _client
            .put(uri, headers: headers, body: jsonEncode(body))
            .timeout(_timeout);
      case 'DELETE':
        response = await _client
            .delete(
              uri,
              headers: headers,
              body: body == null ? null : jsonEncode(body),
            )
            .timeout(_timeout);
      default:
        throw ArgumentError('Método HTTP no soportado: $method');
    }
    return _decode(response, fallback: 'No se pudo contactar con VShop.');
  }

  static Map<String, Object?> _decode(
    http.Response response, {
    required String fallback,
  }) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = _errorMessage(response.body);
      throw VShopApiException(
        message ?? '$fallback (HTTP ${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
    Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } catch (_) {
      throw VShopApiException(
        'VShop devolvió una respuesta no válida.',
        statusCode: response.statusCode,
      );
    }
    if (decoded is Map) return Map<String, Object?>.from(decoded);
    return {'data': decoded};
  }

  static String? _errorMessage(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      final direct = decoded['message'] ?? decoded['error'];
      if (direct is String && direct.isNotEmpty) return direct;
      if (direct is Map && direct.isNotEmpty) {
        return '${direct.values.first}';
      }
      final errors = decoded['errors'];
      if (errors is Map && errors.isNotEmpty) {
        final first = errors.values.first;
        if (first is List && first.isNotEmpty) return '${first.first}';
        return '$first';
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  static Map<String, Object?> _asMap(Object? value) =>
      value is Map ? Map<String, Object?>.from(value) : const {};

  static List<Object?> _asList(Map<String, Object?> response, String key) {
    for (final candidate in [key, 'data']) {
      final value = response[candidate];
      if (value is List) return value;
      if (value is Map && value['data'] is List) {
        return value['data']! as List<Object?>;
      }
    }
    return const [];
  }
}
