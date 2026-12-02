import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Copia que el sistema entregó a la app desde «Abrir con...».
///
/// El nativo guarda el archivo en la caché y avisa por este canal. Mientras
/// Dart no consume la ruta, el valor sigue disponible en el lado nativo, así
/// que tampoco se pierde si el evento llega antes de registrar el handler.
abstract final class IncomingBackupService {
  static const _channel = MethodChannel(
    'com.goldenfoods.golden_foods_control/incoming_backup',
  );
  static const _takeMethod = 'takePendingIncomingBackup';

  static final ValueNotifier<String?> pendingPath = ValueNotifier<String?>(
    null,
  );
  static bool _initialized = false;
  static bool? _androidOverride;
  static String? _consumedPath;

  static bool get _isAndroid =>
      _androidOverride ?? (!kIsWeb && Platform.isAndroid);

  static Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    if (!_isAndroid) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onIncomingBackupReceived') await _fetch();
    });
    await _fetch();
  }

  static Future<void> _fetch() async {
    if (!_isAndroid) return;
    try {
      final path = await _channel.invokeMethod<String>(_takeMethod);
      // El nativo consume la ruta al entregarla, pero un evento repetido o un
      // canal simulado podría devolverla otra vez: no se procesa dos veces.
      if (path != null && path.isNotEmpty && path != _consumedPath) {
        pendingPath.value = path;
      }
    } catch (error) {
      debugPrint('No se pudo leer el archivo entrante: $error');
    }
  }

  /// Devuelve (y consume) la copia abierta desde fuera, incluida la que llegó
  /// antes de que existiera la interfaz (arranque en frío).
  static Future<String?> takePendingPath() async {
    await initialize();
    final local = pendingPath.value;
    if (local != null) {
      pendingPath.value = null;
      _consumedPath = local;
      return local;
    }
    await _fetch();
    final fetched = pendingPath.value;
    pendingPath.value = null;
    if (fetched != null) _consumedPath = fetched;
    return fetched;
  }

  /// Sólo para tests: permite simular el canal en plataformas de escritorio.
  static void forceAndroidForTesting(bool value) {
    _androidOverride = value;
    _initialized = false;
    _consumedPath = null;
    pendingPath.value = null;
  }
}
