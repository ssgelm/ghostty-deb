#!/bin/sh
# Verify a downloaded file against its publisher's minisign signature, which
# is downloaded from SIGNATURE_URL unless it is already present.
set -eu

if [ "$#" -ne 3 ]; then
    echo "Usage: $0 FILE SIGNATURE_URL PUBLIC_KEY" >&2
    exit 2
fi
file=$1
url=$2
key=$3
signature=$file.minisig

fail() {
    echo "$*" >&2
    exit 1
}

if [ ! -f "$signature" ]; then
    curl -fsSL -o "$signature.tmp" "$url" || fail "Unable to download $url"
    mv "$signature.tmp" "$signature"
fi
comment=$(minisign -V -Q -m "$file" -x "$signature" -P "$key") ||
    fail "Signature verification failed for $file. Run 'make distclean' to download it again."
# Reject a genuine signature for a different file, such as an older version.
name=$(basename "$file")
printf '%s\n' "$comment" | tr '\t' '\n' | grep -Fqx "file:$name" ||
    fail "The signature for $file is for a different file: $comment"
echo "Verified signature: $name"
