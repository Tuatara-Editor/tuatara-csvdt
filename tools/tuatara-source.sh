# tools/tuatara-source.sh --- Find the Tuatara source tree: sourced by the other scripts.
# Copyright (C) 2026 Michael A Jones.  GPL-3.0-or-later; see LICENSE.
# shellcheck shell=bash
#
# tuatara_source ROOT  sets and exports TUATARA_SOURCE, as an absolute path,
# to the Tuatara source tree this repository (ROOT) works with: the one
# $TUATARA_SOURCE already names, else tuatara beside ROOT or beside the
# directory ROOT is in. It returns 1, saying so, when there is none.
tuatara_source() {
  local candidate
  if [ -z "${TUATARA_SOURCE:-}" ]; then
    for candidate in "$1/../tuatara" "$1/../../tuatara"; do
      if [ -d "$candidate" ]; then TUATARA_SOURCE="$candidate"; break; fi
    done
  fi
  if [ -z "${TUATARA_SOURCE:-}" ]; then
    echo "No Tuatara source tree beside this repository: set TUATARA_SOURCE" >&2
    return 1
  fi
  TUATARA_SOURCE="$(realpath "$TUATARA_SOURCE")"
  export TUATARA_SOURCE
}
