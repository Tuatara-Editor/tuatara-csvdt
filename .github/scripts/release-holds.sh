#!/usr/bin/env bash
# Says whether a release carries the files of a directory.
#
#   release-holds.sh [--exact] TAG DIRECTORY
#
# Lists each file of DIRECTORY the release TAG lacks and exits 1 when there
# is one; with --exact, a release asset DIRECTORY does not hold fails too.
# Prints each file found as "ok" otherwise. Names only: whether an asset's
# contents are this build's is for SHA256SUMS to say.
set -euo pipefail

exact=""
if [ "${1:-}" = --exact ]; then exact=t; shift; fi
[ $# -eq 2 ] || { echo "usage: release-holds.sh [--exact] TAG DIRECTORY" >&2; exit 2; }
tag=$1
directory=$2

published=$(gh release view "$tag" --json assets --jq '.assets[].name' | sort)
produced=$(cd "$directory" && ls | sort)
missing=$(comm -23 <(printf '%s\n' "$produced") <(printf '%s\n' "$published"))
extra=$(comm -13 <(printf '%s\n' "$produced") <(printf '%s\n' "$published"))
if [ -n "$missing" ]; then
    echo "::error::The $tag release lacks files this build produced:"
    sed 's/^/  /' <<<"$missing"
    exit 1
fi
if [ -n "$exact" ] && [ -n "$extra" ]; then
    echo "::error::The $tag release carries files this build did not produce:"
    sed 's/^/  /' <<<"$extra"
    exit 1
fi
printf '%s\n' "$produced" | sed 's/^/  ok /'
