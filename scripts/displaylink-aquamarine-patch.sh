#!/usr/bin/env bash
# Compatibility stub: removes nothing, whatever the arguments; --remove-hook prints the command to do it. Earlier releases installed an Omarchy update
# hook that runs this script (`--ensure`) and notifies loudly when it is missing. The patch is gone
# (Aquamarine 0.16.0 carries the fix); the hook is yours to remove (see docs/displaylink.md, Undo).
if [[ ${1:-} == --remove-hook ]]; then
  echo "Nothing was removed. To remove the old update hook yourself:" >&2
  echo '  rm ~/.config/omarchy/hooks/post-update.d/displaylink-aquamarine.hook' >&2
fi
exit 0
