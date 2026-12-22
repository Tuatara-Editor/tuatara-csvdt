#!/usr/bin/env bash
# Says what there is of a release.
#
#   release-state.sh TAG
#
# Prints "none" when the repository has no release TAG, "draft" when it is not
# published and "published" when it is. Any other answer of GitHub's, such as
# a network fault or a rate limit, is printed on the error output and ends with
# status 1: taken for "none", it would have a release made over one that is
# there.
set -euo pipefail

[ $# -eq 1 ] || { echo "usage: release-state.sh TAG" >&2; exit 2; }
fault=$(mktemp)
trap 'rm -f "$fault"' EXIT
if draft=$(gh release view "$1" --json isDraft --jq .isDraft 2>"$fault"); then
    if [ "$draft" = true ]; then echo draft; else echo published; fi
elif grep -qx 'release not found' "$fault"; then
    echo none
else
    echo "::error::GitHub did not say whether there is a release $1:" >&2
    cat "$fault" >&2
    exit 1
fi
