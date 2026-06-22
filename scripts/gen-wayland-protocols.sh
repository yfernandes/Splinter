#!/usr/bin/env bash
# Regenerate C client bindings from protocol XMLs in protocols/.
# Run after adding or updating a protocol XML, then commit the generated files.
#
# Usage: scripts/gen-wayland-protocols.sh [xml ...]
#   With no args: regenerates all XMLs in protocols/.
#   With args:    regenerates only the listed XML files.
set -euo pipefail

PROTO_DIR="$(dirname "$0")/../protocols"
GEN_DIR="$(dirname "$0")/../src/services/wayland/generated"

mkdir -p "$GEN_DIR"

files=("${@:-$PROTO_DIR/*.xml}")

for xml in "${files[@]}"; do
    base=$(basename "$xml" .xml)
    echo "Scanning $base..."
    wayland-scanner client-header "$xml" "$GEN_DIR/${base}-client-protocol.h"
    wayland-scanner private-code  "$xml" "$GEN_DIR/${base}-protocol.c"
done

echo "Done. Generated files in $GEN_DIR — commit them."
