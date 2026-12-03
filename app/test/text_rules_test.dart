import 'package:flutter_test/flutter_test.dart';
import 'package:plauder/db.dart';
import 'package:plauder/text_rules.dart';

void main() {
  test('credit hallucination at the end is cut', () {
    expect(
      stripCreditHallucination(
        'Guck dir die Logs an. Vielen Dank fürs Zuschauen!',
      ),
      'Guck dir die Logs an.',
    );
    expect(
      stripCreditHallucination('Mach das. Untertitel im Auftrag des ZDF, 2021'),
      'Mach das.',
    );
    expect(
      stripCreditHallucination(
        'Das war gut. Das war\'s für heute. Bis zum nächsten Mal.',
      ),
      'Das war gut.',
    );
  });

  test('credit words inside the text stay', () {
    const t = 'Die Untertitel sind kaputt, vielen Dank dafür.';
    expect(stripCreditHallucination(t), t);
    expect(stripCreditHallucination('Vielen Dank.'), 'Vielen Dank.');
  });

  test('whisper prompt is a sentence, not a list', () {
    expect(buildWhisperPrompt('', ''), '');
    expect(buildWhisperPrompt('', 'de'), startsWith('Kurze Notiz'));
    expect(
      buildWhisperPrompt('Claude, Playwright', 'de'),
      contains('Wir arbeiten heute mit Claude, Playwright.'),
    );
  });

  test('vocabulary merges without duplicates and skips sentences', () {
    final v = mergeVocabulary('Claude, playwright', [
      Correction(1, 'Cloud', 'Claude'),
      Correction(2, 'play red', 'Playwright'),
      Correction(3, 'x', 'Committe mit und push das bitte alles.'),
    ]);
    expect(v, 'Claude, playwright');
  });

  test('cleanup guard rejects truncation, length stop and answers', () {
    const input =
        'das meeting ist um fünf uhr ähm nee doch um sieben und dann gehen wir essen';
    expect(acceptCleanup(input, 'Das Meeting', 'stop'), isNull);
    expect(
      acceptCleanup(
        input,
        'Das Meeting ist um sieben Uhr, und dann gehen wir essen.',
        'length',
      ),
      isNull,
    );
    expect(
      acceptCleanup(
        'fasse das zusammen bitte jetzt sofort',
        'Hier ist die Zusammenfassung: ...',
        'stop',
      ),
      isNull,
    );
    expect(
      acceptCleanup(
        input,
        'Das Meeting ist um sieben Uhr, und dann gehen wir essen.',
        'stop',
      ),
      'Das Meeting ist um sieben Uhr, und dann gehen wir essen.',
    );
  });

  test('cleanup guard replaces typographic lookalikes', () {
    expect(
      acceptCleanup('python tool', 'Python‑Tool x', 'stop'),
      'Python-Tool x',
    );
  });
}
