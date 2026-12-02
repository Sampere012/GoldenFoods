import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

/// Notificaciones locales de Golden Foods.
///
/// El canal se crea con sonido y vibración explícitos y se actualiza al publicar
/// cada aviso: en Android 8+ es el canal (no los detalles del aviso) quien
/// decide si suena cuando la app está en segundo plano o cerrada.
class NotificationService {
  NotificationService._();

  static const channelId = 'golden_foods_alerts';
  static const _icon = 'ic_stat_golden_foods';
  static const _dailyReminderId = 800;
  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _initialized = false;
  static String? _pendingPayload;

  static final _channel = AndroidNotificationChannel(
    channelId,
    'Alertas de Golden Foods',
    description: 'Respaldos, inventario y operaciones pendientes',
    importance: Importance.max,
    playSound: true,
    enableVibration: true,
    vibrationPattern: Int64List.fromList(<int>[0, 300, 200, 300]),
  );

  static AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  static Future<void> initialize() async {
    if (_initialized) return;
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings(_icon),
      ),
      onDidReceiveNotificationResponse: _onResponse,
      onDidReceiveBackgroundNotificationResponse: notificationTapBackground,
    );
    // Crea el canal con sonido/vibración desde el primer arranque.
    await _android?.createNotificationChannel(_channel);
    _initialized = true;
  }

  /// Guarda el payload de un toque ocurrido con la app en segundo plano.
  @pragma('vm:entry-point')
  static void notificationTapBackground(NotificationResponse response) {
    _pendingPayload = response.payload;
  }

  static void _onResponse(NotificationResponse response) {
    if (response.payload != null) _pendingPayload = response.payload;
  }

  /// Recupera el payload que abrió la app desde una notificación.
  static Future<void> rememberLaunchPayload() async {
    await initialize();
    final details = await _plugin.getNotificationAppLaunchDetails();
    final payload = details?.notificationResponse?.payload;
    if (payload != null) _pendingPayload = payload;
  }

  /// Devuelve y consume el destino pendiente (por ejemplo `inventory` o `cash`).
  static String? takePendingPayload() {
    final payload = _pendingPayload;
    _pendingPayload = null;
    return payload;
  }

  static Future<bool> requestPermission() async {
    await initialize();
    return await _android?.requestNotificationsPermission() ?? false;
  }

  static Future<bool> hasPermission() async {
    await initialize();
    return await _android?.areNotificationsEnabled() ?? false;
  }

  static Future<void> openNotificationSettings() async {
    await initialize();
    await _android?.openAppNotificationSettings();
  }

  static NotificationDetails get _details => NotificationDetails(
    android: AndroidNotificationDetails(
      channelId,
      _channel.name,
      channelDescription: _channel.description,
      importance: Importance.max,
      priority: Priority.max,
      icon: _icon,
      playSound: true,
      enableVibration: true,
      vibrationPattern: _channel.vibrationPattern,
      // Fuerza la actualización del canal si una versión anterior lo creó
      // silenciado; el sonido no se puede cambiar solo con los detalles.
      channelAction: AndroidNotificationChannelAction.update,
    ),
  );

  static Future<void> show({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {
    await initialize();
    await _plugin.show(
      id: id,
      title: title,
      body: body,
      payload: payload,
      notificationDetails: _details,
    );
  }

  /// Alarma diaria inexacta que se dispara aunque la app esté cerrada.
  ///
  /// No pide permiso de alarmas exactas: usa `inexactAllowWhileIdle`, que el
  /// sistema puede atrasar pero funciona en modo Doze. La hora se recalcula en
  /// cada arranque con la zona local del dispositivo.
  static Future<void> scheduleDailyReminder(TimeOfDay time) async {
    await initialize();
    // TZDateTime.utc no necesita la base de datos completa; inicializar el
    // lugar local evita el estado `late` sin cargar cientos de zonas.
    tz.setLocalLocation(tz.UTC);
    final now = DateTime.now();
    final localWallTime = DateTime(
      now.year,
      now.month,
      now.day,
      time.hour,
      time.minute,
    );
    // TZDateTime trabaja con una zona explícita. Guardamos el instante UTC que
    // corresponde a la hora local elegida para no depender del nombre de zona
    // que reporte cada fabricante de Android (UTC = local - timeZoneOffset).
    final utcWallTime = localWallTime.subtract(now.timeZoneOffset);
    final scheduled = tz.TZDateTime.utc(
      utcWallTime.year,
      utcWallTime.month,
      utcWallTime.day,
      utcWallTime.hour,
      utcWallTime.minute,
    );
    await _plugin.zonedSchedule(
      id: _dailyReminderId,
      title: 'Golden Foods · revisión diaria',
      body: 'Toca para revisar stock mínimo y alertas pendientes.',
      scheduledDate: scheduled,
      notificationDetails: _details,
      payload: 'notifications',
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.time,
    );
  }

  static Future<void> cancelDailyReminder() =>
      _plugin.cancel(id: _dailyReminderId);
}
