#!/usr/bin/env bash
# Remove the plugin's own state files, and say what is left in your files and on the system.
#
# Usage: displaylink-uninstall.sh [--preview]
#   --preview   say what each step would do and change nothing
#
# No sudo, and no file of yours is edited. Your Hyprland files, system files, the driver packages and the
# service are only listed, with what to delete or run: nothing can prove they are still what setup wrote.
# Testing override: OMADL_ETC (default /etc).
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"
# shellcheck source=steps.sh
source "$SCRIPT_DIR/steps.sh"

ETC="${OMADL_ETC:-/etc}"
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

# By name, including those earlier releases wrote; anything else in the folder stays.
remove_state_files() {
  local name
  for name in pending-relogin notified-dock to-merge kept-files setup-files setup-files.tmp installed-packages added-packages confirmed-packages; do
    rm -f -- "${STATE_DIR:?}/${name:?}" || return 1
  done
  rmdir -- "$STATE_DIR" 2>/dev/null || true
}

there() { [[ -e $1 || -L $1 ]]; }

# What setup, or an earlier release, may have left. Only printed.
print_remaining() {
  local file left found=() monitors
  monitors="$(monitors_file)"
  if earlier_setup; then
    echo
    echo "Delete the block from the '# BEGIN' line to the '# END' line (OmaDisplayLink or omarchy-setup displaylink)"
    echo "in $(env_file), then log out and back in."
  fi
  if [[ -f $monitors ]] && grep -qsE '^[[:space:]]*-- Added by (OmaDisplayLink|omarchy-setup displaylink)' "$monitors"; then
    echo
    echo "Delete the hl.monitor lines under '-- Added by ...' in $monitors,"
    echo "unless you want to keep them."
  fi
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

This will:
  - remove the plugin's own state files

Nothing needs your password, and none of your files is edited. What is left in your Hyprland files,
system files, the driver and its service is listed at the end, with what to delete or run.
TXT
echo
if ! ask "Remove the plugin's state files and list what is left?"; then
  echo "Cancelled. Nothing was changed."
  exit 130
fi

steps_begin 1

step "Plugin state" "Removes the files the plugin keeps in $STATE_DIR."
run_step "remove the state files" remove_state_files || stop_flow

echo
if ((PREVIEW)); then
  echo "Preview only: nothing was changed. This is what would be left:"
else
  echo "Done. None of your files was changed."
fi
print_remaining
