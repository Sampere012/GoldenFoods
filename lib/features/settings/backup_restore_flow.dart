import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/data/backup_compatibility.dart';
import '../../core/data/business_repository.dart';
import '../../theme/app_theme.dart';

/// Muestra el chequeo de compatibilidad **antes** de cualquier confirmación
/// destructiva. Con copias incompatibles el botón de restaurar no existe.
Future<bool> confirmBackupRestore(
  BuildContext context, {
  required BackupPreflightReport report,
  required String sourceName,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Compatibilidad de la copia'),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(sourceName, style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              _line('Formato', report.format.toUpperCase()),
              _line(
                'Esquema',
                '${report.sourceSchemaVersion ?? 'desconocido'} → '
                    '${report.currentSchemaVersion}',
              ),
              _line('Estado', report.summary),
              if (report.rowCounts.isNotEmpty) ...[
                const SizedBox(height: 8),
                const Text('Filas por tabla'),
                for (final entry in report.rowCounts.entries)
                  _line(entry.key, '${entry.value}'),
              ],
              if (report.migrationSteps.isNotEmpty) ...[
                const SizedBox(height: 8),
                const Text('Migración que se aplicará'),
                for (final step in report.migrationSteps) _bullet(step),
              ],
              if (report.warnings.isNotEmpty) ...[
                const SizedBox(height: 8),
                const Text('Avisos'),
                for (final warning in report.warnings) _bullet(warning),
              ],
              if (report.blockingReason != null) ...[
                const SizedBox(height: 8),
                Text(
                  report.blockingReason!,
                  style: const TextStyle(color: AppColors.danger),
                ),
              ],
              const SizedBox(height: 10),
              const Text(
                'Se creará una copia de seguridad de los datos actuales antes de reemplazarlos.',
                style: TextStyle(color: AppColors.muted),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancelar'),
        ),
        if (report.canRestore)
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Restaurar'),
          ),
      ],
    ),
  );
  return result == true;
}

/// Restaura una copia recibida desde fuera de la app («Abrir con...»).
///
/// Detecta el formato por contenido (no por extensión), muestra el mismo
/// preflight que el historial de respaldos y nunca reemplaza datos sin
/// confirmación. Devuelve `true` sólo si la importación terminó.
Future<bool> restoreImportedBackupFile(
  BuildContext context, {
  required BusinessRepository repository,
  required String path,
  required String sourceName,
}) async {
  final file = File(path);
  if (!await file.exists()) {
    throw const FormatException('El archivo ya no está disponible.');
  }
  final length = await file.length();
  if (length > 50 * 1024 * 1024) {
    throw const FormatException('El archivo supera el límite de 50 MB.');
  }
  final bytes = await file.readAsBytes();

  const sqliteHeader = 'SQLite format 3\u0000';
  final isSqlite =
      bytes.length >= sqliteHeader.length &&
      String.fromCharCodes(bytes.take(sqliteHeader.length)) == sqliteHeader;

  if (isSqlite) {
    final temporary = await getTemporaryDirectory();
    final copy = File(
      p.join(
        temporary.path,
        'golden_foods_incoming_${DateTime.now().microsecondsSinceEpoch}.db',
      ),
    );
    try {
      await copy.writeAsBytes(bytes, flush: true);
      final report = await repository.preflightSqliteBackup(copy.path);
      if (!context.mounted) return false;
      final confirmed = await confirmBackupRestore(
        context,
        report: report,
        sourceName: sourceName,
      );
      if (!confirmed) return false;
      await repository.importSqliteDatabase(copy.path);
      return true;
    } finally {
      if (await copy.exists()) await copy.delete();
    }
  }

  final decoded = jsonDecode(utf8.decode(bytes));
  if (decoded is! Map) {
    throw const FormatException('El archivo no es una copia de Golden Foods.');
  }
  final data = Map<String, Object?>.from(decoded);
  final report = await repository.preflightJsonBackup(data);
  if (!context.mounted) return false;
  final confirmed = await confirmBackupRestore(
    context,
    report: report,
    sourceName: sourceName,
  );
  if (!confirmed) return false;
  await repository.importData(data);
  return true;
}

Widget _line(String label, String value) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 2),
  child: Text('$label: $value'),
);

Widget _bullet(String text) => Padding(
  padding: const EdgeInsets.only(left: 8, top: 2),
  child: Text('• $text'),
);
