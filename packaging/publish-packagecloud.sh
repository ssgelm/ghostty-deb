#!/bin/sh
# Publish the validated packages for one release to Packagecloud.
#
# Packagecloud bills for peak storage, so superseded packages are deleted
# before their replacements are uploaded. Everything that can be checked is
# checked before the first deletion, and a failed run can simply be rerun.
# Debug symbol packages are only attached to the GitHub release.
set -eu

if [ "$#" -lt 2 ]; then
    echo "Usage: $0 RELEASE_DIRECTORY CODENAME=VERSION..." >&2
    exit 2
fi
bundle=$1
shift
api=https://packagecloud.io/api/v1
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail() {
    echo "$*" >&2
    exit 1
}

for release in "$@"; do
    codename=${release%%=*}
    version=${release#*=}
    case "$codename" in
        ''|*[!a-z]*) fail "Invalid release argument: $release" ;;
    esac
    dpkg --validate-version "$version" || fail "Invalid release argument: $release"
    for arch in amd64 arm64; do
        echo "$codename $version $arch" >> "$tmp/targets"
    done
done

# Revalidate package identities and verify the exact release manifest.
versions=$(for release in "$@"; do echo "${release#*=}"; done)
# Validated versions contain no whitespace or glob characters.
# shellcheck disable=SC2086
"$(dirname "$0")/validate-artifacts.sh" "$bundle" "$tmp/validated" $versions
cmp -s "$bundle/SHA256SUMS" "$tmp/validated/SHA256SUMS" ||
    fail "Release checksum manifest does not match the packages."
[ -n "${PACKAGECLOUD_TOKEN:-}" ] || fail "PACKAGECLOUD_TOKEN is not configured."
[ -n "${PACKAGECLOUD_REPOSITORY:-}" ] || fail "PACKAGECLOUD_REPOSITORY is not configured."

# Require an owner/repository slug (not an arbitrary URL or path).
case "$PACKAGECLOUD_REPOSITORY" in
    */*) ;;
    *) fail "PACKAGECLOUD_REPOSITORY must be an owner/repository slug." ;;
esac
owner=${PACKAGECLOUD_REPOSITORY%%/*}
repository=${PACKAGECLOUD_REPOSITORY#*/}
case "$owner" in
    ''|*[!a-zA-Z0-9_-]*) fail "Invalid Packagecloud repository owner." ;;
esac
case "$repository" in
    ''|*[!a-zA-Z0-9_-]*) fail "Invalid Packagecloud repository name." ;;
esac
repo=$api/repos/$PACKAGECLOUD_REPOSITORY

# Print the HTTP status, or 000 if the request itself failed.
response=$tmp/response.json
request() {
    curl --disable --silent --show-error --proto '=https' \
        --connect-timeout 20 --max-time 300 --user "$PACKAGECLOUD_TOKEN:" \
        --output "$response" --write-out '%{http_code}' "$@" || true
}

set_target() {
    codename=$1
    version=$2
    arch=$3
    filename="ghostty_${version}_${arch}.deb"
    package="$tmp/validated/$filename"
    sha=$(sha256sum "$package" | cut -d ' ' -f 1)
    listing="$repo/package/deb/debian/$codename/ghostty/$arch"
    lookup="$listing/$(jq -nr --arg v "$version" '$v | @uri').json"
}

verify_response() {
    jq -e --arg file "$filename" --arg arch "$arch" --arg sha "$sha" \
        --arg repository "$repository" --arg distro "debian/$codename" '
        .name == "ghostty" and .distro_version == $distro
        and .repository == $repository and .filename == $file
        and .architecture == $arch and .sha256sum == $sha
    ' "$response" >/dev/null
}

# List superseded packages for the current target. An old release rerun must
# not remove or replace a newer version.
find_superseded() {
    prune=$1
    : > "$prune"
    page=1
    while :; do
        status=$(request "$listing/versions.json?per_page=30&page=$page")
        # The package has never been published for this target.
        if [ "$status" = 404 ] && [ "$page" = 1 ]; then
            break
        fi
        [ "$status" = 200 ] || fail "Version listing failed for $codename/$arch (HTTP $status)."
        jq -r --arg arch "$arch" --arg distro "debian/$codename" \
            --arg repo_path "/$PACKAGECLOUD_REPOSITORY" '
            if type != "array" or any(.[]; .name != "ghostty"
                or .distro_version != $distro or .architecture != $arch
                or .type != "deb" or .repository_html_url != $repo_path
                or (.epoch // 0) != 0
                or (.filename | type != "string")
                or (.filename | test("^ghostty_[0-9][a-zA-Z0-9.+~-]*_" + $arch + "[.]deb$") | not))
            then error("Unexpected package listing")
            else .[].filename end
        ' "$response" > "$tmp/filenames" || fail "Invalid version listing for $codename/$arch."
        while IFS= read -r old_file; do
            old_version=${old_file#ghostty_}
            old_version=${old_version%_"$arch".deb}
            dpkg --validate-version "$old_version" || fail "Invalid package version: $old_file"
            if [ "$old_version" = "$version" ]; then
                continue
            elif dpkg --compare-versions "$old_version" lt "$version"; then
                printf '%s\n' "$old_file" >> "$prune"
            else
                fail "Refusing to publish $version for $codename: $old_file is not older."
            fi
        done < "$tmp/filenames"
        [ "$(wc -l < "$tmp/filenames")" -ge 30 ] || break
        page=$((page + 1))
        [ "$page" -le 100 ] || fail "Too many version listing pages."
    done
}

# The old package is already gone by now, so retry transient failures. An
# upload may have succeeded even if its response was lost: look before retrying.
upload() {
    attempt=1
    while :; do
        status=$(request \
            --form-string "package[distro_version_id]=$(cat "$tmp/distro-$codename")" \
            --form "package[package_file]=@$package" \
            "$repo/packages.json")
        case "$status" in
            201) break ;;
            000|429|5??) ;;
            *) fail "Package upload failed for $filename (HTTP $status)." ;;
        esac
        echo "Upload attempt $attempt failed for $filename (HTTP $status)." >&2
        [ "$attempt" -lt 4 ] || fail "Package upload failed for $filename."
        attempt=$((attempt + 1))
        sleep 15
        status=$(request "$lookup")
        [ "$status" != 200 ] || break
    done
    verify_response || fail "Packagecloud upload metadata or checksum differs: $filename"
    echo "Published: $filename"
}

# Preflight every target before changing anything.
status=$(request "$api/distributions.json")
[ "$status" = 200 ] || fail "Distribution lookup failed (HTTP $status)."
for release in "$@"; do
    codename=${release%%=*}
    jq -er --arg codename "$codename" '
        [.deb[] | select(.index_name == "debian") | .versions[]
        | select(.index_name == $codename) | .id]
        | select(length == 1) | .[0] | select(type == "number")
    ' "$response" > "$tmp/distro-$codename" ||
        fail "Unable to identify Debian $codename in Packagecloud."
done
while read -r codename version arch; do
    set_target "$codename" "$version" "$arch"
    find_superseded "$tmp/prune-$codename-$arch"
    # A partial prior publication can be resumed, but a different binary at
    # the same version must never be replaced.
    status=$(request "$lookup")
    case "$status" in
        200)
            verify_response || fail "Existing Packagecloud package differs: $filename"
            echo "Already published with matching checksum: $filename"
            ;;
        404) touch "$tmp/upload-$codename-$arch" ;;
        *) fail "Package lookup failed for $filename (HTTP $status)." ;;
    esac
done < "$tmp/targets"

# Replace one target at a time, which keeps each one's unavailability short
# without old and new versions of a package ever being stored together.
while read -r codename version arch; do
    set_target "$codename" "$version" "$arch"
    while IFS= read -r old_file; do
        encoded_filename=$(jq -nr --arg file "$old_file" '$file | @uri')
        status=$(request --request DELETE "$repo/debian/$codename/$encoded_filename")
        [ "$status" = 200 ] || fail "Removing $old_file from $codename failed (HTTP $status)."
        echo "Removed superseded package: $old_file"
    done < "$tmp/prune-$codename-$arch"
    [ ! -f "$tmp/upload-$codename-$arch" ] || upload
done < "$tmp/targets"

# Packagecloud indexes uploads asynchronously. Only succeed once every package
# is actually installable.
while read -r codename version arch; do
    set_target "$codename" "$version" "$arch"
    attempt=1
    while :; do
        status=$(request "$lookup")
        case "$status" in
            200)
                verify_response || fail "Packagecloud package differs: $filename"
                if jq -e '.indexed == true' "$response" >/dev/null; then
                    break
                fi
                ;;
            000|404|429|5??) ;;
            *) fail "Index status lookup failed for $filename (HTTP $status)." ;;
        esac
        [ "$attempt" -lt 20 ] || fail "Timed out waiting for Packagecloud to index $filename."
        attempt=$((attempt + 1))
        sleep 15
    done
    echo "Indexed: $filename"
done < "$tmp/targets"
