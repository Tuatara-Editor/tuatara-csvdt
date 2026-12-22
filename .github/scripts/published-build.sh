#!/usr/bin/env bash
# Takes the files of a build from its archive entry, when it has one.
#
#   published-build.sh TAG DIRECTORY
#
# DIRECTORY holds a build just made, its BUILD-INFO with it. Prints
#
#   none      there is no release TAG: nothing is changed
#   partial   there is one without BUILD-INFO, which goes up last, so its
#             upload died partway: nothing is changed
#   complete  there is one of the same build, and DIRECTORY now holds its
#             files, checked against their SHA256SUMS, in place of its own
#
# and ends with status 1 when the release describes another build or GitHub
# does not answer. The exchange matters because Rust's output is not the same
# byte for byte: a build compiled again would otherwise be published under the
# names, and with the notes, of the one in the archive.
set -euo pipefail

[ $# -eq 2 ] || { echo "usage: published-build.sh TAG DIRECTORY" >&2; exit 2; }
tag=$1
directory=$2

state=$("$(dirname "$0")/release-state.sh" "$tag")
if [ "$state" = none ]; then
    echo none
    exit
fi
have=$(gh release view "$tag" --json assets --jq '.assets[].name')
if ! grep -qxF BUILD-INFO <<<"$have"; then
    echo partial
    exit
fi
kept=$(mktemp -d "$directory.XXXXXX")
trap 'rm -rf "$kept"' EXIT
gh release download "$tag" -D "$kept" >&2
if ! cmp -s "$kept/BUILD-INFO" "$directory/BUILD-INFO"; then
    echo "::error::$tag already exists and describes a different build: same commit and same tzdata, different compiler. Its binaries are what someone citing that tag expects, so they are left untouched. Delete the tag deliberately if it must be replaced." >&2
    diff "$kept/BUILD-INFO" "$directory/BUILD-INFO" >&2 || true
    exit 1
fi
(cd "$kept" && sha256sum --quiet -c SHA256SUMS) >&2
chmod 755 "$kept"
rm -rf "$directory"
mv "$kept" "$directory"
echo complete
