#!/usr/bin/env bash
# Tests which packages uninstall removes (packages_to_drop) and how setup records them (record_installed),
# against a temporary XDG_STATE_HOME. No package is installed or removed.
set -uo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fails=0
export XDG_STATE_HOME=$work/state
# shellcheck source=../scripts/lib.sh
source "$repo/scripts/lib.sh"
set +e

check() { # name expected actual
  if [[ $2 == "$3" ]]; then
    echo "ok   $1"
  else
    echo "FAIL $1: expected [$2], got [$3]"
    fails=$((fails + 1))
  fi
}
drop() { packages_to_drop | tr '\n' ' ' | sed 's/ $//'; }

check "no record (setup before 0.2.4): both, as before" "displaylink evdi-dkms" "$(drop)"

record_installed displaylink
check "evdi was there before setup: it stays" "displaylink" "$(drop)"

rm -rf "$XDG_STATE_HOME"
record_installed evdi-dkms displaylink
check "setup installed evdi-dkms: both go" "displaylink evdi-dkms" "$(drop)"

record_installed displaylink
check "a reinstall keeps evdi-dkms in the record" "displaylink evdi-dkms" "$(drop)"

exit $((fails > 0))
