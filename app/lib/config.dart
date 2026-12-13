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

/// Models the user can pick. Only what api.chuk.chat really serves
/// (checked against /v1/models_info and the transcription route, 2026-12-03).
class ModelChoice {
  const ModelChoice(this.id, this.label, this.detail, {this.provider});
  final String id;
  final String label;
  final String detail;

  /// Provider slug to pin on api.chuk.chat (fastest for dictation).
  final String? provider;
}

const transcriptionModels = [
  ModelChoice('whisper-large-v3', 'Whisper Large v3', 'Most accurate'),
  ModelChoice(
    'whisper-large-v3-turbo',
    'Whisper Large v3 Turbo',
    'Faster, cheaper, a little less accurate',
  ),
  ModelChoice(
    'cohere/transcribe-2',
    'Cohere Transcribe 2',
    'Fewer errors, best for German. No zero data retention',
  ),
  ModelChoice(
    'cohere/transcribe-2-nano',
    'Cohere Transcribe 2 Nano',
    'Small and cheap. No zero data retention',
  ),
];

String modelLabel(String id) => transcriptionModels
    .firstWhere((m) => m.id == id, orElse: () => ModelChoice(id, id, ''))
    .label;

const cleanupModels = [
  ModelChoice(
    'openai/gpt-oss-120b',
    'GPT-OSS 120B',
    'Best cleanup, ~1 s',
    provider: 'groq',
  ),
  ModelChoice(
    'openai/gpt-oss-20b',
    'GPT-OSS 20B',
    'Faster, adds commas, fewer fixes',
    provider: 'groq',
  ),
];

/// Language setting: "auto:de" = detect the language, expect German first.
/// A plain code ("de") = always that language.
const languageChoices = {
  'auto:de': 'Auto-detect, mostly German',
  'auto:en': 'Auto-detect, mostly English',
  'auto': 'Auto-detect',
  'de': 'German only',
  'en': 'English only',
  'fr': 'French only',
  'es': 'Spanish only',
  'it': 'Italian only',
  'nl': 'Dutch only',
  'pl': 'Polish only',
  'tr': 'Turkish only',
  'ru': 'Russian only',
};

/// The language Whisper must use, or '' to let it detect.
String whisperLanguage(String setting) =>
    setting.startsWith('auto') ? '' : setting;
