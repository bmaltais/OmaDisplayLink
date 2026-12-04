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
check "no record (setup before 0.2.4): both, as before" "displaylink evdi-dkms" "$(drop)"

fresh; record_setup 1
check "evdi was there before setup: it stays" "displaylink" "$(drop)"

fresh; record_setup 0
check "setup installs evdi-dkms: both go" "displaylink evdi-dkms" "$(drop)"

record_setup 1
check "setup again (evdi now there): the record keeps evdi-dkms" "displaylink evdi-dkms" "$(drop)"

fresh; old_setup; record_setup 1
check "setup again after a 0.2.3 setup: no record, both go" "displaylink evdi-dkms" "$(drop)"

fresh; driver=0
check "no record and no driver (uninstall run twice): evdi stays" "displaylink" "$(drop)"

exit $((fails > 0))
