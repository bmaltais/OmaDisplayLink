#!/usr/bin/env bash
# Tests which packages uninstall removes (packages_to_drop) and what setup records (install_recorded),
# against a temporary XDG_STATE_HOME with pacman and omarchy stubbed. No package is installed or removed.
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

# Stubs: $have lists the installed packages; the install adds $gets, logs it as pacman does, and exits $result.
have=""
gets=""
result=0
n=0
export OMADL_PACMAN_LOG=$work/pacman.log
logged() { n=$((n + 1)); printf '[%04d] [ALPM] %s %s (1.0-1)\n' "$n" "$1" "$2" >>"$OMADL_PACMAN_LOG"; }
pacman() { [[ " $have " == *" $2 "* ]]; }
omarchy() {
  local p
  for p in $gets; do logged installed "$p"; done
  have="$have $gets"
  return "$result"
}
fresh() { rm -rf "$XDG_STATE_HOME" "$OMADL_PACMAN_LOG"; have="$1"; }
setup() { gets="$1" result="${2:-0}"; shift 2; install_recorded "$@"; }
both=(evdi-dkms displaylink)

fresh ""
check "no record: nothing is removed" "" "$(drop)"

fresh ""; setup "${both[*]}" 0 "${both[@]}"
check "setup installs both: both go" "displaylink evdi-dkms" "$(drop)"
setup "" 0 displaylink
check "setup again (both now there): the record is kept" "displaylink evdi-dkms" "$(drop)"

fresh evdi-dkms; setup displaylink 0 displaylink
check "evdi was there before setup: it stays" "displaylink" "$(drop)"

fresh "${both[*]}"; setup "" 0 "${both[@]}"
check "both were there before setup: both stay" "" "$(drop)"

fresh ""; setup "" 1 "${both[@]}"; rc=$?
check "a failed install reports its failure" 1 "$rc"
have="${both[*]}"
check "and what the user installs afterwards stays" "" "$(drop)"

fresh ""; setup evdi-dkms 1 "${both[@]}"
check "a half-finished install: what did get installed is setup's" "evdi-dkms" "$(drop)"
have="$have displaylink"
check "a driver installed separately afterwards stays, with the evdi it needs" "" "$(drop)"

fresh ""; setup "${both[*]}" 0 "${both[@]}"; have=""; setup "" 1 "${both[@]}"; have="${both[*]}"
check "removed, then a failed setup: the old claim is gone" "" "$(drop)"

fresh ""; setup "${both[*]}" 0 "${both[@]}"; logged upgraded displaylink
check "an upgrade keeps the claim" "displaylink evdi-dkms" "$(drop)"
logged removed displaylink; logged installed displaylink
check "removed and installed again outside setup: it stays, with its evdi" "" "$(drop)"
have=evdi-dkms; logged removed displaylink
check "removed outside setup: only what is still setup's" "evdi-dkms" "$(drop)"

fresh ""; setup "${both[*]}" 0 "${both[@]}"; rm "$OMADL_PACMAN_LOG"
check "no log to check against: nothing is removed" "" "$(drop)"

fresh "${both[*]}"; mkdir -p "$(state_dir)"
printf '%s\n' "${both[@]}" >"$(state_dir)/installed-packages"
printf '%s\n' "${both[@]}" >"$(state_dir)/added-packages"
check "records written before an install (0.2.7 and older) prove nothing" "" "$(drop)"

exit $((fails > 0))
