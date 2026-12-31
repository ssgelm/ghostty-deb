#!/bin/sh
# Exercise publishing without contacting Packagecloud or using credentials.
set -eu
cd "$(dirname "$0")/.."
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
trixie=1.3.1-2+deb13
forky=1.3.1-2+deb14
mkdir -p "$root/pkg/DEBIAN" "$root/artifacts" "$root/bin"
for version in "$trixie" "$forky"; do
    for arch in amd64 arm64; do
        for name in ghostty ghostty-dbgsym; do
            cat > "$root/pkg/DEBIAN/control" <<CONTROL
Package: $name
Version: $version
Architecture: $arch
Maintainer: Test <test@example.invalid>
Description: Publishing fixture
CONTROL
            dpkg-deb --root-owner-group --build "$root/pkg" \
                "$root/artifacts/${name}_${version}_${arch}.deb" >/dev/null
        done
    done
done
packaging/validate-artifacts.sh "$root/artifacts" "$root/bundle" "$trixie" "$forky"

# The mock stores one JSON file per package in $MOCK_STATE/<codename>/<arch>/
# and appends every change to $MOCK_STATE/log.
cat > "$root/bin/curl" <<'MOCK'
#!/bin/sh
set -eu
package=
distro=
method=GET
while [ "$#" -gt 0 ]; do
    case "$1" in
        --disable|--silent|--show-error) shift ;;
        --proto|--connect-timeout|--max-time|--write-out) shift 2 ;;
        --user) test "$2" = fixture-token:; shift 2 ;;
        --output) response=$2; shift 2 ;;
        --request) method=$2; shift 2 ;;
        --form-string) distro=${2#package\[distro_version_id\]=}; shift 2 ;;
        --form) package=${2#package\[package_file\]=@}; shift 2 ;;
        https://packagecloud.io/api/v1/*) url=$1; shift ;;
        *) echo "Unexpected curl argument: $1" >&2; exit 1 ;;
    esac
done
api=https://packagecloud.io/api/v1
repo=$api/repos/example-owner/example-repository
decoded=$(printf '%s' "$url" | sed 's/%2B/+/g')
path=${decoded#"$repo"/}
case "$path" in
    "$api/distributions.json")
        echo '{"deb":[{"index_name":"debian","versions":[{"id":13,"index_name":"trixie"},{"id":14,"index_name":"forky"}]},
            {"index_name":"raspbian","versions":[{"id":99,"index_name":"trixie"}]}]}' > "$response"
        echo 200 ;;
    package/deb/debian/*/ghostty/*/versions.json\?per_page=30\&page=1)
        target=${path#package/deb/debian/}
        dir=$MOCK_STATE/${target%%/*}/$(basename "$(dirname "$path")")
        if [ -z "$(ls "$dir")" ]; then
            echo 404
        else
            jq -s . "$dir"/*.json > "$response"
            echo 200
        fi ;;
    package/deb/debian/*/ghostty/*/*.json)
        target=${path#package/deb/debian/}
        codename=${target%%/*}
        arch=$(basename "$(dirname "$path")")
        file=$MOCK_STATE/$codename/$arch/$(basename "$path")
        if [ "${MOCK_LOOKUP_ERROR:-}" = "$codename/$arch" ]; then
            echo 401
        elif [ ! -f "$file" ]; then
            echo 404
        elif [ "${MOCK_UNINDEXED:-}" = "$codename/$arch" ]; then
            jq '.indexed = false' "$file" > "$response"
            echo 200
        else
            cp "$file" "$response"
            echo 200
        fi ;;
    debian/*/ghostty_*.deb)
        test "$method" = DELETE
        codename=$(basename "$(dirname "$path")")
        name=$(basename "$path" .deb)
        arch=${name##*_}
        version=${name#ghostty_}
        if [ "${MOCK_DELETE_ERROR:-}" = "$codename/$arch" ]; then
            echo 500
            exit 0
        fi
        rm "$MOCK_STATE/$codename/$arch/${version%_*}.json"
        echo "delete $codename $arch" >> "$MOCK_STATE/log"
        echo 200 ;;
    packages.json)
        case "$distro" in
            13) codename=trixie ;;
            14) codename=forky ;;
            *) echo "Unexpected distribution: $distro" >&2; exit 1 ;;
        esac
        test "$(dpkg-deb -f "$package" Package)" = ghostty
        arch=$(dpkg-deb -f "$package" Architecture)
        version=$(dpkg-deb -f "$package" Version)
        dir=$MOCK_STATE/$codename/$arch
        # Old and new packages must never be stored at the same time.
        if [ -n "$(ls "$dir")" ]; then
            echo "Upload while a package is still stored: $codename/$arch" >&2
            echo 422
            exit 0
        fi
        # Fail once, either before or after storing the package.
        if [ "${MOCK_UPLOAD_ERROR:-}" = rejected ] && [ ! -e "$MOCK_STATE/failed" ]; then
            touch "$MOCK_STATE/failed"
            echo 503
            exit 0
        fi
        sha=$(sha256sum "$package" | cut -d ' ' -f 1)
        jq -n --arg arch "$arch" --arg sha "$sha" --arg file "$(basename "$package")" --arg distro "debian/$codename" \
            '{name:"ghostty",distro_version:$distro,repository:"example-repository",repository_html_url:"/example-owner/example-repository",type:"deb",epoch:0,indexed:true,architecture:$arch,filename:$file,sha256sum:$sha}' \
            > "$dir/$version.json"
        echo "upload $codename $arch" >> "$MOCK_STATE/log"
        if [ "${MOCK_UPLOAD_ERROR:-}" = lost ] && [ ! -e "$MOCK_STATE/failed" ]; then
            touch "$MOCK_STATE/failed"
            printf 000
            exit 28
        fi
        cp "$dir/$version.json" "$response"
        echo 201 ;;
    *) echo "Unexpected URL: $url" >&2; exit 1 ;;
esac
MOCK
# Avoid real waiting when testing retries and the indexing timeout.
printf '#!/bin/sh\nexit 0\n' > "$root/bin/sleep"
chmod +x "$root/bin/curl" "$root/bin/sleep"
export MOCK_STATE="$root/state"
export PATH="$root/bin:$PATH"
export PACKAGECLOUD_TOKEN=fixture-token
export PACKAGECLOUD_REPOSITORY=example-owner/example-repository

publish() {
    packaging/publish-packagecloud.sh "$root/bundle" "trixie=$trixie" "forky=$forky"
}

expect_failure() {
    echo "-- expecting failure: $1"
    if publish; then
        echo "Unexpected successful publishing: $1" >&2
        exit 1
    fi
}

expect_log() {
    printf '%s\n' "$@" > "$root/expected"
    diff -u "$root/expected" "$MOCK_STATE/log"
}

expect_unchanged() {
    test ! -s "$MOCK_STATE/log"
}

seed_version() {
    file="$MOCK_STATE/$1/$2/$3.json"
    jq -n --arg arch "$2" --arg file "ghostty_$3_$2.deb" --arg distro "debian/$1" \
        '{name:"ghostty",distro_version:$distro,repository:"example-repository",repository_html_url:"/example-owner/example-repository",type:"deb",epoch:0,indexed:true,architecture:$arch,filename:$file,sha256sum:"old"}' \
        > "$file"
}

# Start with an empty repository, or with the previous version published.
reset_state() {
    rm -rf "$MOCK_STATE"
    mkdir -p "$MOCK_STATE/trixie/amd64" "$MOCK_STATE/trixie/arm64" \
        "$MOCK_STATE/forky/amd64" "$MOCK_STATE/forky/arm64"
    : > "$MOCK_STATE/log"
    if [ "$1" = previous ]; then
        for arch in amd64 arm64; do
            seed_version trixie "$arch" 1.3.1-1+deb13
            seed_version forky "$arch" 1.3.1-1+deb14
        done
    fi
}

# First publication, then an idempotent rerun.
reset_state empty
publish
publish
expect_log 'upload trixie amd64' 'upload trixie arm64' 'upload forky amd64' 'upload forky arm64'

# Each old package is deleted before its replacement is uploaded.
reset_state previous
publish
expect_log 'delete trixie amd64' 'upload trixie amd64' \
    'delete trixie arm64' 'upload trixie arm64' \
    'delete forky amd64' 'upload forky amd64' \
    'delete forky arm64' 'upload forky arm64'

# A failed deletion stops before uploading, and a rerun resumes.
reset_state previous
export MOCK_DELETE_ERROR=trixie/arm64
expect_failure 'deletion error'
expect_log 'delete trixie amd64' 'upload trixie amd64'
unset MOCK_DELETE_ERROR
publish
test "$(wc -l < "$MOCK_STATE/log")" -eq 8

# Transient upload failures are retried without uploading twice.
for MOCK_UPLOAD_ERROR in rejected lost; do
    export MOCK_UPLOAD_ERROR
    reset_state previous
    publish
    test "$(grep -c '^upload' "$MOCK_STATE/log")" -eq 4
done
unset MOCK_UPLOAD_ERROR

reset_state empty
export MOCK_UNINDEXED=forky/arm64
expect_failure 'package never indexed'
unset MOCK_UNINDEXED

# Problems with the last target must prevent changes to all of them.
reset_state previous
seed_version forky arm64 1.3.1-10+deb14
expect_failure 'newer version already published'
expect_unchanged

reset_state previous
seed_version forky arm64 "$forky"
expect_failure 'conflicting package at the same version'
expect_unchanged

reset_state previous
jq '.distro_version = "debian/bookworm"' "$MOCK_STATE/forky/arm64/1.3.1-1+deb14.json" > "$root/invalid.json"
mv "$root/invalid.json" "$MOCK_STATE/forky/arm64/1.3.1-1+deb14.json"
expect_failure 'unexpected package listing'
expect_unchanged

reset_state previous
export MOCK_LOOKUP_ERROR=forky/arm64
expect_failure 'API error'
expect_unchanged
unset MOCK_LOOKUP_ERROR

cp "$root/bundle/SHA256SUMS" "$root/checksums"
echo 'invalid' > "$root/bundle/SHA256SUMS"
expect_failure 'invalid manifest'
cp "$root/checksums" "$root/bundle/SHA256SUMS"
unset PACKAGECLOUD_REPOSITORY
expect_failure 'missing repository'
export PACKAGECLOUD_REPOSITORY=example-owner/../example-repository
expect_failure 'invalid repository'
export PACKAGECLOUD_REPOSITORY=example-owner/example-repository
unset PACKAGECLOUD_TOKEN
expect_failure 'missing token'
expect_unchanged
echo "Packagecloud publishing checks passed."
