import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:golden_foods_control/core/data/app_database.dart';
import 'package:golden_foods_control/core/data/business_repository.dart';
import 'package:golden_foods_control/core/data/record_payload_guard.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<(BusinessRepository, AppDatabase)> newRepository() async {
    final database = await AppDatabase.openForTesting(databaseFactoryFfi);
    addTearDown(database.close);
    return (BusinessRepository(database), database);
  }

  String bigImageData() {
    final image = img.Image(width: 1200, height: 1200, numChannels: 3);
    var seed = 123456789;
    for (var y = 0; y < image.height; y++) {
      for (var x = 0; x < image.width; x++) {
        seed = (seed * 1664525 + 1013904223) & 0xffffffff;
        final value = (seed >> 24) & 0xff;
        image.setPixelRgb(x, y, value, (value * 3) & 0xff, (value * 7) & 0xff);
      }
    }
    return base64Encode(img.encodeJpg(image, quality: 95));
  }

  test('comprime fotos grandes antes de guardar una receta', () async {
    final (repository, _) = await newRepository();
    final imageData = bigImageData();
    expect(imageData.length, greaterThan(RecordPayloadGuard.maxPayloadChars));

    await repository.createRecord('products', {
      'name': 'Pastel de prueba',
      'imageData': imageData,
    }, actor: 'test');

    final products = await repository.list('products');
    expect(products, hasLength(1));
    final stored = products.single['imageData'] as String?;
    expect(stored, isNotNull);
    expect(stored!.length, lessThan(imageData.length));
    expect(stored.length, lessThan(RecordPayloadGuard.maxPayloadChars));
    expect(base64Decode(stored).isNotEmpty, isTrue);
  });

  test('repara registros antiguos cuyo payload no cabe en el cursor', () async {
    final (repository, database) = await newRepository();
    final imageData = base64Encode(List<int>.filled(900 * 1024, 7));
    final payload = jsonEncode({
      'name': 'Receta heredada',
      'imageData': imageData,
    });
    await database.database.insert('records', {
      'id': 'legacy-1',
      'module': 'products',
      'title': 'Receta heredada',
      'payload': payload,
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });

    final products = await repository.list('products');

    expect(products, hasLength(1));
    expect(products.single['name'], 'Receta heredada');
    expect(products.single['imageData'], isNull);
    final rows = await database.database.rawQuery(
      'SELECT length(payload) AS chars FROM records WHERE id = ?',
      ['legacy-1'],
    );
    expect(
      (rows.single['chars'] as num).toInt(),
      lessThanOrEqualTo(RecordPayloadGuard.maxPayloadChars),
    );
  });

  test('restaurar una copia con fotos grandes no rompe la lectura', () async {
    final directory = await Directory.systemTemp.createTemp('gf_big_import_');
    addTearDown(() async {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });
    final source = await AppDatabase.openAtForTesting(
      databaseFactoryFfi,
      p.join(directory.path, 'source.db'),
    );
    addTearDown(source.close);
    final payload = jsonEncode({
      'name': 'Receta importada',
      'imageData': base64Encode(List<int>.filled(900 * 1024, 3)),
    });
    await source.database.insert('records', {
      'id': 'imported-1',
      'module': 'products',
      'title': 'Receta importada',
      'payload': payload,
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });
    final copy = File(p.join(directory.path, 'backup.db'));
    await BusinessRepository(source).exportSqliteDatabase(copy);

    final (repository, _) = await newRepository();
    await repository.importSqliteDatabase(copy.path);

    final products = await repository.list('products');
    expect(products, hasLength(1));
    expect(products.single['name'], 'Receta importada');
    expect(products.single['imageData'], isNull);
  });
}
