import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../core/data/business_repository.dart';
import '../../theme/app_theme.dart';

class DividendsScreen extends StatefulWidget {
  const DividendsScreen({
    super.key,
    required this.repository,
    required this.actor,
    this.embedded = false,
  });

  final BusinessRepository repository;
  final String actor;

  /// Dentro del panel principal no debe crear otro AppBar ni otro botón de
  /// actualizar: la barra superior ya ofrece una sola recarga global.
  final bool embedded;

  @override
  State<DividendsScreen> createState() => _DividendsScreenState();
}

class _DividendsScreenState extends State<DividendsScreen> {
  late Future<List<Map<String, Object?>>> _dividends = _load();
  late Future<List<Map<String, Object?>>> _payouts = _loadPayouts();
  late Future<List<Map<String, Object?>>> _participantBalances = widget
      .repository
      .dividendParticipantBalances();
  late Future<Map<String, Object?>> _summary = _loadSummary();
  DateTimeRange? _dateRange;

  Future<List<Map<String, Object?>>> _load() =>
      widget.repository.list('dividends');

  Future<List<Map<String, Object?>>> _loadPayouts() =>
      widget.repository.list('profit_distributions');

  bool _periodInRange(String? periodId) {
    final range = _dateRange;
    if (range == null) return true;
    if (periodId == null) return false;
    final date = DateTime.tryParse(
      periodId.length == 7 ? '$periodId-01' : periodId,
    );
    if (date == null) return false;
    final periodEnd = periodId.length == 7
        ? DateTime(date.year, date.month + 1, 0, 23, 59, 59)
        : DateTime(date.year, date.month, date.day, 23, 59, 59);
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
    return !periodEnd.isBefore(start) && !date.isAfter(end);
  }

  Future<void> _selectDateRange() async {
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
      _summary = _loadSummary();
    });
  }

  Future<Map<String, Object?>> _loadSummary() async {
    final distributions = await widget.repository.distributions();
    final filteredDistributions = distributions
        .where((row) => _periodInRange(row['period_id'] as String?))
        .toList();
    // Reutiliza la Future ya creada: volver a llamar a _loadPayouts() hacía
    // que el resumen leyera dos veces la misma tabla en cada recarga.
    final payouts = (await _payouts)
        .where((row) => _periodInRange(row['periodId'] as String?))
        .toList();
    final totalNet =
        filteredDistributions.fold<int>(
          0,
          (sum, d) => sum + (d['net_cents'] as int? ?? 0),
        ) +
        payouts.fold<int>(
          0,
          (sum, payout) => sum + (payout['netCents'] as int? ?? 0),
        );
    final totalDistributed =
        filteredDistributions.fold<int>(
          0,
          (sum, d) =>
              sum +
              (d['owner_cents'] as int? ?? 0) +
              (d['investor_cents'] as int? ?? 0) +
              (d['reserve_cents'] as int? ?? 0),
        ) +
        payouts.fold<int>(0, (sum, payout) {
          final allocations = payout['allocations'];
          if (allocations is! List) return sum;
          return sum +
              allocations.whereType<Map>().fold<int>(
                0,
                (total, allocation) =>
                    total + (allocation['amountCents'] as int? ?? 0),
              );
        });
    return {
      'totalPeriods': filteredDistributions.length + payouts.length,
      'totalNetCents': totalNet,
      'totalDistributedCents': totalDistributed,
    };
  }

  void _refresh() => setState(() {
    _dividends = _load();
    _payouts = _loadPayouts();
    _participantBalances = widget.repository.dividendParticipantBalances();
    _summary = _loadSummary();
  });

  Future<void> _addDividend() async {
    final result = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => const _DividendDialog(),
    );
    if (result == null || !mounted) return;
    try {
      await widget.repository.createRecord(
        'dividends',
        result,
        actor: widget.actor,
      );
      if (mounted) _refresh();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: $error'),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }

  Future<void> _editDividend(Map<String, Object?> record) async {
    final result = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => _DividendDialog(initial: record),
    );
    if (result == null || !mounted) return;
    try {
      await widget.repository.updateRecord(
        record['id']! as String,
        'dividends',
        result,
        actor: widget.actor,
      );
      if (mounted) _refresh();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: $error'),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }

  Future<void> _deleteDividend(Map<String, Object?> record) async {
    try {
      await widget.repository.deleteRecord(
        record['id']! as String,
        'dividends',
        actor: widget.actor,
      );
      if (mounted) _refresh();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: $error'),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) {
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Distribución de ganancias',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: _addDividend,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Agregar'),
                ),
              ],
            ),
          ),
          Expanded(child: _buildDividendsBody()),
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Dividendos'),
        actions: [
          IconButton(
            tooltip: 'Actualizar',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addDividend,
        icon: const Icon(Icons.add),
        label: const Text('Agregar distribución'),
      ),
      body: _buildDividendsBody(),
    );
  }

  Widget _buildDividendsBody() => FutureBuilder<Map<String, Object?>>(
    future: _summary,
    builder: (context, summarySnapshot) {
      return CustomScrollView(
        slivers: [
          if (summarySnapshot.hasData)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: _SummaryCard(data: summarySnapshot.data!),
              ),
            ),
          FutureBuilder<List<Map<String, Object?>>>(
            future: _participantBalances,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      'No se pudieron calcular los saldos por persona: ${snapshot.error}',
                      style: const TextStyle(color: AppColors.danger),
                    ),
                  ),
                );
              }
              if (!snapshot.hasData || snapshot.data!.isEmpty) {
                return const SliverToBoxAdapter(child: SizedBox.shrink());
              }
              return SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: _ParticipantBalancesCard(balances: snapshot.data!),
                ),
              );
            },
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: _selectDateRange,
                    icon: const Icon(Icons.calendar_month),
                    label: Text(
                      _dateRange == null
                          ? 'Filtrar ganancias por fecha'
                          : '${DateFormat('dd/MM/yyyy').format(_dateRange!.start)} – '
                                '${DateFormat('dd/MM/yyyy').format(_dateRange!.end)}',
                    ),
                  ),
                  if (_dateRange != null)
                    IconButton(
                      tooltip: 'Quitar filtro de fecha',
                      onPressed: () {
                        setState(() {
                          _dateRange = null;
                          _summary = _loadSummary();
                        });
                      },
                      icon: const Icon(Icons.filter_alt_off),
                    ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Text(
                'Distribuciones configuradas',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ),
          FutureBuilder<List<Map<String, Object?>>>(
            future: _dividends,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return SliverToBoxAdapter(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'Error: ${snapshot.error}',
                        style: const TextStyle(color: AppColors.danger),
                      ),
                    ),
                  ),
                );
              }
              if (!snapshot.hasData) {
                return const SliverFillRemaining(
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              final records = snapshot.data!;
              if (records.isEmpty) {
                return SliverToBoxAdapter(
                  child: Card(
                    child: ListTile(
                      leading: const Icon(
                        Icons.pie_chart_outline,
                        color: AppColors.gold,
                      ),
                      title: const Text('Sin distribuciones configuradas'),
                      subtitle: const Text(
                        'Agrega una distribución para definir cómo se reparten las ganancias entre las personas.',
                      ),
                    ),
                  ),
                );
              }
              return SliverList(
                delegate: SliverChildBuilderDelegate((context, index) {
                  final record = records[index];
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    child: _DividendCard(
                      record: record,
                      onEdit: () => _editDividend(record),
                      onDelete: () => _deleteDividend(record),
                    ),
                  );
                }, childCount: records.length),
              );
            },
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Text(
                'Repartos registrados',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ),
          FutureBuilder<List<Map<String, Object?>>>(
            future: _payouts,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      'No se pudieron cargar los repartos: ${snapshot.error}',
                      style: const TextStyle(color: AppColors.danger),
                    ),
                  ),
                );
              }
              if (!snapshot.hasData) {
                return const SliverToBoxAdapter(
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              final payouts = snapshot.data!
                  .where((row) => _periodInRange(row['periodId'] as String?))
                  .toList();
              if (payouts.isEmpty) {
                return const SliverToBoxAdapter(
                  child: Card(
                    child: ListTile(
                      leading: Icon(Icons.call_split, color: AppColors.gold),
                      title: Text('Aún no hay ganancias distribuidas'),
                      subtitle: Text(
                        'Registra un período para guardar cuánto corresponde a cada participante.',
                      ),
                    ),
                  ),
                );
              }
              return SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) => Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    child: _ProfitDistributionCard(payout: payouts[index]),
                  ),
                  childCount: payouts.length,
                ),
              );
            },
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 96)),
        ],
      );
    },
  );
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.data});
  final Map<String, Object?> data;

  @override
  Widget build(BuildContext context) => Card(
    color: AppColors.gold,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Resumen de ganancias distribuidas',
            style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Períodos cerrados',
                      style: TextStyle(color: Colors.black54, fontSize: 12),
                    ),
                    Text(
                      '${data['totalPeriods'] ?? 0}',
                      style: const TextStyle(
                        color: Colors.black,
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Ganancia neta total',
                      style: TextStyle(color: Colors.black54, fontSize: 12),
                    ),
                    Text(
                      _money((data['totalNetCents'] as int? ?? 0) / 100),
                      style: const TextStyle(
                        color: Colors.black,
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Total repartido',
                  style: TextStyle(color: Colors.black54, fontSize: 12),
                ),
              ),
              Text(
                _money((data['totalDistributedCents'] as int? ?? 0) / 100),
                style: const TextStyle(
                  color: Colors.black,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _ParticipantBalancesCard extends StatelessWidget {
  const _ParticipantBalancesCard({required this.balances});

  final List<Map<String, Object?>> balances;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Saldo de cada participante',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          const Text(
            'Los gastos asignados se descuentan solo de la persona seleccionada.',
            style: TextStyle(color: AppColors.muted),
          ),
          const SizedBox(height: 8),
          for (final balance in balances)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(balance['name'] as String? ?? ''),
              subtitle: Text(
                '${_num(balance['percentage']).toStringAsFixed(1)}% · '
                'Ganado ${_moneyCents(balance['earnedCents'])} · '
                'Gastos ${_moneyCents(balance['expenseCents'])}',
              ),
              trailing: Text(
                _moneyCents(balance['balanceCents']),
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: (balance['balanceCents'] as int? ?? 0) < 0
                      ? AppColors.danger
                      : AppColors.goldLight,
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _DividendCard extends StatelessWidget {
  const _DividendCard({
    required this.record,
    required this.onEdit,
    required this.onDelete,
  });

  final Map<String, Object?> record;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  List<Map<String, Object?>> get _shares {
    final shares = record['shares'];
    if (shares is! List) return [];
    return shares.cast<Map<String, Object?>>();
  }

  double get _totalPercentage {
    return _shares.fold<double>(0, (sum, s) => sum + _num(s['percentage']));
  }

  @override
  Widget build(BuildContext context) {
    final totalPct = _totalPercentage;
    final isComplete = (totalPct - 100).abs() < 0.01;
    return Card(
      child: ExpansionTile(
        leading: Icon(
          Icons.pie_chart_outline,
          color: isComplete ? AppColors.success : AppColors.danger,
        ),
        title: Text(
          record['name'] as String? ?? 'Distribución',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          'Total: ${totalPct.toStringAsFixed(1)}% ${isComplete ? '✓' : '(falta ${100 - totalPct}%)'}',
          style: TextStyle(
            color: isComplete ? AppColors.success : AppColors.danger,
            fontSize: 12,
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              onPressed: onEdit,
              icon: const Icon(Icons.edit, size: 20),
              color: AppColors.muted,
            ),
            IconButton(
              onPressed: onDelete,
              icon: const Icon(Icons.delete_outline, size: 20),
              color: AppColors.danger,
            ),
          ],
        ),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Distribución de ganancias',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                _DividendCutSettings(record: record),
                const SizedBox(height: 8),
                for (final share in _shares)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 14,
                          backgroundColor: AppColors.gold,
                          child: Text(
                            (share['name'] as String? ?? '?')[0].toUpperCase(),
                            style: const TextStyle(
                              color: Colors.black,
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(child: Text(share['name'] as String? ?? '')),
                        Text(
                          '${_num(share['percentage']).toStringAsFixed(1)}%',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            color: AppColors.goldLight,
                          ),
                        ),
                      ],
                    ),
                  ),
                const Divider(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(
                      'Total: ${totalPct.toStringAsFixed(1)}%',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: isComplete
                            ? AppColors.success
                            : AppColors.danger,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DividendDialog extends StatefulWidget {
  const _DividendDialog({this.initial});
  final Map<String, Object?>? initial;

  @override
  State<_DividendDialog> createState() => _DividendDialogState();
}

class _DividendDialogState extends State<_DividendDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _profitThresholdController;
  late final TextEditingController _productionThresholdController;
  final List<_ShareEntry> _shares = [];
  bool _cutByProfit = false;
  bool _cutByProduction = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: widget.initial?['name'] as String? ?? '',
    );
    _profitThresholdController = TextEditingController(
      text: widget.initial?['autoCutProfitThreshold']?.toString() ?? '',
    );
    _productionThresholdController = TextEditingController(
      text: widget.initial?['autoCutProductionThreshold']?.toString() ?? '',
    );
    _cutByProfit = widget.initial?['autoCutByProfit'] == true;
    _cutByProduction = widget.initial?['autoCutByProduction'] == true;
    if (widget.initial != null) {
      final shares = widget.initial!['shares'];
      if (shares is List) {
        for (final s in shares) {
          if (s is Map) {
            _shares.add(
              _ShareEntry(
                name: s['name'] as String? ?? '',
                percentage: _num(s['percentage']).toString(),
              ),
            );
          }
        }
      }
    }
    if (_shares.isEmpty) {
      _shares.add(_ShareEntry(name: '', percentage: ''));
      _shares.add(_ShareEntry(name: '', percentage: ''));
      _shares.add(_ShareEntry(name: '', percentage: ''));
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _profitThresholdController.dispose();
    _productionThresholdController.dispose();
    for (final share in _shares) {
      share.dispose();
    }
    super.dispose();
  }

  double get _totalPercentage {
    return _shares.fold<double>(0, (sum, s) {
      final parsed = double.tryParse(
        s.percentageController.text.trim().replaceAll(',', '.'),
      );
      return sum + (parsed ?? 0);
    });
  }

  void _addShare() {
    setState(() {
      _shares.add(_ShareEntry(name: '', percentage: ''));
    });
  }

  void _removeShare(int index) {
    if (_shares.length <= 1) return;
    setState(() {
      _shares.removeAt(index).dispose();
    });
  }

  @override
  Widget build(BuildContext context) {
    final totalPct = _totalPercentage;
    return AlertDialog(
      title: Text(
        widget.initial != null ? 'Editar distribución' : 'Nueva distribución',
      ),
      content: SizedBox(
        width: MediaQuery.sizeOf(context).width * 0.85,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: 'Nombre de la distribución',
                    hintText: 'Ej: Distribución mensual',
                  ),
                  validator: (value) {
                    if ((value ?? '').trim().isEmpty) return 'Requerido';
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Participantes (${_shares.length})',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    Text(
                      'Total: ${totalPct.toStringAsFixed(1)}%',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: (totalPct - 100).abs() < 0.01
                            ? AppColors.success
                            : AppColors.danger,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if ((totalPct - 100).abs() >= 0.01 && totalPct > 0)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Card(
                      color: AppColors.danger.withValues(alpha: 0.15),
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text(
                          (totalPct < 100)
                              ? 'Falta ${100 - totalPct} para completar el 100%'
                              : 'Excede el 100% en ${totalPct - 100}%',
                          style: const TextStyle(
                            color: AppColors.danger,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                  ),
                for (int i = 0; i < _shares.length; i++)
                  Padding(
                    key: ObjectKey(_shares[i]),
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextFormField(
                            controller: _shares[i].nameController,
                            decoration: InputDecoration(
                              labelText: 'Persona ${i + 1}',
                              isDense: true,
                            ),
                            validator: (value) {
                              if ((value ?? '').trim().isEmpty) {
                                return 'Nombre requerido';
                              }
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextFormField(
                            key: ValueKey('dividend-percentage-$i'),
                            controller: _shares[i].percentageController,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: '%',
                              isDense: true,
                              suffixText: '%',
                            ),
                            validator: (value) {
                              final n = double.tryParse(
                                (value ?? '').trim().replaceAll(',', '.'),
                              );
                              if (n == null ||
                                  !n.isFinite ||
                                  n <= 0 ||
                                  n > 100) {
                                return 'Mayor que 0 y hasta 100';
                              }
                              return null;
                            },
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                        IconButton(
                          onPressed: () => _removeShare(i),
                          icon: const Icon(
                            Icons.remove_circle_outline,
                            color: AppColors.danger,
                            size: 22,
                          ),
                        ),
                      ],
                    ),
                  ),
                TextButton.icon(
                  onPressed: _addShare,
                  icon: const Icon(Icons.person_add, size: 18),
                  label: const Text('Agregar participante'),
                ),
                const SizedBox(height: 8),
                Text(
                  'Las ganancias se distribuirán según estos porcentajes al cerrar cada período o al alcanzar un corte automático.',
                  style: const TextStyle(color: AppColors.muted, fontSize: 11),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Corte automático',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Activa uno o ambos límites. Si activas ambos, el corte se hace al alcanzar cualquiera primero.',
                          style: TextStyle(
                            color: AppColors.muted,
                            fontSize: 12,
                          ),
                        ),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Por monto de ganancia'),
                          value: _cutByProfit,
                          onChanged: (value) =>
                              setState(() => _cutByProfit = value ?? false),
                        ),
                        if (_cutByProfit)
                          TextFormField(
                            key: const ValueKey('dividend-profit-threshold'),
                            controller: _profitThresholdController,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Monto de ganancia para cortar',
                              suffixText: 'CUP',
                            ),
                            validator: (value) {
                              if (!_cutByProfit) return null;
                              final amount = double.tryParse(
                                (value ?? '').trim().replaceAll(',', '.'),
                              );
                              return amount == null ||
                                      !amount.isFinite ||
                                      amount <= 0
                                  ? 'Indica un monto mayor que cero'
                                  : null;
                            },
                          ),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Por cantidad de dulces buenos'),
                          value: _cutByProduction,
                          onChanged: (value) =>
                              setState(() => _cutByProduction = value ?? false),
                        ),
                        if (_cutByProduction)
                          TextFormField(
                            key: const ValueKey(
                              'dividend-production-threshold',
                            ),
                            controller: _productionThresholdController,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: false,
                            ),
                            decoration: const InputDecoration(
                              labelText:
                                  'Unidades buenas producidas para cortar',
                              suffixText: 'dulces',
                            ),
                            validator: (value) {
                              if (!_cutByProduction) return null;
                              final amount = double.tryParse(
                                (value ?? '').trim().replaceAll(',', '.'),
                              );
                              return amount == null ||
                                      !amount.isFinite ||
                                      amount <= 0
                                  ? 'Indica una cantidad mayor que cero'
                                  : null;
                            },
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () {
            if (!_formKey.currentState!.validate()) return;
            if ((_totalPercentage - 100).abs() >= 0.01) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Los porcentajes deben sumar exactamente 100%.',
                  ),
                ),
              );
              return;
            }
            final normalizedNames = _shares
                .map((share) => share.nameController.text.trim().toLowerCase())
                .toList();
            if (normalizedNames.toSet().length != normalizedNames.length) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Cada participante debe tener un nombre único.',
                  ),
                ),
              );
              return;
            }
            final shares = _shares
                .where((s) => s.nameController.text.trim().isNotEmpty)
                .map(
                  (s) => {
                    'name': s.nameController.text.trim(),
                    'percentage':
                        double.tryParse(
                          s.percentageController.text.trim().replaceAll(
                            ',',
                            '.',
                          ),
                        ) ??
                        0,
                  },
                )
                .toList();
            if (!mounted) return;
            Navigator.of(context).pop({
              'name': _nameController.text.trim(),
              'shares': shares,
              'autoCutByProfit': _cutByProfit,
              'autoCutProfitThreshold': _cutByProfit
                  ? _num(_profitThresholdController.text.replaceAll(',', '.'))
                  : 0.0,
              'autoCutByProduction': _cutByProduction,
              'autoCutProductionThreshold': _cutByProduction
                  ? _num(
                      _productionThresholdController.text.replaceAll(',', '.'),
                    )
                  : 0.0,
              'notes': widget.initial?['notes'] as String? ?? '',
            });
          },
          child: Text(
            widget.initial != null ? 'Guardar cambios' : 'Crear distribución',
          ),
        ),
      ],
    );
  }
}

class _ProfitDistributionCard extends StatelessWidget {
  const _ProfitDistributionCard({required this.payout});

  final Map<String, Object?> payout;

  @override
  Widget build(BuildContext context) {
    final allocations = payout['allocations'];
    final rows = allocations is List
        ? allocations.whereType<Map>().toList()
        : [];
    final automatic = payout['automatic'] == true;
    return Card(
      child: ExpansionTile(
        leading: const Icon(Icons.call_split, color: AppColors.gold),
        title: Text(payout['periodId'] as String? ?? 'Período'),
        subtitle: Text(
          '${payout['configName'] ?? ''} · Ganancia: '
          '${_money(_num(payout['netCents']) / 100)}'
          '${automatic ? ' · Corte automático por ${payout['triggerReason'] ?? 'límite'}' : ''}',
        ),
        children: [
          if (automatic) ...[
            ListTile(
              dense: true,
              title: const Text('Unidades buenas al corte'),
              trailing: Text(_num(payout['producedUnits']).toStringAsFixed(2)),
            ),
            if (payout['profitThresholdCents'] != null)
              ListTile(
                dense: true,
                title: const Text('Límite de ganancia'),
                trailing: Text(
                  _money(_num(payout['profitThresholdCents']) / 100),
                ),
              ),
            if (payout['productionThreshold'] != null)
              ListTile(
                dense: true,
                title: const Text('Límite de unidades'),
                trailing: Text(
                  _num(payout['productionThreshold']).toStringAsFixed(2),
                ),
              ),
          ],
          for (final row in rows)
            ListTile(
              dense: true,
              title: Text(row['name'] as String? ?? ''),
              subtitle: Text('${_num(row['percentage']).toStringAsFixed(2)}%'),
              trailing: Text(
                _money(_num(row['amountCents']) / 100),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
        ],
      ),
    );
  }
}

class _DividendCutSettings extends StatelessWidget {
  const _DividendCutSettings({required this.record});

  final Map<String, Object?> record;

  @override
  Widget build(BuildContext context) {
    final byProfit = record['autoCutByProfit'] == true;
    final byProduction = record['autoCutByProduction'] == true;
    final summary = [
      if (byProfit)
        'Ganancia: ${_money(_num(record['autoCutProfitThreshold']))}',
      if (byProduction)
        'Producción: ${_num(record['autoCutProductionThreshold']).toStringAsFixed(0)} dulces',
    ];
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.notifications_active_outlined),
      title: Text(
        summary.isEmpty ? 'Sin umbral automático' : 'Corte automático',
      ),
      subtitle: Text(
        summary.isEmpty
            ? 'Se distribuye la ganancia al cerrar cada período.'
            : '${summary.join(' · ')} · Se activa al alcanzar cualquiera.',
      ),
      trailing: summary.isEmpty
          ? null
          : Text(
              '${_money(_num(record['accumulatedProfitCents']) / 100)}\n'
              '${_num(record['accumulatedProductionUnits']).toStringAsFixed(0)} dulces',
              textAlign: TextAlign.end,
              style: const TextStyle(fontSize: 11),
            ),
    );
  }
}

class _ShareEntry {
  _ShareEntry({required String name, required String percentage})
    : nameController = TextEditingController(text: name),
      percentageController = TextEditingController(text: percentage);

  final TextEditingController nameController;
  final TextEditingController percentageController;

  void dispose() {
    nameController.dispose();
    percentageController.dispose();
  }
}

double _num(Object? value) =>
    value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

String _money(double value) =>
    '${NumberFormat('#,##0.00', 'es').format(value)} CUP';

String _moneyCents(Object? value) => _money(_num(value) / 100);
