#!/bin/bash
# R2 uses separate objects; publish payloads before the indexes that reference them.
set -euo pipefail
stage=$1
indexes=$2
remote="r2:$R2_BUCKET/pacman"
arch="$remote/x86_64"

shopt -s nullglob
packages=("$stage"/*.pkg.tar.zst)
(("${#packages[@]}" > 0)) || { echo 'No packages to publish' >&2; exit 1; }
for pkg in "${packages[@]}"; do
    test -s "$pkg.sig"
done
for kind in files db; do
    for file in "mikesolar.$kind.tar.gz" "mikesolar.$kind"; do
        test -s "$indexes/$file"
        test -s "$indexes/$file.sig"
    done
done

# Include only the new signed payloads. Never delete anything in the bucket.
rclone copy --checksum "$stage/" "$arch" --include '*.pkg.tar.zst' --include '*.pkg.tar.zst.sig'
rclone copyto --checksum mikesolar.pub "$remote/mikesolar.pub"
for kind in files db; do
    for file in "mikesolar.$kind.tar.gz" "mikesolar.$kind"; do
        rclone copyto --checksum "$indexes/$file.sig" "$arch/$file.sig"
        rclone copyto --checksum "$indexes/$file" "$arch/$file"
    done
done
