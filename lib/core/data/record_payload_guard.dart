import 'dart:convert';

import 'package:image/image.dart' as img;
import 'package:sqflite/sqflite.dart';

/// Mantiene las filas de `records` por debajo del límite del CursorWindow de
/// Android (~2 MB por fila). Las fotos se guardaban antes como base64 dentro
/// del JSON de `payload`; una imagen de 8 MB podía producir más de 10 MB de
/// texto y hacer fallar cualquier consulta del módulo de recetas.
abstract final class RecordPayloadGuard {
  /// Margen deliberado por debajo del límite nativo para no depender de la
  /// versión de Android ni de codificaciones UTF-8 más anchas.
  static const int maxPayloadChars = 800 * 1024;

  static const int _imageThresholdChars = 200 * 1024;
  static const int _imageTargetChars = 700 * 1024;
  // Se prueba de mayor a menor calidad y se toma el primer resultado que
  // cabe con holgura en la fila. Dos intentos suelen bastar incluso con fotos
  // muy ruidosas, sin recodificarlas muchas veces.
  static const List<({int side, int quality})> _imageEncodings = [
    (side: 800, quality: 70),
    (side: 640, quality: 60),
    (side: 480, quality: 50),
    (side: 320, quality: 45),
  ];
  static const int _chunkChars = 128 * 1024;

  /// Reduce las imágenes grandes antes de escribir el payload y, como última
  /// medida, recorta los campos de texto más largos para que la fila quepa en
  /// el cursor. Nunca toca identificadores ni títulos.
  static Future<Map<String, Object?>> compact(
    Map<String, Object?> values,
  ) async {
    final clean = Map<String, Object?>.from(values);
    final imageData = clean['imageData'];
    if (imageData is String && imageData.length > _imageThresholdChars) {
      final resized = await _compressImage(imageData);
      if (resized == null) {
        clean.remove('imageData');
      } else {
        clean['imageData'] = resized;
      }
    }
    return _fit(clean);
  }

  /// Adapta filas ya guardadas con imágenes enormes. Lee el payload en trozos
  /// para que una fila grande no reviente el CursorWindow antes de poder
  /// compactarla.
  static Future<void> repairOversizedPayloads(DatabaseExecutor db) async {
    final oversized = await db.rawQuery(
      'SELECT id, length(payload) AS chars FROM records '
      'WHERE length(payload) > ?',
      <Object?>[maxPayloadChars],
    );
    for (final row in oversized) {
      final id = row['id']! as String;
      final length = (row['chars'] as num?)?.toInt() ?? 0;
      final payload = await readCompactedPayload(
        db,
        'records',
        id: id,
        length: length,
      );
      await db.update(
        'records',
        <String, Object?>{'payload': payload},
        where: 'id = ?',
        whereArgs: <Object?>[id],
      );
    }
  }

  /// Lee y compacta el payload de una tabla (puede ser una base adjunta) sin
  /// materializar la cadena completa en una sola fila del cursor.
  static Future<String> readCompactedPayload(
    DatabaseExecutor db,
    String qualifiedTable, {
    required String id,
    required int length,
  }) async {
    final buffer = StringBuffer();
    for (var start = 1; start <= length; start += _chunkChars) {
      final rows = await db.rawQuery(
        'SELECT substr(payload, ?, ?) AS part FROM $qualifiedTable '
        'WHERE id = ?',
        <Object?>[start, _chunkChars, id],
      );
      if (rows.isEmpty) break;
      buffer.write(rows.first['part'] as String? ?? '');
    }
    return compactPayloadString(buffer.toString());
  }

  /// Decodifica, compacta y vuelve a serializar un payload ya cargado en
  /// memoria (por ejemplo, el de una copia JSON).
  static Future<String> compactPayloadString(String source) async {
    final decoded = jsonDecode(source);
    if (decoded is! Map) {
      throw const FormatException('El payload del registro no es válido.');
    }
    return jsonEncode(await compact(Map<String, Object?>.from(decoded)));
  }

  static Future<String?> _compressImage(String source) async {
    try {
      final decoded = img.decodeImage(base64Decode(source));
      if (decoded == null) return null;
      for (final candidate in _imageEncodings) {
        final side = candidate.side;
        final scaled = decoded.width <= side && decoded.height <= side
            ? decoded
            : img.copyResize(
                decoded,
                width: decoded.width >= decoded.height ? side : null,
                height: decoded.width >= decoded.height ? null : side,
              );
        final encoded = base64Encode(
          img.encodeJpg(scaled, quality: candidate.quality),
        );
        if (encoded.length <= _imageTargetChars) return encoded;
      }
      // Imagen demasiado compleja incluso a baja resolución: se descarta
      // antes que dejar una fila imposible de leer.
      return null;
    } catch (_) {
      // Un valor corrupto no debe impedir que se cargue el resto de recetas.
      return null;
    }
  }

  static Map<String, Object?> _fit(Map<String, Object?> values) {
    final result = Map<String, Object?>.from(values);
    if (jsonEncode(result).length <= maxPayloadChars) return result;

    // La imagen es, con diferencia, el campo que más puede crecer. Si después
    // de comprimirla sigue sin caber, se descarta antes de tocar otros datos.
    result.remove('imageData');
    while (jsonEncode(result).length > maxPayloadChars) {
      MapEntry<String, String>? longest;
      for (final entry in result.entries) {
        if (entry.value is! String ||
            const {'id', 'title', 'module'}.contains(entry.key)) {
          continue;
        }
        final text = entry.value! as String;
        if (text.isEmpty) continue;
        if (longest == null || text.length > longest.value.length) {
          longest = MapEntry(entry.key, text);
        }
      }
      if (longest == null) break;
      result[longest.key] = '';
    }
    return result;
  }
}
