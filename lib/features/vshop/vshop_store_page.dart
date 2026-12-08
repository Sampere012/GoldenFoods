import 'package:material_ui/material_ui.dart';

import '../../core/data/business_repository.dart';
import '../../core/services/vshop_api_service.dart';
import '../../core/services/vshop_sync_service.dart';
import '../../theme/app_theme.dart';

/// Panel condicional del menú lateral. Solo se abre cuando la tienda está
/// configurada y verificada; desde aquí se publica el catálogo y se atienden
/// los pedidos que llegan de la web.
class VShopStorePage extends StatefulWidget {
  const VShopStorePage({
    super.key,
    required this.repository,
    required this.actor,
  });

  final BusinessRepository repository;
  final String actor;

  @override
  State<VShopStorePage> createState() => _VShopStorePageState();
}

class _VShopStorePageState extends State<VShopStorePage> {
  late final VShopApiService _api = VShopApiService(widget.repository);
  late final VShopSyncService _sync = VShopSyncService(
    widget.repository,
    api: _api,
  );
  late Future<_StoreData> _data = _load();
  bool _busy = false;

  Future<_StoreData> _load() async {
    final results = await Future.wait([
      widget.repository.list('finished_products'),
      widget.repository.vshopProductMaps(),
      widget.repository.publishedStock(),
      widget.repository.webOrders(),
      _loadCategories(),
    ]);
    return _StoreData(
      products: results[0] as List<Map<String, Object?>>,
      maps: results[1] as List<Map<String, Object?>>,
      stock: results[2] as Map<String, Map<String, Object?>>,
      orders: results[3] as List<Map<String, Object?>>,
      categories: results[4] as List<VShopCategory>,
    );
  }

  Future<List<VShopCategory>> _loadCategories() async {
    try {
      return await _api.getCategories();
    } catch (_) {
      return const [];
    }
  }

  void _reload() => setState(() => _data = _load());

  Future<void> _run(Future<void> Function() action, [String? done]) async {
    setState(() => _busy = true);
    try {
      await action();
      if (done != null && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(done)));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
      _reload();
    }
  }

  Future<void> _saveProductMap(
    String name, {
    bool? isActive,
    Object? categoryId,
  }) async {
    final data = await _data;
    final existing = data.maps
        .where(
          (map) =>
              (map['localName'] as String? ?? '').trim().toLowerCase() ==
              name.toLowerCase(),
        )
        .firstOrNull;
    await widget.repository.saveVShopProductMap({
      ...?existing,
      'localName': name,
      'isActive': isActive ?? existing?['isActive'] ?? false,
      'vshopCategoryId': categoryId ?? existing?['vshopCategoryId'],
    });
    _reload();
  }

  /// Aceptar registra el cobro y descuenta la producción; rechazar sólo cierra
  /// el pedido. En ambos casos el estado viaja a VShop en la siguiente sync.
  Future<void> _setOrderStatus(
    Map<String, Object?> order,
    String status,
  ) async {
    final id = order['id'];
    if (id == null) return;
    final label = status == 'Entregado'
        ? 'Pedido aceptado: ingreso registrado y producción descontada.'
        : 'Pedido rechazado: no se registró ingreso ni descuento.';
    await _run(() async {
      await widget.repository.updateRecord('$id', 'orders', {
        ...order,
        'status': status,
      }, actor: widget.actor);
      await _sync.pushOrderStatuses();
    }, label);
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Tienda virtual'),
          actions: [
            IconButton(
              tooltip: 'Sincronizar ahora',
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                      final result = await _sync.syncAll();
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              result.ok
                                  ? 'Sincronización completada.'
                                  : result.errors.join(' · '),
                            ),
                          ),
                        );
                      }
                    }),
              icon: const Icon(Icons.sync),
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Catálogo', icon: Icon(Icons.inventory_2_outlined)),
              Tab(text: 'Pedidos web', icon: Icon(Icons.shopping_bag_outlined)),
            ],
          ),
        ),
        body: FutureBuilder<_StoreData>(
          future: _data,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(
                child: Text('No se pudo cargar: ${snapshot.error}'),
              );
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final data = snapshot.data!;
            return TabBarView(
              children: [
                _CatalogTab(
                  data: data,
                  busy: _busy,
                  onToggle: (name, value) =>
                      _saveProductMap(name, isActive: value),
                  onCategory: (name, id) =>
                      _saveProductMap(name, categoryId: id),
                  onPublish: () => _run(() async {
                    final imageErrors = <String>[];
                    await _sync.pushCatalog(imageErrors: imageErrors);
                    if (imageErrors.isNotEmpty) {
                      throw VShopApiException(
                        'Catálogo publicado, pero no se pudo subir alguna '
                        'foto. ${imageErrors.first}',
                      );
                    }
                  }, 'Catálogo publicado.'),
                ),
                _OrdersTab(
                  orders: data.orders,
                  onReload: _reload,
                  busy: _busy,
                  onAccept: (order) => _setOrderStatus(order, 'Entregado'),
                  onReject: (order) => _setOrderStatus(order, 'Cancelado'),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _StoreData {
  const _StoreData({
    required this.products,
    required this.maps,
    required this.stock,
    required this.orders,
    required this.categories,
  });

  final List<Map<String, Object?>> products;
  final List<Map<String, Object?>> maps;
  final Map<String, Map<String, Object?>> stock;
  final List<Map<String, Object?>> orders;
  final List<VShopCategory> categories;
}

class _CatalogTab extends StatelessWidget {
  const _CatalogTab({
    required this.data,
    required this.busy,
    required this.onToggle,
    required this.onCategory,
    required this.onPublish,
  });

  final _StoreData data;
  final bool busy;
  final ValueChanged2<String, bool> onToggle;
  final ValueChanged2<String, Object?> onCategory;
  final VoidCallback onPublish;

  @override
  Widget build(BuildContext context) {
    if (data.products.isEmpty) {
      return const Center(
        child: Text('Aún no hay productos terminados para publicar.'),
      );
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  'Activa los productos, elige su categoría y publica. '
                  'El stock enviado ya descuenta los pedidos web pendientes.',
                  style: TextStyle(color: AppColors.muted, fontSize: 12),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed: busy ? null : onPublish,
                icon: const Icon(Icons.publish),
                label: const Text('Publicar'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
            itemCount: data.products.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final product = data.products[index];
              final name = (product['name'] as String? ?? '').trim();
              final map = data.maps
                  .where(
                    (item) =>
                        (item['localName'] as String? ?? '')
                            .trim()
                            .toLowerCase() ==
                        name.toLowerCase(),
                  )
                  .firstOrNull;
              final active = map?['isActive'] == true;
              final categoryId = map?['vshopCategoryId'];
              final quantity =
                  (data.stock[name]?['quantity'] as num?)?.toDouble() ??
                  double.tryParse('${product['quantity'] ?? 0}') ??
                  0.0;
              final price = product['sellingPrice'] ?? 0;
              return Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(name),
                        subtitle: Text(
                          'Precio $price · Stock publicable '
                          '${quantity.toStringAsFixed(0)}',
                        ),
                        value: active,
                        onChanged: busy
                            ? null
                            : (value) => onToggle(name, value),
                      ),
                      if (active)
                        DropdownButtonFormField<Object?>(
                          key: ValueKey('vshop-category-$name'),
                          initialValue: categoryId,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Categoría en VShop',
                            isDense: true,
                          ),
                          items: [
                            const DropdownMenuItem<Object?>(
                              value: null,
                              child: Text('Sin categoría'),
                            ),
                            ...data.categories.map(
                              (category) => DropdownMenuItem<Object?>(
                                value: category.id,
                                child: Text(category.name),
                              ),
                            ),
                          ],
                          onChanged: busy
                              ? null
                              : (value) => onCategory(name, value),
                        ),
                      if (active && data.categories.isEmpty)
                        const Padding(
                          padding: EdgeInsets.only(top: 6, bottom: 4),
                          child: Text(
                            'Crea categorías en Ajustes → Tienda virtual.',
                            style: TextStyle(
                              color: AppColors.muted,
                              fontSize: 12,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _OrdersTab extends StatelessWidget {
  const _OrdersTab({
    required this.orders,
    required this.onReload,
    required this.busy,
    required this.onAccept,
    required this.onReject,
  });

  final List<Map<String, Object?>> orders;
  final VoidCallback onReload;
  final bool busy;
  final ValueChanged<Map<String, Object?>> onAccept;
  final ValueChanged<Map<String, Object?>> onReject;

  @override
  Widget build(BuildContext context) {
    if (orders.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.shopping_bag_outlined,
              size: 48,
              color: AppColors.gold,
            ),
            const SizedBox(height: 12),
            const Text('Todavía no hay pedidos web.'),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: onReload,
              icon: const Icon(Icons.refresh),
              label: const Text('Actualizar'),
            ),
          ],
        ),
      );
    }
    final currency = (orders.first['currency'] as String? ?? '').trim();
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      itemCount: orders.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final order = orders[index];
        final lines = BusinessRepository.orderLines(order);
        final detail = lines
            .map((line) => '${line['quantity']} × ${line['productName']}')
            .join(' · ');
        return Card(
          child: ListTile(
            enabled: !busy,
            onTap: () => _showOrder(context, order),
            leading: const Icon(
              Icons.shopping_bag_outlined,
              color: AppColors.gold,
            ),
            title: Text(
              '${order['vshopOrderNumber'] ?? order['title'] ?? 'Pedido web'}',
            ),
            subtitle: Text(
              '${order['status'] ?? 'Pendiente'} · $detail',
              maxLines: 2,
            ),
            trailing: Text(
              '${order['total'] ?? 0} $currency',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        );
      },
    );
  }

  Future<void> _showOrder(
    BuildContext context,
    Map<String, Object?> order,
  ) async {
    final status = '${order['status'] ?? 'Pendiente'}';
    final lines = BusinessRepository.orderLines(order);
    final currency = '${order['currency'] ?? ''}';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Pedido ${order['vshopOrderNumber'] ?? ''}',
                style: Theme.of(sheetContext).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text('Cliente: ${order['customerName'] ?? ''}'),
              Text('Estado: ${order['status'] ?? 'Pendiente'}'),
              Text('Estado en VShop: ${order['vshopStatus'] ?? '-'}'),
              if ('${order['phone'] ?? ''}'.isNotEmpty)
                Text('Teléfono: ${order['phone']}'),
              if ('${order['customerEmail'] ?? ''}'.isNotEmpty)
                Text('Correo: ${order['customerEmail']}'),
              if ('${order['address'] ?? ''}'.isNotEmpty)
                Text('Dirección: ${order['address']}'),
              const SizedBox(height: 10),
              const Text(
                'Productos',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              ...lines.map(
                (line) => Text(
                  '${line['quantity']} × ${line['productName']} — '
                  '${line['unitPrice']} $currency',
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Total: ${order['total'] ?? 0} $currency',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text(
                'Al aceptar se cobra y se descuenta la producción. Al rechazar '
                'no se registra ingreso ni salida de stock.',
                style: TextStyle(color: AppColors.muted, fontSize: 12),
              ),
              if (!['Entregado', 'Cancelado'].contains(status)) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: busy
                            ? null
                            : () {
                                Navigator.of(sheetContext).pop();
                                onAccept(order);
                              },
                        icon: const Icon(Icons.check),
                        label: const Text('Aceptar y cobrar'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: busy
                            ? null
                            : () {
                                Navigator.of(sheetContext).pop();
                                onReject(order);
                              },
                        icon: const Icon(Icons.close),
                        label: const Text('Rechazar'),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Igual que `ValueChanged<T>` pero con dos parámetros, para no depender de
/// paquetes externos en esta pantalla.
typedef ValueChanged2<T1, T2> = void Function(T1 value1, T2 value2);
