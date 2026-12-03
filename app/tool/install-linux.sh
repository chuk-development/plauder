#!/usr/bin/env bash
# Installs the Linux build for this user and (re)starts the service.
#
#   ~/.local/opt/plauder/            the Flutter bundle
#   ~/.local/bin/plauder             -> the binary (`plauder ui`)
#   ~/.local/bin/plauder-toggle      -> linux/plauder-toggle (the Meta+R keybind)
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
ln -sfn "$PWD/linux/plauder-toggle" "$HOME/.local/bin/plauder-toggle"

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
systemctl --user restart plauder.service
systemctl --user --no-pager status plauder.service | head -5
