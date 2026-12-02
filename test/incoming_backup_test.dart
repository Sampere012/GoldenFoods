import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:golden_foods_control/core/data/app_database.dart';
import 'package:golden_foods_control/core/data/business_repository.dart';
import 'package:golden_foods_control/core/services/incoming_backup_service.dart';
import 'package:golden_foods_control/features/settings/backup_restore_flow.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _channelName = 'com.goldenfoods.golden_foods_control/incoming_backup';
const _pathProviderChannel = 'plugins.flutter.io/path_provider';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  tearDown(() {
    IncomingBackupService.forceAndroidForTesting(false);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(_channelName), null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel(_pathProviderChannel),
          null,
        );
  });

  test('la ruta entregada por el sistema se consume una sola vez', () async {
    IncomingBackupService.forceAndroidForTesting(true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(_channelName), (
          call,
        ) async {
          if (call.method == 'takePendingIncomingBackup') {
            return '/tmp/copia.db';
          }
          return null;
        });

    expect(await IncomingBackupService.takePendingPath(), '/tmp/copia.db');
    expect(await IncomingBackupService.takePendingPath(), isNull);
  });

  testWidgets('el aviso del nativo deja la copia lista', (tester) async {
    IncomingBackupService.forceAndroidForTesting(true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(_channelName), (
          call,
        ) async {
          if (call.method == 'takePendingIncomingBackup') {
            return '/tmp/aviso.db';
          }
          return null;
        });

    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          _channelName,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('onIncomingBackupReceived'),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();

    expect(await IncomingBackupService.takePendingPath(), '/tmp/aviso.db');
  });

  testWidgets('el preflight SQLite requiere confirmación antes de restaurar', (
    tester,
  ) async {
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('gf_open_with_'),
    ))!;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel(_pathProviderChannel),
          (call) async => directory.path,
        );
    addTearDown(() async {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });
    final source = (await tester.runAsync(
      () => AppDatabase.openAtForTesting(
        databaseFactoryFfi,
        p.join(directory.path, 'source.db'),
      ),
    ))!;
    addTearDown(source.close);
    final sourceRepository = BusinessRepository(source);
    final incoming = File(p.join(directory.path, 'copia.db'));
    await tester.runAsync(() async {
      await sourceRepository.createRecord('customers', const {
        'name': 'Cliente de la copia abierta',
      }, actor: 'test');
      await sourceRepository.exportSqliteDatabase(incoming);
    });

    final target = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    addTearDown(target.close);
    final repository = BusinessRepository(target);
    final preflight = await tester.runAsync(
      () => repository.preflightSqliteBackup(incoming.path),
    );
    expect(preflight?.canRestore, isTrue);

    bool? confirmed;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () {
                confirmed = null;
                confirmBackupRestore(
                  context,
                  report: preflight!,
                  sourceName: p.basename(incoming.path),
                ).then((value) => confirmed = value);
              },
              child: const Text('Abrir copia'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Abrir copia'));
    await tester.pumpAndSettle();

    expect(find.text('Compatibilidad de la copia'), findsOneWidget);
    expect(find.text('copia.db'), findsOneWidget);

    await tester.tap(find.text('Restaurar'));
    await tester.pumpAndSettle();

    expect(confirmed, isTrue);
    await tester.runAsync(() => repository.importSqliteDatabase(incoming.path));
    final customers = (await tester.runAsync(
      () => repository.list('customers'),
    ))!;
    expect(
      customers.any((row) => row['name'] == 'Cliente de la copia abierta'),
      isTrue,
    );
  });

  test('un JSON abierto desde fuera también pasa por el preflight', () async {
    final directory = await Directory.systemTemp.createTemp('gf_open_json_');
    addTearDown(() async {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });
    final database = await AppDatabase.openAtForTesting(
      databaseFactoryFfi,
      p.join(directory.path, 'source.db'),
    );
    addTearDown(database.close);
    final repository = BusinessRepository(database);
    await repository.createRecord('customers', const {
      'name': 'Cliente JSON',
    }, actor: 'test');
    final data = await repository.exportData();
    final file = File(p.join(directory.path, 'copia.json'));
    await file.writeAsString(jsonEncode(data));

    final target = await AppDatabase.openAtForTesting(
      databaseFactoryFfi,
      p.join(directory.path, 'target.db'),
    );
    addTearDown(target.close);
    final targetRepository = BusinessRepository(target);

    final report = await targetRepository.preflightJsonBackup(
      Map<String, Object?>.from(jsonDecode(await file.readAsString())),
    );
    expect(report.canRestore, isTrue);
  });
}
