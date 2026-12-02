import '../data/app_database.dart';
import '../data/business_repository.dart';

class AuthService {
  AuthService(AppDatabase database)
    : _repository = BusinessRepository(database);

  final BusinessRepository _repository;

  Future<bool> hasUsers() => _repository.hasUsers();

  Future<void> createFirstUser({
    required String name,
    required String password,
  }) async {
    if (name.trim().isEmpty || password.length < 8) {
      throw ArgumentError(
        'Usa un nombre y una contraseña de al menos 8 caracteres.',
      );
    }
    if (await _repository.hasUsers()) {
      throw StateError('La configuración inicial ya fue completada.');
    }
    await _repository.addUser(
      name: name,
      role: 'Propietario',
      password: password,
    );
  }

  Future<Map<String, Object?>?> signIn(String name, String password) =>
      _repository.authenticate(name, password);
}
