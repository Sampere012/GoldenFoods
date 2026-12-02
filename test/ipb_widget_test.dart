import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:golden_foods_control/core/config/ipb_gate.dart';
import 'package:golden_foods_control/core/data/app_database.dart';
import 'package:golden_foods_control/core/data/business_repository.dart';
import 'package:golden_foods_control/features/ipb/ipb_settings_card.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  testWidgets('el gate IPB muestra y oculta el kardex de inmediato', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openForTesting(databaseFactoryFfi),
    ))!;
    final gate = IpbGate();
    final repository = BusinessRepository(database, ipbGate: gate);
    await tester.runAsync(() => repository.loadFeatureFlags());

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: IpbSettingsCard(repository: repository, actor: 'Prueba'),
          ),
        ),
      ),
    );
    //Las preferencias se leen desde el aislado de SQLite; se permite que el
    //bucle real complete esas futures antes de aseverar el texto.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();

    expect(gate.value, isFalse);
    expect(find.text('Ver kardex y valoración'), findsNothing);
    expect(find.text('Bloquear venta'), findsOneWidget);

    await tester.runAsync(
      () => repository.setIpbEnabled(true, actor: 'Prueba'),
    );
    await tester.pumpAndSettle();
    expect(gate.value, isTrue);
    expect(find.text('Ver kardex y valoración'), findsOneWidget);

    await tester.runAsync(
      () => repository.setIpbEnabled(false, actor: 'Prueba'),
    );
    await tester.pumpAndSettle();
    expect(gate.value, isFalse);
    expect(find.text('Ver kardex y valoración'), findsNothing);

    await tester.runAsync(() => database.close());
  }, timeout: const Timeout(Duration(seconds: 30)));
}
