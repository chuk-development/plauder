#!/usr/bin/env bash
# Builds Plauder for Linux and/or Android.
#
#   tool/build.sh linux      -> build/linux/x64/release/bundle/plauder
#   tool/build.sh android    -> build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
#   tool/build.sh test       -> unit tests (needs the system SQLite preloaded)
#
# Supabase URL + anon key (the same project as chuk.chat) come from
# app/defines.json (gitignored), {"SUPABASE_URL": "...", "SUPABASE_ANON_KEY": "..."}
set -euo pipefail
cd "$(dirname "$0")/.."

defines=()
if [[ -f defines.json ]]; then
  defines=(--dart-define-from-file=defines.json)
else
  echo "Warnung: app/defines.json fehlt, Login geht dann nicht." >&2
fi

case "${1:-linux}" in
  linux)
    flutter build linux --release "${defines[@]}"
    ;;
  android)
    # arm64 only, obfuscated, native libs compressed (see android/app/build.gradle.kts).
    flutter build apk --release --split-per-abi --target-platform android-arm64 \
      --obfuscate --split-debug-info=build/symbols --tree-shake-icons "${defines[@]}"
    ls -la build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
    ;;
  test)
    LD_PRELOAD="$(ldconfig -p | awk '/libsqlite3.so.0 .*x86-64/{print $NF; exit}')" flutter test
    ;;
  *) echo "usage: $0 linux|android|test" >&2; exit 2 ;;
esac
