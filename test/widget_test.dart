import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:golden_foods_control/core/data/app_database.dart';
import 'package:golden_foods_control/core/data/business_repository.dart';
import 'package:golden_foods_control/core/services/auth_service.dart';
import 'package:golden_foods_control/features/auth/auth_gate.dart';
import 'package:golden_foods_control/features/dividends/dividends_screen.dart';
import 'package:golden_foods_control/features/home/home_screen.dart';
import 'package:golden_foods_control/features/modules/module_catalog.dart';
import 'package:golden_foods_control/features/modules/module_screen.dart';
import 'package:golden_foods_control/features/reports/reports_screen.dart';
import 'package:golden_foods_control/features/settings/settings_screen.dart';
import 'package:golden_foods_control/features/wallet/wallet_screen.dart';
import 'package:golden_foods_control/main.dart';

void main() {
  setUpAll(() async {
    sqfliteFfiInit();
    await initializeDateFormatting('es');
  });

  testWidgets('la pantalla principal ya no expone apertura ni cierre de caja', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final repository = _FakeRepository(database);

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          repository: repository,
          user: const {'id': 'local-owner', 'name': 'Propietario'},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byTooltip('Apertura, cierre e historial de caja'),
      findsNothing,
    );
    expect(find.text('Saldo actual en caja'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database.close());
  });

  testWidgets('el icono de reloj abre y filtra el consumo de un insumo', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final repository = _IngredientHistoryRepository(database);

    await tester.pumpWidget(
      MaterialApp(
        home: ModuleScreen(
          spec: ModuleCatalog.modules.firstWhere(
            (module) => module.id == 'inventory',
          ),
          repository: repository,
          actor: 'Propietario',
          canDelete: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Historial de consumo'));
    await tester.pumpAndSettle();

    expect(find.text('Historial de consumo · Harina'), findsOneWidget);
    expect(find.textContaining('-2 kg'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('usage-history-amount-comparison')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mayor que').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('usage-history-amount')),
      '2',
    );
    await tester.pumpAndSettle();

    expect(find.text('Sin consumos para estos filtros'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database.close());
  });

  testWidgets('configura usuario propietario y muestra el panel', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final repository = _FakeRepository(database);
    final auth = _FakeAuthService(database);
    await tester.pumpWidget(
      MaterialApp(
        home: AuthGate(authService: auth, repository: repository),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Configura tu empresa'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(0), 'Ernesto');
    await tester.enterText(find.byType(TextFormField).at(1), 'Golden1234');
    await tester.enterText(find.byType(TextFormField).at(2), 'Golden1234');
    await tester.ensureVisible(find.text('Crear usuario y continuar'));
    await tester.tap(find.text('Crear usuario y continuar'));
    await tester.pumpAndSettle();

    expect(find.text('Golden Foods'), findsOneWidget);
    expect(find.text('Saldo actual en caja'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database.close());
  });

  testWidgets('el inicio entra al panel sin mostrar configuración inicial', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final repository = _FakeRepository(database);

    await tester.pumpWidget(
      GoldenFoodsApp(database: database, repository: repository),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(find.text('Saldo actual en caja'), findsNothing);
    expect(find.text('Configuración inicial'), findsNothing);
    expect(find.text('Inventario valorado (IPB)'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database.close());
  });

  testWidgets(
    'abre el panel sin login con navegación Inicio/Inventario/Reportes/Más',
    (tester) async {
      final database = (await tester.runAsync(
        () => AppDatabase.openForTesting(databaseFactoryFfi),
      ))!;
      final repository = _FakeRepository(database);
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            repository: repository,
            user: const {'id': 'local-owner', 'name': 'Propietario'},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Golden Foods'), findsOneWidget);
      expect(find.text('Inicio'), findsOneWidget);
      expect(find.text('Inventario'), findsOneWidget);
      expect(find.text('Reportes'), findsOneWidget);
      expect(find.text('Más'), findsOneWidget);
      expect(find.text('Iniciar sesión'), findsNothing);

      await tester.tap(find.byIcon(Icons.inventory_2_outlined));
      await tester.pumpAndSettle();
      expect(find.text('Registrar compra'), findsOneWidget);
      expect(find.text('Productos'), findsNothing);

      await tester.tap(find.text('Más'));
      await tester.pumpAndSettle();
      expect(find.text('GOLDEN FOODS'), findsOneWidget);
      expect(find.text('Recetas y costos'), findsOneWidget);
      expect(find.text('Apertura y cierre de caja'), findsNothing);
      expect(find.text('Finanzas'), findsOneWidget);
      expect(find.text('Venta POS'), findsNothing);
      expect(find.text('Kardex IPB'), findsNothing);
      expect(find.text('Tienda'), findsNothing);
      expect(find.text('Pedidos de tienda virtual'), findsNothing);
      final drawerList = find.descendant(
        of: find.byType(Drawer),
        matching: find.byType(ListView),
      );
      await tester.drag(drawerList, const Offset(0, -700));
      await tester.pumpAndSettle();
      expect(find.text('Configuración'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => database.close());
    },
  );

  testWidgets('el menú muestra pedidos de tienda sólo cuando está vinculada', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final repository = _FakeRepository(database);
    await repository.setSetting('vshop_enabled', 'true', actor: 'test');
    await repository.setSetting(
      'vshop_base_url',
      'https://tienda.example.com/b/la-linda',
      actor: 'test',
    );
    await repository.setSetting('vshop_connected', 'true', actor: 'test');

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          repository: repository,
          user: const {'id': 'local-owner', 'name': 'Propietario'},
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    await tester.tap(find.text('Más'));
    await tester.pumpAndSettle();
    final drawerList = find.descendant(
      of: find.byType(Drawer),
      matching: find.byType(ListView),
    );
    await tester.drag(drawerList, const Offset(0, -700));
    await tester.pumpAndSettle();

    expect(find.text('Pedidos de tienda virtual'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database.close());
  });

  testWidgets('los porcentajes no pierden el texto al recalcular el total', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final repository = _FakeRepository(database);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DividendsScreen(repository: repository, actor: 'Propietario'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Agregar distribución'));
    await tester.pumpAndSettle();

    final firstPercentage = find.byKey(const ValueKey('dividend-percentage-0'));
    final secondPercentage = find.byKey(
      const ValueKey('dividend-percentage-1'),
    );
    final thirdPercentage = find.byKey(const ValueKey('dividend-percentage-2'));
    await tester.enterText(firstPercentage, '45');
    await tester.pump();
    await tester.enterText(secondPercentage, '45');
    await tester.pump();
    expect(
      tester.widget<TextFormField>(firstPercentage).controller!.text,
      '45',
    );
    expect(
      tester.widget<TextFormField>(secondPercentage).controller!.text,
      '45',
    );
    expect(find.text('Total: 90.0%'), findsOneWidget);

    await tester.enterText(thirdPercentage, '10');
    await tester.pump();
    expect(find.text('Total: 100.0%'), findsOneWidget);
    await tester.ensureVisible(find.text('Por monto de ganancia'));
    await tester.tap(find.text('Por monto de ganancia'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Por cantidad de dulces buenos'));
    await tester.tap(find.text('Por cantidad de dulces buenos'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('dividend-profit-threshold')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('dividend-production-threshold')),
      findsOneWidget,
    );
    expect(find.textContaining('cualquiera primero'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database.close());
  });

  testWidgets('dividendos embebidos no duplican el botón de actualizar', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final repository = _FakeRepository(database);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          repository: repository,
          user: const {'id': 'local-owner', 'name': 'Propietario'},
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Dividendos'));
    await tester.pumpAndSettle();

    expect(find.text('Distribución de ganancias'), findsOneWidget);
    expect(find.byTooltip('Actualizar'), findsNothing);
    expect(find.byTooltip('Actualizar panel'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database.close());
  });

  testWidgets('cada módulo de gestión abre con formulario disponible', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final repository = _FakeRepository(database);

    for (final spec in ModuleCatalog.modules) {
      await tester.pumpWidget(
        MaterialApp(
          home: ModuleScreen(
            spec: spec,
            repository: repository,
            actor: 'Propietario',
            canDelete: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(spec.title), findsWidgets);
      expect(find.text('Agregar'), findsOneWidget);
    }

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database.close());
  });

  testWidgets('las listas extensas se paginan de 20 en 20', (tester) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final repository = _PagedRepository(database);

    await tester.pumpWidget(
      MaterialApp(
        home: ModuleScreen(
          spec: ModuleCatalog.modules.firstWhere(
            (module) => module.id == 'customers',
          ),
          repository: repository,
          actor: 'Propietario',
          canDelete: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Página 1 de 2'), findsOneWidget);
    await tester.tap(find.byTooltip('Página siguiente'));
    await tester.pumpAndSettle();
    expect(find.text('Página 2 de 2'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database.close());
  });

  testWidgets('billeteras, reportes y configuración abren correctamente', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final repository = _FakeRepository(database);

    await tester.pumpWidget(
      MaterialApp(
        home: WalletScreen(
          repository: repository,
          actor: 'Ernesto',
          participant: 'owner',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Billetera del Propietario'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReportsScreen(
            repository: repository,
            actor: 'Ernesto',
            role: 'Propietario',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Ganancias y estadísticas'), findsOneWidget);
    expect(find.text('Filtrar ganancias por fecha'), findsOneWidget);
    expect(find.text('Desde'), findsOneWidget);
    expect(find.text('Hasta'), findsOneWidget);
    await tester.tap(find.text('Desde'));
    await tester.pumpAndSettle();
    expect(find.byType(DateRangePickerDialog), findsOneWidget);
    Navigator.of(tester.element(find.byType(DateRangePickerDialog))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Toca para ver todo el detalle'), findsNothing);
    expect(find.text('Detalle financiero'), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsScreen(repository: repository, actor: 'Ernesto'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Configuración y respaldos'), findsOneWidget);
    expect(find.text('Inventario valorado (IPB)'), findsNothing);
    expect(find.text('Tienda virtual (VShop)'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Historial y gestión de respaldos'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Historial y gestión de respaldos'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Importar o restaurar datos'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Importar o restaurar datos'), findsOneWidget);
    expect(find.text('Cargar datos de ejemplo'), findsNothing);
    expect(find.textContaining('Identidad visual:'), findsNothing);
    expect(find.text('Efectivo inicial en caja'), findsNothing);
    await tester.tap(find.text('Historial y gestión de respaldos'));
    await tester.pumpAndSettle();
    expect(find.text('Historial de respaldos'), findsOneWidget);
    expect(find.text('Crear y exportar'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database.close());
  });

  testWidgets('el cliente del pedido se introduce en un campo normal', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final repository = _FakeRepository(database);
    repository.cashIsOpenForTest = true;

    await tester.pumpWidget(
      MaterialApp(
        home: ModuleScreen(
          spec: ModuleCatalog.modules.firstWhere(
            (module) => module.id == 'orders',
          ),
          repository: repository,
          actor: 'Propietario',
          canDelete: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Agregar'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(TextFormField, 'Cliente'), findsOneWidget);
    expect(
      find.widgetWithText(DropdownButtonFormField<String>, 'Producto'),
      findsOneWidget,
    );
    final productDropdown = find.widgetWithText(
      DropdownButtonFormField<String>,
      'Producto',
    );
    final dropdownButton = find.descendant(
      of: productDropdown,
      matching: find.byType(DropdownButton<String>),
    );
    expect(
      tester.widget<DropdownButton<String>>(dropdownButton).onChanged,
      isNull,
    );
    expect(find.widgetWithText(TextFormField, 'Producto'), findsNothing);
    expect(find.text('Otro producto'), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Cliente'),
      'Cliente nuevo',
    );
    expect(find.text('Cliente nuevo'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database.close());
  });

  testWidgets('pedidos se filtra por estado en lugar de por origen', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final repository = _OrderFilterRepository(database);
    repository.cashIsOpenForTest = true;

    await tester.pumpWidget(
      MaterialApp(
        home: ModuleScreen(
          spec: ModuleCatalog.modules.firstWhere(
            (module) => module.id == 'orders',
          ),
          repository: repository,
          actor: 'Propietario',
          canDelete: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.widgetWithText(FilterChip, 'Manuales'), findsNothing);
    expect(find.widgetWithText(FilterChip, 'Web'), findsNothing);
    expect(find.widgetWithText(FilterChip, 'Pendientes'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, 'Entregados'), findsOneWidget);
    expect(find.text('4 registro(s)'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilterChip, 'Entregados'));
    await tester.pumpAndSettle();
    expect(find.text('1 registro(s)'), findsOneWidget);
    expect(find.text('Pedido entregado'), findsOneWidget);
    expect(find.text('Pedido pendiente'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database.close());
  });

  testWidgets('el pedido guarda el producto registrado y espera su precio', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final repository = _OrderRepository(database);
    repository.cashIsOpenForTest = true;

    await tester.pumpWidget(
      MaterialApp(
        home: ModuleScreen(
          spec: ModuleCatalog.modules.firstWhere(
            (module) => module.id == 'orders',
          ),
          repository: repository,
          actor: 'Propietario',
          canDelete: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Agregar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Añadir producto'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Quitar producto').first);
    await tester.pumpAndSettle();

    final productDropdown = find.widgetWithText(
      DropdownButtonFormField<String>,
      'Producto',
    );
    await tester.tap(productDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pan test').last);
    await tester.pump();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Cliente'),
      'Cliente nuevo',
    );
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();

    expect(repository.savedOrder, isNotNull);
    final lines = repository.savedOrder!['items']! as List;
    expect(lines, hasLength(1));
    expect((lines.single as Map)['productName'], 'Pan test');
    expect((lines.single as Map)['unitPrice'], 125.0);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database.close());
  });

  testWidgets('el selector de producción queda deshabilitado sin recetas', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final repository = _FakeRepository(database);

    await tester.pumpWidget(
      MaterialApp(
        home: ModuleScreen(
          spec: ModuleCatalog.modules.firstWhere(
            (module) => module.id == 'production',
          ),
          repository: repository,
          actor: 'Propietario',
          canDelete: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Agregar'));
    await tester.pumpAndSettle();

    final productDropdown = find.widgetWithText(
      DropdownButtonFormField<String>,
      'Producto (debe tener receta)',
    );
    final dropdownButton = find.descendant(
      of: productDropdown,
      matching: find.byType(DropdownButton<String>),
    );
    expect(
      tester.widget<DropdownButton<String>>(dropdownButton).onChanged,
      isNull,
    );
    expect(
      find.text(
        'No hay recetas registradas. Ve a Recetas y costos para agregar primero.',
      ),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database.close());
  });

  testWidgets('nuevo registro de producción se guarda sin costo unitario', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final repository = _ProductionRepository(database);
    await tester.pumpWidget(
      MaterialApp(
        home: ModuleScreen(
          spec: ModuleCatalog.modules.firstWhere(
            (module) => module.id == 'production',
          ),
          repository: repository,
          actor: 'Propietario',
          canDelete: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Agregar'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Producto (debe tener receta)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pan test').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Cantidad producida'),
      '20',
    );
    await tester.pumpAndSettle();
    expect(find.text('20 unidades'), findsOneWidget);
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();

    expect(repository.productionSaved, isTrue);
    expect(repository.savedProduction?['quantity'], 20.0);
    expect(repository.savedProduction!.containsKey('batchCount'), isFalse);
    expect(find.text('Registro guardado en el dispositivo.'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database.close());
  });

  testWidgets(
    'producción muestra lo producido y abre vista con la existencia',
    (tester) async {
      final database = (await tester.runAsync(
        () => AppDatabase.openForTesting(databaseFactoryFfi),
      ))!;
      final repository = _ProductionListRepository(database);
      await tester.pumpWidget(
        MaterialApp(
          home: ModuleScreen(
            spec: ModuleCatalog.modules.firstWhere(
              (module) => module.id == 'production',
            ),
            repository: repository,
            actor: 'Propietario',
            canDelete: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Cantidad producida: 10'), findsOneWidget);
      expect(find.textContaining('Unidades buenas: 8'), findsOneWidget);

      await tester.tap(find.text('Pan test'));
      await tester.pumpAndSettle();

      expect(find.text('Existencia actual disponible'), findsOneWidget);
      expect(find.text('6 unidad'), findsOneWidget);
      expect(find.text('Editar · Producción'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => database.close());
    },
  );

  testWidgets('el pedido pagado conserva visible el icono de pago', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final repository = _PaidOrderRepository(database);
    repository.cashIsOpenForTest = true;
    await tester.pumpWidget(
      MaterialApp(
        home: ModuleScreen(
          spec: ModuleCatalog.modules.firstWhere(
            (module) => module.id == 'orders',
          ),
          repository: repository,
          actor: 'Propietario',
          canDelete: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.payments_outlined), findsOneWidget);
    expect(find.byTooltip('Pedido pagado por completo'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database.close());
  });

  testWidgets(
    'el centro de notificaciones del navbar navega sin dejar la pantalla negra',
    (tester) async {
      final database = (await tester.runAsync(
        () => AppDatabase.openForTesting(databaseFactoryFfi),
      ))!;
      final repository = _LowStockRepository(database);
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            repository: repository,
            user: const {'id': 'local-owner', 'name': 'Propietario'},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Ya no hay banner anclado: las alertas viven en el icono del navbar.
      expect(find.textContaining('1 producto(s)'), findsNothing);
      await tester.tap(find.byTooltip('Centro de notificaciones'));
      await tester.pumpAndSettle();
      expect(find.text('Centro de notificaciones'), findsOneWidget);
      expect(find.textContaining('1 insumo(s) o producto(s)'), findsOneWidget);
      await tester.tap(find.text('Ver inventario'));
      await tester.pumpAndSettle();

      expect(find.text('Golden Foods'), findsOneWidget);
      expect(find.text('Registrar compra'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => database.close());
    },
  );

  testWidgets('el formulario de insumo oculta la cantidad y guarda cero', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final repository = _InventoryFormRepository(database);
    await tester.pumpWidget(
      MaterialApp(
        home: ModuleScreen(
          spec: ModuleCatalog.modules.firstWhere(
            (module) => module.id == 'inventory',
          ),
          repository: repository,
          actor: 'Propietario',
          canDelete: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Agregar'));
    await tester.pumpAndSettle();

    expect(
      find.widgetWithText(TextFormField, 'Cantidad disponible'),
      findsNothing,
    );

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Nombre del insumo'),
      'Insumo nuevo',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Costo por unidad (CUP)'),
      '25',
    );
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();

    expect(repository.savedValues, isNotNull);
    expect(repository.savedValues!['name'], 'Insumo nuevo');
    expect(repository.savedValues!['quantity'], 0);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database.close());
  });

  testWidgets('tocar un insumo abre su existencia en modo lectura', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final repository = _InventoryRepository(database);
    await tester.pumpWidget(
      MaterialApp(
        home: ModuleScreen(
          spec: ModuleCatalog.modules.firstWhere(
            (module) => module.id == 'inventory',
          ),
          repository: repository,
          actor: 'Propietario',
          canDelete: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Harina'));
    await tester.pumpAndSettle();

    expect(find.text('Cantidad disponible'), findsOneWidget);
    expect(find.text('5 kg'), findsOneWidget);
    expect(find.text('Editar · Inventario'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database.close());
  });

  testWidgets('el importe pagado de una compra se calcula y sigue editable', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final repository = _FakeRepository(database);
    await tester.pumpWidget(
      MaterialApp(
        home: ModuleScreen(
          spec: ModuleCatalog.modules.firstWhere(
            (module) => module.id == 'purchases',
          ),
          repository: repository,
          actor: 'Propietario',
          canDelete: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Agregar'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Cantidad comprada'),
      '10',
    );
    await tester.pump();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Costo por unidad (CUP)'),
      '50',
    );
    await tester.pump();

    TextFormField paidField() => tester.widget<TextFormField>(
      find.widgetWithText(TextFormField, 'Importe pagado (CUP)'),
    );
    expect(paidField().controller!.text, '500');

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Importe pagado (CUP)'),
      '450',
    );
    await tester.pump();
    expect(paidField().controller!.text, '450');

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Cantidad comprada'),
      '20',
    );
    await tester.pump();
    expect(paidField().controller!.text, '1000');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database.close());
  });

  testWidgets('el stock mínimo ya no se edita en la receta', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final repository = _FakeRepository(database);

    await tester.pumpWidget(
      MaterialApp(
        home: ModuleScreen(
          spec: ModuleCatalog.modules.firstWhere(
            (module) => module.id == 'products',
          ),
          repository: repository,
          actor: 'Propietario',
          canDelete: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Agregar'));
    await tester.pumpAndSettle();
    expect(find.text('Mínimo de producto para alerta'), findsNothing);
    expect(find.text('Rendimiento (unidades por tanda)'), findsNothing);
    final nameField = find.widgetWithText(TextFormField, 'Nombre del producto');
    expect(
      find.widgetWithText(TextFormField, 'Precio de venta por unidad (CUP)'),
      findsOneWidget,
    );
    expect(find.text('Añadir ingrediente'), findsOneWidget);
    expect(nameField, findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database.close());
  });

  testWidgets('finanzas permite asignar un gasto a una persona', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final repository = _DividendExpenseRepository(database);

    await tester.pumpWidget(
      MaterialApp(
        home: ModuleScreen(
          spec: ModuleCatalog.modules.firstWhere(
            (module) => module.id == 'cash',
          ),
          repository: repository,
          actor: 'Propietario',
          canDelete: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Agregar'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Concepto'),
      'Compra personal',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Categoría'),
      'Personal',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Importe (CUP)'),
      '5000',
    );
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gasto').last);
    await tester.pumpAndSettle();

    final participantField = find.byType(DropdownButtonFormField<String>).last;
    await tester.ensureVisible(participantField);
    await tester.tap(participantField);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Samper').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();

    final expense = repository.savedExpense!;
    expect(expense['dividendParticipant'], 'Samper');
    expect(expense['amount'], 5000.0);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database.close());
  });

  testWidgets('el stock mínimo se define al registrar la producción', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final repository = _FakeRepository(database);

    await tester.pumpWidget(
      MaterialApp(
        home: ModuleScreen(
          spec: ModuleCatalog.modules.firstWhere(
            (module) => module.id == 'production',
          ),
          repository: repository,
          actor: 'Propietario',
          canDelete: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Agregar'));
    await tester.pumpAndSettle();
    expect(find.text('Stock mínimo para alerta'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database.close());
  });

  testWidgets('Ver un respaldo abre una pantalla en lugar de un fondo negro', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final repository = _BackupRepository(database);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(repository: repository, actor: 'Ernesto'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Historial y gestión de respaldos'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Historial y gestión de respaldos'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Acciones del respaldo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ver').last);
    await tester.pumpAndSettle();

    expect(find.text('Detalle del respaldo'), findsOneWidget);
    expect(find.text('prueba.db'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database.close());
  });
}

class _FakeRepository extends BusinessRepository {
  _FakeRepository(super.database);

  bool cashIsOpenForTest = false;
  final Map<String, String> settings = {};

  @override
  Future<List<Map<String, Object?>>> list(String module) async => [];

  @override
  Future<Map<String, Object?>> dashboardSummary() async => {
    'cash': 0.0,
    'income': 0.0,
    'expenses': 0.0,
    'netToday': 0.0,
    'productionCost': 0.0,
    'produced': 0.0,
    'pendingOrders': 0,
    'lowStock': 0,
  };

  @override
  Future<int> count(String module) async => 0;

  @override
  Future<int> lowStockCount() async => 0;

  @override
  Future<bool> isCashOpen([DateTime? at]) async => cashIsOpenForTest;

  @override
  Future<List<Map<String, Object?>>> cashSessions() async => [];

  @override
  Future<double> cashBalance() async => 0;

  @override
  Future<Map<String, int>> walletBalance(String participant) async => {
    'earned': 0,
    'withdrawn': 0,
    'available': 0,
  };

  @override
  Future<List<Map<String, Object?>>> distributions() async => [];

  @override
  Future<List<BackupFileInfo>> listBackups() async => [];

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(
    String key,
    String value, {
    String actor = 'configuración',
  }) async {
    settings[key] = value;
  }

  @override
  Future<List<Map<String, Object?>>> webOrders() async => [];
}

class _OrderRepository extends _FakeRepository {
  _OrderRepository(super.database);

  Map<String, Object?>? savedOrder;

  @override
  Future<List<Map<String, Object?>>> list(String module) async =>
      module == 'finished_products'
      ? [
          {'name': 'Pan test', 'sellingPrice': 125.0},
        ]
      : [];

  @override
  Future<double> sellingPriceForProduct(String name) async {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    return name == 'Pan test' ? 125 : 0;
  }

  @override
  Future<Map<String, Object?>> createOrder(
    Map<String, Object?> values, {
    required String actor,
  }) async {
    savedOrder = values;
    return values;
  }
}

class _OrderFilterRepository extends _FakeRepository {
  _OrderFilterRepository(super.database);

  @override
  Future<List<Map<String, Object?>>> list(String module) async =>
      module == 'orders'
      ? [
          {
            'id': 'order-pending',
            'title': 'Pedido pendiente',
            'customerName': 'Cliente 1',
            'status': 'Pendiente',
            'origin': 'manual',
          },
          {
            'id': 'order-prepared',
            'title': 'Pedido preparado',
            'customerName': 'Cliente 2',
            'status': 'Preparado',
            'origin': 'manual',
          },
          {
            'id': 'order-delivered',
            'title': 'Pedido entregado',
            'customerName': 'Cliente 3',
            'status': 'Entregado',
            'origin': 'web',
          },
          {
            'id': 'order-cancelled',
            'title': 'Pedido cancelado',
            'customerName': 'Cliente 4',
            'status': 'Cancelado',
            'origin': 'web',
          },
        ]
      : [];
}

class _FakeAuthService extends AuthService {
  _FakeAuthService(super.database);

  @override
  Future<bool> hasUsers() async => false;

  @override
  Future<void> createFirstUser({
    required String name,
    required String password,
  }) async {}

  @override
  Future<Map<String, Object?>?> signIn(String name, String password) async => {
    'id': 'test-user',
    'name': name,
    'role': 'Propietario',
  };
}

class _PagedRepository extends _FakeRepository {
  _PagedRepository(super.database);

  @override
  Future<List<Map<String, Object?>>> list(String module) async => [
    for (var index = 0; index < 21; index++)
      {
        'id': '$index',
        'title': 'Cliente $index',
        'customerName': 'Cliente $index',
        'balance': 0.0,
      },
  ];
}

class _ProductionRepository extends _FakeRepository {
  _ProductionRepository(super.database);

  bool productionSaved = false;
  Map<String, Object?>? savedProduction;

  @override
  Future<List<Map<String, Object?>>> list(String module) async {
    if (module == 'products') {
      return [
        {
          'id': 'product-1',
          'title': 'Pan test',
          'name': 'Pan test',
          'yieldCount': 10.0,
          'recipe': '[{"name":"Harina","quantity":1}]',
        },
      ];
    }
    return super.list(module);
  }

  @override
  Future<Map<String, Object?>> createProduction(
    Map<String, Object?> values, {
    required String actor,
  }) async {
    productionSaved = true;
    savedProduction = values;
    return values;
  }
}

class _IngredientHistoryRepository extends _FakeRepository {
  _IngredientHistoryRepository(super.database);

  @override
  Future<List<Map<String, Object?>>> list(String module) async {
    if (module == 'inventory') {
      return [
        {
          'id': 'ingredient-1',
          'title': 'Harina',
          'name': 'Harina',
          'unit': 'kg',
          'quantity': 8.0,
          'unitCost': 10.0,
          'minimum': 0.0,
        },
      ];
    }
    if (module == 'production') {
      return [
        {
          'id': 'production-1',
          'date': '2026-11-25',
          'productName': 'Panqueques',
          'batchCount': 1.0,
          'consumption': [
            {
              'itemId': 'ingredient-1',
              'name': 'Harina',
              'quantity': 2.0,
              'unit': 'kg',
            },
          ],
        },
      ];
    }
    return [];
  }
}

class _ProductionListRepository extends _FakeRepository {
  _ProductionListRepository(super.database);

  @override
  Future<List<Map<String, Object?>>> list(String module) async {
    if (module == 'production') {
      return [
        {
          'id': 'production-1',
          'title': 'Pan test',
          'productName': 'Pan test',
          'quantity': 10.0,
          'goodQuantity': 8.0,
          'defective': 1.0,
          'lost': 1.0,
          'totalCost': 500.0,
          'unitCost': 62.5,
          'date': '2026-11-20',
          'consumption': [
            {'name': 'Harina', 'quantity': 2.0, 'unit': 'kg', 'remaining': 4.0},
          ],
        },
      ];
    }
    return super.list(module);
  }

  @override
  Future<Map<String, Object?>?> findByTitle(String module, String title) async {
    if (module == 'finished_products' && title == 'Pan test') {
      return {
        'id': 'finished-1',
        'title': 'Pan test',
        'name': 'Pan test',
        'quantity': 6.0,
        'unit': 'unidad',
      };
    }
    return super.findByTitle(module, title);
  }
}

class _PaidOrderRepository extends _FakeRepository {
  _PaidOrderRepository(super.database);

  @override
  Future<List<Map<String, Object?>>> list(String module) async {
    if (module == 'orders') {
      return [
        {
          'id': 'order-1',
          'title': 'Cliente',
          'customerName': 'Cliente',
          'productName': 'Pan test',
          'quantity': 2.0,
          'unitPrice': 50.0,
          'total': 100.0,
          'paidAmount': 100.0,
          'status': 'Entregado',
          'stockDeducted': true,
        },
      ];
    }
    return super.list(module);
  }
}

class _LowStockRepository extends _FakeRepository {
  _LowStockRepository(super.database);

  @override
  Future<int> lowStockCount() async => 1;
}

class _InventoryFormRepository extends _FakeRepository {
  _InventoryFormRepository(super.database);

  Map<String, Object?>? savedValues;

  @override
  Future<Map<String, Object?>> createRecord(
    String module,
    Map<String, Object?> values, {
    required String actor,
  }) async {
    savedValues = values;
    return {...values, 'id': 'inventory-new'};
  }
}

class _DividendExpenseRepository extends _FakeRepository {
  _DividendExpenseRepository(super.database);

  Map<String, Object?>? savedExpense;

  @override
  Future<List<Map<String, Object?>>> list(String module) async {
    if (module == 'dividends') {
      return [
        {
          'name': 'Participaciones',
          'shares': [
            {'name': 'Samper', 'percentage': 50},
            {'name': 'Ana', 'percentage': 50},
          ],
        },
      ];
    }
    return super.list(module);
  }

  @override
  Future<Map<String, Object?>> createRecord(
    String module,
    Map<String, Object?> values, {
    required String actor,
  }) async {
    savedExpense = Map<String, Object?>.from(values);
    return {...values, 'id': 'expense-new'};
  }
}

class _InventoryRepository extends _FakeRepository {
  _InventoryRepository(super.database);

  @override
  Future<List<Map<String, Object?>>> list(String module) async {
    if (module == 'inventory') {
      return [
        {
          'id': 'inventory-1',
          'title': 'Harina',
          'name': 'Harina',
          'unit': 'kg',
          'quantity': 5.0,
          'unitCost': 10.0,
          'minimum': 2.0,
          'date': '2026-11-20',
        },
      ];
    }
    return super.list(module);
  }
}

class _BackupRepository extends _FakeRepository {
  _BackupRepository(super.database);

  @override
  Future<List<BackupFileInfo>> listBackups() async => [
    BackupFileInfo(
      name: 'prueba.db',
      path: '/tmp/prueba.db',
      kind: 'db',
      size: 2048,
      modified: DateTime(2026, 11, 20, 10, 30),
    ),
  ];
}
