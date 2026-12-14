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

header_pkg=""
if [[ -d "/usr/lib/modules/$kver/build" ]]; then
  echo "Kernel headers already present for $kver"
else
  kpkg="$(pacman -Qo "/usr/lib/modules/$kver" 2>/dev/null | awk '{print $5}' || true)"
  if [[ -n "$kpkg" ]]; then
    header_pkg="${kpkg}-headers"
  else
    header_pkg="linux-headers"
  fi
  echo "Installing $header_pkg"
fi

omarchy pkg add dkms usbutils ${header_pkg:-}

# pacman -T lists what is missing and honours provides (evdi-dkms-git counts for evdi-dkms).
missing=()
driver_missing() {
  mapfile -t missing < <(pacman -T evdi-dkms displaylink || true)
  ((${#missing[@]}))
}

if driver_missing; then
  cat <<TEXT

The driver packages are in the AUR. Setup does not build them, because it cannot check what an AUR recipe
does. Missing: ${missing[*]}

In another terminal, run:
  yay -S ${missing[*]}
  sudo systemctl start displaylink.service
yay shows each recipe before it builds it. Please read them: they are not checked by this plugin.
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
