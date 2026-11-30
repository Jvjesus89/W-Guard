import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'login_page.dart';
import 'meters_page.dart';
import 'theme.dart';

const _url = String.fromEnvironment('SUPABASE_URL');
const _anonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (_url.isEmpty || _anonKey.isEmpty) {
    runApp(const MaterialApp(
      home: Scaffold(
        body: Center(child: Text('Rode com --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...')),
      ),
    ));
    return;
  }
  await Supabase.initialize(
    url: _url,
    publishableKey: _anonKey,
    // tabelas do W-Guard ficam no schema próprio dentro do projeto gastos.app
    postgrestOptions: const PostgrestClientOptions(schema: 'w-guard'),
  );
  runApp(MaterialApp(
    title: 'W-Guard',
    debugShowCheckedModeBanner: false,
    theme: wgTheme(),
    home: const AuthGate(),
  ));
}

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = Supabase.instance.client.auth;
    return StreamBuilder<AuthState>(
      stream: auth.onAuthStateChange,
      builder: (context, _) => auth.currentSession == null ? const LoginPage() : const MetersPage(),
    );
  }
}
