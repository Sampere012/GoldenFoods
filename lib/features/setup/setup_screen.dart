import 'package:material_ui/material_ui.dart';

import '../../core/config/ipb_gate.dart';
import '../../core/data/business_repository.dart';
import '../../theme/app_theme.dart';

/// Configuración inicial del negocio. No activa autenticación ni siembra datos
/// de ejemplo: solo guarda las decisiones que condicionan módulos y cálculos.
class SetupScreen extends StatefulWidget {
  const SetupScreen({
    super.key,
    required this.repository,
    required this.onComplete,
  });

  final BusinessRepository repository;
  final VoidCallback onComplete;

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _businessName = TextEditingController(text: 'Mi negocio');
  String _mode = 'mixto';
  bool _ipb = true;
  bool _pos = true;
  bool _saving = false;

  @override
  void dispose() {
    _businessName.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _businessName.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Indica el nombre del negocio.')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final actor = 'configuración inicial';
      await widget.repository.setSetting('business_name', name, actor: actor);
      await widget.repository.setSetting('business_mode', _mode, actor: actor);
      await widget.repository.setSetting('pos_enabled', '$_pos', actor: actor);
      await widget.repository.setSetting(
        'product_variants_enabled',
        'true',
        actor: actor,
      );
      await widget.repository.setSetting(
        'ipb_stock_policy',
        IpbDefaults.stockPolicy,
        actor: actor,
      );
      await widget.repository.setSetting(
        'ipb_cost_method',
        IpbDefaults.costMethod,
        actor: actor,
      );
      await widget.repository.setSetting(
        'ipb_base_currency',
        IpbDefaults.baseCurrency,
        actor: actor,
      );
      await widget.repository.setIpbEnabled(_ipb, actor: actor);
      await widget.repository.setSetting(
        'setup_completed',
        'true',
        actor: actor,
      );
      if (!mounted) return;
      widget.onComplete();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('No se pudo guardar la configuración: $error'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Image.asset(
                        'images/icono/logo.png',
                        width: 64,
                        height: 64,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Configuración inicial',
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Estas decisiones se guardan en el dispositivo. Podrás cambiarlas después desde Configuración; IPB se puede activar o desactivar en caliente.',
                        style: TextStyle(color: AppColors.muted),
                      ),
                      const SizedBox(height: 20),
                      TextField(
                        controller: _businessName,
                        decoration: const InputDecoration(
                          labelText: 'Nombre del negocio',
                          prefixIcon: Icon(Icons.business_outlined),
                        ),
                      ),
                      const SizedBox(height: 14),
                      DropdownButtonFormField<String>(
                        initialValue: _mode,
                        decoration: const InputDecoration(
                          labelText: 'Modo de operación',
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'elaboracion',
                            child: Text('Elaboración y producción'),
                          ),
                          DropdownMenuItem(
                            value: 'venta_directa',
                            child: Text('Venta directa / POS'),
                          ),
                          DropdownMenuItem(
                            value: 'mixto',
                            child: Text('Mixto'),
                          ),
                        ],
                        onChanged: (value) =>
                            setState(() => _mode = value ?? 'mixto'),
                      ),
                      const SizedBox(height: 12),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Inventario valorado (IPB)'),
                        subtitle: const Text(
                          'Kardex, costo promedio y valoración a costo.',
                        ),
                        value: _ipb,
                        onChanged: (value) => setState(() => _ipb = value),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Venta POS presencial'),
                        subtitle: const Text(
                          'Carrito rápido y cobro inmediato.',
                        ),
                        value: _pos,
                        onChanged: (value) => setState(() => _pos = value),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Los productos genéricos admiten tallas/colores con stock, precio y movimientos propios.',
                        style: TextStyle(color: AppColors.muted, fontSize: 12),
                      ),
                      const SizedBox(height: 8),
                      Card(
                        color: AppColors.surface,
                        child: const Padding(
                          padding: EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Política fija de esta versión'),
                              SizedBox(height: 4),
                              Text(
                                IpbDefaults.policyNote,
                                style: TextStyle(
                                  color: AppColors.muted,
                                  fontSize: 12,
                                ),
                              ),
                              SizedBox(height: 4),
                              Text(
                                IpbDefaults.currencyNote,
                                style: TextStyle(
                                  color: AppColors.muted,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: _saving ? null : _save,
                          icon: const Icon(Icons.check),
                          label: Text(
                            _saving ? 'Guardando…' : 'Guardar y continuar',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
