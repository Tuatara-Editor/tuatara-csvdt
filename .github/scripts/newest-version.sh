#!/usr/bin/env bash
# Prints the newest version tag of the repository in the current directory,
# such as 1.4.2, or nothing when it has none.
#
#   newest-version.sh
#
# Highest version, not most recently created: a patch to an older series cut
# after a newer one shipped is a real tag and is not the newest release.
#
# Matched with an anchored regular expression rather than a glob, because a
# glob cannot say "and nothing after this". The archive entries the monthly
# build creates are named <version>-<month>.<commit>-tzdata<release>, and
# `[0-9]*.[0-9]*.[0-9]*` matches one of those as readily as it matches a
# version, and sorts it above the version it belongs to: the newest "version
# tag" would be the archive entry of the newest version, and a second push of
# a version would be refused in favour of an entry made from its first.
set -euo pipefail
git tag -l | { grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' || true; } | sort -V | tail -n1
