#!/usr/bin/env bash
# Sets csvdt's version everywhere it is written down.
#
# The version lives in Cargo.toml, with the entry for the package in
# Cargo.lock, which --locked builds check, and in the install lines of the
# READMEs and the package's manual, which name the packages' files and are
# checked by nobody: missed, they go on naming the last release.
#
#   engine/packaging/set-version.sh 1.3.0
#
# What it will not touch, on purpose:
#
#   CHANGELOG.md's released sections are a record of what happened. A
#   version written there was true when it was written and stays true. Only
#   the '## Unreleased' heading moves.
set -euo pipefail

cd "$(dirname "$0")/.."

new=${1-}
if [ -z "$new" ]; then
    echo "usage: engine/packaging/set-version.sh <version>   e.g. 1.3.0" >&2
    exit 2
fi
# Three numbers and nothing else, which is what a release tag and the
# workflow's tag filter accept: a pre-release suffix would never start a
# build.
if ! printf '%s' "$new" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$'; then
    echo "'$new' does not look like a version (expected 1.3.0)" >&2
    exit 2
fi

old=$(grep -m1 '^version = ' Cargo.toml | sed 's/.*"\(.*\)".*/\1/')
if [ -z "$old" ]; then
    echo "could not read the current version from Cargo.toml" >&2
    exit 1
fi
if [ "$old" = "$new" ]; then
    echo "already $new; nothing to do"
    exit 0
fi
echo "== $old -> $new"

# The old version as a pattern: its dots are literal, not "any character".
old_re=$(printf '%s' "$old" | sed 's/[.]/\\./g')

# The two that are checked, each matched by its own field rather than by the
# version string, so a line that merely mentions the old version cannot be
# hit by accident.
sed -i "s/^version = \"$old_re\"/version = \"$new\"/" Cargo.toml
# Cargo.lock names the package's own version, and --locked builds refuse a
# lock that disagrees with Cargo.toml. Offline: only this entry changes.
cargo update --workspace --offline >/dev/null 2>&1 \
    || { echo "cargo could not update Cargo.lock for $new" >&2; exit 1; }

# The prose. Most mentions in these are an example naming the current
# release (a built filename, a --version line, a table row) so the whole
# file is substituted rather than picked over. Not all of them are: a
# sentence about what went wrong at an earlier release names that release,
# and rewriting it moves the blame onto this one. Nothing here can tell the
# two apart, so the lines are printed below and read by a person.
#
# A mention is the version standing on its own: not inside a longer number
# (M11.2.0 in a TZ rule holds 1.2.0, and so does 1.2.0.5), and not a TZ rule
# shaped like it (M3.2.0), while a version ending a sentence is still the
# version. perl, because sed has no lookaround, and a pattern that consumed
# the character after one mention missed a second straight after it. The
# same pattern picks the lines listed and the text rewritten.
prose=(README.md ../README.md ../doc/manual/01-what-the-csvdt-package-is.org)
mention='(?<![0-9.M])\Q$ENV{OLD}\E(?![0-9]|\.[0-9])'
rewrote=$(OLD=$old perl -ne "print \"\$ARGV:\$.:\$_\" if /$mention/; close ARGV if eof" \
              "${prose[@]}")
OLD=$old NEW=$new perl -pi -e "s/$mention/\$ENV{NEW}/g" "${prose[@]}"

# And the changelog's heading, which is the one line in that file that is
# about the release being made rather than about one already made.
sed -i "0,/^## Unreleased$/s//## $new/" CHANGELOG.md

echo
echo "== where it now says $new"
grep -n "^version = \"$new\"" Cargo.toml | sed 's/^/   Cargo.toml:/'
{ grep -Fc "$new" "${prose[@]}" || true; } | sed 's/^/   mentions in /'

echo
echo "== the prose lines this rewrote, as they read before"
printf '%s\n' "$rewrote" | sed 's/^/   /'
echo "   Each should be an example naming the release being made. One that is"
echo "   a statement about an earlier release now names this one instead."

# Anything left saying the old version is either history, which is right,
# or a place this script does not know about, which is worth seeing. The whole
# repository is looked through, what git ignores left out; --no-index, so that a
# copy that is no repository can be too.
left=$(cd .. && git grep --no-index --exclude-standard -nF "$old" -- . ':!engine/Cargo.lock' || true)
after='^csvdt\.lisp:'
echo
echo "== still says $old (history in released sections is expected)"
{ grep -v "$after" <<<"$left" || true; } | sed 's/^/   /'

echo
echo "== to change once $new is published, with the sums of its SHA256SUMS"
{ grep "$after" <<<"$left" || true; } | sed 's/^/   /'

echo
echo "== left to do by hand"
echo "   CHANGELOG.md  -- the heading moved, but the paragraph under it still"
echo "                    reads as though $new were unreleased"
