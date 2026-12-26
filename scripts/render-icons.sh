#!/bin/bash
# Only needed to change the artwork. Normal builds use the checked-in PNG and ICNS.
set -euo pipefail
cd "$(dirname "$0")/.."
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT
icons="$work_dir/Switchrail.iconset"
mkdir "$icons"
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        pixels=$((size * scale))
        source=assets/Switchrail.svg
        if [[ "$pixels" -le 32 ]]; then source="assets/Switchrail-$pixels.svg"; fi
        suffix=""
        if [[ "$scale" -eq 2 ]]; then suffix="@2x"; fi
        inkscape "$source" --export-width="$pixels" \
            --export-filename="$icons/icon_${size}x${size}${suffix}.png"
    done
done
iconutil -c icns "$icons" -o "$work_dir/AppIcon.icns"
cp "$icons/icon_512x512@2x.png" assets/AppIcon.png
cp "$work_dir/AppIcon.icns" assets/AppIcon.icns
