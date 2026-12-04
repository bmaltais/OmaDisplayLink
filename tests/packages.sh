#!/usr/bin/env bash
# Tests which packages uninstall removes (packages_to_drop) and how setup records them (record_setup),
# against a temporary XDG_STATE_HOME and /etc (OMADL_ETC). No package is installed or removed.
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

export OMADL_ETC=$work/etc
export XDG_CONFIG_HOME=$work/config
fresh() { rm -rf "$XDG_STATE_HOME" "$XDG_CONFIG_HOME"; }
old_setup() { mkdir -p "$XDG_CONFIG_HOME/uwsm"; echo '# BEGIN OmaDisplayLink' >"$XDG_CONFIG_HOME/uwsm/env-hyprland"; }
driver=1
pacman() { ((driver)); }

fresh
check "no setup ever ran: nothing is removed" "" "$(drop)"

fresh; old_setup
check "no record (setup before 0.2.4): both, as before" "displaylink evdi-dkms" "$(drop)"

fresh; record_setup 1 0
check "evdi was there before setup: it stays" "displaylink" "$(drop)"

fresh; record_setup 0 0
check "setup installs both: both go" "displaylink evdi-dkms" "$(drop)"

record_setup 1 1
check "setup again (both now there): the record is kept" "displaylink evdi-dkms" "$(drop)"

fresh; record_setup 1 1
check "both were there before setup: both stay" "" "$(drop)"

fresh; record_setup 0 1
check "the driver was there before setup: it stays" "evdi-dkms" "$(drop)"

fresh; old_setup; record_setup 1 1
check "setup again after a 0.2.3 setup: no record, both go" "displaylink evdi-dkms" "$(drop)"

fresh; old_setup; record_setup 0 1
check "0.2.3 setup, evdi since removed: both are setup's" "displaylink evdi-dkms" "$(drop)"

fresh; old_setup; driver=0
check "old setup and no driver: evdi stays" "displaylink" "$(drop)"

exit $((fails > 0))
