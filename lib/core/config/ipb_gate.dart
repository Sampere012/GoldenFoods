import 'package:flutter/foundation.dart';

/// Estado global y reactivo del inventario permanente de bienes.
///
/// La bandera se persiste en la tabla `settings` desde [BusinessRepository],
/// pero la UI solo escucha este notificador: así apagar IPB oculta de inmediato
/// menús, tarjetas y cálculos sin dejar comprobaciones repartidas por la app.
class IpbGate extends ValueNotifier<bool> {
  IpbGate({bool initial = false}) : super(initial);

  bool get enabled => value;

  void setLoaded(bool enabled) => value = enabled;

  @override
  String toString() => 'IpbGate(enabled: $value)';
}

/// Valores por defecto de la configuración inicial relacionada con IPB.
abstract final class IpbDefaults {
  static const String baseCurrency = 'CUP';
  static const String costMethod = 'weighted_average';
  static const String stockPolicy = 'block';
  static const String currencyNote =
      'IPB valora en CUP. Si un ítem estuviera en otra moneda se bloquea '
      'el movimiento hasta capturar una tasa explícita; la app nunca inventa '
      'conversiones.';
  static const String policyNote =
      'Venta sin stock: bloquear. No se cobra ni se registra el movimiento '
      'hasta reponer existencias.';
}
