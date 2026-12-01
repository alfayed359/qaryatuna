import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'data/api.dart';
import 'screens/auth.dart';
import 'screens/place.dart';
import 'screens/shell.dart';
import 'ui/widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (AppConfig.supabaseAnonKey.isNotEmpty) {
    await Supabase.initialize(url: AppConfig.supabaseUrl, publishableKey: AppConfig.supabaseAnonKey);
  }
  runApp(const QaryatunaApp());
}

class QaryatunaApp extends StatelessWidget {
  const QaryatunaApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: AppConfig.appName,
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: AppConfig.supabaseAnonKey.isEmpty ? const _MissingConfig() : const AuthGate(),
      );
}

/// Decides between the sign-in flow, profile creation, and the app itself.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});
  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  bool loading = true;
  String? error;

  @override
  void initState() {
    super.initState();
    db.auth.onAuthStateChange.listen((event) {
      if (event.event == AuthChangeEvent.signedIn || event.event == AuthChangeEvent.signedOut) _refresh();
    });
    AppSession.instance.addListener(_onSession);
    _refresh();
  }

  @override
  void dispose() {
    AppSession.instance.removeListener(_onSession);
    super.dispose();
  }

  void _onSession() {
    if (mounted) setState(() {});
  }

  Future<void> _refresh() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      if (db.auth.currentUser == null) {
        AppSession.instance.clear();
      } else {
        await AppSession.instance.load();
      }
    } catch (e) {
      error = errorText(e);
    }
    if (mounted) setState(() => loading = false);
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (error != null) {
      return Scaffold(
        body: Body([
          const SizedBox(height: 80),
          Note(error!, error: true),
          const SizedBox(height: 12),
          FilledButton(onPressed: _refresh, child: const Text('إعادة المحاولة')),
          TextButton(onPressed: () => db.auth.signOut(), child: const Text('تسجيل الخروج')),
        ]),
      );
    }
    if (db.auth.currentUser == null) return const WelcomeScreen();
    final s = AppSession.instance;
    if (s.profile == null) return CreateProfileScreen(onDone: _refresh);
    if (s.villageId == null && !s.isAdmin && !s.isSupervisor) return PendingVillageScreen(onRefresh: _refresh);
    return const Shell();
  }
}

class _MissingConfig extends StatelessWidget {
  const _MissingConfig();
  @override
  Widget build(BuildContext context) => const Scaffold(
        body: Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text('إعداد التطبيق ناقص: مفتاح Supabase غير موجود في هذه النسخة.', textAlign: TextAlign.center),
          ),
        ),
      );
}
