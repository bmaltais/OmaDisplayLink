#!/usr/bin/env bash
# Install what the DisplayLink driver needs from the Arch repos, then check that the driver packages are
# there. Those two come from the AUR, which this script never builds: it prints the command for you.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

need_cmd omarchy pacman

kver="$(uname -r)"
echo "Running kernel: $kver"

# The kernel package's base name (several packages can own the modules folder, so pacman -Qo is not used).
modules="${OMADL_MODULES:-/usr/lib/modules}/$kver"
header_pkg=""
if [[ -d "$modules/build" ]]; then
  echo "Kernel headers already present for $kver"
else
  kbase="$(cat -- "$modules/pkgbase" 2>/dev/null || true)"
  header_pkg="${kbase:-linux}-headers"
  echo "Installing $header_pkg"
fi

omarchy pkg add dkms usbutils ${header_pkg:-}

# pacman -T lists what is missing and honours provides (evdi-dkms-git counts for evdi-dkms).
missing=()
# Exit 0 from pacman means nothing is missing; a failure with nothing listed is an error, not "installed".
driver_missing() {
  local out
  if out="$(pacman -T evdi-dkms displaylink)"; then
    missing=()
    return 1
  fi
  [[ -n $out ]] || { echo "pacman -T failed without naming a package; stopping." >&2; exit 1; }
  mapfile -t missing <<<"$out"
}

if driver_missing; then
  cat <<TEXT

The driver packages are in the AUR. Setup does not build them, because it cannot check what an AUR recipe
does. Missing: ${missing[*]}

In another terminal, run:
  yay --diffmenu -S ${missing[*]}
  sudo systemctl start displaylink.service
These are recipes this plugin does not check. --diffmenu makes yay ask which diffs to show: choose All to
read both recipes before they build.
  https://aur.archlinux.org/packages/evdi-dkms
  https://aur.archlinux.org/packages/displaylink
The second command is for a dock that is already plugged in; otherwise the package starts the service
when a dock appears.

TEXT
  while true; do
    read -r -p "Press Enter when that is done, and setup checks again. " || {
      echo >&2
      echo "No answer to read. Setup stops here: run it again once the packages are installed, and it carries on." >&2
      exit 1
    }
    driver_missing || break
    echo "Still missing: ${missing[*]}"
  done
fi
echo "The DisplayLink driver packages are installed."
echo
echo "Next: ./scripts/displaylink-configure.sh"
echo "Then reboot with the hub plugged into a USB 3 port."
