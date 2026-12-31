#!/bin/sh
# Run inside a disposable Debian container as root. Never on a live host.
set -eu

package=$1
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends "$package"

# The binary starts and reports the packaged upstream version.
version=$(dpkg-deb -f "$package" Version)
output=$(ghostty +version)
echo "$output"
echo "$output" | grep -F "${version%-*}"

update-alternatives --list x-terminal-emulator | grep -Fx /usr/bin/ghostty

apt-get purge -y ghostty
test ! -e /usr/bin/ghostty
if update-alternatives --list x-terminal-emulator 2>/dev/null | grep -Fx /usr/bin/ghostty; then
    echo "Alternative was not removed." >&2
    exit 1
fi
echo "Package install checks passed."
