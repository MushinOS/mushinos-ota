#!/bin/sh
# Publish a MushinOS OTA release to GitHub Releases.
#
# Usage:
#   scripts/publish-release.sh VERSION CHANNEL [--notes FILE] PACKAGE...
#
# Example:
#   scripts/publish-release.sh 0.9.12 stable \
#     mushinos-0.9.12-r36s.upos \
#     mushinos-0.9.12-r36s.upos-emmc \
#     --notes notes-0.9.12.md
#
# Environment:
#   REPO     GitHub repository (default: MushinOS/mushinos-ota)
#   TITLE    release title (default: MushinOS VERSION)
#   DRY_RUN  1 = validate and print actions without publishing
#
# Channel rules (must match the device updater):
#   stable   tag vVERSION without prerelease markers, not flagged prerelease
#   beta     prerelease flag set (tag should contain -beta/-rc/-alpha/-dev)
#   nightly  tag must contain "nightly", prerelease flag set
#
# The release tag is always vVERSION and must match the release= field of
# the package manifest, so packages must be built with the same release id.
set -eu

usage() {
    sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'
    exit "${1:-64}"
}

die() {
    echo "publish-release: $*" >&2
    exit 1
}

if [ "$#" -lt 2 ]; then
    usage 64
fi
case "$1" in
    -h|--help) usage 0 ;;
esac

version=${1#v}
channel=$2
shift 2

notes_file=""
pkgs=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        --notes)
            [ "$#" -ge 2 ] || die "--notes requires a file"
            notes_file=$2
            shift 2
            ;;
        --notes=*)
            notes_file=${1#--notes=}
            shift
            ;;
        -h|--help)
            usage 0
            ;;
        --)
            shift
            while [ "$#" -gt 0 ]; do
                pkgs="${pkgs}${pkgs:+
}$1"
                shift
            done
            ;;
        -*)
            die "unknown option: $1"
            ;;
        *)
            pkgs="${pkgs}${pkgs:+
}$1"
            shift
            ;;
    esac
done

[ -n "$pkgs" ] || die "at least one package (.upos or .upos-emmc) is required"

case "$version" in
    ''|*[!A-Za-z0-9._+-]*) die "invalid version: $version" ;;
esac
case "$channel" in
    stable|beta|nightly) ;;
    *) die "invalid channel: $channel (use stable, beta or nightly)" ;;
esac

repo=${REPO:-MushinOS/mushinos-ota}
tag="v$version"
title=${TITLE:-"MushinOS $version"}
tag_lower=$(printf '%s' "$tag" | tr 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' 'abcdefghijklmnopqrstuvwxyz')

case "$channel" in
    stable)
        case "$tag_lower" in
            *nightly*|*-beta*|*-rc*|*-alpha*|*-dev*)
                die "stable version must not contain a prerelease marker: $version"
                ;;
        esac
        prerelease=0
        preflag=""
        ;;
    beta)
        case "$tag_lower" in
            *nightly*) die "beta version must not contain 'nightly': $version" ;;
        esac
        prerelease=1
        preflag="--prerelease"
        ;;
    nightly)
        case "$tag_lower" in
            *nightly*) ;;
            *) die "nightly version must contain 'nightly' (e.g. 0.9.13-nightly.20261230): $version" ;;
        esac
        prerelease=1
        preflag="--prerelease"
        ;;
esac

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
verify="$here/verify-upos.sh"
[ -f "$verify" ] || die "missing helper: $verify"

if [ "${DRY_RUN:-0}" != 1 ]; then
    command -v gh >/dev/null 2>&1 || die "gh CLI is required"
fi

tmp=$(mktemp -d "${TMPDIR:-/tmp}/mushinos-publish.XXXXXX")
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
sums="$tmp/SHA256SUMS"
: > "$sums"

old_ifs=$IFS
IFS='
'
for pkg in $pkgs; do
    [ -f "$pkg" ] || die "package not found: $pkg"
    case "$pkg" in
        *.upos-emmc|*.upos) ;;
        *) die "package must end with .upos or .upos-emmc: $pkg" ;;
    esac
    out=$(sh "$verify" "$pkg" "$version" "$channel") ||
        die "verification failed: $pkg"
    printf '%s\n' "$out" >&2
    base=$(basename "$pkg")
    dir=$(dirname "$pkg")
    (cd "$dir" && sha256sum "$base") >> "$sums" ||
        die "failed to compute SHA-256: $pkg"
done
IFS=$old_ifs

if [ -z "$notes_file" ]; then
    notes_file="$tmp/release-notes.md"
    first=${pkgs%%
*}
    rel_notes=$(tar -xOf "$first" manifest 2>/dev/null |
        sed -n 's/^notes=//p' | head -n 1 | tr -d '\r' || true)
    {
        printf '## MushinOS %s (%s)\n\n' "$version" "$channel"
        if [ -n "$rel_notes" ]; then
            printf '%s\n\n' "$rel_notes"
        fi
        printf 'OTA assets:\n\n'
        while IFS= read -r line; do
            set -- $line
            printf -- '- `%s` (sha256 `%s`)\n' "$2" "$1"
        done < "$sums"
    } > "$notes_file"
fi
[ -f "$notes_file" ] || die "notes file not found: $notes_file"

assets="${pkgs}
$sums"

if [ "${DRY_RUN:-0}" = 1 ]; then
    echo "DRY_RUN: release=$tag channel=$channel prerelease=$prerelease repo=$repo"
    echo "DRY_RUN: assets:"
    IFS='
'
    for a in $assets; do
        echo "  $a"
    done
    IFS=$old_ifs
    echo "DRY_RUN: gh release create $tag --repo $repo --title '$title' --notes-file <notes> $preflag <assets>"
    exit 0
fi

IFS='
'
if gh release view "$tag" --repo "$repo" >/dev/null 2>&1; then
    echo "release $tag already exists; uploading assets" >&2
    gh release upload "$tag" $assets --repo "$repo" --clobber
else
    # shellcheck disable=SC2086
    gh release create "$tag" $assets \
        --repo "$repo" \
        --title "$title" \
        --notes-file "$notes_file" \
        $preflag
fi
IFS=$old_ifs

gh release view "$tag" --repo "$repo" --json url --jq .url
