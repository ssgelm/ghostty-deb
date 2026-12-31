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

# Launchers must name the installed binary by its absolute path.
for file in \
    /usr/share/applications/com.mitchellh.ghostty.desktop \
    /usr/share/dbus-1/services/com.mitchellh.ghostty.service \
    /usr/lib/systemd/user/app-com.mitchellh.ghostty.service \
    /usr/share/systemd/user/app-com.mitchellh.ghostty.service; do
    [ -f "$file" ] || continue
    echo "Checking $file"
    grep -Eq '^Exec(Start)?=/usr/bin/ghostty( |$)' "$file"
    if grep -E '^(TryExec|Exec|ExecStart)=' "$file" | grep -Ev '=/usr/bin/ghostty( |$)'; then
        echo "Unexpected executable path in $file" >&2
        exit 1
    fi
done

apt-get purge -y ghostty
test ! -e /usr/bin/ghostty
if update-alternatives --list x-terminal-emulator 2>/dev/null | grep -Fx /usr/bin/ghostty; then
    echo "Alternative was not removed." >&2
    exit 1
fi
echo "Package install checks passed."
