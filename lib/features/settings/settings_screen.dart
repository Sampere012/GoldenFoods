import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/data/backup_compatibility.dart';
import '../../core/data/business_repository.dart';
import '../../core/services/notification_service.dart';
import '../../core/services/scheduled_backup_service.dart';
import '../../theme/app_theme.dart';
import '../vshop/vshop_settings_card.dart';
import 'backup_restore_flow.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    required this.repository,
    required this.actor,
  });

  final BusinessRepository repository;
  final String actor;
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(),
        title: const Text('Configuración'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Configuración y respaldos',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          Text(
            'La base de datos es local. Conserva copias fuera del teléfono; los archivos de respaldo contienen información financiera y personal.',
            style: const TextStyle(
              color: AppColors.muted,
              decoration: TextDecoration.none,
            ),
          ),
          const SizedBox(height: 16),
          VShopSettingsCard(repository: repository, actor: actor),
          const SizedBox(height: 12),
          _BackupAutomationCard(repository: repository),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: const Icon(Icons.backup_outlined, color: AppColors.gold),
              title: const Text('Historial y gestión de respaldos'),
              subtitle: const Text(
                'Guardar o restaurar copias completas en una carpeta del dispositivo',
              ),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => _BackupManagerPage(repository: repository),
                ),
              ),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(
                Icons.restore_outlined,
                color: AppColors.gold,
              ),
              title: const Text('Importar o restaurar datos'),
              subtitle: const Text(
                'Importar una copia de base de datos SQLite',
              ),
              onTap: () => _restoreBackup(context),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.history, color: AppColors.gold),
              title: const Text('Historial de operaciones'),
              subtitle: const Text('Consulta los cambios registrados'),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => _AuditPage(repository: repository),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _restoreBackup(BuildContext context) async {
    String? importedTempPath;
    try {
      final selected = await FilePicker.pickFile(
        type: FileType.any,
        dialogTitle: 'Seleccionar copia de Golden Foods',
      );
      if (selected == null) return;
      final fileLength = await selected.length();
      if (fileLength != null && fileLength > 50 * 1024 * 1024) {
        throw const FormatException('El archivo supera el límite de 50 MB.');
      }
      final bytes = await selected.readAsBytes();
      final directory = await getTemporaryDirectory();
      final importedFile = File(
        '${directory.path}/golden_foods_import_${DateTime.now().microsecondsSinceEpoch}.db',
      );
      importedTempPath = importedFile.path;
      await importedFile.writeAsBytes(bytes, flush: true);
      if (!context.mounted) return;
      final restored = await restoreImportedBackupFile(
        context,
        repository: repository,
        path: importedFile.path,
        sourceName: selected.name,
      );
      if (!restored || !context.mounted) return;
      _showMessage(
        context,
        'Datos importados y migrados. La compatibilidad se revisó antes de '
        'reemplazar la base de datos.',
      );
    } catch (error) {
      if (!context.mounted) return;
      _showMessage(context, 'No se pudo restaurar la copia: $error');
    } finally {
      final path = importedTempPath;
      if (path != null) {
        final temporaryFile = File(path);
        if (await temporaryFile.exists()) await temporaryFile.delete();
      }
    }
  }

  void _showMessage(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}

class _BackupManagerPage extends StatefulWidget {
  const _BackupManagerPage({required this.repository});

  final BusinessRepository repository;

  @override
  State<_BackupManagerPage> createState() => _BackupManagerPageState();
}

class _BackupManagerPageState extends State<_BackupManagerPage> {
  late Future<List<BackupFileInfo>> _backups = widget.repository.listBackups();

  void _reload() => setState(() {
    _backups = widget.repository.listBackups();
  });

  Future<void> _createBackup() async {
    try {
      final file = await widget.repository.createManualBackup();
      if (!mounted) return;
      _reload();
      final destination = await _saveBackupToDevice(file);
      if (!mounted) return;
      _message(
        destination == null
            ? 'La copia quedó guardada en el historial local; se canceló la exportación.'
            : 'Copia completa guardada en la carpeta seleccionada.',
      );
    } catch (error) {
      if (mounted) _message('No se pudo crear la copia: $error');
    }
  }

  Future<void> _handleAction(String action, BackupFileInfo backup) async {
    switch (action) {
      case 'ver':
        await _showBackup(backup);
      case 'exportar':
        await _exportBackup(backup);
      case 'restaurar':
        await _restoreBackup(backup);
      case 'eliminar':
        await _deleteBackup(backup);
    }
  }

  Future<void> _showBackup(BackupFileInfo backup) async {
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            _BackupDetailsPage(repository: widget.repository, backup: backup),
      ),
    );
  }

  Future<void> _exportBackup(BackupFileInfo backup) async {
    try {
      final file = File(backup.path);
      if (!await file.exists()) {
        throw StateError('El archivo de respaldo ya no existe.');
      }
      final destination = await _saveBackupToDevice(file);
      if (!mounted || destination == null) return;
      _message('Copia completa guardada en la carpeta seleccionada.');
    } catch (error) {
      if (mounted) _message('No se pudo exportar el respaldo: $error');
    }
  }

  Future<Uri?> _saveBackupToDevice(File file) async {
    if (!await file.exists()) {
      throw StateError('El archivo de respaldo ya no existe.');
    }
    return FilePicker.saveFile(
      fileName: p.basename(file.path),
      bytes: await file.readAsBytes(),
      mimeType: p.extension(file.path).toLowerCase() == '.json'
          ? 'application/json'
          : 'application/vnd.sqlite3',
      dialogTitle: 'Guardar copia completa en una carpeta del dispositivo',
    );
  }

  Future<void> _restoreBackup(BackupFileInfo backup) async {
    File? copy;
    try {
      BackupPreflightReport report;
      if (backup.kind == 'json') {
        final data = await widget.repository.readBackup(backup);
        if (data == null) {
          throw const FormatException('El respaldo no contiene datos válidos.');
        }
        report = await widget.repository.preflightJsonBackup(data);
      } else {
        final temporary = await getTemporaryDirectory();
        copy = File(
          p.join(
            temporary.path,
            'golden_foods_restore_${DateTime.now().microsecondsSinceEpoch}.db',
          ),
        );
        await File(backup.path).copy(copy.path);
        report = await widget.repository.preflightSqliteBackup(copy.path);
      }
      if (!mounted) return;
      final confirmed = await confirmBackupRestore(
        context,
        report: report,
        sourceName: backup.name,
      );
      if (!confirmed || !mounted) return;
      final safety = backup.kind == 'json'
          ? await widget.repository.importData(
              (await widget.repository.readBackup(backup))!,
            )
          : await widget.repository.importSqliteDatabase(copy!.path);
      if (!mounted) return;
      _message(
        'Respaldo restaurado. Copia previa: '
        '${safety.path.split(Platform.pathSeparator).last}.',
      );
    } catch (error) {
      if (mounted) _message('No se pudo restaurar el respaldo: $error');
    } finally {
      if (copy != null && await copy.exists()) await copy.delete();
    }
  }

  Future<void> _deleteBackup(BackupFileInfo backup) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Eliminar respaldo'),
        content: Text(
          '¿Eliminar "${backup.name}"? Esta acción no se puede deshacer.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.repository.deleteBackup(backup);
      if (mounted) {
        _reload();
        _message('Respaldo eliminado.');
      }
    } catch (error) {
      if (mounted) _message('No se pudo eliminar el respaldo: $error');
    }
  }

  void _message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Historial de respaldos')),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _createBackup,
      icon: const Icon(Icons.backup_outlined),
      label: const Text('Crear y exportar'),
    ),
    body: FutureBuilder<List<BackupFileInfo>>(
      future: _backups,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: Text(
              'No se pudo leer el historial de respaldos: ${snapshot.error}',
              textAlign: TextAlign.center,
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final backups = snapshot.data!;
        if (backups.isEmpty) {
          return const Center(
            child: Text('Aún no hay respaldos guardados en la aplicación.'),
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
          itemCount: backups.length,
          itemBuilder: (context, index) {
            final backup = backups[index];
            return Card(
              child: ListTile(
                leading: Icon(
                  backup.kind == 'db' ? Icons.storage : Icons.auto_awesome,
                  color: AppColors.gold,
                ),
                title: Text(backup.name),
                subtitle: Text(
                  '${backup.kind.toUpperCase()} · ${_backupSize(backup.size)} · '
                  '${DateFormat('dd/MM/yyyy HH:mm').format(backup.modified)}',
                ),
                trailing: PopupMenuButton<String>(
                  tooltip: 'Acciones del respaldo',
                  onSelected: (action) => _handleAction(action, backup),
                  itemBuilder: (context) => const [
                    PopupMenuItem(value: 'ver', child: Text('Ver')),
                    PopupMenuItem(value: 'exportar', child: Text('Exportar')),
                    PopupMenuItem(value: 'restaurar', child: Text('Restaurar')),
                    PopupMenuItem(value: 'eliminar', child: Text('Eliminar')),
                  ],
                ),
                onTap: () => _showBackup(backup),
              ),
            );
          },
        );
      },
    ),
  );
}

String _backupSize(int bytes) => bytes < 1024 * 1024
    ? '${(bytes / 1024).toStringAsFixed(1)} KB'
    : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

class _BackupDetailsPage extends StatefulWidget {
  const _BackupDetailsPage({required this.repository, required this.backup});

  final BusinessRepository repository;
  final BackupFileInfo backup;

  @override
  State<_BackupDetailsPage> createState() => _BackupDetailsPageState();
}

class _BackupDetailsPageState extends State<_BackupDetailsPage> {
  late final Future<Map<String, Object?>?> _data = widget.repository.readBackup(
    widget.backup,
  );

  @override
  Widget build(BuildContext context) {
    final backup = widget.backup;
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(),
        title: const Text('Detalle del respaldo'),
      ),
      body: FutureBuilder<Map<String, Object?>?>(
        future: _data,
        builder: (context, snapshot) {
          if (backup.kind == 'json' &&
              snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          final data = snapshot.data;
          final records = data?['records'];
          final count = records is List ? records.length : 0;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: Icon(
                        backup.kind == 'db'
                            ? Icons.storage
                            : Icons.auto_awesome,
                        color: AppColors.gold,
                      ),
                      title: Text(backup.name),
                      subtitle: Text(backup.kind.toUpperCase()),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(
                        Icons.sd_storage_outlined,
                        color: AppColors.gold,
                      ),
                      title: const Text('Tamaño'),
                      subtitle: Text(_backupSize(backup.size)),
                    ),
                    ListTile(
                      leading: const Icon(
                        Icons.calendar_today_outlined,
                        color: AppColors.gold,
                      ),
                      title: const Text('Fecha'),
                      subtitle: Text(
                        DateFormat('dd/MM/yyyy HH:mm').format(backup.modified),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (backup.kind == 'json') ...[
                Card(
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(
                          Icons.dataset_outlined,
                          color: AppColors.gold,
                        ),
                        title: const Text('Registros'),
                        subtitle: Text('$count'),
                      ),
                      ListTile(
                        leading: const Icon(
                          Icons.info_outline,
                          color: AppColors.gold,
                        ),
                        title: const Text('Versión'),
                        subtitle: Text('${data?['version'] ?? 'desconocida'}'),
                      ),
                      ListTile(
                        leading: const Icon(
                          Icons.schedule_outlined,
                          color: AppColors.gold,
                        ),
                        title: const Text('Exportado'),
                        subtitle: Text('${data?['exportedAt'] ?? 'sin fecha'}'),
                      ),
                    ],
                  ),
                ),
                if (snapshot.hasError || data == null) ...[
                  const SizedBox(height: 12),
                  const Card(
                    child: ListTile(
                      leading: Icon(
                        Icons.error_outline,
                        color: AppColors.danger,
                      ),
                      title: Text('El respaldo no contiene datos legibles.'),
                    ),
                  ),
                ],
              ] else
                const Card(
                  child: ListTile(
                    leading: Icon(Icons.storage, color: AppColors.gold),
                    title: Text('Copia completa de la base de datos'),
                    subtitle: Text(
                      'Puedes restaurarla desde el menú de acciones del '
                      'historial de respaldos.',
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _BackupAutomationCard extends StatefulWidget {
  const _BackupAutomationCard({required this.repository});

  final BusinessRepository repository;

  @override
  State<_BackupAutomationCard> createState() => _BackupAutomationCardState();
}

class _BackupAutomationCardState extends State<_BackupAutomationCard> {
  bool _enabled = false;
  bool _loading = true;
  TimeOfDay _time = const TimeOfDay(hour: 20, minute: 0);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final enabled = await widget.repository.getSetting(
        'daily_backup_enabled',
      );
      final storedTime = await widget.repository.getSetting(
        'daily_backup_time',
      );
      final pieces = storedTime?.split(':') ?? const [];
      if (!mounted) return;
      setState(() {
        _enabled = enabled == 'true';
        if (pieces.length == 2) {
          final hour = int.tryParse(pieces[0]);
          final minute = int.tryParse(pieces[1]);
          if (hour != null && minute != null && hour < 24 && minute < 60) {
            _time = TimeOfDay(hour: hour, minute: minute);
          }
        }
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showMessage(
        context,
        'No se pudo leer la configuración de respaldo: $error',
      );
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        children: [
          SwitchListTile(
            secondary: const Icon(Icons.schedule, color: AppColors.gold),
            title: const Text('Respaldo diario y alertas'),
            subtitle: const Text(
              'Guarda una copia local y revisa inventario bajo, pedidos y entregas pendientes.',
            ),
            value: _enabled,
            onChanged: _loading ? null : _toggle,
          ),
          if (_enabled)
            ListTile(
              leading: const Icon(Icons.access_time, color: AppColors.gold),
              title: const Text('Hora preferida'),
              subtitle: Text(
                MaterialLocalizations.of(context).formatTimeOfDay(_time),
              ),
              trailing: TextButton(
                onPressed: _loading ? null : _chooseTime,
                child: const Text('Cambiar'),
              ),
            ),
          if (_enabled)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(
                'Android ejecuta estas tareas cuando el sistema lo permite: puede retrasarlas por ahorro de batería y no las ejecuta si se fuerza la detención de la app. Conserva también copias manuales.',
                style: TextStyle(color: AppColors.muted, fontSize: 12),
              ),
            ),
        ],
      ),
    ),
  );

  Future<void> _toggle(bool enabled) async {
    setState(() => _loading = true);
    try {
      if (enabled) {
        final granted = await NotificationService.requestPermission();
        await widget.repository.setSetting(
          'daily_backup_enabled',
          'true',
          actor: 'Propietario',
        );
        await _saveTime();
        await ScheduledBackupService.scheduleDaily(_time);
        if (mounted && !granted) {
          _showMessage(
            context,
            'Respaldo programado. Android no autorizó las notificaciones; actívalas en Ajustes del dispositivo.',
          );
        }
      } else {
        await widget.repository.setSetting(
          'daily_backup_enabled',
          'false',
          actor: 'Propietario',
        );
        await ScheduledBackupService.cancel();
      }
      if (mounted) setState(() => _enabled = enabled);
    } catch (error) {
      if (mounted) {
        _showMessage(context, 'No se pudo actualizar la tarea diaria: $error');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _chooseTime() async {
    final selected = await showTimePicker(context: context, initialTime: _time);
    if (selected == null || !mounted) return;
    setState(() {
      _time = selected;
      _loading = true;
    });
    try {
      await _saveTime();
      if (_enabled) await ScheduledBackupService.scheduleDaily(_time);
    } catch (error) {
      if (mounted) _showMessage(context, 'No se pudo cambiar la hora: $error');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _saveTime() => widget.repository.setSetting(
    'daily_backup_time',
    '${_time.hour.toString().padLeft(2, '0')}:${_time.minute.toString().padLeft(2, '0')}',
    actor: 'Propietario',
  );

  void _showMessage(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}

class _UsersPage extends StatefulWidget {
  const _UsersPage({required this.repository, required this.actor});
  final BusinessRepository repository;
  final String actor;

  @override
  State<_UsersPage> createState() => _UsersPageState();
}

class _UsersPageState extends State<_UsersPage> {
  late Future<List<Map<String, Object?>>> _users = widget.repository.users();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Usuarios y permisos')),
    body: FutureBuilder<List<Map<String, Object?>>>(
      future: _users,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: Text('Error al cargar usuarios: ${snapshot.error}'),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Card(
              child: Padding(
                padding: EdgeInsets.all(14),
                child: Text(
                  'Las recetas y billeteras solo están disponibles para los perfiles autorizados por la aplicación.',
                  style: TextStyle(color: AppColors.muted),
                ),
              ),
            ),
            for (final user in snapshot.data!)
              Card(
                child: ListTile(
                  leading: const Icon(
                    Icons.person_outline,
                    color: AppColors.gold,
                  ),
                  title: Text(user['name']! as String),
                  subtitle: Text(user['role']! as String),
                ),
              ),
          ],
        );
      },
    ),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _addUser,
      icon: const Icon(Icons.person_add_alt),
      label: const Text('Agregar usuario'),
    ),
  );

  Future<void> _addUser() async {
    final values = await showDialog<Map<String, String>>(
      context: context,
      builder: (_) => const _AddUserDialog(),
    );
    if (values == null || !mounted) return;
    try {
      await widget.repository.addUser(
        name: values['name']!,
        role: values['role']!,
        password: values['password']!,
        actor: widget.actor,
      );
      if (!mounted) return;
      setState(() => _users = widget.repository.users());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo crear el usuario: $error')),
      );
    }
  }
}

class _AuditPage extends StatelessWidget {
  const _AuditPage({required this.repository});
  final BusinessRepository repository;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Historial de operaciones')),
    body: FutureBuilder<List<Map<String, Object?>>>(
      future: repository.auditLog(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: Text('Error al leer el historial: ${snapshot.error}'),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.data!.isEmpty) {
          return const Center(
            child: Text('Aún no hay operaciones registradas.'),
          );
        }
        return ListView.builder(
          itemCount: snapshot.data!.length,
          itemBuilder: (context, index) {
            final item = snapshot.data![index];
            return ListTile(
              leading: const Icon(Icons.history, color: AppColors.gold),
              title: Text('${item['action']} · ${item['module']}'),
              subtitle: Text('${item['actor']} · ${item['happened_at']}'),
            );
          },
        );
      },
    ),
  );
}

class _AddUserDialog extends StatefulWidget {
  const _AddUserDialog();

  @override
  State<_AddUserDialog> createState() => _AddUserDialogState();
}

class _AddUserDialogState extends State<_AddUserDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _passwordController;
  final _formKey = GlobalKey<FormState>();
  String _role = 'Trabajador';

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController();
    _passwordController = TextEditingController();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Nuevo usuario'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _nameController,
              decoration: const InputDecoration(labelText: 'Nombre de usuario'),
              validator: (value) =>
                  value == null || value.trim().isEmpty ? 'Obligatorio' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _passwordController,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Contraseña (mínimo 8 caracteres)',
              ),
              validator: (value) => value == null || value.length < 8
                  ? 'Usa al menos 8 caracteres'
                  : null,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _role,
              decoration: const InputDecoration(labelText: 'Perfil'),
              items: const ['Administrador', 'Inversor', 'Trabajador']
                  .map(
                    (value) =>
                        DropdownMenuItem(value: value, child: Text(value)),
                  )
                  .toList(),
              onChanged: (value) => setState(() => _role = value ?? _role),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () {
            if (_formKey.currentState!.validate()) {
              Navigator.of(context).pop({
                'name': _nameController.text.trim(),
                'password': _passwordController.text,
                'role': _role,
              });
            }
          },
          child: const Text('Crear'),
        ),
      ],
    );
  }
}
