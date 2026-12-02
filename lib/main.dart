import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:path/path.dart' as p;

import 'core/config/ipb_gate.dart';
import 'core/data/app_database.dart';
import 'core/data/business_repository.dart';
import 'core/services/incoming_backup_service.dart';
import 'core/services/notification_service.dart';
import 'core/services/scheduled_backup_service.dart';
import 'core/services/vshop_sync_service.dart';
import 'features/home/home_screen.dart';
import 'features/settings/backup_restore_flow.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('es');
  if (!kIsWeb && Platform.isAndroid) {
    try {
      await NotificationService.initialize();
      await NotificationService.rememberLaunchPayload();
      await IncomingBackupService.initialize();
      await ScheduledBackupService.initialize();
    } catch (error) {
      debugPrint('Error inicializando servicios: $error');
    }
  }
  final database = await AppDatabase.openDefault();
  final ipbGate = IpbGate();
  final repository = BusinessRepository(database, ipbGate: ipbGate);
  await repository.loadFeatureFlags();
  if (!kIsWeb) {
    try {
      await VShopSyncService.start(repository);
    } catch (error) {
      debugPrint('No se pudo iniciar la sincronización de VShop: $error');
    }
  }
  if (!kIsWeb && Platform.isAndroid) {
    try {
      await ScheduledBackupService.restoreSchedule(repository);
      await ScheduledBackupService.notifyPendingAlertsIfNeeded(repository);
    } catch (error) {
      debugPrint('Error restaurando la configuración diaria: $error');
    }
  }
  runApp(GoldenFoodsApp(database: database, repository: repository));
}

class GoldenFoodsApp extends StatelessWidget {
  const GoldenFoodsApp({
    super.key,
    required this.database,
    required this.repository,
  });

  final AppDatabase database;
  final BusinessRepository repository;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Golden Foods',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark,
      home: _IncomingBackupHandler(
        repository: repository,
        child: _SplashRouter(repository: repository),
      ),
    );
  }
}

class _SplashRouter extends StatefulWidget {
  const _SplashRouter({required this.repository});

  final BusinessRepository repository;

  @override
  State<_SplashRouter> createState() => _SplashRouterState();
}

class _SplashRouterState extends State<_SplashRouter> {
  Timer? _timer;
  bool _complete = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 900), _finishSplash);
  }

  void _finishSplash() {
    if (mounted) {
      setState(() {
        _complete = true;
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_complete) {
      return HomeScreen(
        repository: widget.repository,
        user: const {
          'id': 'local-owner',
          'name': 'Propietario',
          'role': 'Propietario',
        },
      );
    }
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 104,
              height: 104,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(28),
                image: const DecorationImage(
                  image: AssetImage('images/icono/logo.png'),
                  fit: BoxFit.contain,
                ),
              ),
            ),
            const SizedBox(height: 22),
            Text(
              'GOLDEN FOODS',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                color: AppColors.goldLight,
                fontWeight: FontWeight.bold,
                letterSpacing: 2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Escucha los archivos abiertos desde «Abrir con...» y muestra el preflight
/// antes de restaurar. Se monta sobre la ruta raíz para que siga activo aunque
/// el usuario esté en otra pantalla cuando llegue el archivo.
class _IncomingBackupHandler extends StatefulWidget {
  const _IncomingBackupHandler({required this.repository, required this.child});

  final BusinessRepository repository;
  final Widget child;

  @override
  State<_IncomingBackupHandler> createState() => _IncomingBackupHandlerState();
}

class _IncomingBackupHandlerState extends State<_IncomingBackupHandler> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    IncomingBackupService.pendingPath.addListener(_consumePending);
    // Si el archivo abrió la app, el evento pudo llegar antes de este widget.
    _consumePending();
  }

  @override
  void dispose() {
    IncomingBackupService.pendingPath.removeListener(_consumePending);
    super.dispose();
  }

  Future<void> _consumePending() async {
    if (_busy) return;
    final path = await IncomingBackupService.takePendingPath();
    if (path == null || !mounted) return;
    setState(() => _busy = true);
    final name = p.basename(path);
    try {
      final restored = await restoreImportedBackupFile(
        context,
        repository: widget.repository,
        path: path,
        sourceName: name,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            restored
                ? 'Copia restaurada desde $name.'
                : 'Restauración cancelada.',
          ),
          backgroundColor: restored ? AppColors.success : AppColors.muted,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No se pudo restaurar la copia: $error'),
          backgroundColor: AppColors.danger,
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
