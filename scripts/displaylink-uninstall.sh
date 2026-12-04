#!/usr/bin/env bash
# Undo displaylink-install.sh and displaylink-configure.sh.
#
# Usage: displaylink-uninstall.sh [--preview]
#   --preview   say what each step would do and change nothing
#
# Your monitors.lua is not touched: layout lines belong to you (or to a monitor tool).
# Testing override: OMADL_ETC (default /etc).
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"
# shellcheck source=steps.sh
source "$SCRIPT_DIR/steps.sh"

ETC="${OMADL_ETC:-/etc}"
ROOT="$(repo_root)"
ENV_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/uwsm/env-hyprland"
STATE_DIR="$(state_dir)"
mapfile -t DROP < <(packages_to_drop)
DROP_TEXT="${DROP[*]}"
DROP_TEXT="${DROP_TEXT// / and }"
OURS_DRIVER=0
[[ " ${DROP[*]} " == *" displaylink "* ]] && OURS_DRIVER=1

case "${1:-}" in
  --preview) PREVIEW=1 ;;
  "") ;;
  *) echo "Unknown option: $1" >&2; exit 2 ;;
esac

# Only early.conf is ours: other drop-ins in the directory are the administrator's and stay.
remove_drop_in() {
  local dir="$ETC/systemd/system/displaylink.service.d"
  remove_setup_file "$dir/early.conf" "$ROOT/config/displaylink/displaylink-early.conf" || return 1
  remove_setup_dir "$dir"
}

remove_env_block() {
  [[ -f $ENV_FILE ]] || return 0
  grep -qE 'BEGIN (OmaDisplayLink|omarchy-setup displaylink)' "$ENV_FILE" || return 0
  cp "$ENV_FILE" "$ENV_FILE.bak.$(date +%s)"
  python3 - "$ENV_FILE" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
for name in ("OmaDisplayLink", "omarchy-setup displaylink"):
    start, end = f"# BEGIN {name}", f"# END {name}"
    i = text.find(start)
    j = text.find(end, i)
    if i != -1 and j != -1:
        text = (text[:i].rstrip("\n") + "\n" + text[j + len(end):].lstrip("\n")).lstrip("\n")
        break
path.write_text(text)
PY
}

remove_setup_files() {
  local conf="$ROOT/config/displaylink"
  remove_setup_file "$ETC/modprobe.d/evdi.conf" "$conf/evdi.conf" &&
    remove_setup_file "$ETC/modules-load.d/evdi.conf" "$conf/evdi-modules-load.conf" &&
    remove_setup_file "$ETC/udev/rules.d/99-drm-stable-names.rules"
}

# Earlier releases installed an update hook; the plugin's status check also removes it.
HOOK="$(legacy_hook)"
HAS_HOOK=0
[[ -e $HOOK ]] && HAS_HOOK=1

cat <<'TXT'
OmaDisplayLink uninstall

This will, in order:
  - remove the systemd drop-in, and stop the DisplayLink service if setup installed the driver
  - remove the evdi module settings and the stable GPU names (udev rule)
    (only files setup wrote and nobody changed since; anything else is kept and named)
  - remove the OmaDisplayLink block from your Hyprland environment file (a backup is kept)
  - remove the old update hook, if an earlier release installed it and you did not edit it
  - remove displaylink and evdi-dkms, each only if setup installed it

Your monitor layout (monitors.lua) is left alone. DisplayLink screens go dark if the driver
is removed, and the change is complete after you log out and back in.
TXT
echo
if ! ask "Remove DisplayLink from this machine?"; then
  echo "Cancelled. Nothing was changed."
  exit 130
fi
((PREVIEW)) || need_sudo
# A 0.2.3 setup left no record, only the env block removed below: write the list down, so that a run after a
# failed package removal still knows what is setup's.
if ((!PREVIEW && ${#DROP[@]})); then record_installed "${DROP[@]}"; fi

TOTAL=$((5 + HAS_HOOK))
steps_begin "$TOTAL"

step "Snapshot" "A system snapshot lets you roll back if something goes wrong."
if ((PREVIEW)); then
  step_would "offer to run: omarchy snapshot create"
elif gum confirm "Take a system snapshot first? (recommended)"; then
  omarchy snapshot create || step_skip "snapshot failed; continuing"
else
  step_skip "skipped"
fi

step "Stop the service" "Removes setup's early-start drop-in (other drop-ins stay), and stops the service if the driver is setup's."
if ((OURS_DRIVER)); then
  run_step "stop and disable displaylink.service" sudo systemctl disable --now displaylink.service || step_skip "the service was not there"
else
  step_skip "setup did not install the driver, so displaylink.service stays as it is"
fi
run_step "remove the systemd drop-in" remove_drop_in || stop_flow
run_step "reload systemd" sudo systemctl daemon-reload || stop_flow

step "Remove the setup files" "Removes the evdi module settings and the stable GPU names."
run_step "remove modprobe, modules-load and udev files" remove_setup_files || stop_flow
run_step "reload udev rules" sudo udevadm control --reload || stop_flow

step "Hyprland environment" "Removes the OmaDisplayLink block from $ENV_FILE and keeps a backup."
run_step "remove the block" remove_env_block || stop_flow

if ((HAS_HOOK)); then
  if legacy_hook_unmodified; then
    step "Old update hook" "Removes the hook an earlier release installed."
    run_step "remove the hook" remove_legacy_hook || stop_flow
  else
    step "Old update hook" "The hook differs from what a release wrote here (edited, or from another checkout), so it stays."
    step_skip "kept $HOOK (to remove it: $ROOT/scripts/displaylink-aquamarine-patch.sh --remove-hook)"
  fi
fi

if ((${#DROP[@]} == 0)); then
  step "Remove the packages" "Setup did not install displaylink or evdi-dkms, so uninstall leaves them."
  step_skip "nothing to remove"
else
  step "Remove the packages" "Removes $DROP_TEXT, which setup installed (the evdi kernel module stays loaded until you reboot)."
  run_step "remove $DROP_TEXT" omarchy pkg drop "${DROP[@]}" || stop_flow
fi

echo
if ((PREVIEW)); then
  echo "Preview only: nothing was changed."
else
  # The setup-files record stays: it says which files are no longer ours.
  [[ ! -d $STATE_DIR ]] || find "$STATE_DIR" -mindepth 1 ! -name setup-files -delete
  echo "Done. Your monitors.lua still lists the dock screens; remove those lines if you do not want them."
  echo "Log out and back in to finish."
fi
