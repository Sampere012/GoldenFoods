import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/data/business_repository.dart';
import '../../theme/app_theme.dart';

class WalletScreen extends StatefulWidget {
  const WalletScreen({
    super.key,
    required this.repository,
    required this.actor,
    required this.participant,
  });

  final BusinessRepository repository;
  final String actor;
  final String participant;

  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends State<WalletScreen> {
  late Future<_WalletData> _data = _load();

  String get _participantName =>
      widget.participant == 'owner' ? 'Propietario' : 'Inversor';
  String get _module =>
      widget.participant == 'owner' ? 'owner_wallet' : 'investor_wallet';

  Future<_WalletData> _load() async {
    final balance = await widget.repository.walletBalance(widget.participant);
    final movements = await widget.repository.list(_module);
    final distributions = await widget.repository.distributions();
    final period = distributions.isEmpty
        ? 0
        : distributions.first[widget.participant == 'owner'
                  ? 'owner_cents'
                  : 'investor_cents']
              as int;
    return _WalletData(
      earned: balance['earned']! / 100,
      withdrawn: balance['withdrawn']! / 100,
      available: balance['available']! / 100,
      period: period / 100,
      movements: movements,
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('Billetera del $_participantName')),
    body: FutureBuilder<_WalletData>(
      future: _data,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: Text(
              'No se pudo cargar la billetera: ${snapshot.error}',
              style: const TextStyle(color: AppColors.danger),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final data = snapshot.data!;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _WalletBalanceCard(data: data, participantName: _participantName),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () => _registerWithdrawal(data.available),
                    icon: const Icon(Icons.payments_outlined),
                    label: const Text('Registrar retiro'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => _shareStatement(data),
              icon: const Icon(Icons.share_outlined),
              label: const Text('Compartir estado de cuenta'),
            ),
            const SizedBox(height: 22),
            Text(
              'Últimos movimientos',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            if (data.movements.isEmpty)
              const Card(
                child: ListTile(
                  leading: Icon(Icons.history, color: AppColors.gold),
                  title: Text('Sin retiros registrados'),
                  subtitle: Text(
                    'Las ganancias aparecen cuando se cierre y distribuya un período.',
                  ),
                ),
              )
            else
              for (final movement in data.movements)
                Card(
                  child: ListTile(
                    leading: const Icon(
                      Icons.south_west,
                      color: AppColors.gold,
                    ),
                    title: Text(
                      movement['concept'] as String? ??
                          movement['title'] as String,
                    ),
                    subtitle: Text(movement['date'] as String? ?? ''),
                    trailing: Text(
                      '- ${_money(movement['amount'])}',
                      style: const TextStyle(
                        color: AppColors.danger,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
          ],
        );
      },
    ),
  );

  Future<void> _registerWithdrawal(double available) async {
    final date = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final values = await showDialog<Map<String, String>>(
      context: context,
      builder: (_) => _WithdrawalDialog(available: available),
    );
    if (values == null || !mounted) return;
    try {
      final parsedAmount = double.parse(values['amount']!.replaceAll(',', '.'));
      await widget.repository.withdraw(
        widget.participant,
        (parsedAmount * 100).round(),
        actor: widget.actor,
        date: date,
        concept: values['concept']!.trim().isEmpty
            ? 'Retiro de ganancias'
            : values['concept']!.trim(),
      );
      if (!mounted) return;
      setState(() => _data = _load());
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Retiro registrado.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$error'), backgroundColor: AppColors.danger),
      );
    }
  }

  Future<void> _shareStatement(_WalletData data) async {
    final key = GlobalKey();
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Estado de cuenta'),
        content: RepaintBoundary(
          key: key,
          child: _StatementCard(
            name: _participantName,
            data: data,
            date: DateFormat('dd/MM/yyyy').format(DateTime.now()),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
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
                  throw StateError('No se pudo preparar la imagen.');
                }
                final directory = await getTemporaryDirectory();
                final file = File('${directory.path}/golden_foods_wallet.png');
                await file.writeAsBytes(
                  bytes.buffer.asUint8List(),
                  flush: true,
                );
                if (context.mounted) Navigator.pop(context);
                await SharePlus.instance.share(
                  ShareParams(
                    files: [XFile(file.path, mimeType: 'image/png')],
                    text: 'Estado de cuenta Golden Foods · $_participantName',
                  ),
                );
              } catch (error) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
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

class _WalletData {
  const _WalletData({
    required this.earned,
    required this.withdrawn,
    required this.available,
    required this.period,
    required this.movements,
  });

  final double earned;
  final double withdrawn;
  final double available;
  final double period;
  final List<Map<String, Object?>> movements;
}

class _WalletBalanceCard extends StatelessWidget {
  const _WalletBalanceCard({required this.data, required this.participantName});
  final _WalletData data;
  final String participantName;

  @override
  Widget build(BuildContext context) => Card(
    color: AppColors.surface,
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            participantName.toUpperCase(),
            style: const TextStyle(color: AppColors.gold, letterSpacing: 1.4),
          ),
          const SizedBox(height: 16),
          Text(
            _money(data.available),
            style: Theme.of(context).textTheme.headlineMedium
                ?.copyWith(color: AppColors.goldLight),
          ),
          const Text(
            'Dinero disponible',
            style: TextStyle(color: AppColors.muted),
          ),
          const Divider(height: 28),
          _WalletLine(
            label: 'Ganancias acumuladas',
            value: _money(data.earned),
          ),
          _WalletLine(
            label: 'Ganancias del último período',
            value: _money(data.period),
          ),
          _WalletLine(label: 'Total retirado', value: _money(data.withdrawn)),
        ],
      ),
    ),
  );
}

class _WalletLine extends StatelessWidget {
  const _WalletLine({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(label, style: const TextStyle(color: AppColors.muted)),
        ),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
      ],
    ),
  );
}

class _StatementCard extends StatelessWidget {
  const _StatementCard({
    required this.name,
    required this.data,
    required this.date,
  });
  final String name;
  final _WalletData data;
  final String date;

  @override
  Widget build(BuildContext context) => Container(
    width: 340,
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(
      color: AppColors.background,
      border: Border.all(color: AppColors.gold, width: 2),
      borderRadius: BorderRadius.circular(14),
    ),
    child: DefaultTextStyle(
      style: const TextStyle(color: Colors.white),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Center(
            child: Container(
              width: 56,
              height: 56,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.gold),
              ),
              child: const Text(
                'LOGO\nPENDIENTE',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppColors.goldLight,
                  fontSize: 8,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            'GOLDEN FOODS',
            style: TextStyle(
              color: AppColors.goldLight,
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
          const Text(
            'CONTROL INTEGRAL',
            style: TextStyle(
              color: AppColors.muted,
              letterSpacing: 2,
              fontSize: 11,
            ),
          ),
          const Divider(color: AppColors.gold),
          Text('Estado de cuenta · $name'),
          Text(
            'Fecha del informe: $date',
            style: const TextStyle(color: AppColors.muted),
          ),
          const SizedBox(height: 16),
          _WalletLine(
            label: 'Ganancias acumuladas',
            value: _money(data.earned),
          ),
          _WalletLine(
            label: 'Ganancias del período',
            value: _money(data.period),
          ),
          _WalletLine(label: 'Total retirado', value: _money(data.withdrawn)),
          const Divider(color: AppColors.gold),
          _WalletLine(label: 'Saldo disponible', value: _money(data.available)),
          const SizedBox(height: 8),
          const Text(
            'Últimos movimientos',
            style: TextStyle(
              color: AppColors.goldLight,
              fontWeight: FontWeight.bold,
            ),
          ),
          if (data.movements.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 5),
              child: Text(
                'Sin retiros registrados',
                style: TextStyle(color: AppColors.muted, fontSize: 11),
              ),
            )
          else
            for (final movement in data.movements.take(3))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text(
                  '${movement['date'] ?? ''} · ${movement['concept'] ?? movement['title']} · -${_money(movement['amount'])}',
                  style: const TextStyle(color: AppColors.muted, fontSize: 10),
                ),
              ),
          const SizedBox(height: 10),
          const Text(
            'Registro contable interno',
            style: TextStyle(color: AppColors.muted, fontSize: 10),
          ),
        ],
      ),
    ),
  );
}

String _money(Object? value) =>
    '${NumberFormat('#,##0.00', 'es').format(value is num ? value : 0)} CUP';

class _WithdrawalDialog extends StatefulWidget {
  const _WithdrawalDialog({required this.available});
  final double available;

  @override
  State<_WithdrawalDialog> createState() => _WithdrawalDialogState();
}

class _WithdrawalDialogState extends State<_WithdrawalDialog> {
  late final TextEditingController _amountController;
  late final TextEditingController _conceptController;
  final _formKey = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    _amountController = TextEditingController();
    _conceptController = TextEditingController(text: 'Retiro de ganancias');
  }

  @override
  void dispose() {
    _amountController.dispose();
    _conceptController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Registrar retiro'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Disponible: ${_money(widget.available)}'),
            const SizedBox(height: 14),
            TextFormField(
              controller: _amountController,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(labelText: 'Importe (CUP)'),
              validator: (value) {
                final number = double.tryParse(
                  (value ?? '').replaceAll(',', '.'),
                );
                if (number == null || number <= 0) {
                  return 'Introduce un importe válido';
                }
                if (number > widget.available) {
                  return 'Supera el saldo disponible';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _conceptController,
              decoration: const InputDecoration(labelText: 'Concepto'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () {
            if (_formKey.currentState!.validate()) {
              Navigator.of(context).pop({
                'amount': _amountController.text,
                'concept': _conceptController.text,
              });
            }
          },
          child: const Text('Guardar retiro'),
        ),
      ],
    );
  }
}
