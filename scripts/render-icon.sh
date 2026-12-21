#!/bin/zsh
# Renders Tether/Icon/tether-icon.svg into every size the app icon set needs, with AppKit (no extra tools).
set -euo pipefail
root=${0:A:h:h}
set_dir="$root/Tether/Tether/Assets.xcassets/AppIcon.appiconset"
for size in 16 32 64 128 256 512 1024; do
  swift "$root/scripts/render-icon.swift" "$root/Tether/Icon/tether-icon.svg" "$set_dir/icon_$size.png" $size
done
