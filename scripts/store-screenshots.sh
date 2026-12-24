#!/usr/bin/env bash
# The App Store screenshots: 7 dark harness screens on a 6.9-inch iPhone (1320 x 2868), in the order
# the product page shows them. Captions are in docs/app-store.md, "Screenshots". Made-up data only.
# Takes them with scripts/ci-screenshots.sh, then saves each as a JPEG, because App Store Connect
# refuses a picture with an alpha channel.
#
# Usage:
#   scripts/store-screenshots.sh <path/to/LoreApp.app> [output dir, default ./store-screenshots]
#
# <LoreApp.app> is a Debug simulator build (the harness isn't in Release).
# DEVICE="iPhone 16 Pro Max" works too: any model whose screenshots are 1320 x 2868.

set -euo pipefail

APP="${1:?path to a Debug simulator LoreApp.app}"
OUT="${2:-store-screenshots}"
DEVICE="${DEVICE:-iPhone 17 Pro Max}"
SCREENS="night-page-sky-dark lognight-named-dark lognight-faceoff-dark lognight-reveal-dark
explore-tonight-dark nav-orbit-you-dark lognight-end-dark"

RAW="$(mktemp -d)"
trap 'rm -rf "$RAW"' EXIT
DEVICE="$DEVICE" SIZES="large" SCREENS="$SCREENS" \
  bash "$(dirname "$0")/ci-screenshots.sh" "$APP" "$RAW"

mkdir -p "$OUT"
for png in "$RAW"/large/*.png; do
  size="$(sips -g pixelWidth -g pixelHeight "$png" | awk '/pixel/ {print $2}' | paste -sd x -)"
  if [[ "$size" != "1320x2868" ]]; then
    echo "$(basename "$png") is $size, not 1320x2868. Use an iPhone 17 Pro Max or 16 Pro Max." >&2
    exit 1
  fi
  sips -s format jpeg -s formatOptions best "$png" --out "$OUT/$(basename "$png" .png).jpg" >/dev/null
done
echo "App Store screenshots are in $OUT"
