import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';

/// Destino al que lleva cada aviso del centro de notificaciones.
enum NotificationDestination { inventory, settings, orders }

class AppNotification {
  const AppNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.icon,
    required this.actionLabel,
    required this.destination,
    this.warning = false,
  });

  final int id;
  final String title;
  final String body;
  final IconData icon;
  final String actionLabel;
  final NotificationDestination destination;
  final bool warning;
}

/// Avisos que se muestran en el icono de notificaciones de la barra superior.
/// No son banners anclados: el usuario decide cuándo abrirlos.
List<AppNotification> buildHomeNotifications({
  required int lowStock,
  required bool backgroundAlertsEnabled,
}) {
  final notifications = <AppNotification>[];
  if (lowStock > 0) {
    notifications.add(
      AppNotification(
        id: 1,
        title: 'Stock mínimo',
        body:
            '$lowStock insumo(s) o producto(s) están en su nivel mínimo o por debajo.',
        icon: Icons.warning_amber,
        actionLabel: 'Ver inventario',
        destination: NotificationDestination.inventory,
        warning: true,
      ),
    );
  }
  if (!backgroundAlertsEnabled) {
    notifications.add(
      const AppNotification(
        id: 3,
        title: 'Alertas en segundo plano desactivadas',
        body: 'Activa «Respaldo diario y alertas» en Ajustes para recibir avisos también con la app cerrada.',
        icon: Icons.notifications_off_outlined,
        actionLabel: 'Ir a Ajustes',
        destination: NotificationDestination.settings,
      ),
    );
  }
  return notifications;
}

Future<void> showNotificationsCenter({
  required BuildContext context,
  required List<AppNotification> notifications,
  required ValueChanged<AppNotification> onSelect,
  required VoidCallback onOpenSettings,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (sheetContext) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.notifications_none, color: AppColors.gold),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Centro de notificaciones',
                  style: Theme.of(sheetContext).textTheme.titleLarge,
                ),
              ),
              if (notifications.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.gold,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '${notifications.length}',
                    style: const TextStyle(
                      color: Colors.black,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Stock, tienda y recordatorios de la app',
            style: TextStyle(color: AppColors.muted, fontSize: 12),
          ),
          const SizedBox(height: 12),
          if (notifications.isEmpty)
            const Card(
              child: ListTile(
                leading: Icon(
                  Icons.check_circle_outline,
                  color: AppColors.success,
                ),
                title: Text('Sin alertas pendientes'),
                subtitle: Text('El inventario está al día.'),
              ),
            )
          else
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: notifications.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final notification = notifications[index];
                  return Card(
                    child: ListTile(
                      leading: Icon(
                        notification.icon,
                        color: notification.warning
                            ? AppColors.danger
                            : AppColors.gold,
                      ),
                      title: Text(notification.title),
                      subtitle: Text(notification.body),
                      trailing: TextButton(
                        onPressed: () {
                          final navigator = Navigator.of(sheetContext);
                          navigator.pop();
                          onSelect(notification);
                        },
                        child: Text(notification.actionLabel),
                      ),
                    ),
                  );
                },
              ),
            ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () {
                final navigator = Navigator.of(sheetContext);
                navigator.pop();
                onOpenSettings();
              },
              icon: const Icon(Icons.settings_outlined, size: 18),
              label: const Text('Configurar notificaciones'),
            ),
          ),
        ],
      ),
    ),
  ),
);
