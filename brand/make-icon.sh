#!/bin/sh
# Renders logo.svg into Portwatch.icns (run after editing the logo).
set -e
cd "$(dirname "$0")"
SET=$(mktemp -d)/Portwatch.iconset
mkdir -p "$SET"
for s in 16 32 128 256 512; do
  swift render.swift logo.svg "$SET/icon_${s}x${s}.png" $s
  swift render.swift logo.svg "$SET/icon_${s}x${s}@2x.png" $((s*2))
done
iconutil -c icns "$SET" -o Portwatch.icns
