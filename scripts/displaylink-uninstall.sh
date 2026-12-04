#!/usr/bin/env bash
# Take OmaDisplayLink out of your own files, and say what is left on the system.
#
# Usage: displaylink-uninstall.sh [--preview]
#   --preview   say what each step would do and change nothing
#
# No sudo: only the marked block in your Hyprland environment file and the plugin's own state files are
# removed. System files, the driver packages and the service are only listed, with the commands: nothing can
# prove they are there because setup put them there. Your monitors.lua is not touched.
# Testing override: OMADL_ETC (default /etc).
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"
# shellcheck source=steps.sh
source "$SCRIPT_DIR/steps.sh"

ETC="${OMADL_ETC:-/etc}"
ENV_FILE="$(env_file)"
STATE_DIR="$(state_dir)"
case "${1:-}" in
  --preview) PREVIEW=1 ;;
  "") ;;
  *) echo "Unknown option: $1" >&2; exit 2 ;;
esac

SETUP_FILES=(
  "$ETC/modprobe.d/evdi.conf"
  "$ETC/modules-load.d/evdi.conf"
  "$ETC/udev/rules.d/99-drm-stable-names.rules"
  "$ETC/systemd/system/displaylink.service.d/early.conf"
)

remove_env_block() {
  earlier_setup || return 0
  edit_env_block "$ENV_FILE"
}

# By name, including those earlier releases wrote; anything else in the folder stays.
remove_state_files() {
  local name
  for name in pending-relogin notified-dock kept-files setup-files setup-files.tmp installed-packages added-packages confirmed-packages; do
    rm -f -- "${STATE_DIR:?}/${name:?}" || return 1
  done
  rmdir -- "$STATE_DIR" 2>/dev/null || true
}

there() { [[ -e $1 || -L $1 ]]; }

# What setup, or an earlier release, may have left. Only printed.
print_remaining() {
  local file left found=()
  for file in "${SETUP_FILES[@]}"; do
    if there "$file"; then found+=("$file"); fi
  done
  if ((${#found[@]})); then
    echo
    echo "These setup files exist. Check each one; setup may not have written it. To remove one:"
    for file in "${found[@]}"; do printf '  sudo rm %q\n' "$file"; done
    echo "Then: sudo udevadm control --reload && sudo udevadm trigger --subsystem-match=drm && sudo systemctl daemon-reload"
  fi

  # Only .omadl-orig predates setup. The other copies may be setup's own settings (or yours), so no
  # command here puts one of them back into effect.
  found=()
  local others=()
  for file in "${SETUP_FILES[@]}"; do
    if there "$file.omadl-orig"; then found+=("$(printf 'sudo mv -i %q %q' "$file.omadl-orig" "$file")"); fi
    for left in "$file".omadl-old.* "$file".omadl-new "$file".bak.*; do
      if there "$left"; then others+=("$left"); fi
    done
  done
  if ((${#found[@]})); then
    echo
    echo "An earlier release kept the file that was there before setup. Check each one before restoring it,"
    echo "after removing the file above:"
    printf '  %s\n' "${found[@]}"
  fi
  if ((${#others[@]})); then
    echo
    echo "Other copies are beside those files. Look at each one, and remove it with sudo rm if unwanted:"
    printf '  %q\n' "${others[@]}"
  fi

  if there "$(legacy_hook)"; then
    echo
    echo "An older release's update hook is still there. Unless you want it:"
    printf '  rm %q\n' "$(legacy_hook)"
  fi

  if pacman -Q displaylink >/dev/null 2>&1; then
    echo
    echo "The driver is still installed. If nothing else needs it, remove it after the files above"
    echo "(otherwise loading evdi fails at boot):"
    echo "  sudo systemctl disable --now displaylink.service"
    echo "  omarchy pkg drop displaylink evdi-dkms"
  fi
}

cat <<'TXT'
OmaDisplayLink uninstall

This will, in order:
  - remove the OmaDisplayLink block from your Hyprland environment file (a backup is kept)
  - remove the plugin's own state files

Nothing needs your password. System files, the driver and its service are not touched: what is there
is listed at the end, with the commands to remove it. Your monitor layout (monitors.lua) is left alone.
TXT
echo
if ! ask "Remove OmaDisplayLink's settings from your files?"; then
  echo "Cancelled. Nothing was changed."
  exit 130
fi

steps_begin 2

step "Hyprland environment" "Removes the OmaDisplayLink block from $ENV_FILE and keeps a backup."
run_step "remove the block" remove_env_block || stop_flow

step "Plugin state" "Removes the files the plugin keeps in $STATE_DIR."
run_step "remove the state files" remove_state_files || stop_flow

echo
if ((PREVIEW)); then
  echo "Preview only: nothing was changed. This is what would be left:"
else
  echo "Done. Your monitors.lua still lists the dock screens; remove those lines if you do not want them."
  echo "Log out and back in to finish."
fi
print_remaining
