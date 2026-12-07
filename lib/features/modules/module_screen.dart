import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/data/business_repository.dart';
import '../../core/services/orders_pdf_export.dart';
import '../../theme/app_theme.dart';
import 'module_catalog.dart';

class ModuleScreen extends StatefulWidget {
  const ModuleScreen({
    super.key,
    required this.spec,
    required this.repository,
    required this.actor,
    required this.canDelete,
    this.embedded = false,
    this.headerAction,
    this.originFilter,
  });

  final ModuleSpec spec;
  final BusinessRepository repository;
  final String actor;
  final bool canDelete;
  final bool embedded;
  final Widget? headerAction;
  final String? originFilter;

  @override
  State<ModuleScreen> createState() => _ModuleScreenState();
}

class _ModuleScreenState extends State<ModuleScreen> {
  late Future<List<Map<String, Object?>>> _records = widget.repository.list(
    widget.spec.id,
  );
  final _searchController = TextEditingController();
  DateTimeRange? _dateRange;
  late final String _originFilter = widget.originFilter ?? 'todos';
  String _statusFilter = 'Todos';
  int _page = 0;
  static const _pageSize = 20;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = Column(
      children: [
        if (widget.spec.helpText.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.lightbulb_outline, color: AppColors.gold),
                    const SizedBox(width: 10),
                    Expanded(child: Text(widget.spec.helpText)),
                  ],
                ),
              ),
            ),
          ),
        if (widget.embedded || widget.headerAction != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _addRecord,
                    icon: const Icon(Icons.add),
                    label: const Text('Agregar'),
                  ),
                ),
                if (widget.headerAction != null) ...[
                  const SizedBox(width: 8),
                  Expanded(child: widget.headerAction!),
                ],
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchController,
                  onChanged: (_) => setState(() => _page = 0),
                  decoration: InputDecoration(
                    labelText: 'Buscar por nombre o datos',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _searchController.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Limpiar búsqueda',
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _page = 0);
                            },
                            icon: const Icon(Icons.close),
                          ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (_hasDateFilter)
                IconButton.filledTonal(
                  tooltip: 'Filtrar por fecha',
                  onPressed: _chooseDateRange,
                  icon: const Icon(Icons.calendar_month),
                ),
              if (_dateRange != null)
                IconButton(
                  tooltip: 'Quitar filtro de fecha',
                  onPressed: () => setState(() {
                    _dateRange = null;
                    _page = 0;
                  }),
                  icon: const Icon(Icons.filter_alt_off),
                ),
            ],
          ),
        ),
        if (_dateRange != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '${_dateRange!.start.toString().substring(0, 10)} – '
                '${_dateRange!.end.toString().substring(0, 10)}',
                style: const TextStyle(color: AppColors.muted),
              ),
            ),
          ),
        if (widget.spec.id == 'orders')
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: Wrap(
              spacing: 8,
              children: [
                for (final option in const [
                  ['Todos', 'Todos'],
                  ['Pendiente', 'Pendientes'],
                  ['Preparado', 'Preparados'],
                  ['Entregado', 'Entregados'],
                  ['Cancelado', 'Cancelados'],
                ])
                  FilterChip(
                    label: Text(option[1]),
                    selected: _statusFilter == option[0],
                    onSelected: (_) => setState(() {
                      _statusFilter = option[0];
                      _page = 0;
                    }),
                  ),
              ],
            ),
          ),
        Expanded(
          child: FutureBuilder<List<Map<String, Object?>>>(
            future: _records,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'No se pudieron cargar los registros: ${snapshot.error}',
                      style: const TextStyle(color: AppColors.danger),
                    ),
                  ),
                );
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final records = _filterRecords(snapshot.data!);
              if (records.isEmpty) {
                return _EmptyModule(
                  title: widget.spec.title,
                  subtitle: snapshot.data!.isEmpty
                      ? 'Aún no hay registros. Agrega los datos reales de Golden Foods.'
                      : 'No hay registros que coincidan con los filtros seleccionados.',
                );
              }
              final pageCount = (records.length / _pageSize).ceil();
              final page = _page.clamp(0, pageCount - 1);
              final start = page * _pageSize;
              final pageRecords = records.skip(start).take(_pageSize).toList();
              return Column(
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: Text(
                        '${records.length} registro(s)',
                        style: const TextStyle(color: AppColors.muted),
                      ),
                    ),
                  ),
                  Expanded(
                    child: ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      itemCount: pageRecords.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final record = pageRecords[index];
                        return _RecordCard(
                          spec: widget.spec,
                          record: record,
                          canDelete: _canDeleteRecord(record),
                          onEdit: _canEditRecord(record)
                              ? () => _editRecord(record)
                              : null,
                          onDetails: widget.spec.id == 'products'
                              ? () => _showProductDetails(record)
                              : widget.spec.id == 'production'
                              ? () => _showProductionDetails(record)
                              : widget.spec.id == 'inventory'
                              ? () => _showInventoryDetails(record)
                              : null,
                          onUsageHistory: widget.spec.id == 'inventory'
                              ? () => _showIngredientUsageHistory(record)
                              : null,
                          onPayment:
                              widget.spec.id == 'orders' &&
                                  record['origin'] != 'web' &&
                                  record['status'] != 'Cancelado'
                              ? () => _recordPayment(record)
                              : null,
                          onDelete: () => _confirmDelete(record),
                        );
                      },
                    ),
                  ),
                  if (pageCount > 1)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          IconButton(
                            tooltip: 'Página anterior',
                            onPressed: page == 0
                                ? null
                                : () => setState(() => _page = page - 1),
                            icon: const Icon(Icons.chevron_left),
                          ),
                          Text('Página ${page + 1} de $pageCount'),
                          IconButton(
                            tooltip: 'Página siguiente',
                            onPressed: page + 1 >= pageCount
                                ? null
                                : () => setState(() => _page = page + 1),
                            icon: const Icon(Icons.chevron_right),
                          ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
    Widget body = content;
    final fab = FloatingActionButton.extended(
      onPressed: _addRecord,
      icon: const Icon(Icons.add),
      label: const Text('Agregar'),
    );
    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.spec.title),
        actions: [
          if (widget.spec.id == 'delivery')
            IconButton(
              tooltip: 'Compartir reparto de hoy',
              onPressed: _shareTodayDeliveries,
              icon: const Icon(Icons.share_outlined),
            ),
          if (widget.spec.id == 'orders')
            IconButton(
              tooltip: 'Exportar pedidos',
              onPressed: _exportOrders,
              icon: const Icon(Icons.picture_as_pdf_outlined),
            ),
          IconButton(
            tooltip: 'Actualizar',
            onPressed: _reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: body,
      floatingActionButton: fab,
    );
  }

  bool get _isDeletable =>
      !['distributions', 'users', 'settings'].contains(widget.spec.id);

  bool get _canEdit => widget.spec.id != 'distributions';

  bool _canEditRecord(Map<String, Object?> record) =>
      _canEdit &&
      !(widget.spec.id == 'cash' && _isAutomaticCashMovement(record));

  bool _canDeleteRecord(Map<String, Object?> record) {
    if (!widget.canDelete || !_isDeletable) return false;
    if (widget.spec.id == 'cash' && _isAutomaticCashMovement(record)) {
      return false;
    }
    if (widget.spec.id == 'delivery' && record['orderId'] is String) {
      return false;
    }
    if (widget.spec.id == 'orders' && _number(record['paidAmount']) > 0) {
      return false;
    }
    if (widget.spec.id == 'production' && record['consumption'] is! List) {
      return false;
    }
    // Permitir eliminar insumos y productos terminados sin restricción de cantidad
    if (widget.spec.id == 'customers' && _number(record['balance']) != 0) {
      return false;
    }
    return true;
  }

  bool _isAutomaticCashMovement(Map<String, Object?> record) {
    final notes = record['notes'] as String? ?? '';
    return record['type'] == BusinessRepository.cashClosingType ||
        record['cashSessionId'] != null ||
        [
          BusinessRepository.cashClosingCategory,
          'Compra de inventario',
          'Cobro de pedido',
          'Cobro de pedido web',
          'Cobro POS',
          'Retiro de ganancias',
        ].contains(record['category']) ||
        notes.contains('Pago de pedido') ||
        notes.contains('Pedido web') ||
        notes.contains('Pago registrado desde la compra');
  }

  bool get _hasDateFilter => widget.spec.fields.any(
    (field) => [
      'date',
      'deliveryDate',
      'requestedDate',
      'paymentDate',
    ].contains(field.key),
  );

  List<Map<String, Object?>> _filterRecords(
    List<Map<String, Object?>> records,
  ) {
    final query = _searchController.text.trim().toLowerCase();
    return records.where((record) {
      if (widget.spec.id == 'cash' &&
          (record['cashSessionId'] != null ||
              record['type'] == BusinessRepository.cashClosingType ||
              record['category'] == BusinessRepository.cashClosingCategory)) {
        return false;
      }
      if (widget.spec.id == 'orders') {
        final origin = record['origin'] == 'web' ? 'web' : 'manual';
        if (_originFilter != 'todos' && origin != _originFilter) return false;
        if (_statusFilter != 'Todos' && record['status'] != _statusFilter) {
          return false;
        }
      }
      if (query.isNotEmpty &&
          !record.entries.any(
            (entry) =>
                ![
                  'id',
                  'imageData',
                  'consumption',
                  'stockDeducted',
                  'orderId',
                ].contains(entry.key) &&
                '${entry.value}'.toLowerCase().contains(query),
          )) {
        return false;
      }
      final range = _dateRange;
      if (range == null) return true;
      final date = ['date', 'deliveryDate', 'requestedDate', 'paymentDate']
          .map((key) => record[key])
          .whereType<String>()
          .map(DateTime.tryParse)
          .whereType<DateTime>()
          .firstOrNull;
      if (date == null) return false;
      final start = DateTime(
        range.start.year,
        range.start.month,
        range.start.day,
      );
      final end = DateTime(
        range.end.year,
        range.end.month,
        range.end.day,
        23,
        59,
        59,
      );
      return !date.isBefore(start) && !date.isAfter(end);
    }).toList();
  }

  Future<void> _chooseDateRange() async {
    final now = DateTime.now();
    final selected = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 5),
      initialDateRange: _dateRange,
    );
    if (selected == null || !mounted) return;
    setState(() {
      _dateRange = selected;
      _page = 0;
    });
  }

  void _reload() => setState(() {
    _page = 0;
    _records = widget.repository.list(widget.spec.id);
  });

  Future<void> _recordPayment(Map<String, Object?> record) async {
    final total = _number(record['total']);
    final paid = _number(record['paidAmount']);
    if (total - paid <= 0.01) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Este pedido ya está pagado por completo.'),
        ),
      );
      return;
    }
    final amount = await showDialog<double>(
      context: context,
      builder: (_) => _PaymentDialog(total: total, paid: paid),
    );
    if (amount == null || !mounted) return;
    try {
      await widget.repository.recordOrderPayment(
        record['id']! as String,
        amount,
        date: DateFormat('yyyy-MM-dd').format(DateTime.now()),
        actor: widget.actor,
      );
      if (!mounted) return;
      _reload();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Pago registrado en el pedido y en finanzas.'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      _showError(error.toString());
    }
  }

  Future<void> _shareTodayDeliveries() async {
    try {
      final records = await widget.repository.list('delivery');
      final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
      final deliveries = records
          .where(
            (item) => item['date'] == today && item['status'] != 'Cancelado',
          )
          .toList();
      if (deliveries.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('No hay entregas registradas para hoy.'),
            ),
          );
        }
        return;
      }
      final text = StringBuffer('REPARTO GOLDEN FOODS · $today\n\n');
      var units = 0.0;
      var total = 0.0;
      for (final delivery in deliveries) {
        units += _number(delivery['quantity']);
        total += _number(delivery['amount']);
        text.writeln(
          '• ${delivery['customerName']} — ${delivery['productName']} x ${delivery['quantity']}\n'
          '  ${delivery['address'] ?? ''} · ${delivery['phone'] ?? ''}\n'
          '  Estado: ${delivery['status']} · ${_money(delivery['amount'])}',
        );
      }
      text.writeln('\nTOTAL: ${_quantity(units)} unidades · ${_money(total)}');
      await SharePlus.instance.share(ShareParams(text: text.toString()));
    } catch (error) {
      if (!mounted) return;
      _showError('No se pudo compartir el reparto: $error');
    }
  }

  Future<void> _exportOrders() async {
    final filters = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => const _OrdersExportFilterDialog(),
    );
    if (filters == null || !mounted) return;
    try {
      final allOrders = await widget.repository.list('orders');
      final status = filters['status'] as String? ?? 'Todos';
      final from = filters['from'] as DateTime?;
      final to = filters['to'] as DateTime?;
      final orders = OrdersPdfExport.filterOrders(
        allOrders,
        status: status,
        from: from,
        to: to,
      );
      if (orders.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('No hay pedidos con esos filtros.')),
          );
        }
        return;
      }
      final bytes = await OrdersPdfExport.build(
        orders: orders,
        status: status,
        from: from,
        to: to,
      );
      final directory = await getTemporaryDirectory();
      final file = File(
        '${directory.path}/pedidos_${DateFormat('yyyyMMdd_HHmmss').format(DateTime.now())}.pdf',
      );
      await file.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'application/pdf')],
          text: 'Pedidos Golden Foods',
        ),
      );
    } catch (error) {
      if (!mounted) return;
      _showError('No se pudo exportar: $error');
    }
  }

  Future<void> _addRecord() async {
    final values = await showModalBottomSheet<Map<String, Object?>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) =>
          _RecordForm(spec: widget.spec, repository: widget.repository),
    );
    if (values == null || !mounted) return;
    try {
      Map<String, Object?>? createdRecord;
      if (widget.spec.id == 'purchases') {
        await widget.repository.createPurchase(values, actor: widget.actor);
      } else if (widget.spec.id == 'production') {
        createdRecord = await widget.repository.createProduction(
          values,
          actor: widget.actor,
        );
      } else if (widget.spec.id == 'orders') {
        await widget.repository.createOrder(values, actor: widget.actor);
      } else {
        await widget.repository.createRecord(
          widget.spec.id,
          values,
          actor: widget.actor,
        );
      }
      if (!mounted) return;
      _reload();
      final automaticCut = createdRecord?['automaticProfitDistribution'];
      final notificationError = automaticCut is Map
          ? automaticCut['notificationError'] as String?
          : null;
      final pendingCut =
          createdRecord?['automaticProfitDistributionPending'] as String?;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            automaticCut is Map
                ? notificationError == null
                      ? 'Producción guardada y corte automático de dividendos notificado.'
                      : 'Producción y corte guardados; falló la notificación: $notificationError'
                : pendingCut != null
                ? 'Producción guardada. $pendingCut'
                : 'Registro guardado en el dispositivo.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      _showError(error.toString());
    }
  }

  Future<void> _editRecord(Map<String, Object?> record) async {
    final values = await showModalBottomSheet<Map<String, Object?>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _RecordForm(
        spec: widget.spec,
        repository: widget.repository,
        record: record,
      ),
    );
    if (values == null || !mounted) return;
    try {
      await widget.repository.updateRecord(
        record['id']! as String,
        widget.spec.id,
        values,
        actor: widget.actor,
      );
      if (!mounted) return;
      _reload();
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Cambios guardados.')));
    } catch (error) {
      if (!mounted) return;
      _showError(error.toString());
    }
  }

  Future<void> _showProductDetails(Map<String, Object?> product) async {
    try {
      final costing = await widget.repository.productCost(product);
      final breakdown = BusinessRepository.normalizePriceBreakdown(
        costing['priceBreakdown'],
        expectedTotal: _number(costing['sellingPrice']),
      );
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (context) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.72,
          minChildSize: 0.45,
          maxChildSize: 0.95,
          builder: (context, scrollController) => ListView(
            controller: scrollController,
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                product['title'] as String? ?? 'Producto',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              if (_imageBytes(product['imageData']) case final bytes?)
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Image.memory(
                    bytes,
                    height: 190,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              const SizedBox(height: 12),
              if (!(costing['complete'] as bool))
                const Card(
                  child: ListTile(
                    leading: Icon(Icons.warning_amber, color: AppColors.danger),
                    title: Text('Costo incompleto'),
                    subtitle: Text(
                      'Hay ingredientes que no están registrados en inventario.',
                    ),
                  ),
                ),
              _DetailLine(
                label: 'Costo por unidad',
                value: _money(costing['unitCost']),
              ),
              _DetailLine(
                label: 'Precio de venta por unidad',
                value: _money(costing['sellingPrice']),
              ),
              _DetailLine(
                label: 'Ganancia estimada por unidad',
                value: _money(costing['unitProfit']),
              ),
              if ((breakdown['components']! as List).isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'Desglose del precio (justificación)',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 6),
                for (final component
                    in breakdown['components']! as List<Map<String, Object?>>)
                  Card(
                    child: ListTile(
                      title: Text('${component['label']}'),
                      subtitle: Text(
                        [
                          '${component['kind']}',
                          if (('${component['note']}').isNotEmpty)
                            '${component['note']}',
                        ].join(' · '),
                      ),
                      trailing: Text(_money(component['amount'])),
                    ),
                  ),
                _DetailLine(
                  label: 'Suma del desglose',
                  value: _money(breakdown['sum']),
                ),
                if (breakdown['balanced'] != true)
                  Text(
                    'Diferencia respecto al precio: ${_money(breakdown['difference'])}',
                    style: const TextStyle(color: AppColors.danger),
                  ),
              ],
              const SizedBox(height: 12),
              Text(
                'Ingredientes',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              for (final ingredient
                  in costing['ingredients']! as List<Map<String, Object?>>)
                Card(
                  child: ListTile(
                    title: Text(ingredient['name']! as String),
                    subtitle: Text(
                      '${_quantity(_number(ingredient['quantity']))} '
                      '${ingredient['unit']} × '
                      '${_money(ingredient['unitCost'])}',
                    ),
                    trailing: Text(_money(ingredient['totalCost'])),
                  ),
                ),
            ],
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      _showError('No se pudo calcular la receta: $error');
    }
  }

  Future<void> _showInventoryDetails(Map<String, Object?> item) async {
    final quantity = _number(item['quantity']);
    final unitCost = _number(item['unitCost']);
    final minimum = _number(item['minimum']);
    final unit = (item['unit'] as String? ?? '').trim();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        minChildSize: 0.45,
        maxChildSize: 0.95,
        builder: (context, scrollController) => ListView(
          controller: scrollController,
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              item['title'] as String? ?? 'Insumo',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            if (_imageBytes(item['imageData']) case final bytes?)
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Image.memory(
                  bytes,
                  height: 190,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            const SizedBox(height: 12),
            _DetailLine(
              label: 'Cantidad disponible',
              value: '${_quantity(quantity)} $unit'.trim(),
            ),
            _DetailLine(label: 'Costo por unidad', value: _money(unitCost)),
            _DetailLine(
              label: 'Valor del inventario',
              value: _money(quantity * unitCost),
            ),
            if (minimum > 0)
              _DetailLine(
                label: 'Stock mínimo de alerta',
                value: '${_quantity(minimum)} $unit'.trim(),
              ),
            if ((item['supplier'] as String? ?? '').trim().isNotEmpty)
              _DetailLine(
                label: 'Proveedor',
                value: item['supplier']! as String,
              ),
            if ((item['date'] as String? ?? '').trim().isNotEmpty)
              _DetailLine(
                label: 'Última actualización',
                value: item['date']! as String,
              ),
            const SizedBox(height: 10),
            const Card(
              child: ListTile(
                leading: Icon(Icons.info_outline, color: AppColors.gold),
                title: Text('Existencia automática'),
                subtitle: Text(
                  'La cantidad se suma con las compras y se descuenta cuando '
                  'Producción consume el insumo. Edita el insumo solo para '
                  'cambiar su costo, unidad o mínimo de alerta.',
                ),
              ),
            ),
            if ((item['notes'] as String? ?? '').trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              _DetailLine(
                label: 'Observaciones',
                value: item['notes']! as String,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _showIngredientUsageHistory(Map<String, Object?> item) async {
    final itemName = item['title'] as String? ?? 'Insumo';
    try {
      final history = await widget.repository.ingredientUsageHistory(
        itemId: item['id'] as String?,
        itemName: itemName,
      );
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _IngredientUsageHistorySheet(
          itemName: itemName,
          unit: item['unit'] as String? ?? '',
          history: history,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      _showError('No se pudo cargar el historial de consumo: $error');
    }
  }

  Future<void> _showProductionDetails(Map<String, Object?> production) async {
    final productName = (production['productName'] as String? ?? '').trim();
    Map<String, Object?>? finishedProduct;
    try {
      if (productName.isNotEmpty) {
        finishedProduct = await widget.repository.findByTitle(
          'finished_products',
          productName,
        );
      }
    } catch (error) {
      if (!mounted) return;
      _showError('No se pudo consultar la existencia: $error');
      return;
    }
    if (!mounted) return;
    // La lista de producción ya trae la foto vigente de «Productos, recetas y
    // costos»; el producto terminado queda como respaldo para datos antiguos.
    final imageBytes = _imageBytes(
      production['imageData'] ?? finishedProduct?['imageData'],
    );

    final produced = _number(production['quantity']);
    final defective = _number(production['defective']);
    final lost = _number(production['lost']);
    final good = production['goodQuantity'] != null
        ? _number(production['goodQuantity'])
        : produced - defective - lost;
    final stock = finishedProduct == null
        ? 0.0
        : _number(finishedProduct['quantity']);
    final unit = (finishedProduct?['unit'] as String? ?? 'unidad').trim();
    final consumption = production['consumption'];
    final ingredients = consumption is List
        ? consumption.whereType<Map>().toList()
        : const <Map>[];
    final priceBreakdown = BusinessRepository.normalizePriceBreakdown(
      production['priceBreakdown'],
    );
    final priceParts =
        priceBreakdown['components']! as List<Map<String, Object?>>;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        minChildSize: 0.45,
        maxChildSize: 0.95,
        builder: (context, scrollController) => ListView(
          controller: scrollController,
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              productName.isEmpty ? 'Producción' : productName,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 4),
            Text(
              'Producción del ${production['date'] ?? ''}',
              style: const TextStyle(color: AppColors.muted),
            ),
            if (imageBytes != null) ...[
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Image.memory(
                  imageBytes,
                  height: 190,
                  width: double.infinity,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            ],
            const SizedBox(height: 16),
            _DetailLine(
              label: 'Cantidad producida',
              value: '${_quantity(produced)} uds.',
            ),
            _DetailLine(
              label: 'Unidades buenas',
              value: '${_quantity(good)} uds.',
            ),
            if (defective > 0)
              _DetailLine(
                label: 'Unidades defectuosas',
                value: '${_quantity(defective)} uds.',
              ),
            if (lost > 0)
              _DetailLine(
                label: 'Unidades perdidas',
                value: '${_quantity(lost)} uds.',
              ),
            _DetailLine(
              label: 'Existencia actual disponible',
              value: '${_quantity(stock)} $unit'.trim(),
            ),
            const SizedBox(height: 10),
            Card(
              child: ListTile(
                leading: const Icon(
                  Icons.inventory_2_outlined,
                  color: AppColors.gold,
                ),
                title: const Text('Existencias que se rebajan al vender'),
                subtitle: Text(
                  'Las ventas en Pedidos descuentan estas unidades cuando el '
                          'pedido pasa a Preparado o Entregado. Disponible ahora: '
                          '${_quantity(stock)} $unit.'
                      .trim(),
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (production['totalCost'] != null)
              _DetailLine(
                label: 'Costo total de producción',
                value: _money(production['totalCost']),
              ),
            if (production['unitCost'] != null)
              _DetailLine(
                label: 'Costo por unidad',
                value: _money(production['unitCost']),
              ),
            if (priceParts.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'Precio de venta desglosado al producir',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              for (final component in priceParts)
                Card(
                  child: ListTile(
                    title: Text('${component['label']}'),
                    subtitle: Text(
                      [
                        '${component['kind']}',
                        if (('${component['note']}').isNotEmpty)
                          '${component['note']}',
                      ].join(' · '),
                    ),
                    trailing: Text(_money(component['amount'])),
                  ),
                ),
            ],
            if ((production['responsible'] as String? ?? '').trim().isNotEmpty)
              _DetailLine(
                label: 'Responsable',
                value: production['responsible']! as String,
              ),
            if ((production['notes'] as String? ?? '').trim().isNotEmpty)
              _DetailLine(
                label: 'Observaciones',
                value: production['notes']! as String,
              ),
            if (ingredients.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'Insumos descontados',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              for (final ingredient in ingredients)
                Card(
                  child: ListTile(
                    title: Text('${ingredient['name'] ?? ''}'),
                    subtitle: Text(
                      'Usado: '
                              '${_quantity(_number(ingredient['quantity']))} '
                              '${ingredient['unit'] ?? ''}'
                          .trim(),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDelete(Map<String, Object?> record) async {
    final title = record['title'] as String? ?? 'este registro';
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Eliminar registro'),
        content: Text(
          '¿Quieres eliminar "$title"? Esta acción no se puede deshacer.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    try {
      await widget.repository.deleteRecord(
        record['id']! as String,
        widget.spec.id,
        actor: widget.actor,
      );
      if (!mounted) return;
      _reload();
    } catch (error) {
      if (!mounted) return;
      _showError(error.toString());
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: AppColors.danger),
    );
  }
}

class _RecordCard extends StatelessWidget {
  const _RecordCard({
    required this.spec,
    required this.record,
    required this.canDelete,
    required this.onEdit,
    required this.onDetails,
    required this.onUsageHistory,
    required this.onPayment,
    required this.onDelete,
  });

  final ModuleSpec spec;
  final Map<String, Object?> record;
  final bool canDelete;
  final VoidCallback? onEdit;
  final VoidCallback? onDetails;
  final VoidCallback? onUsageHistory;
  final VoidCallback? onPayment;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final details = <String>[];
    if (spec.id == 'production') {
      final produced = _number(record['quantity']);
      final defective = _number(record['defective']);
      final lost = _number(record['lost']);
      final good = record['goodQuantity'] != null
          ? _number(record['goodQuantity'])
          : produced - defective - lost;
      details.add('Cantidad producida: ${_quantity(produced)} uds.');
      details.add('Unidades buenas: ${_quantity(good)} uds.');
      if (defective > 0) {
        details.add('Defectuosas: ${_quantity(defective)}');
      }
      if (lost > 0) {
        details.add('Perdidas: ${_quantity(lost)}');
      }
    } else {
      final visibleFieldLimit = spec.id == 'orders' ? 1 : 3;
      for (final field in spec.fields) {
        final value = record[field.key];
        if (value == null ||
            value.toString().isEmpty ||
            field.kind == InputKind.recipe ||
            field.key == 'notes') {
          continue;
        }
        final formatted =
            field.key == 'quantity' &&
                ['inventory', 'finished_products'].contains(spec.id)
            ? '${_quantity(_number(value))} ${record['unit'] ?? ''}'.trim()
            : _formatValue(value, field.kind);
        details.add('${field.label}: $formatted');
        if (details.length == visibleFieldLimit) break;
      }
      if (spec.id == 'orders') {
        if (record['origin'] == 'web') {
          final number = (record['vshopOrderNumber'] as String? ?? '').trim();
          if (number.isNotEmpty) details.add('Pedido web: $number');
          final currency = (record['currency'] as String? ?? '').trim();
          if (currency.isNotEmpty) details.add('Moneda: $currency');
        }
        final lines = BusinessRepository.orderLines(record);
        if (lines.length > 1) {
          details.add(
            'Productos: ${lines.map((line) => '${_quantity(_number(line['quantity']))} × ${line['productName']}').join(' · ')}',
          );
        }
        final total = _number(record['total']);
        final paid = _number(record['paidAmount']);
        final balance = (total - paid).clamp(0, double.infinity);
        details
          ..add('Total: ${_money(total)}')
          ..add(
            balance <= 0.01
                ? 'Pagado completo'
                : 'Abonado: ${_money(paid)} · Debe: ${_money(balance)}',
          );
      }
    }
    final status = record['status'] as String?;
    final statusColor = _statusColor(status);
    final statusLabel = status != null ? _statusLabel(status) : null;
    return Card(
      child: ListTile(
        onTap: onDetails ?? onEdit,
        leading: _recordImage(record['imageData'], spec.icon),
        title: Row(
          children: [
            Expanded(child: Text(record['title'] as String? ?? 'Registro')),
            if (spec.id == 'orders' && record['origin'] == 'web')
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.gold.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text(
                  'Web',
                  style: TextStyle(
                    color: AppColors.gold,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            if (statusLabel != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
        ),
        subtitle: Text(
          details.join(' · '),
          maxLines: spec.id == 'orders' ? 3 : 2,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (onUsageHistory != null)
              IconButton(
                tooltip: 'Historial de consumo',
                icon: const Icon(Icons.history),
                onPressed: onUsageHistory,
              ),
            if (onDetails != null)
              IconButton(
                tooltip: spec.id == 'production'
                    ? 'Ver producción y existencia'
                    : 'Ver detalles y costos',
                icon: const Icon(Icons.visibility_outlined),
                onPressed: onDetails,
              ),
            if (onEdit != null)
              IconButton(
                tooltip: 'Editar',
                icon: const Icon(Icons.edit_outlined),
                onPressed: onEdit,
              ),
            if (onPayment != null)
              IconButton(
                tooltip:
                    _number(record['total']) - _number(record['paidAmount']) <=
                        0.01
                    ? 'Pedido pagado por completo'
                    : 'Registrar pago',
                icon: const Icon(
                  Icons.payments_outlined,
                  color: AppColors.gold,
                ),
                onPressed: onPayment,
              ),
            if (canDelete)
              IconButton(
                tooltip: 'Eliminar',
                icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                onPressed: onDelete,
              ),
          ],
        ),
      ),
    );
  }

  Color _statusColor(String? status) {
    switch (status) {
      case 'Pendiente':
        return const Color(0xFFE65100); // naranja
      case 'Preparado':
        return const Color(0xFF1565C0); // azul
      case 'Entregado':
        return const Color(0xFF2E7D32); // verde
      case 'Cancelado':
        return AppColors.danger; // rojo
      default:
        return AppColors.muted;
    }
  }

  String _statusLabel(String status) {
    switch (status) {
      case 'Pendiente':
        return 'Pendiente';
      case 'Preparado':
        return 'Preparado';
      case 'Entregado':
        return 'Entregado';
      case 'Cancelado':
        return 'Cancelado';
      default:
        return status;
    }
  }

  Widget _recordImage(Object? imageData, IconData fallback) {
    final bytes = _imageBytes(imageData);
    if (bytes != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.memory(
          bytes,
          width: 48,
          height: 48,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => Icon(fallback, color: AppColors.gold),
        ),
      );
    }
    return Icon(fallback, color: AppColors.gold);
  }
}

class _IngredientUsageHistorySheet extends StatefulWidget {
  const _IngredientUsageHistorySheet({
    required this.itemName,
    required this.unit,
    required this.history,
  });

  final String itemName;
  final String unit;
  final List<Map<String, Object?>> history;

  @override
  State<_IngredientUsageHistorySheet> createState() =>
      _IngredientUsageHistorySheetState();
}

class _IngredientUsageHistorySheetState
    extends State<_IngredientUsageHistorySheet> {
  final _amountController = TextEditingController();
  DateTimeRange? _dateRange;
  String _comparison = 'Cualquier cantidad';

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  Future<void> _selectDateRange() async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 5),
      initialDateRange: _dateRange,
      helpText: 'Filtrar consumo por fecha',
      saveText: 'Aplicar fechas',
    );
    if (range == null || !mounted) return;
    setState(() {
      _dateRange = DateTimeRange(
        start: DateTime(range.start.year, range.start.month, range.start.day),
        end: DateTime(range.end.year, range.end.month, range.end.day),
      );
    });
  }

  List<Map<String, Object?>> get _filteredHistory {
    final threshold = double.tryParse(
      _amountController.text.trim().replaceAll(',', '.'),
    );
    return widget.history.where((entry) {
      final date = DateTime.tryParse(entry['date'] as String? ?? '');
      final range = _dateRange;
      if (range != null &&
          (date == null ||
              date.isBefore(range.start) ||
              date.isAfter(
                DateTime(
                  range.end.year,
                  range.end.month,
                  range.end.day,
                  23,
                  59,
                  59,
                ),
              ))) {
        return false;
      }
      if (threshold == null || _comparison == 'Cualquier cantidad') {
        return true;
      }
      final amount = _number(entry['quantity']);
      return switch (_comparison) {
        'Menor que' => amount < threshold,
        'Mayor que' => amount > threshold,
        'Igual a' => (amount - threshold).abs() < 0.000001,
        _ => true,
      };
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final entries = _filteredHistory;
    final total = entries.fold<double>(
      0,
      (sum, entry) => sum + _number(entry['quantity']),
    );
    final rangeLabel = _dateRange == null
        ? 'Cualquier fecha'
        : '${DateFormat('dd/MM/yyyy').format(_dateRange!.start)} – '
              '${DateFormat('dd/MM/yyyy').format(_dateRange!.end)}';
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.86,
      minChildSize: 0.55,
      maxChildSize: 0.96,
      builder: (context, scrollController) => ListView(
        controller: scrollController,
        padding: const EdgeInsets.all(18),
        children: [
          Row(
            children: [
              const Icon(Icons.history, color: AppColors.gold),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Historial de consumo · ${widget.itemName}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'Consulta cuánto insumo se usó en cada producción y filtra por fecha o cantidad.',
            style: TextStyle(color: AppColors.muted),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Filtrar historial',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _selectDateRange,
                          icon: const Icon(Icons.calendar_month),
                          label: Text(rangeLabel),
                        ),
                      ),
                      if (_dateRange != null)
                        IconButton(
                          tooltip: 'Quitar filtro de fecha',
                          onPressed: () => setState(() => _dateRange = null),
                          icon: const Icon(Icons.filter_alt_off),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    key: const ValueKey('usage-history-amount-comparison'),
                    initialValue: _comparison,
                    decoration: const InputDecoration(
                      labelText: 'Comparar cantidad',
                    ),
                    items:
                        const [
                              'Cualquier cantidad',
                              'Menor que',
                              'Mayor que',
                              'Igual a',
                            ]
                            .map(
                              (value) => DropdownMenuItem(
                                value: value,
                                child: Text(value),
                              ),
                            )
                            .toList(),
                    onChanged: (value) {
                      if (value != null) {
                        setState(() => _comparison = value);
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey('usage-history-amount'),
                    controller: _amountController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: 'Cantidad',
                      suffixText: widget.unit,
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              leading: const Icon(Icons.scale_outlined, color: AppColors.gold),
              title: Text('Total consumido en ${entries.length} registros'),
              trailing: Text(
                '${_quantity(total)} ${widget.unit}'.trim(),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
          if (entries.isEmpty)
            const Card(
              child: ListTile(
                leading: Icon(Icons.info_outline),
                title: Text('Sin consumos para estos filtros'),
              ),
            )
          else
            for (final entry in entries)
              Card(
                child: ListTile(
                  leading: const Icon(
                    Icons.bakery_dining_outlined,
                    color: AppColors.gold,
                  ),
                  title: Text(entry['productName'] as String? ?? 'Producción'),
                  subtitle: Text(
                    [
                      if ((entry['date'] as String? ?? '').isNotEmpty)
                        DateFormat('dd/MM/yyyy').format(
                          DateTime.tryParse(entry['date'] as String) ??
                              DateTime.now(),
                        ),
                    ].join(' · '),
                  ),
                  trailing: Text(
                    '-${_quantity(_number(entry['quantity']))} ${entry['unit'] ?? widget.unit}',
                    style: const TextStyle(
                      color: AppColors.danger,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }
}

class _RecordForm extends StatefulWidget {
  const _RecordForm({
    required this.spec,
    required this.repository,
    this.record,
  });

  final ModuleSpec spec;
  final BusinessRepository repository;
  final Map<String, Object?>? record;

  @override
  State<_RecordForm> createState() => _RecordFormState();
}

class _RecordFormState extends State<_RecordForm> {
  final _formKey = GlobalKey<FormState>();
  late final Map<String, TextEditingController> _controllers;
  late final Map<String, String?> _choices;
  late final List<_RecipeIngredientInput> _ingredients;
  late final List<_PricePartInput> _priceParts;
  late final List<_OrderLineInput> _orderLines;
  final Map<String, double> _orderOriginalPrices = {};
  String? _imageData;
  bool _saving = false;
  double _orderUnitPrice = 0;
  String? _orderPriceError;
  String _purchaseUnit = '';
  bool _updatingPurchasePaid = false;
  Map<String, Object?>? _selectedProductionProduct;
  late final Future<List<String>> _dividendParticipants =
      _loadDividendParticipants();

  @override
  void initState() {
    super.initState();
    _controllers = {
      for (final field in widget.spec.fields)
        if (field.kind != InputKind.choice &&
            field.kind != InputKind.recipe &&
            field.kind != InputKind.orderItems &&
            field.kind != InputKind.priceBreakdown)
          field.key: TextEditingController(
            text: _initialText(field, widget.record?[field.key]),
          ),
    };
    _choices = {
      for (final field in widget.spec.fields)
        if (field.kind == InputKind.choice)
          field.key:
              (widget.record?[field.key] as String?) ?? field.initialValue,
    };
    _imageData = widget.record?['imageData'] as String?;
    _purchaseUnit = widget.record?['unit'] as String? ?? '';
    _ingredients = _readRecipe(widget.record?['recipe']);
    _priceParts = _readPriceBreakdown();
    _orderLines = _readOrderLines();
    if (widget.spec.id == 'orders') {
      for (final line in _orderLines) {
        _orderOriginalPrices[line.name.text.toLowerCase()] = line.unitPrice;
        _listenToOrderLine(line);
      }
      _orderUnitPrice = _orderAveragePrice;
    }
    if (widget.spec.id == 'products') {
      _controllers['sellingPrice']?.addListener(_refreshPriceBreakdown);
    }
    if (widget.spec.id == 'production') {
      unawaited(_loadExistingProductionProduct());
    }
    if (widget.spec.id == 'purchases') {
      _controllers['quantity']?.addListener(_refreshPurchasePaid);
      _controllers['unitCost']?.addListener(_refreshPurchasePaid);
    }
  }

  void _listenToOrderLine(_OrderLineInput line) {
    line.name.addListener(() => _refreshOrderLinePrice(line));
    line.quantity.addListener(_refreshOrderAmount);
  }

  void _addOrderLine() {
    final line = _OrderLineInput();
    _listenToOrderLine(line);
    setState(() => _orderLines.add(line));
  }

  List<_OrderLineInput> _readOrderLines() {
    final raw = widget.record?['items'];
    if (raw is List && raw.isNotEmpty) {
      return [
        for (final entry in raw)
          if (entry is Map)
            _OrderLineInput(
              name: entry['productName']?.toString() ?? '',
              quantity: '${entry['quantity'] ?? ''}',
              unitPrice: _number(entry['unitPrice']),
            ),
      ];
    }
    final name = (widget.record?['productName'] as String? ?? '').trim();
    if (name.isEmpty) return [_OrderLineInput()];
    return [
      _OrderLineInput(
        name: name,
        quantity: '${widget.record?['quantity'] ?? ''}',
        unitPrice: _number(widget.record?['unitPrice']),
      ),
    ];
  }

  Future<void> _refreshOrderLinePrice(_OrderLineInput line) async {
    final name = line.name.text.trim();
    final original = _orderOriginalPrices[name.toLowerCase()];
    if (original != null && line.unitPrice == original) {
      if (mounted) setState(() => _orderUnitPrice = _orderAveragePrice);
      return;
    }
    final revision = ++line.revision;
    try {
      final price = name.isEmpty
          ? 0.0
          : await widget.repository.sellingPriceForProduct(name);
      if (!mounted || revision != line.revision) return;
      setState(() {
        line.unitPrice = price;
        _orderPriceError = null;
        _orderUnitPrice = _orderAveragePrice;
      });
    } catch (error) {
      if (!mounted || revision != line.revision) return;
      setState(() {
        line.unitPrice = 0;
        _orderPriceError = 'No se pudo leer el precio de venta: $error';
      });
    }
  }

  void _refreshPriceBreakdown() {
    if (mounted) setState(() {});
  }

  Future<void> _loadExistingProductionProduct() async {
    final name = (widget.record?['productName'] as String? ?? '').trim();
    if (name.isEmpty) return;
    try {
      final product = await widget.repository.findByTitle('products', name);
      if (!mounted || product == null) return;
      setState(() {
        _selectedProductionProduct = product;
      });
    } catch (error) {
      if (!mounted) return;
      _showFormError('No se pudo cargar la receta: $error');
    }
  }

  Future<List<String>> _loadDividendParticipants() async {
    final configurations = await widget.repository.list('dividends');
    final shares = configurations.firstOrNull?['shares'];
    if (shares is! List) return const ['General'];
    final names =
        shares
            .whereType<Map>()
            .map((share) => (share['name'] as String? ?? '').trim())
            .where((name) => name.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    return ['General', ...names];
  }

  void _refreshOrderAmount() {
    if (mounted) setState(() => _orderUnitPrice = _orderAveragePrice);
  }

  double get _orderUnits => _orderLines.fold<double>(
    0,
    (sum, line) => sum + _number(line.quantity.text),
  );

  double get _orderAmount => _orderLines.fold<double>(
    0,
    (sum, line) => sum + _number(line.quantity.text) * line.unitPrice,
  );

  double get _orderAveragePrice =>
      _orderUnits > 0 ? _orderAmount / _orderUnits : 0;

  void _refreshPurchasePaid() {
    if (!mounted || _updatingPurchasePaid) return;
    final quantity = _number(_controllers['quantity']?.text);
    final unitCost = _number(_controllers['unitCost']?.text);
    final paid = _controllers['paidAmount'];
    if (paid == null) return;
    final total = quantity * unitCost;
    _updatingPurchasePaid = true;
    paid.text = _plainNumber(total);
    _updatingPurchasePaid = false;
    if (mounted) setState(() {});
  }

  List<_RecipeIngredientInput> _readRecipe(Object? value) {
    if (value is! String || value.isEmpty) return [];
    try {
      final decoded = jsonDecode(value);
      if (decoded is List) {
        final legacyYield = _number(widget.record?['yieldCount']);
        final divisor = legacyYield > 0 ? legacyYield : 1;
        return [
          for (final item in decoded)
            if (item is Map)
              _RecipeIngredientInput(
                name: item['name']?.toString() ?? '',
                quantity: _plainNumber(_number(item['quantity']) / divisor),
              ),
        ];
      }
    } on FormatException {
      return [];
    }
    return [];
  }

  List<_PricePartInput> _readPriceBreakdown() {
    final normalized = BusinessRepository.normalizePriceBreakdown(
      widget.record?['priceBreakdown'],
    );
    return [
      for (final component
          in normalized['components']! as List<Map<String, Object?>>)
        _PricePartInput(
          label: '${component['label']}',
          kind: '${component['kind']}',
          amount: '${component['amount']}',
          note: '${component['note']}',
        ),
    ];
  }

  String _initialText(FieldSpec field, Object? value) {
    if (value != null) return '$value';
    if (field.initialValue == ModuleCatalog.today) {
      return DateFormat('yyyy-MM-dd').format(DateTime.now());
    }
    return field.initialValue ?? '';
  }

  bool _isHiddenField(FieldSpec field) {
    if (widget.spec.id == 'products') {
      return field.key == 'minimum';
    }
    if (widget.spec.id == 'orders' &&
        ['productName', 'quantity'].contains(field.key)) {
      return true;
    }
    if (widget.spec.id == 'cash' &&
        field.key == 'dividendParticipant' &&
        _choices['type'] != 'Gasto') {
      return true;
    }
    return widget.spec.id == 'inventory' && field.key == 'quantity';
  }

  bool _isReadOnlyField(FieldSpec field) {
    // La cantidad de los insumos ya no se edita: se gestiona desde Compras y
    // Producción. El campo además está oculto en el formulario.
    return false;
  }

  @override
  void dispose() {
    if (widget.spec.id == 'products') {
      _controllers['sellingPrice']?.removeListener(_refreshPriceBreakdown);
    }
    if (widget.spec.id == 'purchases') {
      _controllers['quantity']?.removeListener(_refreshPurchasePaid);
      _controllers['unitCost']?.removeListener(_refreshPurchasePaid);
    }
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    for (final ingredient in _ingredients) {
      ingredient.dispose();
    }
    for (final line in _orderLines) {
      line.dispose();
    }
    for (final part in _priceParts) {
      part.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    if (widget.spec.id == 'orders') {
      for (final line in _orderLines) {
        await _refreshOrderLinePrice(line);
      }
      if (!mounted) return;
      if (_orderLines.isEmpty ||
          _orderLines.any(
            (line) =>
                line.name.text.trim().isEmpty ||
                _number(line.quantity.text) <= 0 ||
                line.unitPrice <= 0,
          )) {
        setState(() => _saving = false);
        _showFormError(
          _orderPriceError ??
              'Añade productos con cantidad y precio de venta válidos.',
        );
        return;
      }
      if (_orderAmount <= 0) {
        setState(() => _saving = false);
        _showFormError('El importe del pedido debe ser mayor que cero.');
        return;
      }
    }
    final values = <String, Object?>{};
    if (widget.spec.id == 'products') {
      values['productType'] = 'elaborado';
    }
    for (final field in widget.spec.fields) {
      if (widget.spec.id == 'cash' &&
          field.key == 'dividendParticipant' &&
          _choices['type'] != 'Gasto') {
        values[field.key] = '';
        continue;
      }
      if (field.kind == InputKind.orderItems) {
        continue;
      } else if (field.kind == InputKind.choice) {
        values[field.key] = _choices[field.key] ?? '';
      } else if (field.kind == InputKind.priceBreakdown) {
        values[field.key] = {
          'version': 1,
          'currency': 'CUP',
          'mode': 'manual',
          'components': [
            for (final part in _priceParts)
              {
                'id': part.id,
                'label': part.label.text.trim(),
                'kind': part.kind,
                'refName': part.label.text.trim(),
                'quantity': 1,
                'unit': 'unidad',
                'amount':
                    double.tryParse(
                      part.amount.text.trim().replaceAll(',', '.'),
                    ) ??
                    0,
                'note': part.note.text.trim(),
              },
          ],
        };
      } else if (field.kind == InputKind.recipe) {
        if (_ingredients.isEmpty ||
            _ingredients.any(
              (item) =>
                  item.name.text.trim().isEmpty ||
                  (double.tryParse(
                            item.quantity.text.trim().replaceAll(',', '.'),
                          ) ??
                          0) <=
                      0,
            )) {
          setState(() => _saving = false);
          _showFormError(
            'Añade ingredientes con nombre y una cantidad mayor que cero.',
          );
          return;
        }
        values[field.key] = jsonEncode([
          for (final ingredient in _ingredients)
            {
              'name': ingredient.name.text.trim(),
              'quantity': double.parse(
                ingredient.quantity.text.trim().replaceAll(',', '.'),
              ),
            },
        ]);
      } else {
        final text = _controllers[field.key]!.text.trim();
        if (widget.spec.id == 'production' &&
            field.key == 'minimum' &&
            text.isEmpty) {
          // Si no se indica un mínimo, se conserva el que ya tenía el
          // producto terminado en lugar de borrarlo.
          continue;
        }
        if (field.kind == InputKind.number) {
          if (text.isEmpty) {
            values[field.key] = 0.0;
          } else {
            final number = double.tryParse(text.replaceAll(',', '.'));
            if (number == null || !number.isFinite) {
              setState(() => _saving = false);
              _showFormError('Introduce un número válido en ${field.label}.');
              return;
            }
            if (widget.spec.id == 'cash' &&
                field.key == 'amount' &&
                number <= 0) {
              setState(() => _saving = false);
              _showFormError(
                'El importe debe ser mayor que cero y sin signo; '
                'selecciona Ingreso o Gasto para indicar el sentido.',
              );
              return;
            }
            values[field.key] = number;
          }
        } else {
          values[field.key] = text;
        }
      }
    }
    if (widget.spec.id == 'orders') {
      final lines = [
        for (final line in _orderLines)
          {
            'productName': line.name.text.trim(),
            'quantity': _number(line.quantity.text),
            'unitPrice': line.unitPrice,
            'lineTotal': _number(line.quantity.text) * line.unitPrice,
          },
      ];
      values
        ..['items'] = lines
        ..['productName'] = (lines.first['productName'] as String?) ?? ''
        ..['quantity'] = _orderUnits
        ..['unitPrice'] = _orderAveragePrice
        ..['paidAmount'] = _number(widget.record?['paidAmount']);
    }
    if (widget.spec.id == 'purchases') {
      values['unit'] = _purchaseUnit;
    }
    if (_imageData != null) {
      values['imageData'] = _imageData;
    } else if (widget.record?['imageData'] != null) {
      values['imageData'] = widget.record!['imageData'];
    }
    if (widget.record?['orderId'] != null) {
      values['orderId'] = widget.record!['orderId'];
    }
    Navigator.of(context).pop(values);
  }

  Future<void> _selectImage() async {
    try {
      final selected = await FilePicker.pickFile(type: FileType.image);
      if (selected == null) return;
      final extension = p.extension(selected.name).toLowerCase();
      if (!['.jpg', '.jpeg', '.png', '.webp'].contains(extension)) {
        throw const FormatException('Selecciona una imagen JPG, PNG o WebP.');
      }
      final bytes = await selected.readAsBytes();
      if (bytes.length > 8 * 1024 * 1024) {
        throw const FormatException('La imagen no puede superar 8 MB.');
      }
      if (!mounted) return;
      setState(() => _imageData = base64Encode(bytes));
    } catch (error) {
      if (!mounted) return;
      _showFormError('No se pudo cargar la imagen: $error');
    }
  }

  void _showFormError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: AppColors.danger),
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      20,
      14,
      20,
      MediaQuery.viewInsetsOf(context).bottom + 18,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 42,
          height: 4,
          decoration: BoxDecoration(
            color: AppColors.muted,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          widget.record == null
              ? 'Nuevo registro · ${widget.spec.title}'
              : 'Editar · ${widget.spec.title}',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 12),
        Flexible(
          child: Form(
            key: _formKey,
            child: ListView(
              shrinkWrap: true,
              children: [
                if ([
                  'inventory',
                  'finished_products',
                  'products',
                ].contains(widget.spec.id)) ...[
                  _ProductImagePicker(
                    imageData: _imageData,
                    onPick: _selectImage,
                    label: widget.spec.id == 'inventory'
                        ? 'Foto del insumo'
                        : 'Foto del producto',
                  ),
                  const SizedBox(height: 12),
                ],
                for (final field in widget.spec.fields)
                  if (!_isHiddenField(field)) ...[
                    _buildField(field),
                    if (widget.spec.id == 'production' &&
                        field.key == 'productName')
                      _productionPreview(),
                    SizedBox(height: widget.spec.id == 'products' ? 16 : 12),
                  ],
                if (widget.spec.id == 'inventory') ...[
                  const Card(
                    child: ListTile(
                      leading: Icon(Icons.info_outline, color: AppColors.gold),
                      title: Text('Existencia automática'),
                      subtitle: Text(
                        'La cantidad disponible no se escribe aquí. Se suma '
                        'desde Compras y se descuenta cuando Producción usa '
                        'el insumo. Toca el insumo en la lista para ver su '
                        'existencia actual.',
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (widget.spec.id == 'purchases') ...[
                  Card(
                    color: AppColors.elevated,
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Total calculado automáticamente',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: 8),
                          _PreviewLine(
                            label: 'Cantidad comprada',
                            value: _quantity(
                              _number(_controllers['quantity']?.text),
                            ).toString(),
                          ),
                          _PreviewLine(
                            label: 'Costo por unidad',
                            value: _money(
                              _number(_controllers['unitCost']?.text),
                            ),
                          ),
                          _PreviewLine(
                            label: 'Total de la compra',
                            value: _money(
                              _number(_controllers['quantity']?.text) *
                                  _number(_controllers['unitCost']?.text),
                            ),
                            bold: true,
                          ),
                          const Padding(
                            padding: EdgeInsets.only(top: 8),
                            child: Text(
                              'El importe pagado se calcula como cantidad × costo unitario. Puedes ajustarlo manualmente si pagaste menos o más.',
                              style: TextStyle(
                                color: AppColors.muted,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (widget.spec.id == 'orders') ...[
                  Card(
                    color: AppColors.elevated,
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Importe calculado automáticamente',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: 8),
                          for (final line in _orderLines)
                            _PreviewLine(
                              label:
                                  '${_quantity(_number(line.quantity.text))} × '
                                  '${line.name.text.isEmpty ? 'Producto' : line.name.text}',
                              value:
                                  '${_money(line.unitPrice)} = ${_money(_number(line.quantity.text) * line.unitPrice)}',
                            ),
                          _PreviewLine(
                            label: 'Precio promedio por unidad',
                            value: _money(_orderUnitPrice),
                          ),
                          _PreviewLine(
                            label: 'Total del pedido',
                            value: _money(_orderAmount),
                            bold: true,
                          ),
                          if (widget.record != null) ...[
                            _PreviewLine(
                              label: 'Abonado registrado',
                              value: _money(widget.record?['paidAmount']),
                            ),
                            _PreviewLine(
                              label: 'Saldo pendiente',
                              value: _money(
                                (_orderAmount -
                                        _number(widget.record?['paidAmount']))
                                    .clamp(0, double.infinity),
                              ),
                            ),
                            const Padding(
                              padding: EdgeInsets.only(top: 8),
                              child: Text(
                                'Los abonos se registran con el botón de pago del pedido para que también queden asentados en finanzas.',
                                style: TextStyle(
                                  color: AppColors.muted,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                          if (_orderUnitPrice <= 0)
                            const Padding(
                              padding: EdgeInsets.only(top: 8),
                              child: Text(
                                'No se encontró el precio de venta en la receta del producto.',
                                style: TextStyle(
                                  color: AppColors.danger,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          const Padding(
                            padding: EdgeInsets.only(top: 8),
                            child: Text(
                              'El costo de la receta es interno; el cliente paga el precio de venta × cantidad.',
                              style: TextStyle(
                                color: AppColors.muted,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          if (_orderPriceError != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(
                                _orderPriceError!,
                                style: const TextStyle(
                                  color: AppColors.danger,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
              ],
            ),
          ),
        ),
        ElevatedButton(
          onPressed: _saving ? null : _save,
          child: Text(widget.record == null ? 'Guardar' : 'Guardar cambios'),
        ),
      ],
    ),
  );

  Widget _buildField(FieldSpec field) {
    if (field.kind == InputKind.orderItems) {
      return _OrderItemsEditor(
        lines: _orderLines,
        repository: widget.repository,
        onChanged: () => setState(() => _orderUnitPrice = _orderAveragePrice),
        onAdd: _addOrderLine,
        onRemove: (line) => setState(() {
          _orderLines.remove(line);
          line.dispose();
        }),
      );
    }
    if (field.kind == InputKind.priceBreakdown) {
      return _PriceBreakdownEditor(
        parts: _priceParts,
        expectedTotal: _number(_controllers['sellingPrice']?.text),
        onChanged: () => setState(() {}),
        onAdd: () => setState(() => _priceParts.add(_PricePartInput())),
        onRemove: (part) => setState(() {
          _priceParts.remove(part);
          part.dispose();
        }),
      );
    }
    if (field.kind == InputKind.recipe) {
      return _RecipeEditor(
        ingredients: _ingredients,
        repository: widget.repository,
        onChanged: () => setState(() {}),
        onAdd: () => setState(() => _ingredients.add(_RecipeIngredientInput())),
        onRemove: (ingredient) => setState(() {
          _ingredients.remove(ingredient);
          ingredient.dispose();
        }),
      );
    }
    if (field.kind == InputKind.choice) {
      if (widget.spec.id == 'cash' && field.key == 'dividendParticipant') {
        return FutureBuilder<List<String>>(
          future: _dividendParticipants,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Text(
                'No se pudieron cargar los participantes: ${snapshot.error}',
                style: const TextStyle(color: AppColors.danger),
              );
            }
            if (!snapshot.hasData) {
              return const LinearProgressIndicator();
            }
            final options = [...snapshot.data!];
            final selected = _choices[field.key];
            if (selected != null && !options.contains(selected)) {
              options.add(selected);
            }
            return DropdownButtonFormField<String>(
              initialValue: options.contains(selected) ? selected : 'General',
              decoration: InputDecoration(labelText: field.label),
              items: options
                  .map(
                    (name) => DropdownMenuItem(value: name, child: Text(name)),
                  )
                  .toList(),
              onChanged: (value) => setState(() => _choices[field.key] = value),
            );
          },
        );
      }
      final options =
          widget.spec.id == 'orders' &&
              field.key == 'status' &&
              widget.record == null
          ? field.options.where((value) => value != 'Entregado').toList()
          : field.options;
      return DropdownButtonFormField<String>(
        initialValue: options.contains(_choices[field.key])
            ? _choices[field.key]
            : null,
        decoration: InputDecoration(
          labelText: field.label,
          hintText: options.isEmpty ? 'Sin opciones' : null,
        ),
        items: options
            .map((value) => DropdownMenuItem(value: value, child: Text(value)))
            .toList(),
        onChanged: options.isEmpty
            ? null
            : (value) => setState(() => _choices[field.key] = value),
        validator: field.required
            ? (value) => value == null || value.isEmpty
                  ? options.isEmpty
                        ? 'No hay opciones disponibles'
                        : 'Selecciona una opción'
                  : null
            : null,
      );
    }
    // Dropdowns dinámicos para campos que referencian datos existentes
    if (widget.spec.id == 'production' && field.key == 'productName') {
      final ctrl = _controllers[field.key];
      if (ctrl == null) return const SizedBox.shrink();
      return _ProductDropdown(
        repository: widget.repository,
        sourceTable: 'products',
        field: field,
        controller: ctrl,
        onSelected: (product) => setState(() {
          _selectedProductionProduct = product;
        }),
      );
    }
    if (widget.spec.id == 'orders' && field.key == 'productName') {
      final ctrl = _controllers[field.key];
      if (ctrl == null) return const SizedBox.shrink();
      return _ProductDropdown(
        repository: widget.repository,
        sourceTable: 'finished_products',
        field: field,
        controller: ctrl,
      );
    }
    if (widget.spec.id == 'purchases' && field.key == 'itemName') {
      final ctrl = _controllers[field.key];
      if (ctrl == null) return const SizedBox.shrink();
      return _ProductDropdown(
        repository: widget.repository,
        sourceTable: 'inventory',
        field: field,
        controller: ctrl,
        onSelected: (item) {
          _purchaseUnit = item['unit'] as String? ?? '';
          final cost = _number(item['unitCost']);
          _controllers['unitCost']?.text = '$cost';
          setState(() {});
        },
      );
    }
    final paymentManaged =
        widget.record != null &&
        widget.spec.id == 'orders' &&
        field.key == 'paidAmount';
    final balanceManaged =
        widget.record != null &&
        widget.spec.id == 'customers' &&
        field.key == 'balance';
    final linkedDeliveryField =
        widget.record?['orderId'] is String &&
        widget.spec.id == 'delivery' &&
        [
          'customerName',
          'productName',
          'quantity',
          'amount',
        ].contains(field.key);
    final legacyProductionField =
        widget.record != null &&
        widget.spec.id == 'production' &&
        widget.record?['consumption'] is! List &&
        ['productName', 'quantity', 'defective', 'lost'].contains(field.key);
    final fieldReadOnly = _isReadOnlyField(field);
    final readOnly =
        paymentManaged ||
        balanceManaged ||
        linkedDeliveryField ||
        legacyProductionField ||
        fieldReadOnly;
    return TextFormField(
      controller: _controllers[field.key],
      readOnly: readOnly,
      keyboardType: field.kind == InputKind.number
          ? const TextInputType.numberWithOptions(decimal: true)
          : TextInputType.text,
      minLines: field.kind == InputKind.longText ? 3 : 1,
      maxLines: field.kind == InputKind.longText ? 6 : 1,
      decoration: InputDecoration(
        labelText: field.label,
        hintText: field.hint,
        helperText: paymentManaged
            ? 'Registra los abonos desde el botón de pago del pedido.'
            : fieldReadOnly &&
                  widget.spec.id == 'inventory' &&
                  field.key == 'quantity'
            ? 'La cantidad se actualiza automáticamente desde Compras y Producción.'
            : widget.spec.id == 'purchases' && field.key == 'paidAmount'
            ? 'Se calcula automáticamente: cantidad × costo unitario. Puedes ajustarlo.'
            : widget.spec.id == 'purchases' && field.key == 'unitCost'
            ? _purchaseUnit.isEmpty
                  ? 'Selecciona un insumo para cargar su costo actual; puedes modificarlo.'
                  : 'Unidad: $_purchaseUnit. Costo cargado desde el inventario; puedes modificarlo.'
            : balanceManaged
            ? 'El saldo se actualiza al crear pedidos y registrar pagos.'
            : linkedDeliveryField
            ? 'Este dato pertenece al pedido relacionado.'
            : legacyProductionField
            ? 'No se puede cambiar porque este registro no guarda el consumo original.'
            : null,
        alignLabelWithHint: field.kind == InputKind.longText,
      ),
      onChanged: widget.spec.id == 'production' && field.key == 'quantity'
          ? (_) => setState(() {})
          : null,
      validator: (value) {
        final text = value?.trim() ?? '';
        if (field.required && text.isEmpty) return 'Este campo es obligatorio';
        if (field.kind == InputKind.number && text.isNotEmpty) {
          final number = double.tryParse(text.replaceAll(',', '.'));
          if (number == null || !number.isFinite || number < 0) {
            return 'Introduce un número igual o mayor que cero';
          }
        }
        return null;
      },
    );
  }

  Widget _productionPreview() {
    final product = _selectedProductionProduct;
    if (product == null) {
      return const Padding(
        padding: EdgeInsets.only(bottom: 12),
        child: Text(
          'Selecciona una receta para calcular la producción y los insumos.',
          style: TextStyle(color: AppColors.muted),
        ),
      );
    }
    final quantity = _number(_controllers['quantity']?.text);
    final legacyYield = _number(product['yieldCount']);
    final divisor = legacyYield > 0 ? legacyYield : 1;
    final recipeText = product['recipe'] as String? ?? '';
    List<dynamic> recipe = const [];
    if (recipeText.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(recipeText);
        if (decoded is List) recipe = decoded;
      } on FormatException {
        recipe = const [];
      }
    }
    final ingredients = recipe.whereType<Map>().where((entry) {
      return (entry['name'] as String? ?? '').trim().isNotEmpty &&
          _number(entry['quantity']) > 0;
    });
    return Card(
      color: AppColors.elevated,
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Cálculo de la producción',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
            _PreviewLine(
              label: 'Cantidad producida',
              value: '${_quantity(quantity)} unidades',
              bold: true,
            ),
            if (ingredients.isNotEmpty) ...[
              const Divider(),
              const Text('Consumo calculado de insumos'),
              for (final ingredient in ingredients)
                _PreviewLine(
                  label: '${ingredient['name']}',
                  value: _quantity(
                    _number(ingredient['quantity']) / divisor * quantity,
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PricePartInput {
  _PricePartInput({
    String label = '',
    this.kind = 'producto',
    String amount = '',
    String note = '',
  }) : label = TextEditingController(text: label),
       amount = TextEditingController(text: amount),
       note = TextEditingController(text: note);

  final String id = DateTime.now().microsecondsSinceEpoch.toString();
  final TextEditingController label;
  String kind;
  final TextEditingController amount;
  final TextEditingController note;

  void dispose() {
    label.dispose();
    amount.dispose();
    note.dispose();
  }
}

class _PriceBreakdownEditor extends StatelessWidget {
  const _PriceBreakdownEditor({
    required this.parts,
    required this.expectedTotal,
    required this.onChanged,
    required this.onAdd,
    required this.onRemove,
  });

  final List<_PricePartInput> parts;
  final double expectedTotal;
  final VoidCallback onChanged;
  final VoidCallback onAdd;
  final ValueChanged<_PricePartInput> onRemove;

  @override
  Widget build(BuildContext context) {
    final sum = parts.fold<double>(
      0,
      (total, part) =>
          total + (double.tryParse(part.amount.text.replaceAll(',', '.')) ?? 0),
    );
    final difference = expectedTotal - sum;
    final balanced = expectedTotal <= 0 || difference.abs() <= 0.01;
    const kinds = ['producto', 'extra', 'insumo', 'mano de obra', 'otro'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Desglose del precio',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        const Text(
          'Divide el precio de venta entre sus partes (por ejemplo, panqueque y merengue). '
          'Es una justificación comercial y no cambia la receta.',
          style: TextStyle(color: AppColors.muted),
        ),
        const SizedBox(height: 10),
        for (final part in parts) ...[
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextFormField(
                  controller: part.label,
                  decoration: const InputDecoration(
                    labelText: 'Concepto',
                    hintText: 'Ej.: producto, relleno o mano de obra',
                  ),
                  onChanged: (_) => onChanged(),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: DropdownButtonFormField<String>(
                  initialValue: part.kind,
                  decoration: const InputDecoration(labelText: 'Tipo'),
                  items: [
                    for (final kind in kinds)
                      DropdownMenuItem(value: kind, child: Text(kind)),
                  ],
                  onChanged: (value) {
                    part.kind = value ?? 'otro';
                    onChanged();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: TextFormField(
                  controller: part.amount,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(labelText: 'Importe (CUP)'),
                  onChanged: (_) => onChanged(),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 3,
                child: TextFormField(
                  controller: part.note,
                  decoration: const InputDecoration(
                    labelText: 'Nota (opcional)',
                  ),
                  onChanged: (_) => onChanged(),
                ),
              ),
              IconButton(
                tooltip: 'Quitar parte',
                onPressed: () => onRemove(part),
                icon: const Icon(
                  Icons.remove_circle_outline,
                  color: AppColors.danger,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        OutlinedButton.icon(
          onPressed: onAdd,
          icon: const Icon(Icons.add),
          label: const Text('Añadir parte del precio'),
        ),
        const SizedBox(height: 8),
        Text(
          'Suma: ${_money(sum)}  •  Precio: ${_money(expectedTotal)}  •  Diferencia: ${_money(difference)}',
          style: TextStyle(
            color: balanced ? AppColors.muted : AppColors.danger,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (!balanced)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'La suma no coincide con el precio de venta. Puedes guardar igual, pero conviene ajustarla.',
              style: TextStyle(color: AppColors.danger, fontSize: 12),
            ),
          ),
      ],
    );
  }
}

class _RecipeIngredientInput {
  _RecipeIngredientInput({String name = '', String quantity = ''})
    : name = TextEditingController(text: name),
      quantity = TextEditingController(text: quantity);

  final TextEditingController name;
  final TextEditingController quantity;

  void dispose() {
    name.dispose();
    quantity.dispose();
  }
}

class _OrderLineInput {
  _OrderLineInput({String name = '', String quantity = '1', this.unitPrice = 0})
    : name = TextEditingController(text: name),
      quantity = TextEditingController(text: quantity);

  final TextEditingController name;
  final TextEditingController quantity;
  double unitPrice;
  int revision = 0;

  void dispose() {
    name.dispose();
    quantity.dispose();
  }
}

class _OrderItemsEditor extends StatefulWidget {
  const _OrderItemsEditor({
    required this.lines,
    required this.repository,
    required this.onChanged,
    required this.onAdd,
    required this.onRemove,
  });

  final List<_OrderLineInput> lines;
  final BusinessRepository repository;
  final VoidCallback onChanged;
  final VoidCallback onAdd;
  final ValueChanged<_OrderLineInput> onRemove;

  @override
  State<_OrderItemsEditor> createState() => _OrderItemsEditorState();
}

class _OrderItemsEditorState extends State<_OrderItemsEditor> {
  late final Future<List<Map<String, Object?>>> _products = widget.repository
      .list('finished_products');

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, Object?>>>(
      future: _products,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Text(
            'No se pudieron cargar los productos terminados: ${snapshot.error}',
            style: const TextStyle(color: AppColors.danger),
          );
        }
        final names =
            (snapshot.data ?? const <Map<String, Object?>>[])
                .map((item) => item['name'] as String? ?? '')
                .where((name) => name.isNotEmpty)
                .toSet()
                .toList()
              ..sort();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Productos del pedido',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            const Text(
              'Añade cada producto con su cantidad. El precio se toma del producto terminado.',
              style: TextStyle(color: AppColors.muted),
            ),
            const SizedBox(height: 10),
            for (final line in widget.lines) ...[
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      key: ValueKey('${line.hashCode}:${line.name.text}'),
                      initialValue: names.contains(line.name.text)
                          ? line.name.text
                          : null,
                      decoration: InputDecoration(
                        labelText: 'Producto',
                        hintText: names.isEmpty
                            ? snapshot.connectionState == ConnectionState.done
                                  ? 'Sin productos'
                                  : 'Cargando...'
                            : null,
                      ),
                      items: [
                        for (final name in names)
                          DropdownMenuItem(
                            value: name,
                            child: Text(name, overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: names.isEmpty
                          ? null
                          : (value) {
                              line.name.text = value ?? '';
                              widget.onChanged();
                            },
                      validator: (_) {
                        if (names.isEmpty) {
                          return 'Registra primero un producto terminado';
                        }
                        if (!names.contains(line.name.text.trim())) {
                          return 'Selecciona un producto registrado';
                        }
                        return null;
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 80,
                    child: TextFormField(
                      controller: line.quantity,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(labelText: 'Cant.'),
                      onChanged: (_) => widget.onChanged(),
                      validator: (value) {
                        final quantity = double.tryParse(
                          (value ?? '').trim().replaceAll(',', '.'),
                        );
                        return quantity == null ||
                                !quantity.isFinite ||
                                quantity <= 0
                            ? 'Usa > 0'
                            : null;
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text(_money(line.unitPrice)),
                  ),
                  IconButton(
                    tooltip: 'Quitar producto',
                    onPressed: () => widget.onRemove(line),
                    icon: const Icon(
                      Icons.remove_circle_outline,
                      color: AppColors.danger,
                    ),
                  ),
                ],
              ),
              if (names.isEmpty &&
                  snapshot.connectionState == ConnectionState.done)
                const Padding(
                  padding: EdgeInsets.only(top: 4, right: 46),
                  child: Text(
                    'Registra primero una producción para añadir el producto al pedido.',
                    style: TextStyle(color: AppColors.muted, fontSize: 12),
                  ),
                ),
              const SizedBox(height: 12),
            ],
            OutlinedButton.icon(
              onPressed: widget.onAdd,
              icon: const Icon(Icons.add),
              label: const Text('Añadir producto'),
            ),
          ],
        );
      },
    );
  }
}

class _RecipeEditor extends StatefulWidget {
  const _RecipeEditor({
    required this.ingredients,
    required this.repository,
    required this.onChanged,
    required this.onAdd,
    required this.onRemove,
  });

  final List<_RecipeIngredientInput> ingredients;
  final BusinessRepository repository;
  final VoidCallback onChanged;
  final VoidCallback onAdd;
  final ValueChanged<_RecipeIngredientInput> onRemove;

  @override
  State<_RecipeEditor> createState() => _RecipeEditorState();
}

class _RecipeEditorState extends State<_RecipeEditor> {
  late final Future<List<Map<String, Object?>>> _inventory = widget.repository
      .list('inventory');

  @override
  Widget build(
    BuildContext context,
  ) => FutureBuilder<List<Map<String, Object?>>>(
    future: _inventory,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Text(
          'No se pudo cargar el inventario: ${snapshot.error}',
          style: const TextStyle(color: AppColors.danger),
        );
      }
      final items = snapshot.data ?? const <Map<String, Object?>>[];
      final names =
          items
              .map((item) => item['name'] as String? ?? '')
              .where((name) => name.isNotEmpty)
              .toSet()
              .toList()
            ..sort();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Ingredientes de la receta',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          const Text(
            'Indica la cantidad de cada ingrediente necesaria para una unidad.',
            style: TextStyle(color: AppColors.muted),
          ),
          const SizedBox(height: 10),
          for (final ingredient in widget.ingredients) ...[
            Row(
              children: [
                Expanded(
                  child: names.isEmpty
                      ? TextFormField(
                          controller: ingredient.name,
                          decoration: const InputDecoration(
                            labelText: 'Nombre del ingrediente',
                          ),
                          onChanged: (_) => widget.onChanged(),
                          validator: _requiredIngredientName,
                        )
                      : DropdownButtonFormField<String>(
                          key: ValueKey(
                            '${ingredient.hashCode}:${ingredient.name.text}',
                          ),
                          initialValue: names.contains(ingredient.name.text)
                              ? ingredient.name.text
                              : ingredient.name.text.isEmpty
                              ? null
                              : '__other__',
                          decoration: const InputDecoration(
                            labelText: 'Ingrediente',
                          ),
                          items: [
                            for (final name in names)
                              DropdownMenuItem(
                                value: name,
                                child: Text(
                                  '$name · ${items.firstWhere((item) => item['name'] == name)['unit'] ?? ''}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            const DropdownMenuItem(
                              value: '__other__',
                              child: Text('Otro ingrediente'),
                            ),
                          ],
                          onChanged: (value) {
                            ingredient.name.text = value == '__other__'
                                ? ''
                                : value ?? '';
                            widget.onChanged();
                          },
                          validator: (_) => ingredient.name.text.trim().isEmpty
                              ? 'Selecciona un ingrediente'
                              : null,
                        ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 90,
                  child: TextFormField(
                    controller: ingredient.quantity,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(labelText: 'Cantidad'),
                    onChanged: (_) => widget.onChanged(),
                    validator: (value) {
                      final quantity = double.tryParse(
                        (value ?? '').trim().replaceAll(',', '.'),
                      );
                      return quantity == null ||
                              !quantity.isFinite ||
                              quantity <= 0
                          ? 'Usa > 0'
                          : null;
                    },
                  ),
                ),
                IconButton(
                  tooltip: 'Quitar ingrediente',
                  onPressed: () => widget.onRemove(ingredient),
                  icon: const Icon(
                    Icons.remove_circle_outline,
                    color: AppColors.danger,
                  ),
                ),
              ],
            ),
            if (names.isNotEmpty && ingredient.name.text.isEmpty)
              Padding(
                padding: const EdgeInsets.only(right: 46),
                child: TextFormField(
                  controller: ingredient.name,
                  decoration: const InputDecoration(
                    labelText: 'Nombre del otro ingrediente',
                  ),
                  onChanged: (_) => widget.onChanged(),
                  validator: _requiredIngredientName,
                ),
              ),
            const SizedBox(height: 12),
          ],
          OutlinedButton.icon(
            onPressed: widget.onAdd,
            icon: const Icon(Icons.add),
            label: const Text('Añadir ingrediente'),
          ),
          if (names.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                'Todavía no hay insumos. Puedes escribir el ingrediente y registrarlo luego en Inventario.',
                style: TextStyle(color: AppColors.muted),
              ),
            ),
        ],
      );
    },
  );
}

String? _requiredIngredientName(String? value) =>
    (value?.trim().isEmpty ?? true) ? 'Indica el ingrediente' : null;

class _ProductImagePicker extends StatelessWidget {
  const _ProductImagePicker({
    required this.imageData,
    required this.onPick,
    required this.label,
  });

  final String? imageData;
  final VoidCallback onPick;
  final String label;

  @override
  Widget build(BuildContext context) {
    final bytes = _imageBytes(imageData);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: bytes == null
                  ? Container(
                      width: 82,
                      height: 72,
                      color: AppColors.surface,
                      child: const Icon(
                        Icons.image_outlined,
                        color: AppColors.gold,
                      ),
                    )
                  : Image.memory(
                      bytes,
                      width: 82,
                      height: 72,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        width: 82,
                        height: 72,
                        color: AppColors.surface,
                        child: const Icon(
                          Icons.broken_image_outlined,
                          color: AppColors.muted,
                        ),
                      ),
                    ),
            ),
            const SizedBox(width: 12),
            OutlinedButton.icon(
              onPressed: onPick,
              icon: const Icon(Icons.photo_library_outlined),
              label: Text(bytes == null ? 'Elegir imagen' : 'Cambiar imagen'),
            ),
          ],
        ),
      ],
    );
  }
}

class _DetailLine extends StatelessWidget {
  const _DetailLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(child: Text(label)),
        const SizedBox(width: 12),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
      ],
    ),
  );
}

class _PreviewLine extends StatelessWidget {
  const _PreviewLine({
    required this.label,
    required this.value,
    this.bold = false,
  });

  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(child: Text(label)),
        Text(
          value,
          style: TextStyle(
            color: bold ? AppColors.goldLight : null,
            fontWeight: bold ? FontWeight.bold : FontWeight.w600,
          ),
        ),
      ],
    ),
  );
}

class _EmptyModule extends StatelessWidget {
  const _EmptyModule({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.inbox_outlined, size: 56, color: AppColors.gold),
            const SizedBox(height: 12),
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.muted),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ProductDropdown extends StatefulWidget {
  const _ProductDropdown({
    required this.repository,
    required this.sourceTable,
    required this.field,
    required this.controller,
    this.onSelected,
  });

  final BusinessRepository repository;
  final String sourceTable;
  final FieldSpec field;
  final TextEditingController controller;
  final ValueChanged<Map<String, Object?>>? onSelected;

  @override
  State<_ProductDropdown> createState() => _ProductDropdownState();
}

class _ProductDropdownState extends State<_ProductDropdown> {
  late Future<List<Map<String, Object?>>> _items;

  String get _emptyItemsMessage {
    if (widget.field.key == 'productName' && widget.sourceTable == 'products') {
      return 'No hay recetas registradas. Ve a Recetas y costos para agregar primero.';
    }
    if (widget.field.key == 'productName' &&
        widget.sourceTable == 'finished_products') {
      return 'No hay productos terminados. Registra primero una producción para este producto.';
    }
    if (widget.field.key == 'itemName' && widget.sourceTable == 'inventory') {
      return 'No hay insumos registrados. Ve a Inventario para agregar primero.';
    }
    if (widget.field.key == 'customerName' &&
        widget.sourceTable == 'customers') {
      return 'No hay clientes registrados. Ve a Clientes para agregar primero.';
    }
    return 'No hay opciones registradas para seleccionar.';
  }

  @override
  void initState() {
    super.initState();
    _items = _loadItems();
  }

  Future<List<Map<String, Object?>>> _loadItems() =>
      widget.repository.list(widget.sourceTable);

  @override
  Widget build(BuildContext context) {
    final currentText = widget.controller.text;
    return FutureBuilder<List<Map<String, Object?>>>(
      future: _items,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Text(
            'No se pudieron cargar las opciones: ${snapshot.error}',
            style: const TextStyle(color: AppColors.danger),
          );
        }
        final records = snapshot.data ?? [];
        final items =
            records
                .map((record) => record['name'] as String? ?? '')
                .where((name) => name.isNotEmpty)
                .toSet()
                .toList()
              ..sort();
        if (items.isEmpty) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButtonFormField<String>(
                decoration: InputDecoration(
                  labelText: widget.field.label,
                  hintText: 'Sin opciones',
                ),
                items: const [],
                onChanged: null,
                validator: widget.field.required
                    ? (_) => _emptyItemsMessage
                    : null,
              ),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  _emptyItemsMessage,
                  style: const TextStyle(color: AppColors.danger, fontSize: 12),
                ),
              ),
            ],
          );
        }
        final selected = items.contains(currentText) ? currentText : null;
        return DropdownButtonFormField<String>(
          initialValue: selected,
          decoration: InputDecoration(
            labelText: widget.field.label,
            hintText: widget.field.hint,
          ),
          items: items
              .map((name) => DropdownMenuItem(value: name, child: Text(name)))
              .toList(),
          onChanged: (value) {
            widget.controller.text = value ?? '';
            if (value != null && widget.onSelected != null) {
              widget.onSelected!(
                records.firstWhere((record) => record['name'] == value),
              );
            }
          },
          validator: widget.field.required
              ? (v) => (v == null || v.isEmpty) ? 'Selecciona una opción' : null
              : null,
        );
      },
    );
  }
}

String _formatValue(Object value, InputKind kind) {
  if (kind == InputKind.number && value is num) {
    return NumberFormat('#,##0.##', 'es').format(value);
  }
  return value.toString();
}

double _number(Object? value) =>
    value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

String _plainNumber(double value) {
  if (!value.isFinite) return '0';
  final rounded = (value * 100).round() / 100;
  return rounded == rounded.roundToDouble()
      ? rounded.toStringAsFixed(0)
      : rounded.toStringAsFixed(2);
}

String _money(Object? value) =>
    '${NumberFormat('#,##0.00', 'es').format(value is num ? value : 0)} CUP';

String _quantity(double value) => NumberFormat('#,##0.##', 'es').format(value);

Uint8List? _imageBytes(Object? value) {
  if (value is! String || value.isEmpty) return null;
  try {
    return base64Decode(value);
  } on FormatException {
    return null;
  }
}

class _OrdersExportFilterDialog extends StatefulWidget {
  const _OrdersExportFilterDialog();

  @override
  State<_OrdersExportFilterDialog> createState() =>
      _OrdersExportFilterDialogState();
}

class _OrdersExportFilterDialogState extends State<_OrdersExportFilterDialog> {
  String _status = 'Todos';
  DateTimeRange? _dateRange;

  Future<void> _chooseDateRange() async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 5),
      initialDateRange: _dateRange,
    );
    if (range == null || !mounted) return;
    setState(() {
      _dateRange = DateTimeRange(
        start: DateTime(range.start.year, range.start.month, range.start.day),
        end: DateTime(range.end.year, range.end.month, range.end.day),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Exportar pedidos'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<String>(
            initialValue: _status,
            decoration: const InputDecoration(labelText: 'Filtrar por estado'),
            items: const [
              DropdownMenuItem(value: 'Todos', child: Text('Todos')),
              DropdownMenuItem(value: 'Pendientes', child: Text('Pendientes')),
              DropdownMenuItem(value: 'Preparado', child: Text('Preparado')),
              DropdownMenuItem(value: 'Entregado', child: Text('Entregado')),
              DropdownMenuItem(value: 'Cancelado', child: Text('Cancelado')),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _status = value);
            },
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _chooseDateRange,
            icon: const Icon(Icons.calendar_month),
            label: Text(
              _dateRange == null
                  ? 'Elegir fechas de entrega'
                  : '${DateFormat('dd/MM/yyyy').format(_dateRange!.start)} - '
                        '${DateFormat('dd/MM/yyyy').format(_dateRange!.end)}',
            ),
          ),
          if (_dateRange != null)
            TextButton.icon(
              onPressed: () => setState(() => _dateRange = null),
              icon: const Icon(Icons.filter_alt_off),
              label: const Text('Quitar filtro de fecha'),
            ),
          const SizedBox(height: 8),
          Text(
            'Elige un estado y, si quieres, un rango de fechas de entrega. Sin filtros se exportan todos los pedidos.',
            style: const TextStyle(color: AppColors.muted, fontSize: 11),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () {
            Navigator.of(context).pop({
              'status': _status,
              'from': _dateRange?.start,
              'to': _dateRange?.end,
            });
          },
          child: const Text('Exportar'),
        ),
      ],
    );
  }
}

class _PaymentDialog extends StatefulWidget {
  const _PaymentDialog({required this.total, required this.paid});
  final double total;
  final double paid;

  @override
  State<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<_PaymentDialog> {
  late final TextEditingController _controller;
  final _formKey = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Registrar pago parcial'),
      content: Form(
        key: _formKey,
        child: TextFormField(
          controller: _controller,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'Importe en CUP',
            helperText: 'Pendiente: ${_money(widget.total - widget.paid)}',
          ),
          validator: (value) {
            final parsed = double.tryParse(
              (value ?? '').trim().replaceAll(',', '.'),
            );
            if (parsed == null || !parsed.isFinite || parsed <= 0) {
              return 'Introduce un importe mayor que cero';
            }
            if (parsed > widget.total - widget.paid) {
              return 'El pago no puede superar el saldo pendiente';
            }
            return null;
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () {
            if (!_formKey.currentState!.validate()) return;
            final parsed = double.parse(
              _controller.text.trim().replaceAll(',', '.'),
            );
            Navigator.of(context).pop(parsed);
          },
          child: const Text('Registrar pago'),
        ),
      ],
    );
  }
}
