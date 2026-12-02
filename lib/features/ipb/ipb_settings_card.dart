import 'package:material_ui/material_ui.dart';

import '../../core/config/ipb_gate.dart';
import '../../core/data/business_repository.dart';
import '../../theme/app_theme.dart';
import 'ipb_kardex_page.dart';

/// Tarjeta de configuración de IPB. El switch escribe la bandera persistida y
/// el [IpbGate] oculta/muestra el resto de la app de inmediato.
class IpbSettingsCard extends StatefulWidget {
  const IpbSettingsCard({
    super.key,
    required this.repository,
    required this.actor,
  });

  final BusinessRepository repository;
  final String actor;

  @override
  State<IpbSettingsCard> createState() => _IpbSettingsCardState();
}

class _IpbSettingsCardState extends State<IpbSettingsCard> {
  // ignore: prefer_final_fields
  late Future<_IpbSettings> _settings = _load();

  Future<_IpbSettings> _load() async {
    final results = await Future.wait([
      widget.repository.getSetting('ipb_cost_method'),
      widget.repository.getSetting('ipb_stock_policy'),
      widget.repository.getSetting('ipb_base_currency'),
    ]);
    return _IpbSettings(
      costMethod: results[0] ?? IpbDefaults.costMethod,
      stockPolicy: results[1] ?? IpbDefaults.stockPolicy,
      baseCurrency: results[2] ?? IpbDefaults.baseCurrency,
    );
  }

  Future<void> _toggle(bool value) async {
    try {
      await widget.repository.setIpbEnabled(value, actor: widget.actor);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            value
                ? 'IPB activado. Los saldos de apertura se inicializaron desde el stock actual.'
                : 'IPB desactivado. El histórico y las existencias se conservan.',
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo cambiar IPB: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(
                Icons.account_balance_outlined,
                color: AppColors.gold,
              ),
              title: const Text('Inventario valorado (IPB)'),
              subtitle: const Text(
                'Costo promedio ponderado, kardex y movimientos atómicos por operación.',
              ),
              trailing: ValueListenableBuilder<bool>(
                valueListenable: widget.repository.ipbGate,
                builder: (context, enabled, _) =>
                    Switch(value: enabled, onChanged: _toggle),
              ),
            ),
            FutureBuilder<_IpbSettings>(
              future: _settings,
              builder: (context, snapshot) {
                final settings = snapshot.data;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Row(
                      label: 'Método de costo',
                      value: settings == null
                          ? '…'
                          : settings.costMethod == 'weighted_average'
                          ? 'Promedio ponderado'
                          : settings.costMethod,
                    ),
                    _Row(
                      label: 'Política sin stock',
                      value: settings == null
                          ? '…'
                          : settings.stockPolicy == 'block'
                          ? 'Bloquear venta'
                          : settings.stockPolicy,
                    ),
                    _Row(
                      label: 'Moneda base',
                      value: settings?.baseCurrency ?? IpbDefaults.baseCurrency,
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      IpbDefaults.policyNote,
                      style: TextStyle(color: AppColors.muted, fontSize: 12),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      IpbDefaults.currencyNote,
                      style: TextStyle(color: AppColors.muted, fontSize: 12),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 10),
            ValueListenableBuilder<bool>(
              valueListenable: widget.repository.ipbGate,
              builder: (context, enabled, _) {
                if (!enabled) return const SizedBox.shrink();
                return OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          IpbKardexPage(repository: widget.repository),
                    ),
                  ),
                  icon: const Icon(Icons.history),
                  label: const Text('Ver kardex y valoración'),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(children: [Text(label), const Spacer(), Text(value)]),
  );
}

class _IpbSettings {
  const _IpbSettings({
    required this.costMethod,
    required this.stockPolicy,
    required this.baseCurrency,
  });

  final String costMethod;
  final String stockPolicy;
  final String baseCurrency;
}
