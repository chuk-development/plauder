#!/usr/bin/env bash
# Installs the Linux build for this user and (re)starts the service.
#
#   ~/.local/opt/plauder/            the Flutter bundle
#   ~/.local/bin/plauder             -> the binary (`plauder ui`)
#   ~/.local/bin/plauder-toggle      the hotkey client (Super+R), built from
#                                    linux/toggle/plauder-toggle.c; without cc a
#                                    link to the shell fallback linux/plauder-toggle
#   ~/.config/systemd/user/plauder.service   service with the overlay pill
#   ~/.local/share/applications/plauder.desktop   `plauder ui`
#
# Data stays in ~/.local/share/plauder (plauder.db, prefs.json, audio/).
# The old shell version (voice-input.sh) stays there too, untouched.
set -euo pipefail
cd "$(dirname "$0")/.."

[[ "${1:-}" == "--no-build" ]] || tool/build.sh linux

dest="$HOME/.local/opt/plauder"
rm -rf "$dest.new"
cp -a build/linux/x64/release/bundle "$dest.new"
rm -rf "$dest"
mv "$dest.new" "$dest"
ln -sfn "$dest/plauder" "$HOME/.local/bin/plauder"
toggle="$HOME/.local/bin/plauder-toggle"
if command -v cc >/dev/null; then
  cc -O2 -Wall -Wextra -o "$toggle.new" linux/toggle/plauder-toggle.c
  mv -f "$toggle.new" "$toggle"   # replaces the old symlink, too
else
  ln -sfn "$PWD/linux/plauder-toggle" "$toggle"
fi

unit="$HOME/.config/systemd/user/plauder.service"
mkdir -p "$(dirname "$unit")"
cat > "$unit" <<EOF
[Unit]
Description=Plauder dictation service (overlay + keybind socket)
After=graphical-session.target
PartOf=graphical-session.target

[Service]
Type=simple
ExecStart=$dest/plauder
Restart=on-failure
RestartSec=2

[Install]
WantedBy=graphical-session.target
EOF

apps="$HOME/.local/share/applications"
mkdir -p "$apps"
cat > "$apps/plauder.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Plauder
Comment=Diktate, Verlauf und Einstellungen
Exec=$dest/plauder ui
Icon=$dest/data/flutter_assets/assets/icon.png
Categories=Utility;
StartupWMClass=dev.chuk.plauder
EOF

systemctl --user daemon-reload
systemctl --user disable plauder.service >/dev/null 2>&1 || true
systemctl --user enable plauder.service
# Never cut off a dictation: wait while the service records (a parecord
# child) or is busy (status answer of a new service), at most 2 minutes.
busy() {
  local pid
  pid=$(systemctl --user show -p MainPID --value plauder.service 2>/dev/null)
  [[ -n "$pid" && "$pid" != 0 ]] || return 1
  pgrep -P "$pid" -x parecord >/dev/null && return 0
  [[ "$(PLAUDER_VERBOSE=1 timeout 2 "$toggle" status 2>/dev/null)" =~ ^(recording|processing)$ ]]
}
for _ in $(seq 120); do busy || break; echo "Plauder nimmt gerade auf, warte ..."; sleep 1; done
systemctl --user restart plauder.service
systemctl --user --no-pager status plauder.service | head -5
