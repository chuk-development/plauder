/// Pure text rules, ported from voice-input.sh. No I/O here, so they are
/// easy to test.
library;

import 'db.dart';

/// Whisper copies the register of its prompt. A bare word list makes it emit
/// fragments, so the terms ride inside a dull carrier sentence.
String buildWhisperPrompt(String vocabulary, String language) {
  // Without vocabulary the carrier alone still nudges auto-detection
  // towards the expected language.
  final v = vocabulary.trim().isEmpty
      ? ''
      : (vocabulary.length > 450 ? vocabulary.substring(0, 450) : vocabulary);
  if (language.startsWith('de')) {
    return 'Kurze Notiz zum Projekt, bitte sauber mitschreiben.'
        '${v.isEmpty ? '' : ' Wir arbeiten heute mit $v.'}';
  }
  if (v.isEmpty) {
    return language.startsWith('en')
        ? 'A short note, please write it down properly.'
        : '';
  }
  return 'A short note, please write it down properly. '
      'Today we are working with $v.';
}

/// Pinned vocabulary plus the short targets of hand-made corrections,
/// without duplicates. First mention wins.
String mergeVocabulary(String pinned, List<Correction> corrections) {
  final parts = <String>[
    ...pinned.split(','),
    ...corrections
        .map((c) => c.meant)
        .where((m) => m.length <= 40 && ' '.allMatches(m).length < 3),
  ];
  final seen = <String>{};
  final out = <String>[];
  for (final raw in parts) {
    final t = raw.trim();
    if (t.isEmpty || !seen.add(t.toLowerCase())) continue;
    out.add(t);
  }
  return out.join(', ');
}

final _creditRules = <RegExp>[
  RegExp(
    r'([.!?…])\s*(https?://)?www\.[\w.-]+\.[a-zA-Z]{2,}[\p{P}]*\s*$',
    unicode: true,
  ),
  RegExp(
    r'([.!?…])\s*(Untertitel(ung(en)?)?|Untertitel im Auftrag)[^.!?]*$',
    caseSensitive: false,
  ),
  RegExp(r'([.!?…])\s*Copyright [^.!?]*$', caseSensitive: false),
  RegExp(
    r'([.!?…])\s*Vielen Dank(\s+(für.?s|für das|für die)\s+\w+)?[!.…]*\s*$',
    caseSensitive: false,
    unicode: true,
  ),
  RegExp(
    r'([.!?…])\s*Danke(\s+für.?s\s+(Zuschauen|Zusehen|Anschauen))[!.…]*\s*$',
    caseSensitive: false,
  ),
  RegExp(
    r'([.!?…])\s*(Bis zum nächsten Mal|Das war.?s für heute|Tschüss?|Untertitel)[!.…]*\s*$',
    caseSensitive: false,
  ),
];

/// Whisper appends subtitle credits ("Vielen Dank fürs Zuschauen") on
/// trailing silence. Cut only a final sentence that is nothing but that.
String stripCreditHallucination(String text) {
  var cleaned = text;
  String prev;
  do {
    prev = cleaned;
    for (final r in _creditRules) {
      cleaned = cleaned.replaceFirstMapped(r, (m) => m.group(1)!);
    }
    cleaned = cleaned.replaceFirst(
      RegExp(
        r',\s*Vielen Dank(\s+(für.?s|für das|für die)\s+\w+)?[!.…]*\s*$',
        caseSensitive: false,
        unicode: true,
      ),
      '.',
    );
  } while (cleaned != prev);
  if (cleaned.replaceAll(RegExp(r'[\s\p{P}]', unicode: true), '').isEmpty) {
    return text;
  }
  return cleaned;
}

String vocabularyContext(String vocabulary) {
  if (vocabulary.trim().isEmpty) return '';
  return '\n\n=== VOCABULARY ===\n'
      'Proper nouns and jargon this speaker uses. Spell them exactly like this when they\n'
      'are clearly what was said, however badly the transcript mangled them:\n'
      '$vocabulary';
}

String correctionsContext(List<Correction> corrections) {
  if (corrections.isEmpty) return '';
  final b = StringBuffer(
    '\n\n=== KNOWN MISHEARINGS (this speaker) ===\n'
    'The speech-to-text engine reliably mishears these. Apply them BY MEANING, never as\n'
    'blind search-and-replace: substitute only where the context makes the right-hand\n'
    'term the obviously intended one, and leave the left-hand word alone wherever the\n'
    'speaker really means it.\n'
    'Example of the judgement required, given "Cloud" → "Claude":\n'
    '  "yo cloud guck dir die logs an"  → "Yo Claude, guck dir die Logs an."  (the AI model is meant)\n'
    '  "die app läuft in der cloud"     → "Die App läuft in der Cloud."      (the servers are meant — untouched)\n',
  );
  for (final c in corrections.take(20)) {
    b.write('\n- "${c.heard}" → "${c.meant}"');
  }
  return b.toString();
}

const _refusalPatterns = [
  'kann ich nicht',
  'i cannot',
  "i can't",
  'as an ai',
  'als ki',
  'sprachmodell',
  'language model',
  'entschuldigung, aber',
  "i'm sorry",
  'hier ist der',
  'hier ist die',
  'bitte gib mir',
  'what would you like',
  'was möchtest du',
];

/// Returns the cleaned text, or null when the raw transcript must be used.
///
/// Better to paste unformatted but complete text than half a sentence or an
/// answer the speaker never said.
String? acceptCleanup(String input, String output, String? finishReason) {
  if (finishReason == 'length') return null;
  final out = output
      .replaceAll('‑', '-')
      .replaceAll(' ', ' ')
      .replaceAll(' ', ' ')
      .trim();
  if (out.isEmpty) return null;
  if (input.length > 40 && out.length < input.length * 0.4) return null;
  final lowerOut = out.toLowerCase();
  final lowerIn = input.toLowerCase();
  for (final p in _refusalPatterns) {
    // Only a refusal when the speaker did not say it themselves.
    if (lowerOut.contains(p) && !lowerIn.contains(p)) return null;
  }
  return out;
}
