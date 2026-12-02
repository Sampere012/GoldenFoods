import 'package:material_ui/material_ui.dart';

import '../../core/data/business_repository.dart';
import '../../core/services/vshop_api_service.dart';
import '../../core/services/vshop_sync_service.dart';
import '../../theme/app_theme.dart';

/// Tarjeta de Ajustes. La sección «Tienda» del menú solo aparece cuando está
/// activada, tiene URL/token y la última verificación fue correcta.
class VShopSettingsCard extends StatefulWidget {
  const VShopSettingsCard({
    super.key,
    required this.repository,
    required this.actor,
  });

  final BusinessRepository repository;
  final String actor;

  @override
  State<VShopSettingsCard> createState() => _VShopSettingsCardState();
}

class _VShopSettingsCardState extends State<VShopSettingsCard> {
  late final VShopApiService _api = VShopApiService(widget.repository);
  late final TextEditingController _url = TextEditingController();
  late final TextEditingController _token = TextEditingController();
  late final TextEditingController _currency = TextEditingController(
    text: 'CUP',
  );
  late final TextEditingController _symbol = TextEditingController(text: '\$');
  late final TextEditingController _category = TextEditingController();
  late final TextEditingController _storeName = TextEditingController();
  late final TextEditingController _storeWhatsapp = TextEditingController();
  late final TextEditingController _storePhone = TextEditingController();
  late final TextEditingController _storeEmail = TextEditingController();
  late final TextEditingController _storeAddress = TextEditingController();
  late final TextEditingController _storeCity = TextEditingController();

  bool _loading = true;
  bool _busy = false;
  bool _obscure = true;
  bool _enabled = false;
  bool _autoSync = true;
  bool _hasToken = false;
  bool _connected = false;
  String _paymentMethod = 'Efectivo';
  String _lastSync = '';
  String _error = '';
  String _storeCurrency = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _url.dispose();
    _token.dispose();
    _currency.dispose();
    _symbol.dispose();
    _category.dispose();
    _storeName.dispose();
    _storeWhatsapp.dispose();
    _storePhone.dispose();
    _storeEmail.dispose();
    _storeAddress.dispose();
    _storeCity.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final enabled = await widget.repository.getSetting('vshop_enabled');
      final url = await widget.repository.getSetting('vshop_base_url');
      final currency = await widget.repository.getSetting('vshop_currency');
      final symbol = await widget.repository.getSetting(
        'vshop_currency_symbol',
      );
      final autoSync = await widget.repository.getSetting('vshop_auto_sync');
      final payment = await widget.repository.getSetting(
        'vshop_default_payment_method',
      );
      final connected = await widget.repository.getSetting('vshop_connected');
      final lastSync = await widget.repository.getSetting('vshop_last_sync');
      final error = await widget.repository.getSetting('vshop_last_error');
      final storeName = await widget.repository.getSetting('vshop_store_name');
      final storeCurrency = await widget.repository.getSetting(
        'vshop_store_currency',
      );
      var hasToken = false;
      try {
        hasToken = await _api.hasToken();
      } catch (_) {
        // En escritorio o tests el almacén seguro puede no estar disponible.
      }
      final business = await Future.wait([
        widget.repository.getSetting('vshop_store_phone'),
        widget.repository.getSetting('vshop_store_email'),
        widget.repository.getSetting('vshop_store_address'),
        widget.repository.getSetting('vshop_store_city'),
        widget.repository.getSetting('vshop_store_whatsapp'),
      ]);
      // Si la tienda ya estaba vinculada, tomamos los datos publicados desde
      // VShop para no sobrescribirlos con campos vacíos al guardar.
      if (hasToken && connected == 'true' && url != null && url.isNotEmpty) {
        try {
          final remote = await _api.getStore();
          if (remote.name.isNotEmpty) _storeName.text = remote.name;
          if (remote.whatsappNumber.isNotEmpty) {
            _storeWhatsapp.text = remote.whatsappNumber;
          }
          if (remote.phone.isNotEmpty) _storePhone.text = remote.phone;
          if (remote.email.isNotEmpty) _storeEmail.text = remote.email;
          if (remote.address.isNotEmpty) _storeAddress.text = remote.address;
          if (remote.city.isNotEmpty) _storeCity.text = remote.city;
        } catch (_) {
          // La carga remota es opcional; se reintenta al verificar.
        }
      }
      if (!mounted) return;
      setState(() {
        _enabled = enabled == 'true';
        _autoSync = autoSync != 'false';
        _url.text = url ?? '';
        _currency.text = currency ?? 'CUP';
        _symbol.text = symbol ?? '\$';
        _paymentMethod = payment ?? 'Efectivo';
        _connected = connected == 'true';
        _lastSync = lastSync ?? '';
        _error = error ?? '';
        _storeName.text = _storeName.text.isEmpty
            ? storeName ?? ''
            : _storeName.text;
        _storeCurrency = storeCurrency ?? '';
        _storeWhatsapp.text = business[4] ?? _storeWhatsapp.text;
        _storePhone.text = business[0] ?? _storePhone.text;
        _storeEmail.text = business[1] ?? _storeEmail.text;
        _storeAddress.text = business[2] ?? _storeAddress.text;
        _storeCity.text = business[3] ?? _storeCity.text;
        _hasToken = hasToken;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted) _message('$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveAndVerify({bool verify = true}) async {
    final url = _url.text.trim();
    final currency = _currency.text.trim().isEmpty
        ? 'CUP'
        : _currency.text.trim();
    final symbol = _symbol.text.trim();
    final actor = widget.actor.isEmpty ? 'sistema' : widget.actor;
    await widget.repository.setSetting(
      'vshop_enabled',
      '$_enabled',
      actor: actor,
    );
    await widget.repository.setSetting('vshop_base_url', url, actor: actor);
    await widget.repository.setSetting(
      'vshop_currency',
      currency,
      actor: actor,
    );
    await widget.repository.setSetting(
      'vshop_currency_symbol',
      symbol,
      actor: actor,
    );
    await widget.repository.setSetting(
      'vshop_auto_sync',
      '$_autoSync',
      actor: actor,
    );
    await widget.repository.setSetting(
      'vshop_default_payment_method',
      _paymentMethod,
      actor: actor,
    );
    final token = _token.text.trim();
    if (token.isNotEmpty) {
      await _api.saveToken(token);
      _token.clear();
      _hasToken = true;
    }
    if (verify && _enabled && url.isNotEmpty && _hasToken) {
      try {
        final service = VShopSyncService(widget.repository, api: _api);
        final info = await service.verifyConnection();
        _connected = true;
        _error = '';
        _storeName.text = info.name;
        _storeCurrency = info.currency;
      } catch (error) {
        _connected = false;
        _error = '$error';
        await VShopSyncService(
          widget.repository,
          api: _api,
        ).markDisconnected(error);
      }
    }
    if (_connected && _hasToken && _storeName.text.trim().isNotEmpty) {
      try {
        final info = await _api.updateStoreInfo(
          storeName: _storeName.text,
          phone: _storePhone.text,
          email: _storeEmail.text,
          address: _storeAddress.text,
          city: _storeCity.text,
          whatsappNumber: _storeWhatsapp.text,
        );
        await widget.repository.setSetting(
          'vshop_store_name',
          info.name,
          actor: actor,
        );
        await widget.repository.setSetting(
          'vshop_store_phone',
          info.phone,
          actor: actor,
        );
        await widget.repository.setSetting(
          'vshop_store_email',
          info.email,
          actor: actor,
        );
        await widget.repository.setSetting(
          'vshop_store_address',
          info.address,
          actor: actor,
        );
        await widget.repository.setSetting(
          'vshop_store_city',
          info.city,
          actor: actor,
        );
        await widget.repository.setSetting(
          'vshop_store_whatsapp',
          info.whatsappNumber,
          actor: actor,
        );
      } catch (error) {
        _error = '$error';
      }
    }
    await _load();
  }

  Future<void> _sync() async {
    final result = await VShopSyncService(
      widget.repository,
      api: _api,
    ).syncAll();
    if (!mounted) return;
    _message(
      result.ok
          ? 'Sincronización lista: ${result.published} producto(s), '
                '${result.pulled} pedido(s), ${result.statusPushed} estado(s).'
          : 'Sincronización con avisos: ${result.errors.join(' · ')}',
    );
    await _load();
  }

  Future<void> _createCategory() async {
    final name = _category.text.trim();
    if (name.isEmpty) {
      _message('Escribe el nombre de la categoría.');
      return;
    }
    final created = await _api.createCategory(name);
    _category.clear();
    if (mounted) _message('Categoría «${created.name}» creada en VShop.');
  }

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }
    final status = !_enabled
        ? 'Desactivada'
        : !_hasToken || _url.text.trim().isEmpty
        ? 'Faltan URL o token'
        : _connected
        ? 'Conectada'
            '${_storeName.text.trim().isEmpty ? '' : ' · ${_storeName.text.trim()}'}'
        : 'Sin conexión verificada';
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.storefront, color: AppColors.gold),
              title: const Text('Tienda virtual (VShop)'),
              subtitle: Text(status),
              value: _enabled,
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _enabled = value),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _url,
              enabled: !_busy,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'URL base de VShop',
                hintText: 'https://tienda.ejemplo.com/b/la-linda',
                prefixIcon: Icon(Icons.link),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _token,
              enabled: !_busy,
              obscureText: _obscure,
              decoration: InputDecoration(
                labelText: _hasToken
                    ? 'Token (dejar vacío para conservar)'
                    : 'Token API',
                prefixIcon: const Icon(Icons.key_outlined),
                suffixIcon: IconButton(
                  tooltip: _obscure ? 'Mostrar token' : 'Ocultar token',
                  icon: Icon(
                    _obscure
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'El token se guarda en el almacén seguro de Android; no viaja en los respaldos.',
              style: TextStyle(color: AppColors.muted, fontSize: 12),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _currency,
                    enabled: !_busy,
                    decoration: const InputDecoration(
                      labelText: 'Moneda de la tienda',
                      hintText: 'CUP',
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 90,
                  child: TextField(
                    controller: _symbol,
                    enabled: !_busy,
                    decoration: const InputDecoration(labelText: 'Símbolo'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              'Datos del negocio en la web',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            const Text(
              'Nombre, WhatsApp, teléfono y dirección se publican en VShop para que el cliente sepa dónde y cómo pedir.',
              style: TextStyle(color: AppColors.muted, fontSize: 12),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _storeName,
              enabled: !_busy,
              decoration: const InputDecoration(
                labelText: 'Nombre de la tienda',
                hintText: 'Golden Foods',
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _storeWhatsapp,
                    enabled: !_busy,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'WhatsApp',
                      hintText: '5355512345',
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _storePhone,
                    enabled: !_busy,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(labelText: 'Teléfono'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _storeEmail,
              enabled: !_busy,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'Correo'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _storeAddress,
              enabled: !_busy,
              decoration: const InputDecoration(
                labelText: 'Dirección',
                hintText: 'Calle, número y barrio',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _storeCity,
              enabled: !_busy,
              decoration: const InputDecoration(labelText: 'Ciudad'),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: _paymentMethod,
              decoration: const InputDecoration(
                labelText: 'Cobro de pedidos web',
              ),
              items: const [
                DropdownMenuItem(value: 'Efectivo', child: Text('Efectivo')),
                DropdownMenuItem(
                  value: 'Transferencia',
                  child: Text('Transferencia'),
                ),
              ],
              onChanged: _busy
                  ? null
                  : (value) =>
                        setState(() => _paymentMethod = value ?? 'Efectivo'),
            ),
            const SizedBox(height: 4),
            const Text(
              'El cobro se registra al marcar el pedido como entregado. Sin conversión de moneda.',
              style: TextStyle(color: AppColors.muted, fontSize: 12),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.sync, color: AppColors.gold),
              title: const Text('Sincronizar al haber conexión'),
              value: _autoSync,
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _autoSync = value),
            ),
            if (_storeCurrency.isNotEmpty &&
                _storeCurrency.toUpperCase() !=
                    _currency.text.trim().toUpperCase())
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  'La tienda informa $_storeCurrency y la app usa '
                  '${_currency.text.trim()}. No se aplica conversión.',
                  style: const TextStyle(
                    color: AppColors.goldLight,
                    fontSize: 12,
                  ),
                ),
              ),
            if (_error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  'Último error: $_error',
                  style: const TextStyle(color: AppColors.danger, fontSize: 12),
                ),
              ),
            if (_lastSync.isNotEmpty)
              Text(
                'Última sincronización: $_lastSync',
                style: const TextStyle(color: AppColors.muted, fontSize: 12),
              ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: _busy
                      ? null
                      : () => _run(() => _saveAndVerify(verify: true)),
                  icon: const Icon(Icons.link),
                  label: const Text('Guardar y probar conexión'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy || !_connected ? null : () => _run(_sync),
                  icon: const Icon(Icons.sync),
                  label: const Text('Sincronizar ahora'),
                ),
              ],
            ),
            const SizedBox(height: 14),
            const Divider(height: 1),
            const SizedBox(height: 12),
            Text('Categorías', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            const Text(
              'Las categorías se crean en VShop y se asignan por producto desde «Tienda».',
              style: TextStyle(color: AppColors.muted, fontSize: 12),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _category,
                    enabled: !_busy && _connected,
                    decoration: const InputDecoration(
                      labelText: 'Nueva categoría',
                      hintText: 'Ej. Bebidas frías',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: 'Crear categoría en VShop',
                  onPressed: _busy || !_connected
                      ? null
                      : () => _run(_createCategory),
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
