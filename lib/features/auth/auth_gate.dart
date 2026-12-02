import 'package:material_ui/material_ui.dart';

import '../../core/data/business_repository.dart';
import '../../core/services/auth_service.dart';
import '../../theme/app_theme.dart';
import '../home/home_screen.dart';

class AuthGate extends StatefulWidget {
  const AuthGate({
    super.key,
    required this.authService,
    required this.repository,
  });

  final AuthService authService;
  final BusinessRepository repository;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  Map<String, Object?>? _user;

  @override
  Widget build(BuildContext context) {
    if (_user != null) {
      return HomeScreen(repository: widget.repository, user: _user!);
    }
    return FutureBuilder<bool>(
      future: widget.authService.hasUsers(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _ProblemScreen(
            message: 'No se pudo abrir la base local: ${snapshot.error}',
          );
        }
        if (!snapshot.hasData) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        return snapshot.data!
            ? _LoginScreen(
                authService: widget.authService,
                onSignedIn: (user) => setState(() => _user = user),
              )
            : _SetupScreen(
                authService: widget.authService,
                onComplete: (user) => setState(() => _user = user),
              );
      },
    );
  }
}

class _SetupScreen extends StatefulWidget {
  const _SetupScreen({required this.authService, required this.onComplete});
  final AuthService authService;
  final ValueChanged<Map<String, Object?>> onComplete;

  @override
  State<_SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<_SetupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _createOwner() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.authService.createFirstUser(
        name: _name.text,
        password: _password.text,
      );
      final user = await widget.authService.signIn(_name.text, _password.text);
      if (user == null) {
        throw StateError('No fue posible iniciar la sesión creada.');
      }
      widget.onComplete(user);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => _AuthLayout(
    title: 'Configura tu empresa',
    subtitle: 'Crea el primer usuario propietario. Los datos se guardan en este dispositivo.',
    children: [
      Form(
        key: _formKey,
        child: Column(
          children: [
            TextFormField(
              controller: _name,
              decoration: const InputDecoration(
                labelText: 'Nombre del propietario',
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Escribe tu nombre'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _password,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Contraseña (mínimo 8 caracteres)',
              ),
              validator: (value) => value == null || value.length < 8
                  ? 'Usa al menos 8 caracteres'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _confirm,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Confirmar contraseña',
              ),
              validator: (value) => value != _password.text
                  ? 'Las contraseñas no coinciden'
                  : null,
            ),
          ],
        ),
      ),
      if (_error != null) _ErrorText(_error!),
      const SizedBox(height: 18),
      ElevatedButton(
        onPressed: _busy ? null : _createOwner,
        child: Text(_busy ? 'Guardando…' : 'Crear usuario y continuar'),
      ),
    ],
  );
}

class _LoginScreen extends StatefulWidget {
  const _LoginScreen({required this.authService, required this.onSignedIn});
  final AuthService authService;
  final ValueChanged<Map<String, Object?>> onSignedIn;

  @override
  State<_LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<_LoginScreen> {
  final _name = TextEditingController();
  final _password = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final user = await widget.authService.signIn(_name.text, _password.text);
      if (user == null) {
        setState(() => _error = 'Usuario o contraseña incorrectos.');
      } else {
        widget.onSignedIn(user);
      }
    } catch (error) {
      setState(() => _error = 'No se pudo iniciar sesión: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => _AuthLayout(
    title: 'Iniciar sesión',
    subtitle: 'Golden Foods · Control Integral',
    children: [
      TextField(
        controller: _name,
        textInputAction: TextInputAction.next,
        decoration: const InputDecoration(labelText: 'Usuario'),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _password,
        obscureText: true,
        onSubmitted: (_) => _signIn(),
        decoration: const InputDecoration(labelText: 'Contraseña'),
      ),
      if (_error != null) _ErrorText(_error!),
      const SizedBox(height: 18),
      ElevatedButton(
        onPressed: _busy ? null : _signIn,
        child: Text(_busy ? 'Verificando…' : 'Entrar'),
      ),
    ],
  );
}

class _AuthLayout extends StatelessWidget {
  const _AuthLayout({
    required this.title,
    required this.subtitle,
    required this.children,
  });
  final String title;
  final String subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 430),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 82,
                    height: 82,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.gold, width: 2),
                    ),
                    alignment: Alignment.center,
                    child: const Text(
                      'LOGO\nPENDIENTE',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppColors.goldLight,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  'GOLDEN FOODS',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    color: AppColors.goldLight,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 2,
                  ),
                ),
                const SizedBox(height: 20),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(22),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          title,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          subtitle,
                          style: const TextStyle(color: AppColors.muted),
                        ),
                        const SizedBox(height: 22),
                        ...children,
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                const Text(
                  'La marca original se añadirá cuando se entregue el logotipo.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.muted, fontSize: 12),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _ErrorText extends StatelessWidget {
  const _ErrorText(this.message);
  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Text(message, style: const TextStyle(color: AppColors.danger)),
  );
}

class _ProblemScreen extends StatelessWidget {
  const _ProblemScreen({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(message, style: const TextStyle(color: AppColors.danger)),
      ),
    ),
  );
}
