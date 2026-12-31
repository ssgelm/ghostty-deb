#!/bin/sh
# Validate the per-architecture packages before creating a release bundle.
set -eu

if [ "$#" -ne 3 ]; then
    echo "Usage: $0 VERSION ARTIFACT_DIRECTORY RELEASE_DIRECTORY" >&2
    exit 2
fi
version=$1
artifacts=$2
release=$3

fail() {
    echo "$*" >&2
    exit 1
}

[ -n "$version" ] || fail "Expected version must not be empty."
[ -d "$artifacts" ] || fail "Missing artifact directory: $artifacts"
count=$(find "$artifacts" -name '*.deb' | wc -l)
[ "$count" -eq 4 ] || fail "Expected exactly four .deb files, got $count."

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

# Refuse an existing output directory so stale packages cannot be published.
mkdir "$release"
install -m 0644 "$artifacts"/*.deb "$release/"
(cd "$release" && sha256sum ./*.deb > SHA256SUMS)
