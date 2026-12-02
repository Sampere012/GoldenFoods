import 'dart:convert';

import 'package:sqflite/sqflite.dart';

/// Contrato único del esquema. Lo usan tanto la base de la app como la
/// importación de respaldos para no copiar columnas con `SELECT *` (el orden
/// podía cambiar en copias antiguas y mezclar datos silenciosamente).
abstract final class SchemaContract {
  static const int currentVersion = 3;
  static const int minSupportedVersion = 1;

  /// Tablas que siempre se reemplazan al restaurar.
  static const Map<String, List<String>> coreTables = {
    'records': ['id', 'module', 'title', 'payload', 'created_at', 'updated_at'],
    'users': ['id', 'name', 'role', 'salt', 'password_hash', 'created_at'],
    'audit_log': [
      'id',
      'actor',
      'action',
      'module',
      'record_id',
      'happened_at',
      'details',
    ],
    'distributions': [
      'period_id',
      'net_cents',
      'owner_cents',
      'investor_cents',
      'reserve_cents',
      'created_at',
    ],
    'settings': ['key', 'value'],
  };

  static const Map<String, Set<String>> importRequiredColumns = {
    'records': {'id', 'module', 'payload'},
    'users': {'id', 'name'},
    'audit_log': {},
    'distributions': {'period_id'},
    'settings': {'key'},
    'ipb_balances': {'item_type', 'item_id'},
    'ipb_movements': {'id', 'movement_key', 'item_type', 'item_id'},
    'ipb_bom': {'parent_id', 'child_type', 'child_id'},
  };

  /// Tablas del inventario permanente. Se restauran sólo si el respaldo las
  /// incluye; así una copia antigua no borra el historial IPB del dispositivo.
  static const Map<String, List<String>> ipbTables = {
    'ipb_balances': [
      'item_type',
      'item_id',
      'item_name',
      'quantity',
      'average_cost',
      'total_cost',
      'currency',
      'updated_at',
    ],
    'ipb_movements': [
      'id',
      'movement_key',
      'item_type',
      'item_id',
      'item_name',
      'direction',
      'quantity',
      'unit_cost',
      'total_cost',
      'currency',
      'base_amount',
      'balance_after',
      'average_cost_after',
      'module',
      'record_id',
      'reason',
      'actor',
      'happened_at',
      'created_at',
    ],
    'ipb_bom': [
      'parent_id',
      'child_type',
      'child_id',
      'child_name',
      'quantity',
    ],
  };

  static Map<String, List<String>> get allTables => {
    ...coreTables,
    ...ipbTables,
  };

  static const Map<String, String> _columnSql = {
    'records.id': 'id TEXT PRIMARY KEY',
    'records.module': 'module TEXT NOT NULL',
    'records.title': 'title TEXT NOT NULL',
    'records.payload': 'payload TEXT NOT NULL',
    'records.created_at': 'created_at TEXT NOT NULL',
    'records.updated_at': 'updated_at TEXT NOT NULL',
    'users.id': 'id TEXT PRIMARY KEY',
    'users.name': 'name TEXT NOT NULL',
    'users.role': 'role TEXT NOT NULL',
    'users.salt': 'salt TEXT NOT NULL',
    'users.password_hash': 'password_hash TEXT NOT NULL',
    'users.created_at': 'created_at TEXT NOT NULL',
    'audit_log.id': 'id INTEGER PRIMARY KEY AUTOINCREMENT',
    'audit_log.actor': 'actor TEXT NOT NULL',
    'audit_log.action': 'action TEXT NOT NULL',
    'audit_log.module': 'module TEXT NOT NULL',
    'audit_log.record_id': 'record_id TEXT',
    'audit_log.happened_at': 'happened_at TEXT NOT NULL',
    'audit_log.details': 'details TEXT NOT NULL',
    'distributions.period_id': 'period_id TEXT PRIMARY KEY',
    'distributions.net_cents': 'net_cents INTEGER NOT NULL',
    'distributions.owner_cents': 'owner_cents INTEGER NOT NULL',
    'distributions.investor_cents': 'investor_cents INTEGER NOT NULL',
    'distributions.reserve_cents': 'reserve_cents INTEGER NOT NULL',
    'distributions.created_at': 'created_at TEXT NOT NULL',
    'settings.key': 'key TEXT PRIMARY KEY',
    'settings.value': 'value TEXT NOT NULL',
    'ipb_balances.item_type': 'item_type TEXT NOT NULL',
    'ipb_balances.item_id': 'item_id TEXT NOT NULL',
    'ipb_balances.item_name': 'item_name TEXT NOT NULL',
    'ipb_balances.quantity': 'quantity REAL NOT NULL DEFAULT 0',
    'ipb_balances.average_cost': 'average_cost REAL NOT NULL DEFAULT 0',
    'ipb_balances.total_cost': 'total_cost REAL NOT NULL DEFAULT 0',
    'ipb_balances.currency': "currency TEXT NOT NULL DEFAULT 'CUP'",
    'ipb_balances.updated_at': 'updated_at TEXT NOT NULL',
    'ipb_movements.id': 'id TEXT PRIMARY KEY',
    'ipb_movements.movement_key': 'movement_key TEXT NOT NULL',
    'ipb_movements.item_type': 'item_type TEXT NOT NULL',
    'ipb_movements.item_id': 'item_id TEXT NOT NULL',
    'ipb_movements.item_name': 'item_name TEXT NOT NULL',
    'ipb_movements.direction': 'direction TEXT NOT NULL',
    'ipb_movements.quantity': 'quantity REAL NOT NULL',
    'ipb_movements.unit_cost': 'unit_cost REAL NOT NULL',
    'ipb_movements.total_cost': 'total_cost REAL NOT NULL',
    'ipb_movements.currency': 'currency TEXT NOT NULL',
    'ipb_movements.base_amount': 'base_amount REAL NOT NULL',
    'ipb_movements.balance_after': 'balance_after REAL NOT NULL',
    'ipb_movements.average_cost_after': 'average_cost_after REAL NOT NULL',
    'ipb_movements.module': 'module TEXT NOT NULL',
    'ipb_movements.record_id': 'record_id TEXT NOT NULL',
    'ipb_movements.reason': 'reason TEXT NOT NULL',
    'ipb_movements.actor': 'actor TEXT NOT NULL',
    'ipb_movements.happened_at': 'happened_at TEXT NOT NULL',
    'ipb_movements.created_at': 'created_at TEXT NOT NULL',
    'ipb_bom.parent_id': 'parent_id TEXT NOT NULL',
    'ipb_bom.child_type': 'child_type TEXT NOT NULL',
    'ipb_bom.child_id': 'child_id TEXT NOT NULL',
    'ipb_bom.child_name': 'child_name TEXT NOT NULL',
    'ipb_bom.quantity': 'quantity REAL NOT NULL',
  };

  static const Map<String, List<String>> _constraints = {
    'ipb_balances': ['PRIMARY KEY (item_type, item_id)'],
    'ipb_bom': ['PRIMARY KEY (parent_id, child_type, child_id)'],
  };

  static const List<Map<String, Object?>> _indexes = [
    {
      'name': 'records_module_created',
      'table': 'records',
      'columns': 'module, created_at',
      'unique': false,
    },
    {
      'name': 'users_name_unique',
      'table': 'users',
      'columns': 'name COLLATE NOCASE',
      'unique': true,
    },
    {
      'name': 'ipb_movements_key_unique',
      'table': 'ipb_movements',
      'columns': 'movement_key',
      'unique': true,
    },
    {
      'name': 'ipb_movements_item_date',
      'table': 'ipb_movements',
      'columns': 'item_type, item_id, happened_at DESC',
      'unique': false,
    },
    {
      'name': 'ipb_movements_record',
      'table': 'ipb_movements',
      'columns': 'module, record_id',
      'unique': false,
    },
  ];

  static String table(String prefix, String name) =>
      prefix.isEmpty ? name : '$prefix.$name';

  static String _namedIndex(String prefix, String name) =>
      prefix.isEmpty ? name : '$prefix.$name';

  static String _createTableSql(String prefix, String name) {
    final definition = <String>[
      for (final column in allTables[name]!) _columnSql['$name.$column']!,
      ...?_constraints[name],
    ];
    return 'CREATE TABLE IF NOT EXISTS ${table(prefix, name)} '
        '(${definition.join(', ')})';
  }

  /// Crea el esquema completo, también sobre una base adjunta (staging).
  static Future<void> createSchema(
    DatabaseExecutor db, {
    String prefix = '',
  }) async {
    await createCoreSchema(db, prefix: prefix);
    await createIpbSchema(db, prefix: prefix);
  }

  static Future<void> createCoreSchema(
    DatabaseExecutor db, {
    String prefix = '',
  }) async {
    for (final name in coreTables.keys) {
      await db.execute(_createTableSql(prefix, name));
    }
    for (final index in _indexes) {
      if (index['table'] == 'ipb_movements') continue;
      await _createIndex(db, prefix, index);
    }
  }

  static Future<void> createIpbSchema(
    DatabaseExecutor db, {
    String prefix = '',
  }) async {
    for (final name in ipbTables.keys) {
      await db.execute(_createTableSql(prefix, name));
    }
    for (final index in _indexes) {
      if (index['table'] != 'ipb_movements') continue;
      await _createIndex(db, prefix, index);
    }
  }

  static Future<void> _createIndex(
    DatabaseExecutor db,
    String prefix,
    Map<String, Object?> index,
  ) async {
    final unique = index['unique'] == true ? 'UNIQUE ' : '';
    // En SQLite el índice se califica por su nombre; la tabla va sin prefijo
    // y queda implicitamente en el mismo esquema.
    final name = index['name']! as String;
    final qualifiedName = _namedIndex(prefix, name);
    await db.execute(
      'CREATE ${unique}INDEX IF NOT EXISTS $qualifiedName '
      'ON ${index['table']} (${index['columns']})',
    );
  }

  /// v1 → v2: los insumos dejaron de tener `category` dentro del payload.
  static Future<void> migrateV1ToV2(
    DatabaseExecutor db, {
    String prefix = '',
  }) async {
    // Keep legacy payload fields intact; current forms may ignore them, but
    // migrating a backup must not discard user data.
  }

  static Map<String, Object?> normalizeImportedRow(
    String table,
    Map<String, Object?> row, {
    required String migratedAt,
  }) {
    return {
      for (final column in allTables[table]!)
        column: row[column] ?? _importDefault(table, column, row, migratedAt),
    };
  }

  static Object? _importDefault(
    String table,
    String column,
    Map<String, Object?> row,
    String migratedAt,
  ) {
    switch ('$table.$column') {
      case 'records.title':
        final payload = row['payload'];
        if (payload is String) {
          try {
            final decoded = jsonDecode(payload);
            if (decoded is Map) {
              for (final key in [
                'name',
                'itemName',
                'customerName',
                'productName',
                'concept',
              ]) {
                final value = decoded[key];
                if (value is String && value.trim().isNotEmpty) {
                  return value.trim();
                }
              }
            }
          } on FormatException {
            return 'Registro importado';
          }
        }
        return 'Registro importado';
      case 'records.created_at':
      case 'users.created_at':
      case 'audit_log.happened_at':
      case 'distributions.created_at':
        return migratedAt;
      case 'records.updated_at':
        return row['created_at'] ?? migratedAt;
      case 'users.role':
        return 'Propietario';
      case 'users.salt':
      case 'users.password_hash':
        return '';
      case 'audit_log.actor':
        return 'Migración';
      case 'audit_log.action':
        return 'importación';
      case 'audit_log.module':
        return 'legacy';
      case 'audit_log.record_id':
        return null;
      case 'audit_log.details':
        return '{}';
      case 'distributions.net_cents':
      case 'distributions.owner_cents':
      case 'distributions.investor_cents':
      case 'distributions.reserve_cents':
        return 0;
      case 'settings.value':
        return '';
      case 'ipb_balances.item_name':
      case 'ipb_movements.item_name':
      case 'ipb_movements.module':
      case 'ipb_movements.record_id':
      case 'ipb_movements.actor':
      case 'ipb_movements.reason':
      case 'ipb_bom.child_name':
        return '';
      case 'ipb_balances.quantity':
      case 'ipb_balances.average_cost':
      case 'ipb_balances.total_cost':
      case 'ipb_movements.quantity':
      case 'ipb_movements.unit_cost':
      case 'ipb_movements.total_cost':
      case 'ipb_movements.base_amount':
      case 'ipb_movements.balance_after':
      case 'ipb_movements.average_cost_after':
      case 'ipb_bom.quantity':
        return 0;
      case 'ipb_balances.currency':
        return 'CUP';
      case 'ipb_movements.currency':
        return 'CUP';
      case 'ipb_movements.direction':
        return 'in';
      case 'ipb_balances.updated_at':
      case 'ipb_movements.happened_at':
      case 'ipb_movements.created_at':
        return migratedAt;
      case 'ipb_bom.child_type':
        return 'inventory';
      default:
        return null;
    }
  }

  /// v2 → v3: aparece el inventario permanente de bienes y el asistente ya no
  /// debe repetirse en instalaciones con datos.
  static Future<void> migrateV2ToV3(
    DatabaseExecutor db, {
    String prefix = '',
  }) async {
    await createIpbSchema(db, prefix: prefix);
    await _markSetupCompleteIfNeeded(db, prefix: prefix);
  }

  static Future<void> _markSetupCompleteIfNeeded(
    DatabaseExecutor db, {
    required String prefix,
  }) async {
    final result = await db.rawQuery(
      'SELECT (SELECT COUNT(*) FROM ${table(prefix, 'records')}) + '
      '(SELECT COUNT(*) FROM ${table(prefix, 'users')}) AS total',
    );
    final total = Sqflite.firstIntValue(result) ?? 0;
    if (total <= 0) return;
    await db.insert(table(prefix, 'settings'), {
      'key': 'setup_completed',
      'value': 'true',
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Defaults seguros para campos que no existían en copias antiguas. Nunca
  /// sobreescribe un valor ya guardado.
  static Future<void> normalizeDefaults(
    DatabaseExecutor db, {
    String prefix = '',
  }) async {
    for (final entry in {
      'ipb_enabled': 'false',
      'schema_version': '$currentVersion',
    }.entries) {
      final existing = await db.query(
        table(prefix, 'settings'),
        columns: ['key'],
        where: 'key = ?',
        whereArgs: [entry.key],
        limit: 1,
      );
      if (existing.isEmpty) {
        await db.insert(table(prefix, 'settings'), {
          'key': entry.key,
          'value': entry.value,
        });
      }
    }
    await _markSetupCompleteIfNeeded(db, prefix: prefix);
  }

  /// Aplica todas las migraciones pendientes desde [sourceVersion].
  static Future<void> migrate(
    DatabaseExecutor db,
    int? sourceVersion, {
    String prefix = '',
  }) async {
    final version = sourceVersion ?? minSupportedVersion;
    if (version < 2) await migrateV1ToV2(db, prefix: prefix);
    if (version < 3) await migrateV2ToV3(db, prefix: prefix);
    await normalizeDefaults(db, prefix: prefix);
  }
}
