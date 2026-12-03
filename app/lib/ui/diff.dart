/// Word diff between the Whisper transcript and the cleaned text, ported
/// from the old Tauri app (src/lib/diff.ts).
library;

enum DiffOp { equal, insert, delete }

class DiffToken {
  DiffToken(this.op, this.text);
  final DiffOp op;
  String text;
}

List<String> _tokenize(String s) =>
    RegExp(r'\s+|[^\s]+').allMatches(s).map((m) => m.group(0)!).toList();

List<DiffToken> wordDiff(String a, String b) {
  final at = _tokenize(a), bt = _tokenize(b);
  final n = at.length, m = bt.length;
  // LCS table; dictations are a few hundred tokens, so O(n*m) is fine.
  final dp = List.generate(n + 1, (_) => List<int>.filled(m + 1, 0));
  for (var i = n - 1; i >= 0; i--) {
    for (var j = m - 1; j >= 0; j--) {
      dp[i][j] = at[i] == bt[j]
          ? dp[i + 1][j + 1] + 1
          : (dp[i + 1][j] >= dp[i][j + 1] ? dp[i + 1][j] : dp[i][j + 1]);
    }
  }
  final out = <DiffToken>[];
  void push(DiffOp op, String t) {
    if (out.isNotEmpty && out.last.op == op) {
      out.last.text += t;
    } else {
      out.add(DiffToken(op, t));
    }
  }

  var i = 0, j = 0;
  while (i < n && j < m) {
    if (at[i] == bt[j]) {
      push(DiffOp.equal, at[i++]);
      j++;
    } else if (dp[i + 1][j] >= dp[i][j + 1]) {
      push(DiffOp.delete, at[i++]);
    } else {
      push(DiffOp.insert, bt[j++]);
    }
  }
  while (i < n) {
    push(DiffOp.delete, at[i++]);
  }
  while (j < m) {
    push(DiffOp.insert, bt[j++]);
  }
  return out;
}

/// Cheap change estimate in percent (character multiset distance). Any
/// visible change shows at least 1 %.
int diffPercent(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty || b.isEmpty) return 100;
  final ca = <int, int>{}, cb = <int, int>{};
  for (final c in a.runes) {
    ca[c] = (ca[c] ?? 0) + 1;
  }
  for (final c in b.runes) {
    cb[c] = (cb[c] ?? 0) + 1;
  }
  var common = 0, total = 0;
  for (final k in {...ca.keys, ...cb.keys}) {
    final x = ca[k] ?? 0, y = cb[k] ?? 0;
    common += x < y ? x : y;
    total += x > y ? x : y;
  }
  final pct = (1 - common / total) * 100;
  return pct > 0 && pct < 1 ? 1 : pct.round();
}

enum Anomaly { refusal, truncated, inflated }

const _refusals = [
  'kann ich nicht',
  'i cannot',
  "i can't",
  'as an ai',
  'als ki',
  'sprachmodell',
  'language model',
  'ich bin ein',
  'entschuldigung, aber',
  "i'm sorry",
  'hier ist der',
  'hier ist die',
  'bitte gib mir',
  'what would you like',
  'was möchtest du',
];

Anomaly? detectAnomaly(String? whisper, String? llm) {
  if (whisper == null || llm == null) return null;
  final w = whisper.trim(), l = llm.trim();
  if (w.length < 8) return null;
  final lower = l.toLowerCase();
  if (_refusals.any(lower.contains)) return Anomaly.refusal;
  if (w.length > 40 && l.length < w.length * 0.6) return Anomaly.truncated;
  if (w.length > 20 && l.length > w.length * 1.8) return Anomaly.inflated;
  return null;
}

String anomalyLabel(Anomaly a) => switch (a) {
  Anomaly.refusal => 'Looks like an AI answer, not a cleanup',
  Anomaly.truncated => 'Output much shorter: maybe cut off',
  Anomaly.inflated => 'Output much longer: maybe made up',
};
