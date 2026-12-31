#!/bin/sh
# Validate the packages for every version and architecture before creating a release bundle.
set -eu

if [ "$#" -lt 3 ]; then
    echo "Usage: $0 ARTIFACT_DIRECTORY RELEASE_DIRECTORY VERSION..." >&2
    exit 2
fi
artifacts=$1
release=$2
shift 2

fail() {
    echo "$*" >&2
    exit 1
}

[ -d "$artifacts" ] || fail "Missing artifact directory: $artifacts"
count=$(find "$artifacts" -name '*.deb' | wc -l)
expected=$(($# * 4))
[ "$count" -eq "$expected" ] || fail "Expected exactly $expected .deb files, got $count."

for version in "$@"; do
    [ -n "$version" ] || fail "Expected version must not be empty."
    for arch in amd64 arm64; do
        for name in ghostty ghostty-dbgsym; do
            package="$artifacts/${name}_${version}_${arch}.deb"
            [ -f "$package" ] || fail "Missing package: $package"
            [ "$(dpkg-deb -f "$package" Package)" = "$name" ] ||
                fail "Unexpected Package field in $package"
            [ "$(dpkg-deb -f "$package" Version)" = "$version" ] ||
                fail "Unexpected Version field in $package"
            [ "$(dpkg-deb -f "$package" Architecture)" = "$arch" ] ||
                fail "Unexpected Architecture field in $package"
        done
    done
done

# Refuse an existing output directory so stale packages cannot be published.
mkdir "$release"
install -m 0644 "$artifacts"/*.deb "$release/"
(cd "$release" && sha256sum ./*.deb > SHA256SUMS)
