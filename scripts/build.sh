#!/usr/bin/env bash
# Rebuild the patched TWRP image from a stock NX669J image.
# Requires magiskboot (from Magisk) on PATH.
set -euo pipefail

STOCK="${1:-twrp_stock.img}"
OUT="${2:-twrp_nx669j_v26.img}"

[ -f "$STOCK" ] || { echo "missing $STOCK"; exit 1; }

work=$(mktemp -d)
cp "$STOCK" "$work/stock.img"
cd "$work"
magiskboot unpack stock.img
magiskboot cpio ramdisk.cpio "add 100755 system/bin/usbup.sh $(dirname "$0")/usbup.sh"
magiskboot repack stock.img "/out.img"
cp "/out.img" "$OUT"
echo "wrote $OUT"
echo "SHA256: $(sha256sum "$OUT" | cut -d" " -f1)"