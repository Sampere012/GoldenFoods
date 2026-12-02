import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../core/data/business_repository.dart';
import '../../core/services/notification_service.dart';
import '../../core/services/scheduled_backup_service.dart';
import '../../theme/app_theme.dart';
import '../dividends/dividends_screen.dart';
import '../modules/module_catalog.dart';
import '../modules/module_screen.dart';
import '../notifications/notifications_center.dart';
import '../reports/reports_screen.dart';
import '../settings/settings_screen.dart';
import '../vshop/vshop_store_page.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.repository, required this.user});

  final BusinessRepository repository;
  final Map<String, Object?> user;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  int _tab = 0;
  int _refreshRevision = 0;
  late Future<Map<String, Object?>> _summary = widget.repository
      .dashboardSummary();
  late Future<_HomeAlerts> _alerts = _loadAlerts();
  late Future<bool> _vshopConfigured = _loadVShopConfigured();
  String get _actor => widget.user['name'] as String? ?? 'Propietario';

  @override
  void initState() {
    super.initState();
    _initializeNotifications();
  }

  /// La tienda sólo se muestra en el menú cuando URL, activación y verificación
  /// están listas. Los pedidos offline nunca se mezclan con los de la web.
  Future<bool> _loadVShopConfigured() async {
    final values = await Future.wait([
      widget.repository.getSetting('vshop_enabled'),
      widget.repository.getSetting('vshop_base_url'),
      widget.repository.getSetting('vshop_connected'),
    ]);
    return values[0] == 'true' &&
        (values[1] ?? '').trim().isNotEmpty &&
        values[2] == 'true';
  }

  Future<void> _initializeNotifications() async {
    if (!kIsWeb && Platform.isAndroid) {
      try {
        if (!await NotificationService.hasPermission()) {
          await NotificationService.requestPermission();
        }
        await ScheduledBackupService.restoreSchedule(widget.repository);
        await ScheduledBackupService.notifyPendingAlertsIfNeeded(
          widget.repository,
        );
        if (mounted) setState(() => _alerts = _loadAlerts());
      } catch (error) {
        debugPrint('No se pudieron preparar las notificaciones: $error');
      }
    }
    final payload = NotificationService.takePendingPayload();
    if (payload != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _handleNotificationPayload(payload);
      });
    }
  }

  Future<_HomeAlerts> _loadAlerts() async {
    final results = await Future.wait([
      widget.repository.lowStockCount(),
      widget.repository.getSetting('daily_backup_enabled'),
    ]);
    return _HomeAlerts(
      lowStock: results[0] as int,
      backgroundAlertsEnabled: results[1] == 'true',
    );
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) {
      return _WebProductionHome(repository: widget.repository, actor: _actor);
    }
    final pages = [
      _DashboardPage(summary: _summary, onRefresh: _refresh),
      _InventoryPage(
        key: ValueKey('inventory-$_refreshRevision'),
        repository: widget.repository,
        actor: _actor,
        onOpenPurchases: () => _openModule(
          ModuleCatalog.modules.firstWhere(
            (module) => module.id == 'purchases',
          ),
        ),
      ),
      ReportsScreen(
        key: ValueKey('reports-$_refreshRevision'),
        repository: widget.repository,
        actor: _actor,
      ),
      DividendsScreen(
        key: ValueKey('dividends-$_refreshRevision'),
        repository: widget.repository,
        actor: _actor,
        embedded: true,
      ),
    ];
    return Scaffold(
      key: _scaffoldKey,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Abrir menú',
          onPressed: () => _scaffoldKey.currentState?.openDrawer(),
          icon: const Icon(Icons.menu),
        ),
        title: const Text('Golden Foods'),
        actions: [
          IconButton(
            tooltip: 'Centro de notificaciones',
            onPressed: _showNotifications,
            icon: FutureBuilder<_HomeAlerts>(
              future: _alerts,
              builder: (context, snapshot) {
                final count = snapshot.data?.notifications.length ?? 0;
                return Badge(
                  isLabelVisible: count > 0,
                  label: Text('$count'),
                  child: const Icon(Icons.notifications_none),
                );
              },
            ),
          ),
          IconButton(
            tooltip: 'Actualizar panel',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      drawer: _AppDrawer(
        onSelectHome: () => _selectTab(0),
        onSelectInventory: () => _selectTab(1),
        onSelectReports: () => _selectTab(2),
        onSelectDividends: () => _selectTab(3),
        onOpenModule: _openModule,
        onOpenSettings: _openSettings,
        vshopConfigured: _vshopConfigured,
        onOpenVShopStore: _openVShopStore,
      ),
      body: IndexedStack(index: _tab, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (index) {
          if (index == 4) {
            _scaffoldKey.currentState?.openDrawer();
          } else {
            setState(() => _tab = index);
          }
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Inicio',
          ),
          NavigationDestination(
            icon: Icon(Icons.inventory_2_outlined),
            selectedIcon: Icon(Icons.inventory_2),
            label: 'Inventario',
          ),
          NavigationDestination(
            icon: Icon(Icons.bar_chart_outlined),
            selectedIcon: Icon(Icons.bar_chart),
            label: 'Reportes',
          ),
          NavigationDestination(
            icon: Icon(Icons.pie_chart),
            selectedIcon: Icon(Icons.pie_chart),
            label: 'Dividendos',
          ),
          NavigationDestination(
            icon: Icon(Icons.grid_view_outlined),
            label: 'Más',
          ),
        ],
      ),
    );
  }

  void _selectTab(int index) {
    // Solo cerramos el menú lateral cuando está abierto. Llamar a pop()
    // desde el banner de existencias eliminaba la pantalla principal y
    // dejaba un fondo negro sin forma de volver.
    if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
      Navigator.of(context).pop();
    }
    setState(() => _tab = index);
  }

  void _refresh() {
    setState(() {
      _refreshRevision++;
      _summary = widget.repository.dashboardSummary();
      _alerts = _loadAlerts();
      _vshopConfigured = _loadVShopConfigured();
    });
  }

  Future<void> _showNotifications() async {
    _HomeAlerts alerts;
    try {
      alerts = await _alerts;
    } catch (_) {
      alerts = const _HomeAlerts(lowStock: 0, backgroundAlertsEnabled: true);
    }
    if (!mounted) return;
    await showNotificationsCenter(
      context: context,
      notifications: alerts.notifications,
      onSelect: _handleNotificationSelection,
      onOpenSettings: _openSettings,
    );
  }

  Future<void> _handleNotificationPayload(String? payload) async {
    if (payload == null) return;
    if (payload == 'inventory') {
      _selectTab(1);
    } else if (payload == 'settings') {
      await _openSettings();
    } else if (payload == 'orders') {
      await _openModule(
        ModuleCatalog.modules.firstWhere((module) => module.id == 'orders'),
        filter: 'web',
      );
    } else if (payload == 'notifications') {
      await _showNotifications();
    }
  }

  void _handleNotificationSelection(AppNotification notification) {
    if (notification.destination == NotificationDestination.inventory) {
      _selectTab(1);
    } else if (notification.destination == NotificationDestination.settings) {
      _openSettings();
    } else if (notification.destination == NotificationDestination.orders) {
      _openModule(
        ModuleCatalog.modules.firstWhere((module) => module.id == 'orders'),
        filter: 'web',
      );
    }
  }

  Future<void> _openModule(ModuleSpec spec, {String? filter}) async {
    if (kIsWeb && spec.id != 'production') return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ModuleScreen(
          spec: spec,
          repository: widget.repository,
          actor: _actor,
          canDelete: true,
          originFilter: filter,
        ),
      ),
    );
    if (mounted) _refresh();
  }

  Future<void> _openSettings() async {
    if (kIsWeb) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            SettingsScreen(repository: widget.repository, actor: _actor),
      ),
    );
    if (mounted) _refresh();
  }

  Future<void> _openVShopStore() async {
    if (kIsWeb) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            VShopStorePage(repository: widget.repository, actor: _actor),
      ),
    );
    if (mounted) _refresh();
  }
}

class _WebProductionHome extends StatelessWidget {
  const _WebProductionHome({required this.repository, required this.actor});

  final BusinessRepository repository;
  final String actor;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Producción')),
    body: ModuleScreen(
      spec: ModuleCatalog.modules.firstWhere(
        (module) => module.id == 'production',
      ),
      repository: repository,
      actor: actor,
      canDelete: true,
    ),
  );
}

class _HomeAlerts {
  const _HomeAlerts({
    required this.lowStock,
    required this.backgroundAlertsEnabled,
  });

  final int lowStock;
  final bool backgroundAlertsEnabled;
  List<AppNotification> get notifications => buildHomeNotifications(
    lowStock: lowStock,
    backgroundAlertsEnabled: backgroundAlertsEnabled,
  );
}

class _AppDrawer extends StatelessWidget {
  const _AppDrawer({
    required this.onSelectHome,
    required this.onSelectInventory,
    required this.onSelectReports,
    required this.onSelectDividends,
    required this.onOpenModule,
    required this.onOpenSettings,
    required this.vshopConfigured,
    required this.onOpenVShopStore,
  });

  final VoidCallback onSelectHome;
  final VoidCallback onSelectInventory;
  final VoidCallback onSelectReports;
  final VoidCallback onSelectDividends;
  final ValueChanged<ModuleSpec> onOpenModule;
  final VoidCallback onOpenSettings;
  final Future<bool> vshopConfigured;
  final VoidCallback onOpenVShopStore;

  @override
  Widget build(BuildContext context) {
    ModuleSpec module(String id) =>
        ModuleCatalog.modules.firstWhere((item) => item.id == id);
    return Drawer(
      child: SafeArea(
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(20, 22, 16, 20),
              color: AppColors.gold,
              child: Row(
                children: [
                  SizedBox(
                    width: 40,
                    height: 40,
                    child: Image.asset(
                      'images/icono/logo.png',
                      fit: BoxFit.contain,
                    ),
                  ),
                  SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'GOLDEN FOODS',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.black,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            _DrawerItem(
              icon: Icons.home_outlined,
              title: 'Inicio',
              onTap: onSelectHome,
            ),
            _DrawerItem(
              icon: Icons.inventory_2_outlined,
              title: 'Inventario',
              onTap: onSelectInventory,
            ),
            _DrawerItem(
              icon: Icons.bar_chart_outlined,
              title: 'Reportes',
              onTap: onSelectReports,
            ),
            _DrawerItem(
              icon: Icons.pie_chart,
              title: 'Dividendos',
              onTap: onSelectDividends,
            ),
            const Divider(height: 22),
            _DrawerItem(
              icon: Icons.menu_book_outlined,
              title: 'Recetas y costos',
              onTap: () => onOpenModule(module('products')),
            ),
            _DrawerItem(
              icon: Icons.bakery_dining_outlined,
              title: 'Producción',
              onTap: () => onOpenModule(module('production')),
            ),
            _DrawerItem(
              icon: Icons.receipt_long_outlined,
              title: 'Pedidos',
              onTap: () => onOpenModule(module('orders')),
            ),
            FutureBuilder<bool>(
              future: vshopConfigured,
              initialData: false,
              builder: (context, snapshot) => snapshot.data == true
                  ? _DrawerItem(
                      icon: Icons.shopping_bag_outlined,
                      title: 'Pedidos de tienda virtual',
                      onTap: onOpenVShopStore,
                    )
                  : const SizedBox.shrink(),
            ),
            _DrawerItem(
              icon: Icons.account_balance_wallet_outlined,
              title: 'Finanzas',
              onTap: () => onOpenModule(module('cash')),
            ),
            _DrawerItem(
              icon: Icons.insights_outlined,
              title: 'Ganancias y estadísticas',
              onTap: onSelectReports,
            ),
            const Divider(height: 22),
            _DrawerItem(
              icon: Icons.settings_outlined,
              title: 'Configuración',
              onTap: onOpenSettings,
            ),
          ],
        ),
      ),
    );
  }
}

class _DrawerItem extends StatelessWidget {
  const _DrawerItem({
    required this.icon,
    required this.title,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon, color: AppColors.gold),
    title: Text(title),
    onTap: onTap,
  );
}

class _InventoryPage extends StatelessWidget {
  const _InventoryPage({
    super.key,
    required this.repository,
    required this.actor,
    required this.onOpenPurchases,
  });

  final BusinessRepository repository;
  final String actor;
  final VoidCallback onOpenPurchases;

  @override
  Widget build(BuildContext context) => ModuleScreen(
    spec: ModuleCatalog.modules.firstWhere(
      (module) => module.id == 'inventory',
    ),
    repository: repository,
    actor: actor,
    canDelete: true,
    embedded: true,
    headerAction: FilledButton.tonalIcon(
      onPressed: onOpenPurchases,
      icon: const Icon(Icons.add_shopping_cart),
      label: const Text('Registrar compra'),
    ),
  );
}

class _DashboardPage extends StatelessWidget {
  const _DashboardPage({required this.summary, required this.onRefresh});

  final Future<Map<String, Object?>> summary;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final date = DateFormat('EEEE d MMMM y', 'es').format(DateTime.now());
    return RefreshIndicator(
      onRefresh: () async => onRefresh(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Text(date, style: const TextStyle(color: AppColors.muted)),
          const SizedBox(height: 12),
          FutureBuilder<Map<String, Object?>>(
            future: summary,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return _ErrorCard(
                  message: 'Error al cargar el resumen: ${snapshot.error}',
                );
              }
              if (!snapshot.hasData) {
                return const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              final data = snapshot.data!;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GridView.count(
                    crossAxisCount: MediaQuery.sizeOf(context).width > 650
                        ? 4
                        : 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10,
                    childAspectRatio: 1.28,
                    children: [
                      _MetricCard(
                        label: 'Ventas cobradas hoy',
                        value: _money(data['income']),
                        icon: Icons.trending_up,
                      ),
                      _MetricCard(
                        label: 'Gastos registrados hoy',
                        value: _money(data['expenses']),
                        icon: Icons.trending_down,
                      ),
                      _MetricCard(
                        label: 'Ganancia estimada hoy',
                        value: _money(data['netToday']),
                        icon: Icons.insights,
                      ),
                      _MetricCard(
                        label: 'Producción hoy',
                        value: '${_formatQuantity(data['produced'])} uds.',
                        icon: Icons.bakery_dining,
                      ),
                      _MetricCard(
                        label: 'Pedidos por completar',
                        value: '${data['pendingOrders']}',
                        icon: Icons.pending_actions,
                      ),
                      _MetricCard(
                        label: 'Alertas de inventario',
                        value: '${data['lowStock']}',
                        icon: Icons.warning_amber,
                        alert: (data['lowStock'] as num? ?? 0) > 0,
                      ),
                    ],
                  ),
                  if ((data['lowStock'] as num? ?? 0) > 0) ...[
                    const SizedBox(height: 16),
                    Text(
                      'Alertas',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 6),
                    Card(
                      child: Column(
                        children: [
                          ListTile(
                            leading: const Icon(
                              Icons.warning_amber,
                              color: AppColors.danger,
                            ),
                            title: Text(
                              '${data['lowStock']} producto(s) en su mínimo o por debajo.',
                            ),
                            subtitle: const Text(
                              'Revisa existencias antes de aceptar nuevos pedidos.',
                            ),
                          ),
                          for (final name
                              in (data['lowStockItems'] as List<Object?>? ??
                                      const [])
                                  .take(5))
                            ListTile(
                              dense: true,
                              leading: const Icon(
                                Icons.circle,
                                size: 8,
                                color: AppColors.gold,
                              ),
                              title: Text(name.toString()),
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.label,
    required this.value,
    required this.icon,
    this.alert = false,
  });

  final String label;
  final String value;
  final IconData icon;
  final bool alert;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Icon(icon, color: alert ? AppColors.danger : AppColors.gold),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          Text(
            label,
            style: const TextStyle(color: AppColors.muted, fontSize: 12),
          ),
        ],
      ),
    ),
  );
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Text(message, style: const TextStyle(color: AppColors.danger)),
    ),
  );
}

String _money(Object? value) =>
    '${NumberFormat('#,##0.00', 'es').format(value is num ? value : 0)} CUP';

String _formatQuantity(Object? value) =>
    NumberFormat('#,##0.##', 'es').format(value is num ? value : 0);
