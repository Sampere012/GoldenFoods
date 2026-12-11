import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/data/business_repository.dart';
import '../../theme/app_theme.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({
    super.key,
    required this.repository,
    required this.actor,
    this.role,
  });

  final BusinessRepository repository;
  final String actor;
  final String? role;

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  String _range = 'Este mes';
  DateTimeRange? _customRange;
  bool _showHistory = false;
  DateTime? _lastCut;
  late Future<_ReportData> _report = _load();
  late Future<List<Map<String, Object?>>> _history = _loadHistory();

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Ganancias y estadísticas',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            IconButton(
              tooltip: _showHistory ? 'Ocultar historial de reportes' : 'Ver historial de reportes',
              onPressed: () {
                setState(() {
                  _showHistory = !_showHistory;
                  if (_showHistory) _history = _loadHistory();
                });
              },
              icon: Icon(
                _showHistory ? Icons.history_toggle_off : Icons.history,
                color: AppColors.gold,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        const Text(
          'El resultado se calcula con cobros registrados, costos de producción y gastos generales. Los gastos asignados a una persona se descuentan de su participación y no reducen dos veces la ganancia general.',
          style: TextStyle(color: AppColors.muted),
        ),
        if (_showHistory) ...[
          const SizedBox(height: 12),
          _ReportHistoryCard(
            history: _history,
            onOpen: _openSnapshot,
          ),
        ],
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Filtrar ganancias por fecha',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _range,
                  decoration: const InputDecoration(labelText: 'Período'),
                  items:
                      const [
                            'Hoy',
                            'Esta semana',
                            'Este mes',
                            'Desde último corte',
                            'Fechas personalizadas',
                          ]
                          .map(
                            (range) => DropdownMenuItem(
                              value: range,
                              child: Text(range),
                            ),
                          )
                          .toList(),
                  onChanged: (value) {
                    if (value == null) return;
                    if (value == 'Fechas personalizadas') {
                      _selectCustomRange();
                    } else {
                      setState(() {
                        _range = value;
                        _customRange = null;
                        _report = _load();
                      });
                    }
                  },
                ),
                if (_lastCut != null && _lastCut!.isAfter(DateTime(2000, 1, 2)))
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Último corte de dividendos: ${DateFormat('dd/MM/yyyy').format(_lastCut!)}. Los reportes automáticos muestran solo datos desde el día siguiente al corte; el detalle anterior queda en el historial.',
                      style: const TextStyle(color: AppColors.muted, fontSize: 12),
                    ),
                  ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _DateRangeField(
                        label: 'Desde',
                        date: _visibleRange.start,
                        onTap: _selectCustomRange,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _DateRangeField(
                        label: 'Hasta',
                        date: _visibleRange.end,
                        onTap: _selectCustomRange,
                      ),
                    ),
                  ],
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: _range == 'Este mes'
                        ? null
                        : () => setState(() {
                            _range = 'Este mes';
                            _customRange = null;
                            _report = _load();
                          }),
                    icon: const Icon(Icons.filter_alt_off_outlined),
                    label: const Text('Restablecer este mes'),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        FutureBuilder<_ReportData>(
          future: _report,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Text(
                    'Error al generar el informe: ${snapshot.error}',
                    style: const TextStyle(color: AppColors.danger),
                  ),
                ),
              );
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final data = snapshot.data!;
            return Column(
              children: [
                _ReportCard(data: data),
                const SizedBox(height: 12),
                _SimpleBars(data: data),
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  onPressed: () => _shareReport(data),
                  icon: const Icon(Icons.share_outlined),
                  label: const Text('Compartir informe general'),
                ),
                const SizedBox(height: 8),
                Text(
                  'Período: ${DateFormat('dd/MM/yyyy').format(data.from)} – ${DateFormat('dd/MM/yyyy').format(data.to)}',
                  style: const TextStyle(color: AppColors.muted),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Future<List<Map<String, Object?>>> _loadHistory() =>
      widget.repository.listReportSnapshots();

  Future<_ReportData> _load() async {
    final now = DateTime.now();
    final end = DateTime(now.year, now.month, now.day, 23, 59, 59);
    final lastCut = await widget.repository.lastReportCutDate();
    _lastCut = lastCut;
    if (mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
    DateTime start;
    DateTime periodEnd;
    if (_range == 'Fechas personalizadas' && _customRange != null) {
      start = _customRange!.start;
      periodEnd = _customRange!.end;
    } else if (_range == 'Desde último corte') {
      // Muestra solo lo generado desde el último corte de dividendos.
      start = DateTime(lastCut.year, lastCut.month, lastCut.day).add(const Duration(days: 1));
      if (start.isBefore(DateTime(2000, 1, 3)) || start.isAfter(end)) {
        start = DateTime(now.year, now.month, now.day);
      }
      periodEnd = end;
    } else {
      start = switch (_range) {
        'Hoy' => DateTime(now.year, now.month, now.day),
        'Esta semana' => DateTime(
          now.year,
          now.month,
          now.day,
        ).subtract(Duration(days: now.weekday - DateTime.monday)),
        _ => DateTime(now.year, now.month),
      };
      // Para los rangos automáticos, no mezclar datos anteriores al último corte.
      final cutFloor = DateTime(lastCut.year, lastCut.month, lastCut.day).add(const Duration(days: 1));
      if (cutFloor.isAfter(DateTime(2000, 1, 3)) && start.isBefore(cutFloor) && !cutFloor.isAfter(end)) {
        start = cutFloor;
      }
      periodEnd = end;
    }
    final cash = await widget.repository.list('cash');
    final production = await widget.repository.list('production');
    final purchases = await widget.repository.list('purchases');
    bool within(Map<String, Object?> row, String dateKey) {
      final date = DateTime.tryParse(row[dateKey] as String? ?? '');
      return date != null && !date.isBefore(start) && !date.isAfter(periodEnd);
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
    return _ReportData(
      from: start,
      to: periodEnd,
      income: income,
      productionCost: productionCost,
      expenses: expenses,
      participantExpenses: participantExpenses,
      net: net,
      paidPurchases: paidPurchases,
      cashPurchases: cashPurchases,
      transferPurchases: transferPurchases,
    );
  }

  DateTimeRange get _visibleRange {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (_range == 'Fechas personalizadas' && _customRange != null) {
      return _customRange!;
    }
    final start = switch (_range) {
      'Hoy' => today,
      'Esta semana' => today.subtract(
        Duration(days: today.weekday - DateTime.monday),
      ),
      'Desde último corte' => () {
        final cut = _lastCut;
        if (cut == null || cut.isBefore(DateTime(2000, 1, 2))) {
          return DateTime(now.year, now.month);
        }
        return DateTime(cut.year, cut.month, cut.day).add(const Duration(days: 1));
      }(),
      _ => DateTime(now.year, now.month),
    };
    final cutFloor = () {
      final cut = _lastCut;
      if (cut == null || cut.isBefore(DateTime(2000, 1, 2))) return null;
      return DateTime(cut.year, cut.month, cut.day).add(const Duration(days: 1));
    }();
    final effectiveStart = (_range == 'Fechas personalizadas' || _range == 'Desde último corte' || cutFloor == null)
        ? start
        : (start.isBefore(cutFloor) ? cutFloor : start);
    return DateTimeRange(
      start: effectiveStart,
      end: DateTime(today.year, today.month, today.day, 23, 59, 59),
    );
  }

  Future<void> _selectCustomRange() async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 5),
      initialDateRange:
          _customRange ??
          DateTimeRange(
            start: DateTime(now.year, now.month),
            end: DateTime(now.year, now.month, now.day),
          ),
    );
    if (range == null || !mounted) return;
    setState(() {
      _range = 'Fechas personalizadas';
      _customRange = DateTimeRange(
        start: DateTime(range.start.year, range.start.month, range.start.day),
        end: DateTime(
          range.end.year,
          range.end.month,
          range.end.day,
          23,
          59,
          59,
        ),
      );
      _report = _load();
    });
  }

  Future<void> _openSnapshot(Map<String, Object?> snapshot) async {
    final report = snapshot['report'];
    if (report is! Map) return;
    final data = _ReportData(
      from: DateTime.tryParse(report['from'] as String? ?? '') ?? DateTime.now(),
      to: DateTime.tryParse(report['to'] as String? ?? '') ?? DateTime.now(),
      income: _number(report['income']),
      productionCost: _number(report['productionCost']),
      expenses: _number(report['expenses']),
      participantExpenses: _number(report['participantExpenses']),
      net: _number(report['net']),
      paidPurchases: _number(report['paidPurchases']),
      cashPurchases: _number(report['cashPurchases']),
      transferPurchases: _number(report['transferPurchases']),
    );
    final cutAt = DateTime.tryParse(snapshot['cutAt'] as String? ?? '');
    final title = cutAt == null
        ? 'Reporte guardado'
        : 'Reporte del corte ${DateFormat('dd/MM/yyyy HH:mm').format(cutAt.toLocal())}';
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ReportCard(data: data),
              const SizedBox(height: 8),
              Text(
                'Período: ${DateFormat('dd/MM/yyyy').format(data.from)} – ${DateFormat('dd/MM/yyyy').format(data.to)}',
                style: const TextStyle(color: AppColors.muted),
              ),
              if (snapshot['triggerReason'] != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Motivo del corte: ${snapshot['triggerReason']}',
                    style: const TextStyle(color: AppColors.muted),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cerrar'),
          ),
          FilledButton.icon(
            onPressed: () {
              Navigator.pop(dialogContext);
              _shareReport(data);
            },
            icon: const Icon(Icons.share),
            label: const Text('Compartir'),
          ),
        ],
      ),
    );
  }

  Future<void> _shareReport(_ReportData data) async {
    final key = GlobalKey();
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Informe general'),
        content: RepaintBoundary(
          key: key,
          child: _ReportShareCard(data: data),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancelar'),
          ),
          FilledButton.icon(
            onPressed: () async {
              try {
                await WidgetsBinding.instance.endOfFrame;
                final boundary =
                    key.currentContext!.findRenderObject()!
                        as RenderRepaintBoundary;
                final image = await boundary.toImage(pixelRatio: 3);
                final bytes = await image.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                image.dispose();
                if (bytes == null) {
                  throw StateError('No se pudo generar la imagen del informe.');
                }
                final dir = await getTemporaryDirectory();
                final file = File('${dir.path}/golden_foods_report.png');
                await file.writeAsBytes(
                  bytes.buffer.asUint8List(),
                  flush: true,
                );
                if (dialogContext.mounted) Navigator.pop(dialogContext);
                await SharePlus.instance.share(
                  ShareParams(
                    files: [XFile(file.path, mimeType: 'image/png')],
                    text: 'Informe financiero Golden Foods',
                  ),
                );
              } catch (error) {
                if (dialogContext.mounted) {
                  ScaffoldMessenger.of(dialogContext).showSnackBar(
                    SnackBar(content: Text('No se pudo compartir: $error')),
                  );
                }
              }
            },
            icon: const Icon(Icons.share),
            label: const Text('Compartir imagen'),
          ),
        ],
      ),
    );
  }
}

class _DateRangeField extends StatelessWidget {
  const _DateRangeField({
    required this.label,
    required this.date,
    required this.onTap,
  });

  final String label;
  final DateTime date;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => OutlinedButton(
    onPressed: onTap,
    style: OutlinedButton.styleFrom(
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: AppColors.muted)),
        const SizedBox(height: 3),
        Row(
          children: [
            const Icon(Icons.calendar_today_outlined, size: 16),
            const SizedBox(width: 6),
            Text(DateFormat('dd/MM/yyyy').format(date)),
          ],
        ),
      ],
    ),
  );
}

class _ReportData {
  const _ReportData({
    required this.from,
    required this.to,
    required this.income,
    required this.productionCost,
    required this.expenses,
    required this.participantExpenses,
    required this.net,
    required this.paidPurchases,
    required this.cashPurchases,
    required this.transferPurchases,
  });
  final DateTime from;
  final DateTime to;
  final double income;
  final double productionCost;
  final double expenses;
  final double participantExpenses;
  final double net;
  final double paidPurchases;
  final double cashPurchases;
  final double transferPurchases;
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({required this.data});
  final _ReportData data;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        children: [
          _Line('Ingresos registrados', _money(data.income)),
          _Line('Costos de producción', _money(data.productionCost)),
          _Line('Gastos operativos', _money(data.expenses)),
          _Line(
            '  Descontados a participantes',
            _money(data.participantExpenses),
          ),
          _Line('Compras pagadas a proveedores', _money(data.paidPurchases)),
          _Line('  Efectivo', _money(data.cashPurchases)),
          _Line('  Transferencia', _money(data.transferPurchases)),
          const Divider(color: AppColors.gold),
          _Line('Ganancia neta estimada', _money(data.net), bold: true),
        ],
      ),
    ),
  );
}

class _SimpleBars extends StatelessWidget {
  const _SimpleBars({required this.data});
  final _ReportData data;

  @override
  Widget build(BuildContext context) {
    final maxValue = [
      data.income,
      data.productionCost,
      data.expenses,
      data.net.abs(),
    ].fold<double>(1, (a, b) => a > b ? a : b);
    final rows = [
      ('Ingresos', data.income, AppColors.gold),
      ('Producción', data.productionCost, AppColors.goldLight),
      ('Gastos', data.expenses, AppColors.danger),
      ('Ganancia neta', data.net, AppColors.success),
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Comparación del período',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 14),
            for (final (label, amount, color) in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Line(label, _money(amount)),
                    const SizedBox(height: 5),
                    LinearProgressIndicator(
                      value: amount.abs() / maxValue,
                      color: color,
                      backgroundColor: AppColors.elevated,
                      minHeight: 8,
                      borderRadius: BorderRadius.circular(5),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.value, {this.bold = false});
  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontWeight: bold ? FontWeight.bold : null),
          ),
        ),
        Text(
          value,
          style: TextStyle(
            color: bold ? AppColors.goldLight : null,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );
}

class _ReportShareCard extends StatelessWidget {
  const _ReportShareCard({required this.data});
  final _ReportData data;

  @override
  Widget build(BuildContext context) => Container(
    width: 340,
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(
      color: AppColors.background,
      border: Border.all(color: AppColors.gold, width: 2),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'GOLDEN FOODS',
          style: TextStyle(
            color: AppColors.goldLight,
            fontSize: 20,
            fontWeight: FontWeight.bold,
          ),
        ),
        const Text(
          'INFORME GENERAL · CONTROL INTEGRAL',
          style: TextStyle(color: AppColors.muted, fontSize: 10),
        ),
        const Divider(color: AppColors.gold),
        Text(
          '${DateFormat('dd/MM/yy').format(data.from)} – ${DateFormat('dd/MM/yy').format(data.to)}',
        ),
        _Line('Ingresos', _money(data.income)),
        _Line('Producción', _money(data.productionCost)),
        _Line('Gastos operativos', _money(data.expenses)),
        const Divider(color: AppColors.gold),
        _Line('Ganancia neta', _money(data.net), bold: true),
        const SizedBox(height: 8),
        const Text(
          'Informe contable interno',
          style: TextStyle(color: AppColors.muted, fontSize: 10),
        ),
      ],
    ),
  );
}

class _ReportHistoryCard extends StatelessWidget {
  const _ReportHistoryCard({required this.history, required this.onOpen});
  final Future<List<Map<String, Object?>>> history;
  final ValueChanged<Map<String, Object?>> onOpen;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.history, color: AppColors.gold),
                const SizedBox(width: 8),
                Text('Historial de reportes', style: Theme.of(context).textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Cada corte de dividendos guarda un snapshot del reporte. Al hacer un corte nuevo, el reporte actual se limpia y empieza desde cero.',
              style: TextStyle(color: AppColors.muted, fontSize: 12),
            ),
            const SizedBox(height: 10),
            FutureBuilder<List<Map<String, Object?>>>(
              future: history,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Text('No se pudo cargar el historial: ${snapshot.error}',
                      style: const TextStyle(color: AppColors.danger));
                }
                if (!snapshot.hasData) {
                  return const Padding(
                    padding: EdgeInsets.all(8),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                final items = snapshot.data!;
                if (items.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('Aún no hay cortes guardados.', style: TextStyle(color: AppColors.muted)),
                  );
                }
                return Column(
                  children: [
                    for (final item in items)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const CircleAvatar(
                          backgroundColor: AppColors.elevated,
                          child: Icon(Icons.insights_outlined, color: AppColors.goldLight),
                        ),
                        title: Text(item['name'] as String? ?? 'Corte'),
                        subtitle: Text(_snapshotSubtitle(item)),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => onOpen(item),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  static String _snapshotSubtitle(Map<String, Object?> item) {
    final from = item['from'] as String? ?? '';
    final to = item['to'] as String? ?? '';
    final net = _money(item['netCents'] is num ? (item['netCents'] as num) / 100 : (item['report'] is Map ? (item['report'] as Map)['net'] : 0));
    final reason = (item['triggerReason'] as String? ?? '').trim();
    final range = (from.isNotEmpty || to.isNotEmpty) ? '$from a $to' : 'Sin rango';
    return reason.isEmpty ? '$range · Neta: $net' : '$range · Neta: $net · $reason';
  }
}

double _number(Object? value) =>
    value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

String _money(Object? value) =>
    '${NumberFormat('#,##0.00', 'es').format(value is num ? value : 0)} CUP';
