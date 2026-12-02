import 'package:material_ui/material_ui.dart';

import '../../core/data/business_repository.dart';
import '../../theme/app_theme.dart';

/// Punto de venta presencial. Reutiliza pedidos, entregas y movimientos IPB;
/// no crea un modelo de venta paralelo.
class PosScreen extends StatefulWidget {
  const PosScreen({super.key, required this.repository, required this.actor});

  final BusinessRepository repository;
  final String actor;

  @override
  State<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends State<PosScreen> {
  final _search = TextEditingController();
  final _customer = TextEditingController();
  final _cart = <String, double>{};
  String _paymentMethod = 'Efectivo';
  late Future<List<Map<String, Object?>>> _products = _load();
  bool _saving = false;

  Future<List<Map<String, Object?>>> _load() async {
    final items = await widget.repository.list('finished_products');
    final term = _search.text.trim().toLowerCase();
    if (term.isEmpty) return items;
    return items
        .where(
          (item) =>
              (item['name'] as String? ?? '').toLowerCase().contains(term),
        )
        .toList();
  }

  @override
  void dispose() {
    _search.dispose();
    _customer.dispose();
    super.dispose();
  }

  static double _number(Object? value) =>
      value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

  double _unitPrice(Map<String, Object?> item) => _number(item['sellingPrice']);

  double get _total => _cart.entries.fold<double>(
    0,
    (sum, entry) => sum + entry.value * _priceById[entry.key]!,
  );

  final _priceById = <String, double>{};

  int get _units =>
      _cart.values.fold<int>(0, (sum, value) => sum + value.round());

  Future<void> _refresh() {
    setState(() => _products = _load());
    return _products;
  }

  void _changeQuantity(String name, double delta) {
    final current = _cart[name] ?? 0;
    final next = current + delta;
    if (next <= 0) {
      _cart.remove(name);
    } else {
      _cart[name] = next;
    }
    setState(() {});
  }

  Future<void> _checkout() async {
    if (_cart.isEmpty || _saving) return;
    setState(() => _saving = true);
    try {
      final lines = [
        for (final entry in _cart.entries)
          {
            'productName': entry.key,
            'quantity': entry.value,
            'unitPrice': _priceById[entry.key] ?? 0,
          },
      ];
      final sale = await widget.repository.createPosSale(
        lines: lines,
        paymentMethod: _paymentMethod,
        actor: widget.actor,
        customerName: _customer.text,
      );
      if (!mounted) return;
      _cart.clear();
      _customer.clear();
      await _refresh();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Venta POS ${sale['id']} registrada por '
            '${_number(sale['total']).toStringAsFixed(2)} CUP.',
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('No se pudo cobrar: $error')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(),
        title: const Text('Venta POS'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _search,
              decoration: const InputDecoration(
                labelText: 'Buscar producto o variante',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (_) => _refresh(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: _customer,
              decoration: const InputDecoration(
                labelText: 'Cliente (opcional)',
                prefixIcon: Icon(Icons.person_outline),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: FutureBuilder<List<Map<String, Object?>>>(
              future: _products,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: Text(
                      'Error al cargar productos: ${snapshot.error}',
                      style: const TextStyle(color: AppColors.danger),
                    ),
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final items = snapshot.data!;
                _priceById
                  ..clear()
                  ..addEntries([
                    for (final item in items)
                      MapEntry(
                        (item['name'] as String? ?? '').trim(),
                        _unitPrice(item),
                      ),
                  ]);
                if (items.isEmpty) {
                  return const Center(
                    child: Text('No hay productos terminados disponibles.'),
                  );
                }
                return ListView.builder(
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    final item = items[index];
                    final name = (item['name'] as String? ?? '').trim();
                    final price = _unitPrice(item);
                    final stock = _number(item['quantity']);
                    final quantity = _cart[name] ?? 0;
                    return Card(
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: AppColors.gold.withValues(
                            alpha: 0.2,
                          ),
                          child: const Icon(
                            Icons.inventory_2_outlined,
                            color: AppColors.gold,
                          ),
                        ),
                        title: Text(name),
                        subtitle: Text(
                          '${price.toStringAsFixed(2)} CUP · stock '
                          '${stock.toStringAsFixed(0)}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Quitar una unidad',
                              onPressed: quantity > 0
                                  ? () => _changeQuantity(name, -1)
                                  : null,
                              icon: const Icon(Icons.remove_circle_outline),
                            ),
                            Text('${quantity.round()}'),
                            IconButton(
                              tooltip: 'Agregar una unidad',
                              onPressed: stock > quantity
                                  ? () => _changeQuantity(name, 1)
                                  : null,
                              icon: const Icon(Icons.add_circle_outline),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            decoration: BoxDecoration(
              color: AppColors.surface,
              border: Border(
                top: BorderSide(color: AppColors.gold.withValues(alpha: 0.3)),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Text('$_units unidades'),
                    const Spacer(),
                    Text(
                      'Total: ${_total.toStringAsFixed(2)} CUP',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _paymentMethod,
                  decoration: const InputDecoration(labelText: 'Forma de pago'),
                  items: const ['Efectivo', 'Transferencia']
                      .map(
                        (method) => DropdownMenuItem(
                          value: method,
                          child: Text(method),
                        ),
                      )
                      .toList(),
                  onChanged: (value) =>
                      setState(() => _paymentMethod = value ?? 'Efectivo'),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _cart.isEmpty || _saving ? null : _checkout,
                    icon: const Icon(Icons.payments_outlined),
                    label: Text(_saving ? 'Cobrando…' : 'Cobrar venta'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
