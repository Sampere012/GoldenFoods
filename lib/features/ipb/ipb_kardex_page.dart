import 'package:material_ui/material_ui.dart';

import '../../core/data/business_repository.dart';
import '../../theme/app_theme.dart';

/// Kardex y valoración del inventario permanente de bienes.
class IpbKardexPage extends StatefulWidget {
  const IpbKardexPage({super.key, required this.repository});

  final BusinessRepository repository;

  @override
  State<IpbKardexPage> createState() => _IpbKardexPageState();
}

class _IpbKardexPageState extends State<IpbKardexPage> {
  late Future<_IpbData> _data = _load();

  Future<_IpbData> _load() async {
    final results = await Future.wait([
      widget.repository.ipbValuation(),
      widget.repository.ipbMovements(),
    ]);
    return _IpbData(
      valuation: results[0] as Map<String, Object?>,
      movements: results[1] as List<Map<String, Object?>>,
    );
  }

  static double _number(Object? value) =>
      value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

  String _money(Object? value) => '${_number(value).toStringAsFixed(2)} CUP';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(),
        title: const Text('Kardex IPB'),
        actions: [
          IconButton(
            tooltip: 'Actualizar',
            onPressed: () => setState(() => _data = _load()),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async => setState(() => _data = _load()),
        child: FutureBuilder<_IpbData>(
          future: _data,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return ListView(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      'No se pudo cargar el kardex: ${snapshot.error}',
                      style: const TextStyle(color: AppColors.danger),
                    ),
                  ),
                ],
              );
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final data = snapshot.data!;
            final valuation = data.valuation;
            final byCurrency =
                valuation['byCurrency'] as Map<String, double>? ?? const {};
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  'Inventario permanente de bienes',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Valoración a costo promedio ponderado en CUP. El histórico se conserva aunque la bandera se desactive.',
                  style: TextStyle(color: AppColors.muted),
                ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _Line(
                          label: 'Ítems valorados',
                          value: '${valuation['count'] ?? 0}',
                        ),
                        _Line(
                          label: 'Unidades en inventario',
                          value: _number(valuation['totalQuantity'])
                              .toStringAsFixed(2),
                        ),
                        _Line(
                          label: 'Valor total (CUP)',
                          value: _money(valuation['totalCost']),
                        ),
                        for (final entry in byCurrency.entries)
                          _Line(
                            label: 'Moneda ${entry.key}',
                            value: _money(entry.value),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  'Movimientos',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                if (data.movements.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(18),
                      child: Text(
                        'Todavía no hay movimientos IPB. Activa la bandera y registra una apertura, compra, producción o venta.',
                      ),
                    ),
                  )
                else
                  for (final movement in data.movements)
                    Card(
                      child: ListTile(
                        leading: Icon(
                          movement['direction'] == 'in'
                              ? Icons.arrow_downward
                              : Icons.arrow_upward,
                          color: movement['direction'] == 'in'
                              ? AppColors.gold
                              : AppColors.danger,
                        ),
                        title: Text(
                          '${movement['reason']} · ${movement['item_name']}',
                        ),
                        subtitle: Text(
                          '${movement['module']} · ${movement['currency']} · '
                          'saldo ${_number(movement['balance_after']).toStringAsFixed(2)}',
                        ),
                        trailing: Text(
                          '${movement['direction'] == 'in' ? '+' : '-'}'
                          '${_number(movement['quantity']).toStringAsFixed(2)}',
                        ),
                      ),
                    ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(children: [Text(label), const Spacer(), Text(value)]),
  );
}

class _IpbData {
  const _IpbData({required this.valuation, required this.movements});

  final Map<String, Object?> valuation;
  final List<Map<String, Object?>> movements;
}
