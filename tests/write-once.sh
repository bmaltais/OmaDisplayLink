#!/usr/bin/env bash
# Tests that setup writes a system file only where there is none, that uninstall deletes nothing there,
# and the env block edits, in a temporary HOME, state and /etc. sudo is stubbed: nothing is privileged.
set -uo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work=$(realpath "$(mktemp -d)")
trap 'rm -rf "${work:?}"' EXIT
fails=0
export HOME=$work/home XDG_STATE_HOME=$work/state XDG_CONFIG_HOME=$work/home/.config
export OMADL_ETC=$work/etc
mkdir -p "$work/bin" "$XDG_CONFIG_HOME/uwsm" "$OMADL_ETC"
# For the scripts run below: a sudo call is recorded, the driver looks installed, questions are answered yes.
printf '#!/bin/sh\necho "$@" >>"%s/sudo-calls"\n' "$work" >"$work/bin/sudo"
printf '#!/bin/sh\nexit 0\n' >"$work/bin/pacman"
printf '#!/bin/sh\nexit 0\n' >"$work/bin/gum"
chmod +x "$work/bin/"*
export PATH="$work/bin:$PATH"
# shellcheck source=../scripts/lib.sh
source "$repo/scripts/lib.sh"
set +e
sudo() { "$@"; }

check() { # name expected actual
  if [[ $2 == "$3" ]]; then
    echo "ok   $1"
  else
    echo "FAIL $1: expected [$2], got [$3]"
    fails=$((fails + 1))
  fi
}
put() { CREATED=() KEPT=(); put_new "$work/template" "$1" 2>/dev/null; }
echo ours >"$work/template"

dir=$OMADL_ETC/new/service.d
umask 077
put "$dir/early.conf"
rc=$?
umask 022
check "an absent file is written" "0 1 ours" "$rc ${#CREATED[@]} $(cat "$dir/early.conf")"
check "file and new folders are 644 and 755 whatever the umask" "644 755 755" "$(stat -c %a "$dir/early.conf" "$dir" "$OMADL_ETC/new" | xargs)"
check "no temporary file is left" early.conf "$(ls -A "$dir")"

put "$dir/early.conf"
check "an identical file: nothing to say" "0 0" "${#CREATED[@]} ${#KEPT[@]}"

echo admin >"$dir/early.conf"
put "$dir/early.conf"
check "a differing file stays and is listed" "admin 1" "$(cat "$dir/early.conf") ${#KEPT[@]}"

ln -s service.d "$OMADL_ETC/new/linked"
put "$OMADL_ETC/new/linked/other.conf"
check "nothing is written through a symlinked folder" "1 early.conf" "${#KEPT[@]} $(ls -A "$dir")"

ln -s "$work/nowhere" "$dir/dangling.conf"
put "$dir/dangling.conf"
check "a dangling symlink stays, and its target is not created" "1 $work/nowhere no" \
  "${#KEPT[@]} $(readlink "$dir/dangling.conf") $([[ -e $work/nowhere ]] && echo yes || echo no)"

sudo() { [[ $1 != cp ]] && "$@"; }
put "$dir/failing.conf"
check "a real failure fails, leaving nothing behind" "1 dangling.conf early.conf" "$? $(ls -A "$dir" | paste -sd" ")"
sudo() { "$@"; }

# Uninstall: a setup file, one of each leftover, the env block behind a symlink, state files and the old hook.
mkdir -p "$OMADL_ETC/modprobe.d" "$XDG_STATE_HOME/OmaDisplayLink" "$(dirname "$(legacy_hook)")"
touch "$OMADL_ETC/modprobe.d/evdi.conf"{,.omadl-orig,.omadl-old.1,.omadl-new,.bak.1}
touch "$XDG_STATE_HOME/OmaDisplayLink/"{setup-files,mine} "$(legacy_hook)"
env=$(env_file)
printf 'before\n\n# BEGIN OmaDisplayLink\nexport X=1\n# END OmaDisplayLink\nafter\n' >"$work/dotfile"
cp "$work/dotfile" "$work/original"
chmod 640 "$work/dotfile"
ln -s "$work/dotfile" "$env"
snapshot() { find "$OMADL_ETC" -printf '%p %y %s %m\n' | sort; }
etc_before=$(snapshot)
"$repo/scripts/displaylink-uninstall.sh" --preview >/dev/null
check "preview changes nothing" yes "$(cmp -s "$work/dotfile" "$work/original" && [[ -e $XDG_STATE_HOME/OmaDisplayLink/setup-files ]] && echo yes)"
out=$("$repo/scripts/displaylink-uninstall.sh")
check "uninstall succeeds" 0 $?
check "uninstall deletes nothing under /etc" "$etc_before" "$(snapshot)"
check "and uses no sudo" no "$([[ -e $work/sudo-calls ]] && echo yes || echo no)"
check "the block is removed" "$(printf 'before\nafter')" "$(cat "$env")"
check "the env symlink and the mode stay" "$work/dotfile 640" "$(readlink "$env") $(stat -c %a "$work/dotfile")"
backups=("$env".bak.*)
check "the backup holds the old file, and is named" yes "$(cmp -s "${backups[0]}" "$work/original" && grep -qF "${backups[0]}" <<<"$out" && echo yes)"
check "only the plugin's state files go" mine "$(ls "$XDG_STATE_HOME/OmaDisplayLink")"
check "commands: remove the setup file, restore only .omadl-orig" 2 "$(grep -cE '^  sudo (rm|mv -i) ' <<<"$out")"
check "the other copies are listed without a command" 3 "$(grep -cE '^  /.*evdi\.conf\.(omadl-old\.1|omadl-new|bak\.1)$' <<<"$out")"
check "the old hook stays and is named" yes "$([[ -e $(legacy_hook) ]] && grep -qF "rm $(legacy_hook)" <<<"$out" && echo yes)"

for b in "${backups[@]}"; do rm -f -- "${b:?}"; done
printf '# BEGIN OmaDisplayLink\nkeep\n' >"$work/dotfile"
cp "$work/dotfile" "$work/original"
edit_env_block "$env" >/dev/null 2>&1
check "BEGIN without END fails" 1 $?
check "and changes nothing" "yes no" "$(cmp -s "$work/dotfile" "$work/original" && echo yes) $(compgen -G "$env.bak.*" >/dev/null && echo yes || echo no)"

printf '# BEGIN OmaDisplayLink\nnew\n# END OmaDisplayLink\n' >"$work/block"
printf 'mine' >"$work/dotfile"
edit_env_block "$env" "$work/block" >/dev/null
edit_env_block "$env" "$work/block" >/dev/null
check "the block is appended once, then replaced in place" "$(printf 'mine\n\n# BEGIN OmaDisplayLink\nnew\n# END OmaDisplayLink')" "$(cat "$env")"

"$repo/scripts/displaylink-aquamarine-patch.sh" --remove-hook 2>/dev/null
check "the old hook's script removes nothing" "0 yes" "$? $([[ -e $(legacy_hook) ]] && echo yes)"

exit $((fails > 0))
