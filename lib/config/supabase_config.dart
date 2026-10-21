/// Build-time configuration for the Supabase backend.
///
/// The publishable key is designed to be public (it ships inside every app);
/// access is enforced by Row Level Security in the database, never by hiding
/// this value. Override per environment without editing code:
///   flutter build apk --release \
// ignore: unintended_html_in_doc_comment
///     --dart-define=SUPABASE_URL=https://<ref>.supabase.co \
///     --dart-define=SUPABASE_PUBLISHABLE_KEY=sb_publishable_...
/// NEVER put a service_role / secret key in the app.
library;

class SupabaseConfig {
  /// Optional public HTTPS address used as the password-recovery redirect.
  static const publicAppUrl = String.fromEnvironment('PUBLIC_APP_URL');

  /// Returns a safe HTTPS redirect URL for auth emails, or null when none exists.
  /// Localhost and non-HTTPS addresses are rejected so emails never carry them.
  static String? get emailRedirectUrl {
    final candidate = publicAppUrl.isNotEmpty
        ? publicAppUrl
        : (Uri.base.scheme == 'https' ? Uri.base.origin : '');
    final uri = Uri.tryParse(candidate);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.host == 'localhost' ||
        uri.host == '127.0.0.1' ||
        uri.host == '::1') {
      return null;
    }
    return uri.toString();
  }

  /// Supabase project URL (defaults to the production project).
  static const String url = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://ssvuskfhkpdosgyzqysq.supabase.co',
  );

  /// Supabase publishable (anon-level) key.
  static const String publishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
    defaultValue: 'sb_publishable_wQ1m40KDiawgTIUyWVlUCw__vpP6UVu',
  );
}
