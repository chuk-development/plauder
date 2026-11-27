import 'package:material_ui/material_ui.dart';

import '../auth.dart';
import '../config.dart';
import 'theme.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _email = TextEditingController();
  final _pw = TextEditingController();
  bool _busy = false;
  String? _error;

  Future<void> _login() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await Auth.instance.signIn(_email.text.trim(), _pw.text);
    } on AuthError catch (e) {
      _error = e.network
          ? 'Kein Netz. Versuche es gleich noch einmal.'
          : e.message;
    } catch (e) {
      _error = '$e';
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Plauder', style: display(context, size: 48)),
                  const SizedBox(height: 8),
                  Text(
                    'Sprich, und der Text steht da. Deine Diktate bleiben auf '
                    'diesem Gerät.',
                    style: TextStyle(color: p.muted, fontSize: 15, height: 1.4),
                  ),
                  const SizedBox(height: 32),
                  if (!supabaseConfigured)
                    Text(
                      'Build ohne SUPABASE_URL / SUPABASE_ANON_KEY. '
                      'Siehe app/README.md.',
                      style: TextStyle(color: p.danger),
                    ),
                  TextField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    decoration: const InputDecoration(
                      hintText: 'E-Mail (chuk.chat-Konto)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _pw,
                    obscureText: true,
                    autofillHints: const [AutofillHints.password],
                    onSubmitted: (_) => _login(),
                    decoration: const InputDecoration(hintText: 'Passwort'),
                  ),
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: _busy || !supabaseConfigured ? null : _login,
                    child: _busy
                        ? SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: p.bg,
                            ),
                          )
                        : const Text('Anmelden'),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 14),
                    Text(_error!, style: TextStyle(color: p.danger)),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
