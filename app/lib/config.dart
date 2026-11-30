/// Supabase project settings. The anon (publishable) key is meant to ship inside the app;
/// all protection comes from Row Level Security in the database.
/// Override at build time: --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...
class AppConfig {
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL',
      defaultValue: 'https://cjscgpqnbfohohilfeaw.supabase.co');
  static const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  static const appName = 'القرآن يحفظ قريتنا';
}
