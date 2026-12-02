import 'dart:convert';
import 'dart:io';

import 'package:sqflite/sqflite.dart';

import 'schema_contract.dart';

/// Resultado del chequeo que se hace **antes** de tocar la base actual.
enum BackupVerdict { compatible, needsMigration, incompatible }

class BackupPreflightReport {
  const BackupPreflightReport({
    required this.verdict,
    required this.format,
    this.sourceSchemaVersion,
    required this.currentSchemaVersion,
    required this.missingTables,
    required this.missingColumns,
    required this.columnNotes,
    required this.migrationSteps,
    required this.rowCounts,
    required this.warnings,
    this.blockingReason,
  });

  final BackupVerdict verdict;
  final String format;
  final int? sourceSchemaVersion;
  final int currentSchemaVersion;
  final List<String> missingTables;
  final Map<String, List<String>> missingColumns;
  final Map<String, List<String>> columnNotes;
  final List<String> migrationSteps;
  final Map<String, int> rowCounts;
  final List<String> warnings;
  final String? blockingReason;

  bool get canRestore => verdict != BackupVerdict.incompatible;

  String get summary => switch (verdict) {
    BackupVerdict.compatible => 'Compatible con esta versión de la app.',
    BackupVerdict.needsMigration =>
      'Compatible: se migrará al esquema ${SchemaContract.currentVersion}.',
    BackupVerdict.incompatible => blockingReason ?? 'Copia incompatible.',
  };
}

const String _importAlias = 'imported_golden_foods';

bool _hasCategoryInPayloads(List<Map<String, Object?>> rows) {
  for (final row in rows) {
    if (row['module'] != 'inventory') continue;
    final raw = row['payload'];
    if (raw is! String) continue;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded.containsKey('category')) return true;
    } on FormatException {
      continue;
    }
  }
  return false;
}

List<Map<String, Object?>> _rowsOf(Object? value, String key) {
  if (value is! List) return const [];
  return [
    for (final item in value)
      if (item is Map) Map<String, Object?>.from(item),
  ];
}

/// Revisa una copia JSON sin abrir ni escribir la base de datos.
BackupPreflightReport preflightJson(Map<String, Object?> data) {
  final warnings = <String>[];
  final blocking = <String>[];
  final missingTables = <String>[];
  final missingColumns = <String, List<String>>{};
  final columnNotes = <String, List<String>>{};
  final rowCounts = <String, int>{};
  final migrationSteps = <String>[];

  if (data['format'] != 'golden-foods-backup') {
    blocking.add('El archivo no es una copia de Golden Foods.');
  }
  final fileVersion = data['version'];
  if (fileVersion != 1) {
    blocking.add('Formato de copia desconocido ($fileVersion).');
  }

  final tableKeys = {
    'records': 'records',
    'users': 'users',
    'audit_log': 'audit',
    'distributions': 'distributions',
    'settings': 'settings',
  };
  final tables = <String, List<Map<String, Object?>>>{};
  for (final entry in tableKeys.entries) {
    final raw = data[entry.value];
    if (raw is! List) {
      missingTables.add(entry.key);
      tables[entry.key] = const [];
      if (entry.key == 'records') {
        blocking.add('Falta la lista ${entry.value}.');
      } else {
        warnings.add(
          'Falta la lista ${entry.value}; se creará vacía para completar el esquema.',
        );
      }
      continue;
    }
    final rows = _rowsOf(raw, entry.value);
    if (rows.length != raw.length) {
      blocking.add('La lista ${entry.value} contiene filas no válidas.');
    }
    tables[entry.key] = rows;
    rowCounts[entry.key] = rows.length;
    final expected = SchemaContract.coreTables[entry.key]!;
    final absent = <String>{};
    final extra = <String>{};
    var hasNullRequiredValue = false;
    for (final row in rows) {
      for (final column in expected) {
        if (!row.containsKey(column)) absent.add(column);
        if (SchemaContract.importRequiredColumns[entry.key]!.contains(column) &&
            row[column] == null) {
          hasNullRequiredValue = true;
        }
      }
      for (final column in row.keys) {
        if (!expected.contains(column)) extra.add(column);
      }
    }
    if (absent.isNotEmpty) {
      missingColumns[entry.key] = absent.toList()..sort();
      final required = absent.intersection(
        SchemaContract.importRequiredColumns[entry.key]!,
      );
      if (required.isNotEmpty) {
        blocking.add(
          'Faltan columnas esenciales en ${entry.key}: ${required.join(', ')}.',
        );
      } else {
        columnNotes[entry.key] = [
          'Se completarán columnas nuevas con valores seguros: ${absent.join(', ')}.',
        ];
      }
    }
    if (hasNullRequiredValue) {
      blocking.add('Hay claves obligatorias vacías en ${entry.key}.');
    }
    if (extra.isNotEmpty) {
      columnNotes[entry.key] = [
        'Columnas adicionales ignoradas: ${extra.join(', ')}.',
      ];
    }
  }

  final ipbKeys = {
    'ipb_balances': 'ipbBalances',
    'ipb_movements': 'ipbMovements',
    'ipb_bom': 'ipbBom',
  };
  final hasIpbKeys = ipbKeys.values.any(data.containsKey);
  for (final entry in ipbKeys.entries) {
    final raw = data[entry.value];
    if (raw == null) continue;
    if (raw is! List) {
      blocking.add('La tabla ${entry.key} de la copia no es válida.');
      continue;
    }
    final rows = _rowsOf(raw, entry.value);
    rowCounts[entry.key] = rows.length;
    final expected = SchemaContract.ipbTables[entry.key]!;
    final absent = <String>{};
    var hasNullRequiredValue = false;
    for (final row in rows) {
      for (final column in expected) {
        if (!row.containsKey(column)) absent.add(column);
        if (SchemaContract.importRequiredColumns[entry.key]!.contains(column) &&
            row[column] == null) {
          hasNullRequiredValue = true;
        }
      }
    }
    if (hasNullRequiredValue) {
      blocking.add('Hay claves obligatorias vacías en ${entry.key}.');
    }
    if (absent.isNotEmpty) {
      missingColumns[entry.key] = absent.toList()..sort();
      final required = absent.intersection(
        SchemaContract.importRequiredColumns[entry.key]!,
      );
      if (required.isNotEmpty) {
        blocking.add(
          'Faltan claves esenciales en ${entry.key}: ${required.join(', ')}.',
        );
      } else {
        columnNotes[entry.key] = [
          'Se completarán columnas nuevas con valores seguros: ${absent.join(', ')}.',
        ];
      }
    }
  }
  if (!hasIpbKeys) {
    warnings.add(
      'La copia no incluye tablas auxiliares antiguas; se conservarán los datos actuales.',
    );
  }

  int? sourceVersion;
  final declared = data['schemaVersion'];
  if (declared is int) {
    sourceVersion = declared;
  } else if (declared is num) {
    sourceVersion = declared.toInt();
  }
  if (sourceVersion == 0) sourceVersion = SchemaContract.minSupportedVersion;
  if (sourceVersion == null) {
    if (hasIpbKeys) {
      sourceVersion = 3;
    } else if (_hasCategoryInPayloads(tables['records'] ?? const [])) {
      sourceVersion = 1;
    } else {
      sourceVersion = 2;
      warnings.add(
        'La copia no declara versión de esquema; se tratará como v2 y se migrará de forma segura.',
      );
    }
  }
  if (sourceVersion > SchemaContract.currentVersion) {
    blocking.add(
      'La copia es de una versión más reciente ($sourceVersion). Actualiza la app.',
    );
  }
  if (sourceVersion < SchemaContract.minSupportedVersion) {
    blocking.add('Versión de esquema no soportada ($sourceVersion).');
  }

  if (sourceVersion < 2) {
    migrationSteps.add('v1 → v2: conservar los campos heredados.');
  }
  if (sourceVersion < 3) {
    migrationSteps.add(
      'v2 → v3: preparar tablas auxiliares y marcar la configuración.',
    );
  }
  if (missingTables.isNotEmpty) {
    migrationSteps.add('Crear las tablas principales que falten.');
  }

  final needsMigration =
      sourceVersion < SchemaContract.currentVersion ||
      !hasIpbKeys ||
      missingColumns.isNotEmpty ||
      missingTables.isNotEmpty;
  final verdict = blocking.isNotEmpty
      ? BackupVerdict.incompatible
      : needsMigration
      ? BackupVerdict.needsMigration
      : BackupVerdict.compatible;

  return BackupPreflightReport(
    verdict: verdict,
    format: 'json',
    sourceSchemaVersion: sourceVersion,
    currentSchemaVersion: SchemaContract.currentVersion,
    missingTables: missingTables,
    missingColumns: missingColumns,
    columnNotes: columnNotes,
    migrationSteps: migrationSteps,
    rowCounts: rowCounts,
    warnings: warnings,
    blockingReason: blocking.isEmpty ? null : blocking.join(' '),
  );
}

/// Adjunta la copia SQLite en modo lectura lógica, la inspecciona y la suelta.
/// Nunca borra ni actualiza filas de la base principal.
Future<BackupPreflightReport> preflightSqlite(
  Database db,
  String sourcePath,
) async {
  final file = File(sourcePath);
  if (!await file.exists()) {
    return BackupPreflightReport(
      verdict: BackupVerdict.incompatible,
      format: 'sqlite',
      currentSchemaVersion: SchemaContract.currentVersion,
      missingTables: const [],
      missingColumns: const {},
      columnNotes: const {},
      migrationSteps: const [],
      rowCounts: const {},
      warnings: const [],
      blockingReason: 'No se encontró el archivo de base de datos.',
    );
  }

  var attached = false;
  try {
    await db.execute('ATTACH DATABASE ? AS $_importAlias', <Object?>[
      sourcePath,
    ]);
    attached = true;

    final integrity = await db.rawQuery('PRAGMA $_importAlias.integrity_check');
    if (integrity.isEmpty || integrity.first.values.first != 'ok') {
      return _sqliteReport(
        verdict: BackupVerdict.incompatible,
        blocking: 'La base de datos importada está dañada.',
      );
    }

    final warnings = <String>[];
    final blocking = <String>[];
    final missingTables = <String>[];
    final missingColumns = <String, List<String>>{};
    final columnNotes = <String, List<String>>{};
    final rowCounts = <String, int>{};
    final migrationSteps = <String>[];
    final includedIpb = <String>{};

    final versionRows = await db.rawQuery('PRAGMA $_importAlias.user_version');
    final rawVersion = versionRows.isEmpty ? 0 : versionRows.first.values.first;
    var sourceVersion = rawVersion is int
        ? rawVersion
        : int.tryParse('$rawVersion') ?? 0;
    if (sourceVersion == 0) {
      sourceVersion = SchemaContract.minSupportedVersion;
      warnings.add(
        'La copia no declara versión de esquema; se tratará como v1.',
      );
    }
    if (sourceVersion > SchemaContract.currentVersion) {
      blocking.add(
        'La copia es de una versión más reciente ($sourceVersion). Actualiza la app.',
      );
    }

    final tableRows = await db.rawQuery(
      "SELECT name FROM $_importAlias.sqlite_master WHERE type = 'table'",
    );
    final tableNames = tableRows.map((row) => '${row['name']}').toSet();

    for (final entry in SchemaContract.coreTables.entries) {
      if (!tableNames.contains(entry.key)) {
        missingTables.add(entry.key);
        if (entry.key == 'records') {
          blocking.add('La copia no contiene la tabla ${entry.key}.');
        } else {
          warnings.add(
            'La copia no incluye ${entry.key}; se creará vacía para completar el esquema.',
          );
        }
        continue;
      }
      await _inspectColumns(
        db,
        entry.key,
        entry.value,
        missingColumns,
        columnNotes,
        blocking,
      );
      rowCounts[entry.key] = await _count(db, entry.key);
    }

    for (final entry in SchemaContract.ipbTables.entries) {
      if (!tableNames.contains(entry.key)) {
        warnings.add(
          'La copia no incluye ${entry.key}; se conservará el historial actual.',
        );
        continue;
      }
      final absent = <String>[];
      await _inspectColumns(
        db,
        entry.key,
        entry.value,
        missingColumns,
        columnNotes,
        absent,
      );
      final required = absent.toSet().intersection(
        SchemaContract.importRequiredColumns[entry.key]!,
      );
      if (required.isNotEmpty) {
        warnings.add(
          'Se ignorará ${entry.key} porque faltan claves esenciales; se conservarán los datos actuales.',
        );
        missingColumns.remove(entry.key);
        continue;
      }
      includedIpb.add(entry.key);
      rowCounts[entry.key] = await _count(db, entry.key);
    }

    final indexRows = await db.rawQuery(
      "SELECT name FROM $_importAlias.sqlite_master WHERE type = 'index'",
    );
    final indexNames = indexRows.map((row) => '${row['name']}').toSet();
    for (final name in const [
      'records_module_created',
      'users_name_unique',
      'ipb_movements_key_unique',
      'ipb_movements_item_date',
      'ipb_movements_record',
    ]) {
      if (!indexNames.contains(name)) {
        warnings.add('Se recreará el índice $name.');
      }
    }

    if (sourceVersion < 2) {
      migrationSteps.add('v1 → v2: conservar los campos heredados.');
    }
    if (sourceVersion < 3) {
      migrationSteps.add(
        'v2 → v3: preparar tablas auxiliares y marcar la configuración.',
      );
    }
    if (includedIpb.length < SchemaContract.ipbTables.length) {
      migrationSteps.add('Crear las tablas auxiliares que falten en la copia.');
    }
    if (missingColumns.isNotEmpty) {
      migrationSteps.add('Completar columnas nuevas con valores seguros.');
    }
    if (missingTables.isNotEmpty) {
      migrationSteps.add('Crear las tablas principales que falten.');
    }

    final needsMigration =
        sourceVersion < SchemaContract.currentVersion ||
        includedIpb.length < SchemaContract.ipbTables.length ||
        missingColumns.isNotEmpty ||
        missingTables.isNotEmpty;
    return BackupPreflightReport(
      verdict: blocking.isNotEmpty
          ? BackupVerdict.incompatible
          : needsMigration
          ? BackupVerdict.needsMigration
          : BackupVerdict.compatible,
      format: 'sqlite',
      sourceSchemaVersion: sourceVersion,
      currentSchemaVersion: SchemaContract.currentVersion,
      missingTables: missingTables,
      missingColumns: missingColumns,
      columnNotes: columnNotes,
      migrationSteps: migrationSteps,
      rowCounts: rowCounts,
      warnings: warnings,
      blockingReason: blocking.isEmpty ? null : blocking.join(' '),
    );
  } finally {
    if (attached) {
      await db.execute('DETACH DATABASE $_importAlias');
    }
  }
}

Future<void> _inspectColumns(
  Database db,
  String table,
  List<String> expected,
  Map<String, List<String>> missing,
  Map<String, List<String>> notes,
  List<String> blocking,
) async {
  final rows = await db.rawQuery('PRAGMA $_importAlias.table_info($table)');
  final names = rows.map((row) => '${row['name']}').toList();
  final absent = expected.where((name) => !names.contains(name)).toList();
  if (absent.isNotEmpty) {
    missing[table] = absent;
    final required = absent.toSet().intersection(
      SchemaContract.importRequiredColumns[table] ?? const {},
    );
    if (required.isNotEmpty) {
      blocking.add(
        'Faltan columnas esenciales en $table: ${required.join(', ')}.',
      );
    } else {
      notes[table] = [
        'Se completarán columnas nuevas con valores seguros: ${absent.join(', ')}.',
      ];
    }
  }
  final extra = names.where((name) => !expected.contains(name)).toList();
  final reordered =
      names.length == expected.length &&
      names.toSet().containsAll(expected) &&
      names.join(',') != expected.join(',');
  final messages = <String>[];
  if (extra.isNotEmpty) {
    messages.add('Columnas adicionales: ${extra.join(', ')}.');
  }
  if (reordered) {
    messages.add('Orden de columnas distinto (se copiará por nombre).');
  }
  if (messages.isNotEmpty) notes[table] = messages;
}

Future<int> _count(Database db, String table) async {
  final rows = await db.rawQuery(
    'SELECT COUNT(*) AS total FROM $_importAlias.$table',
  );
  return Sqflite.firstIntValue(rows) ?? 0;
}

BackupPreflightReport _sqliteReport({
  required BackupVerdict verdict,
  required String blocking,
}) {
  return BackupPreflightReport(
    verdict: verdict,
    format: 'sqlite',
    currentSchemaVersion: SchemaContract.currentVersion,
    missingTables: const [],
    missingColumns: const {},
    columnNotes: const {},
    migrationSteps: const [],
    rowCounts: const {},
    warnings: const [],
    blockingReason: blocking,
  );
}
