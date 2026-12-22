#!/usr/bin/env bash
# Tests engine/packaging/set-version.sh on a scratch copy of the tree, which it
# leaves untouched: a dot in the old version is not a wildcard, a version
# inside a longer number is not the version, and anything but three numbers
# is refused.
#
#   engine/packaging/test-set-version.sh
set -euo pipefail

# the whole repository: the script also writes the install lines of the
# README and manual outside engine/
here=$(cd "$(dirname "$0")/../.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
(cd "$here" && git ls-files -z | xargs -0 cp --parents -t "$scratch")
cd "$scratch/engine"

old=$(grep -m1 '^version = ' Cargo.toml | sed 's/.*"\(.*\)".*/\1/')
lookalike=$(printf '%s' "$old" | tr '.' 'x')
echo "text naming $lookalike" >> README.md
# The old version with a digit on either side, as M11.2.0 holds 1.2.0 in a
# POSIX TZ rule.
echo "rule M1$old and number ${old}5 and ${old}.5 and rule M$old" >> README.md
# Two mentions a space apart, and one ending a sentence, are all the version.
echo "pair $old $old, then $old." >> README.md

if packaging/set-version.sh "$old-rc1" >/dev/null 2>&1; then
    echo "FAIL: a pre-release suffix was accepted" >&2
    exit 1
fi
echo "a place nobody knows of: $old" > ../elsewhere.txt
said=$(packaging/set-version.sh 9.8.7)
if ! grep -qF "elsewhere.txt:1:" <<<"$said"; then
    echo "FAIL: a place outside engine/ still naming $old was not shown" >&2
    exit 1
fi
if ! sed -n '/^== to change once 9.8.7 is published/,/^$/p' <<<"$said" | grep -F 'csvdt.lisp:' >/dev/null; then
    echo "FAIL: csvdt.lisp was not listed among what changes after the release" >&2
    exit 1
fi
if ! grep -qF "text naming $lookalike" README.md; then
    echo "FAIL: '$lookalike' was rewritten as though its x were a dot" >&2
    exit 1
fi
if ! grep -qF "pair 9.8.7 9.8.7, then 9.8.7." README.md; then
    echo "FAIL: a mention next to another, or ending a sentence, was missed" >&2
    exit 1
fi
if ! grep -qF "rule M1$old and number ${old}5 and ${old}.5 and rule M$old" README.md; then
    echo "FAIL: the version was rewritten inside a longer number" >&2
    exit 1
fi
grep -q '^version = "9.8.7"' Cargo.toml || { echo "FAIL: Cargo.toml" >&2; exit 1; }
if ! grep -A1 '^name = "csvdt"$' Cargo.lock | grep -q '^version = "9.8.7"'; then
    echo "FAIL: Cargo.lock still names the old version of csvdt" >&2
    exit 1
fi
echo "set-version: ok"
