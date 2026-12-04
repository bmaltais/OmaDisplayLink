#!/usr/bin/env bash
# Compatibility stub. Earlier releases installed an Omarchy update hook that runs this script
# (`displaylink-aquamarine-patch.sh --ensure`) and notifies loudly when it is missing. The patch is gone
# (Aquamarine 0.16.0 carries the fix), so this removes that hook, unless the user edited it (--remove-hook removes it regardless), and exits quietly; the
# plugin's status check removes the hook too, but an old hook can fire first. Nothing else calls this.
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
if [[ ${1:-} == --remove-hook ]]; then
  rm -f "$(legacy_hook)" # asked for by name (the old hook's own notification says to): edited or not
else
  remove_legacy_hook
fi
exit 0
