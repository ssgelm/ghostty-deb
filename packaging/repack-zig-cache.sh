#!/bin/sh
# Work around a Zig 0.17 bug in the package cache.
#
# "zig fetch" caches each package as p/<hash>.tar.gz with its files under
# <hash>/, but for packages downloaded as tarballs it leaves the tarball's own
# top-level directory in place (<hash>/<name>-<commit>/...). "zig build" then
# rejects the package with a hash mismatch. Remove that extra directory.
#
# Zig verifies the content hash of every cached package when it is used, so an
# incorrectly repacked package fails the build.
set -eu

if [ "$#" -ne 1 ]; then
    echo "Usage: $0 ZIG_GLOBAL_CACHE_DIR" >&2
    exit 2
fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

for archive in "$1"/p/*.tar.gz; do
    [ -f "$archive" ] || continue
    hash=$(basename "$archive" .tar.gz)
    mkdir "$tmp/pkg"
    tar -xzf "$archive" -C "$tmp/pkg"
    # Only repack if the package consists of a single directory.
    top=$(find "$tmp/pkg/$hash" -mindepth 1 -maxdepth 1)
    if [ "$(printf '%s\n' "$top" | wc -l)" -eq 1 ] && [ -d "$top" ] && [ ! -L "$top" ]; then
        mkdir "$tmp/new"
        mv "$top" "$tmp/new/$hash"
        tar -czf "$tmp/new.tar.gz" -C "$tmp/new" "$hash"
        mv "$tmp/new.tar.gz" "$archive"
        rm -rf "$tmp/new"
        echo "Repacked: $hash"
    fi
    rm -rf "$tmp/pkg"
done
