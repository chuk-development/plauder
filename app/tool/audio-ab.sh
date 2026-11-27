#!/usr/bin/env bash
# A/B test: does the upload format change what Whisper writes?
#
# Takes WAV clips (the uncompressed original), encodes each as FLAC
# (lossless) and as Opus 16/24/32 kbit/s, sends all to Groq Whisper and
# prints size + transcript per format. FLAC must give the WAV text
# (same PCM); the question is how close Opus gets.
#
# Usage: tool/audio-ab.sh clip1.wav [clip2.wav ...]
# Key: GROQ_API_KEY from the environment, else from the old Plauder config.
# The key is never printed.
set -euo pipefail

if [[ -z "${GROQ_API_KEY:-}" ]]; then
  cfg="$HOME/.local/share/plauder/.env"
  # shellcheck disable=SC1090
  [[ -f "$cfg" ]] && source "$cfg"
fi
[[ -n "${GROQ_API_KEY:-}" ]] || { echo "GROQ_API_KEY fehlt" >&2; exit 1; }
MODEL="${MODEL:-whisper-large-v3}"
LANG_CODE="${LANG_CODE:-de}"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

transcribe() {
  curl -s https://api.groq.com/openai/v1/audio/transcriptions \
    -H "Authorization: Bearer $GROQ_API_KEY" \
    -F "file=@$1" -F "model=$MODEL" -F "language=$LANG_CODE" \
    -F "temperature=0" -F "response_format=json" | jq -r '.text // .error.message'
}

for wav in "$@"; do
  echo "=== $wav ($(ffprobe -v error -show_entries format=duration -of csv=p=0 "$wav") s)"
  ffmpeg -loglevel error -y -i "$wav" -ar 16000 -ac 1 -c:a flac -compression_level 12 "$tmp/a.flac"
  for b in 16 24 32; do
    ffmpeg -loglevel error -y -i "$wav" -ar 16000 -ac 1 -c:a libopus -b:a ${b}k -application voip "$tmp/a_opus$b.ogg"
  done
  for f in "$wav" "$tmp/a.flac" "$tmp/a_opus32.ogg" "$tmp/a_opus24.ogg" "$tmp/a_opus16.ogg"; do
    printf '%-10s %7d B  %s\n' "$(basename "$f" | sed 's/^a[._]//; s/\..*//')" "$(stat -c %s "$f")" "$(transcribe "$f")"
  done
done
