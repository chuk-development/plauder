/// Build-time configuration. Values come from `--dart-define`, see README.
library;

const String apiBase = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'https://api.chuk.chat',
);

/// Same Supabase project as chuk.chat: one account for both apps.
const String supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const String supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

bool get supabaseConfigured =>
    supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;

const String defaultWhisperModel = 'whisper-large-v3';
const String defaultCleanupModel = 'openai/gpt-oss-120b';

/// A result that arrives later than this after the user stopped speaking is
/// not pasted any more. The cursor is somewhere else by then. It goes to the
/// history only.
const Duration liveDeliveryWindow = Duration(seconds: 45);
