#!/bin/sh
# Verify a signed MushinOS OTA package (.upos or .upos-emmc).
#
# Usage:
#   scripts/verify-upos.sh PACKAGE [VERSION] [CHANNEL]
#
# Checks the Ed25519 signature of the embedded manifest against upos.pub and
# prints the manifest name, release, channel, format and the package SHA-256.
# When VERSION and/or CHANNEL are given, the manifest values must match.
#
# Environment:
#   UPOS_PUBKEY   override path to the Ed25519 public key (default: ../upos.pub)
set -eu

usage() {
    echo "usage: $0 PACKAGE [VERSION] [CHANNEL]" >&2
    exit 64
}

die() {
    echo "verify-upos: $*" >&2
    exit 1
}

if [ "$#" -lt 1 ] || [ "$#" -gt 3 ]; then
    usage
fi
case "$1" in
    -h|--help) usage ;;
esac

pkg=$1
want_version=${2:-}
want_channel=${3:-}
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
pub=${UPOS_PUBKEY:-$here/../upos.pub}

[ -f "$pkg" ] || die "package not found: $pkg"
[ -f "$pub" ] || die "public key not found: $pub"
command -v openssl >/dev/null 2>&1 || die "openssl is required"
command -v tar >/dev/null 2>&1 || die "tar is required"

case "$pkg" in
    *.upos-emmc)
        format_expect=upos-emmc
        manifest_format=mushinos-upos-emmc
        ;;
    *.upos)
        format_expect=upos
        manifest_format=mushinos-upos
        ;;
    *)
        die "package must end with .upos or .upos-emmc: $pkg"
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/mushinos-verify.XXXXXX")
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

tar -xOf "$pkg" manifest > "$tmp/manifest" 2>/dev/null ||
    die "missing manifest in $pkg"
tar -xOf "$pkg" manifest.sig > "$tmp/manifest.sig" 2>/dev/null ||
    die "missing manifest.sig in $pkg"

if ! openssl pkeyutl -verify -pubin -inkey "$pub" -rawin \
        -in "$tmp/manifest" -sigfile "$tmp/manifest.sig" >/dev/null 2>&1; then
    die "invalid Ed25519 signature in $pkg"
fi

field() {
    sed -n "s/^$1=//p" "$tmp/manifest" | head -n 1 | tr -d '\r'
}

name=$(field name)
rel=$(field release)
chan=$(field channel)
fmt=$(field format)
[ -n "$chan" ] || chan=stable

[ -n "$rel" ] || die "manifest has no release in $pkg"
if [ -n "$fmt" ] && [ "$fmt" != "$manifest_format" ]; then
    die "unexpected manifest format '$fmt' in $pkg (expected $manifest_format)"
fi
if [ -n "$want_version" ] && [ "$want_version" != "$rel" ]; then
    die "manifest release '$rel' does not match '$want_version' in $pkg"
fi
if [ -n "$want_channel" ] && [ "$want_channel" != "$chan" ]; then
    die "manifest channel '$chan' does not match '$want_channel' in $pkg"
fi

sum=$(sha256sum "$pkg" | awk '{print $1}')
echo "name=$name"
echo "release=$rel"
echo "channel=$chan"
echo "format=$format_expect"
echo "sha256=$sum"
