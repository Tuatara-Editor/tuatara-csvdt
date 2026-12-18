#!/usr/bin/env bash
# Brings a release in line with a directory, in the order that keeps a
# release whose upload died partway from vouching for files it lacks.
#
#   replace-assets.sh [--title TITLE --notes NOTES] [--publish] TAG DIRECTORY
#
# Uploads every file of DIRECTORY, replacing any asset of that name: first the
# binaries, packages and licence texts, then the files that describe them
# (Cargo.lock, VERSION, SHA256SUMS). Then it deletes every asset of the
# release that DIRECTORY does not hold, sets the title and notes when given,
# and uploads BUILD-INFO last of all. With --publish a draft release is
# published after that, never before its files are on it; it is not made
# the Latest release.
#
# The order is the point. Alphabetically BUILD-INFO, SHA256SUMS and VERSION
# come before the binaries they describe, so an upload dying partway would
# leave this build's checksums and version standing over another build's
# binaries: `sha256sum -c` failing on a good download, and "up to date"
# reported for a binary that was not. BUILD-INFO is what the monthly build's
# next run reads to decide whether anything changed, and what says an entry
# is complete, so every other change to the release comes before it; notes
# set first would describe this build over the last one's files.
#
# The release is never removed, so a failure between steps leaves a release
# that is part new and part old rather than none.
set -euo pipefail

usage="usage: replace-assets.sh [--title TITLE --notes NOTES] [--publish] TAG DIRECTORY"
title=""
notes=""
publish=""
while [ $# -gt 2 ]; do
    case "$1" in
        --title) title=${2:?$usage}; shift 2 ;;
        --notes) notes=${2:?$usage}; shift 2 ;;
        --publish) publish=t; shift ;;
        *) echo "$usage" >&2; exit 2 ;;
    esac
done
[ $# -eq 2 ] || { echo "$usage" >&2; exit 2; }
tag=$1
directory=$2

describing=(Cargo.lock VERSION SHA256SUMS)
produced=$(cd "$directory" && ls)
order=()
while IFS= read -r asset; do
    case " ${describing[*]} BUILD-INFO " in *" $asset "*) ;; *) order+=("$asset") ;; esac
done <<<"$produced"
for asset in "${describing[@]}"; do
    [ -e "$directory/$asset" ] && order+=("$asset")
done

for asset in "${order[@]}"; do
    gh release upload "$tag" "$directory/$asset" --clobber
done

gh release view "$tag" --json assets --jq '.assets[].name' \
    | while read -r asset; do
        # a here-string, not a pipe: under pipefail a grep that stops at its
        # first match could fail the pipe and remove an asset still produced
        if ! grep -qxF -- "$asset" <<<"$produced"; then
            echo "Removing asset no longer produced: $asset"
            gh release delete-asset "$tag" "$asset" --yes
        fi
    done

if [ -n "$title" ] || [ -n "$notes" ]; then
    gh release edit "$tag" ${title:+--title "$title"} ${notes:+--notes "$notes"}
fi
if [ -e "$directory/BUILD-INFO" ]; then
    gh release upload "$tag" "$directory/BUILD-INFO" --clobber
fi
if [ -n "$publish" ] && [ "$(gh release view "$tag" --json isDraft --jq .isDraft)" = true ]; then
    gh release edit "$tag" --draft=false --latest=false
fi
