#!/bin/bash
# Test Plauder without the real screen: a headless dwl plus its own Plauder
# instance (own socket, own data, no tray, no ydotool). Files go to
# ../_scratch/dwl-test (gitignored).
#
#   tool/dwl-test.sh            start both, print the env to use
#   tool/dwl-test.sh stop       stop both
#
# Then e.g.:
#   export WAYLAND_DISPLAY=<printed> PLAUDER_SOCKET=<printed> PLAUDER_VERBOSE=1
#   foot &                        # a target window inside the headless dwl
#   plauder-toggle rec; plauder-toggle stop   # or: plauder-toggle "wav $PWD/x.wav"
#   grim shot.png
# Copy prefs.json into $dir/data/plauder for a login, with the refresh token
# replaced: a used refresh token would log the real service out.
set -euo pipefail
cd "$(dirname "$0")/.."
dir="$PWD/../_scratch/dwl-test"
mkdir -p "$dir/state" "$dir/data"
stop() {
  for f in plauder.pid dwl.pid; do
    [[ -f "$dir/$f" ]] && kill "$(cat "$dir/$f")" 2>/dev/null || true
    rm -f "$dir/$f"
  done
}
stop
[[ "${1:-}" == stop ]] && exit 0

printf 'showbar 1\nsloppyfocus 0\n' > "$dir/test.rc"
# XDG_STATE_HOME: dwl must not write the live session's window memory.
env -u WAYLAND_DISPLAY -u DISPLAY DWLRC="$dir/test.rc" XDG_STATE_HOME="$dir/state" \
  WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=1 WLR_RENDERER=gles2 \
  setsid "$HOME/.local/opt/dwl/bin/dwl" > "$dir/dwl.out" 2> "$dir/dwl.log" < /dev/null &
echo $! > "$dir/dwl.pid"
sock=
for _ in $(seq 50); do
  sock=$(ss -xlp 2>/dev/null | grep "pid=$(cat "$dir/dwl.pid")," | grep -o 'wayland-[0-9]*' | head -1) || true
  [[ -n "$sock" ]] && break
  sleep 0.1
done
[[ -n "$sock" ]] || { echo "dwl did not start, see $dir/dwl.log" >&2; exit 1; }

env WAYLAND_DISPLAY="$sock" PLAUDER_SOCKET="$dir/plauder.sock" XDG_DATA_HOME="$dir/data" \
  PLAUDER_NO_TRAY=1 YDOTOOL_SOCKET=/nonexistent \
  setsid build/linux/x64/release/bundle/plauder > "$dir/plauder.log" 2>&1 < /dev/null &
echo $! > "$dir/plauder.pid"
echo "WAYLAND_DISPLAY=$sock PLAUDER_SOCKET=$dir/plauder.sock  (log: $dir/plauder.log)"
