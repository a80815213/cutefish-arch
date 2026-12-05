#!/usr/bin/env bash
# Builds a CachyOS-based ISO with Cutefish desktop installed via pacman.
# Uses the cutefish-cachyos repo for packages instead of binary extraction.
set -Eeuo pipefail

CUTefISH_CACHYOS="${1:-../cutefish-cachyos}"
OUTPUT="${OUTPUT:-cutefish-cachyos.iso}"
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

say() { printf '\n==> %s\n' "$*"; }

say "Preparing archiso workspace"
cp -a /usr/share/archiso/configs/relcore "$WORKDIR/"

# Add the cutefish-cachyos repo to pacman.conf
cat >> "$WORKDIR/airootfs/etc/pacman.conf" <<EOF

[cutefish-cachyos]
SigLevel = Required DatabaseOptional
Server = https://a80815213.github.io/cutefish-cachyos/\$arch
EOF

# Copy packages list
cp packages.x86_64 "$WORKDIR/packages.x86_64"

say "Running mkarchiso"
mkarchiso -v "$WORKDIR" "$OUTPUT"

say "Done: $OUTPUT"
