#!/usr/bin/env bash
# Tests that displaylink-install.sh builds nothing from the AUR, starts nothing, and waits for the user
# when the driver packages are missing. omarchy, pacman, sudo and yay are stubs that record their calls.
set -uo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work=$(realpath "$(mktemp -d)")
trap 'rm -rf "${work:?}"' EXIT
fails=0
mkdir "$work/bin"
for c in omarchy sudo yay systemctl; do
  printf '#!/bin/sh\necho "%s $*" >>"%s/calls"\n' "$c" "$work" >"$work/bin/$c"
done
# pacman -T prints the packages named in $work/missing (one per line) and fails if there are any; -Qo and
# the rest answer nothing. If $work/arrive_after exists, each pacman -T takes one off its count, and at zero
# nothing is missing any more.
cat >"$work/bin/pacman" <<STUB
#!/bin/sh
[ "\$1" = -T ] || exit 1
[ -f "$work/error" ] && exit 1
[ -s "$work/missing" ] || exit 0
if [ -f "$work/arrive_after" ]; then
  n=\$(cat "$work/arrive_after"); n=\$((n - 1)); echo "\$n" >"$work/arrive_after"
  [ "\$n" -gt 0 ] || { : >"$work/missing"; exit 0; }
fi
cat "$work/missing"
exit 127
STUB
chmod +x "$work/bin/"*
export PATH="$work/bin:$PATH"
# A fake modules folder for the running kernel; headers present unless a test says otherwise.
export OMADL_MODULES=$work/modules
kdir=$OMADL_MODULES/$(uname -r)
mkdir -p "$kdir/build"

check() { # name expected actual
  if [[ $2 == "$3" ]]; then
    echo "ok   $1"
  else
    echo "FAIL $1: expected [$2], got [$3]"
    fails=$((fails + 1))
  fi
}
run() { # stdin file: output in $work/out, status in $?
  : >"$work/calls"
  timeout 10 "$repo/scripts/displaylink-install.sh" <"$1" >"$work/out" 2>&1
}
printf '\n' >"$work/enter"
: >"$work/eof"

printf 'evdi-dkms\ndisplaylink\n' >"$work/missing"
run "$work/eof"
check "driver missing and no answer: fails" 1 $?
check "it prints the yay line for what is missing" 1 "$(grep -cx '  yay --diffmenu -S evdi-dkms displaylink' "$work/out")"
check "and stops without a loop, naming how to carry on" 1 "$(grep -c 'run it again' "$work/out")"
check "only the repo packages are installed; no yay, sudo, systemctl or AUR call" "omarchy pkg add dkms usbutils" "$(paste -sd'|' "$work/calls")"

printf 'displaylink\n' >"$work/missing"
run "$work/eof"
check "only the missing one is named" 1 "$(grep -cx '  yay --diffmenu -S displaylink' "$work/out")"

printf 'evdi-dkms\n' >"$work/missing"
echo 2 >"$work/arrive_after"
run "$work/enter"
check "missing, then present after one Enter: succeeds" 0 $?
rm -f "$work/arrive_after"

printf 'evdi-dkms\n' >"$work/missing"
echo 99 >"$work/arrive_after"
printf '\n\n' >"$work/enter2"
run "$work/enter2"
check "still missing after an Enter: says so, then fails at the end of input" "1 2" "$? $(grep -c '^Still missing: evdi-dkms' "$work/out")"
rm -f "$work/arrive_after"

: >"$work/missing"
run "$work/eof"
check "already installed: succeeds without a prompt" "0 0" "$? $(grep -c 'Press Enter' "$work/out")"
check "and calls only omarchy pkg add" 0 "$(grep -vc '^omarchy pkg add ' "$work/calls")"

# The headers package is named after the kernel's pkgbase, which is one name even when several packages own the folder.
rmdir "$kdir/build"
run "$work/eof"
check "no pkgbase file: linux-headers" "omarchy pkg add dkms usbutils linux-headers" "$(paste -sd'|' "$work/calls")"
printf 'linux-zen\n' >"$kdir/pkgbase"
run "$work/eof"
check "pkgbase linux-zen: linux-zen-headers" "omarchy pkg add dkms usbutils linux-zen-headers" "$(paste -sd'|' "$work/calls")"
mkdir "$kdir/build"

# pacman -T that fails without naming a package is an error, not "installed".
printf 'evdi-dkms\n' >"$work/missing"
: >"$work/error"
run "$work/enter"
check "pacman -T fails with no output: stops with an error" "1 1 0" "$? $(grep -c 'failed without naming' "$work/out") $(grep -c 'is installed\|are installed' "$work/out")"
rm -f "$work/error"

exit $((fails > 0))
