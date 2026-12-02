import 'package:material_ui/material_ui.dart';
import 'package:workmanager/workmanager.dart';

import '../data/app_database.dart';
import '../data/business_repository.dart';
import 'notification_service.dart';

const _taskName = 'goldenFoodsDailyBackupAndAlerts';
const _uniqueName = 'golden-foods-daily-automation';

class ScheduledBackupService {
  ScheduledBackupService._();

  static Future<void> initialize() async {
    await Workmanager().initialize(goldenFoodsBackgroundDispatcher);
  }

  static Future<void> scheduleDaily(TimeOfDay time) async {
    await Workmanager().cancelByUniqueName(_uniqueName);
    await Workmanager().registerPeriodicTask(
      _uniqueName,
      _taskName,
      frequency: const Duration(days: 1),
      initialDelay: _delayUntilNextRun(time),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
    );
    // Alarma del sistema además de WorkManager: WorkManager es best effort y el
    // sistema puede atrasarlo; esta alarma avisa aunque la app esté cerrada.
    await NotificationService.scheduleDailyReminder(time);
  }

  static Future<void> cancel() async {
    await Workmanager().cancelByUniqueName(_uniqueName);
    await NotificationService.cancelDailyReminder();
  }

  static Future<void> restoreSchedule(BusinessRepository repository) async {
    if (await repository.getSetting('daily_backup_enabled') != 'true') return;
    final value = await repository.getSetting('daily_backup_time') ?? '20:00';
    final parts = value.split(':');
    final hour = parts.length == 2 ? int.tryParse(parts[0]) : null;
    final minute = parts.length == 2 ? int.tryParse(parts[1]) : null;
    if (hour == null || minute == null || hour > 23 || minute > 59) {
      throw FormatException('Hora de respaldo inválida: $value');
    }
    await scheduleDaily(TimeOfDay(hour: hour, minute: minute));
  }

  /// Avisos al abrir la app (además de la tarea diaria y la alarma).
  /// Se muestran como máximo una vez al día para no saturar al usuario.
  static Future<void> notifyPendingAlertsIfNeeded(
    BusinessRepository repository,
  ) async {
    // El permiso se pide desde la interfaz, donde Android sí tiene Activity.
    if (!await NotificationService.hasPermission()) return;
    final today = BusinessRepository.dateKey();

    final count = await repository.lowStockCount();
    if (count > 0 &&
        await repository.getSetting('last_low_stock_notification') != today) {
      await NotificationService.show(
        id: 701,
        title: 'Alerta de inventario',
        body:
            '$count insumo(s) o producto(s) están en el nivel mínimo o por debajo.',
        payload: 'inventory',
      );
      await repository.setSetting(
        'last_low_stock_notification',
        today,
        actor: 'sistema',
      );
    }

  }

  /// Nombre anterior conservado por compatibilidad con documentación.
  static Future<void> notifyLowStockIfNeeded(BusinessRepository repository) =>
      notifyPendingAlertsIfNeeded(repository);

  static Duration _delayUntilNextRun(TimeOfDay time) {
    final now = DateTime.now();
    var next = DateTime(now.year, now.month, now.day, time.hour, time.minute);
    if (!next.isAfter(now)) next = next.add(const Duration(days: 1));
    return next.difference(now);
  }
}

@pragma('vm:entry-point')
void goldenFoodsBackgroundDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    if (taskName != _taskName) return true;
    try {
      WidgetsFlutterBinding.ensureInitialized();
      await NotificationService.initialize();
      // No cerrar la conexión: otras lecturas de la interfaz pueden estar
      // pendientes y terminarían con "database is closed".
      final database = await AppDatabase.openDefault();
      final repository = BusinessRepository(database);

      final enabled = await repository.getSetting('daily_backup_enabled');
      if (enabled == 'true') {
        await repository.writeAutomaticBackup();
        await NotificationService.show(
          id: 700,
          title: 'Copia de seguridad completada',
          body: 'Se guardó el respaldo diario de Golden Foods en este dispositivo.',
          payload: 'settings',
        );
      }

      final count = await repository.lowStockCount();
      if (count > 0) {
        await NotificationService.show(
          id: 701,
          title: 'Alerta de inventario',
          body:
              '$count insumo(s) o producto(s) están en el nivel mínimo o por debajo.',
          payload: 'inventory',
        );
      }

      final today = BusinessRepository.dateKey();
      final deliveries = (await repository.list('delivery')).where((item) {
        final state = item['status'] as String? ?? 'Pendiente';
        final due = item['date'] as String? ?? '';
        return state == 'Pendiente' &&
            due.isNotEmpty &&
            due.compareTo(today) <= 0;
      }).length;
      if (deliveries > 0) {
        await NotificationService.show(
          id: 702,
          title: 'Entregas pendientes',
          body: '$deliveries entrega(s) pendientes para hoy o días anteriores.',
          payload: 'delivery',
        );
      }

      final orders = (await repository.list('orders')).where((item) {
        final status = item['status'] as String? ?? '';
        final due = item['deliveryDate'] as String? ?? '';
        return status != 'Cancelado' &&
            status != 'Entregado' &&
            due.isNotEmpty &&
            due.compareTo(today) <= 0;
      }).length;
      if (orders > 0) {
        await NotificationService.show(
          id: 703,
          title: 'Pedidos por atender',
          body:
              '$orders pedido(s) pendiente(s) con fecha de entrega vencida o de hoy.',
          payload: 'orders',
        );
      }
      return true;
    } catch (error) {
      await NotificationService.show(
        id: 704,
        title: 'No se completó el proceso diario',
        body: 'Revisa la aplicación y el espacio disponible. Detalle: $error',
        payload: 'settings',
      );
      return false;
    }
  });
}
