#!/usr/bin/env bash
# Tests that setup writes a system file only where there is none, that the env block is only appended, and
# that uninstall changes no file of the user's, in a temporary HOME, state and /etc. sudo is stubbed: nothing is privileged.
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

# The env block: appended where there is none, otherwise nothing is written.
env=$(env_file)
printf '# BEGIN OmaDisplayLink\nnew\n# END OmaDisplayLink\n' >"$work/block"
append() { KEPT=() MERGE=""; append_env_block "$env" "$work/block" >/dev/null 2>&1; }
same() { cmp -s "$1" "$2" && echo yes || echo no; }


append
check "an absent env file is created with the block" "0 yes" "$? $(same "$env" "$work/block")"
append
check "an identical block: nothing written, nothing to say" "yes 0" "$(same "$env" "$work/block") ${#KEPT[@]}"

printf 'mine' >"$work/dotfile"
chmod 640 "$work/dotfile"
rm -f -- "${env:?}"
ln -s "$work/dotfile" "$env"
inode=$(stat -c %i "$work/dotfile")
append
check "appended after a last line without a newline" "$(printf 'mine\n\n%s' "$(cat "$work/block")")" "$(cat "$env")"
check "the env symlink, inode and mode stay" "$work/dotfile $inode 640" "$(readlink "$env") $(stat -c '%i %a' "$work/dotfile")"

for begin in 'OmaDisplayLink' 'omarchy-setup displaylink'; do
  printf 'before\n# BEGIN %s\nexport X=1\n# END %s\nafter' "$begin" "$begin" >"$work/dotfile"
  cp "$work/dotfile" "$work/original"
  append
  check "a differing $begin block stays byte for byte and is listed" "yes 1" "$(same "$work/dotfile" "$work/original") ${#KEPT[@]}"
  check "and what setup would write is kept to show again" 1 "$(grep -c '^    # BEGIN OmaDisplayLink$' <<<"$MERGE")"
done
printf '# BEGIN OmaDisplayLink\nkeep\n' >"$work/dotfile"
cp "$work/dotfile" "$work/original"
append
check "BEGIN without END: nothing written" "yes 1" "$(same "$work/dotfile" "$work/original") ${#KEPT[@]}"

# Anything that is not a regular file or a link to one is left alone and listed, and nothing blocks on it.
rm -f -- "${env:?}"
ln -s "$work/nowhere" "$env"
timeout 5 bash -c 'source "$1"; append_env_block "$2" "$3"' _ "$repo/scripts/lib.sh" "$env" "$work/block" >/dev/null 2>&1
check "a dangling env symlink stays, its target is not created, and it is listed" "0 $work/nowhere no" \
  "$? $(readlink "$env") $([[ -e $work/nowhere ]] && echo yes || echo no)"
append
check "(listed)" 1 "${#KEPT[@]}"

rm -f -- "${env:?}"
mkfifo "$env"
timeout 5 bash -c 'source "$1"; append_env_block "$2" "$3"' _ "$repo/scripts/lib.sh" "$env" "$work/block" >/dev/null 2>&1
check "a FIFO as the env file returns at once" 0 $?
timeout 5 bash -c 'source "$1"; earlier_setup || :' _ "$repo/scripts/lib.sh"
check "earlier_setup does not block on a FIFO" 0 $?
append
check "(listed)" "$env" "${KEPT[*]}"
rm -f -- "${env:?}"

mkdir "$env"
append
check "a folder as the env file is left alone and listed" "0 1" "$? ${#KEPT[@]}"
rmdir "$env"

# An env file that cannot be written is left alone and listed (root ignores permissions, so skipped there).
if ((EUID != 0)); then
  printf 'mine\n' >"$work/ro"
  chmod 444 "$work/ro"
  ln -s "$work/ro" "$env"
  append
  check "a read-only env file stays as it is and is listed" "0 mine 1" "$? $(cat "$work/ro") ${#KEPT[@]}"
  rm -f -- "${env:?}"
  chmod 644 "$work/ro"
fi

# A link that appears after the check is not followed (the create is exclusive).
mkdir() { command mkdir "$@" && ln -s "$work/nowhere" "$env"; }
append
rc=$?
unset -f mkdir
check "a link planted after the check is not followed: fails, target not created" "1 no" "$rc $([[ -e $work/nowhere ]] && echo yes || echo no)"
rm -f -- "${env:?}"

# A real failure still fails: the folder for the file cannot be made.
env_ok=$env
touch "$work/notafolder"
env=$work/notafolder/uwsm/env-hyprland
append
check "a failed append fails" 1 $?
env=$env_ok
ln -s "$work/dotfile" "$env"

# State files (the status the bar shows, markers): written in place; a link or a FIFO is refused, not followed.
st=$work/cache/status
mkdir -p "$work/cache"
printf 'ok\nfine\n' | write_state "$st"
inode=$(stat -c %i "$st")
printf 'attention\nbad\n' | write_state "$st"
check "state: created, then rewritten in place" "attention bad $inode" "$(head -n1 "$st") $(sed -n 2p "$st") $(stat -c %i "$st")"
rm -f -- "$st"
ln -s "$work/nowhere" "$st"
printf 'x\n' | write_state "$st" 2>/dev/null
check "state: a dangling link is refused, target not created" "1 no" "$? $([[ -e $work/nowhere ]] && echo yes || echo no)"
rm -f -- "$st"
ln -s "$work/dotfile" "$st"
cp "$work/dotfile" "$work/original"
printf 'x\n' | write_state "$st" 2>/dev/null
check "state: a link to a file is refused too, the file stays" "1 yes" "$? $(same "$work/dotfile" "$work/original")"
rm -f -- "$st"
mkfifo "$st"
printf 'x\n' | timeout 5 bash -c 'source "$1"; write_state "$2"' _ "$repo/scripts/lib.sh" "$st" 2>/dev/null
check "state: a FIFO is refused at once" 1 $?
rm -f -- "$st"

# Uninstall: a setup file, one of each leftover, the user's files, state files and the old hook.
mkdir -p "$OMADL_ETC/modprobe.d" "$XDG_STATE_HOME/OmaDisplayLink" "$XDG_CONFIG_HOME/hypr" "$(dirname "$(legacy_hook)")"
touch "$OMADL_ETC/modprobe.d/evdi.conf"{,.omadl-orig,.omadl-old.1,.omadl-new,.bak.1}
touch "$XDG_STATE_HOME/OmaDisplayLink/"{setup-files,to-merge,mine} "$(legacy_hook)"
printf '%s\n' '-- Added by OmaDisplayLink displaylink-configure.sh' 'hl.monitor({ output = "DVI-I-1" })' >"$(monitors_file)"
snapshot() { find "$OMADL_ETC" "$XDG_CONFIG_HOME" -printf '%p %y %i %s %m %T@\n' | sort; cat "$env" "$(monitors_file)"; }
before=$(snapshot)
"$repo/scripts/displaylink-uninstall.sh" --preview >/dev/null
check "preview succeeds and changes nothing" "0 yes" "$? $([[ $(snapshot) == "$before" && -e $XDG_STATE_HOME/OmaDisplayLink/setup-files ]] && echo yes)"
out=$("$repo/scripts/displaylink-uninstall.sh")
check "uninstall succeeds" 0 $?
check "uninstall changes no user or /etc file" "$before" "$(snapshot)"
check "and uses no sudo" no "$([[ -e $work/sudo-calls ]] && echo yes || echo no)"
check "it says what to delete by hand" 2 "$(grep -cE "^Delete the (block|hl.monitor lines) " <<<"$out")"
check "only the plugin's state files go" mine "$(ls "$XDG_STATE_HOME/OmaDisplayLink")"
check "commands: remove the setup file, restore only .omadl-orig" 2 "$(grep -cE '^  sudo (rm|mv -i) ' <<<"$out")"
check "the other copies are listed without a command" 3 "$(grep -cE '^  /.*evdi\.conf\.(omadl-old\.1|omadl-new|bak\.1)$' <<<"$out")"
check "the old hook stays and is named" yes "$([[ -e $(legacy_hook) ]] && grep -qF "rm $(legacy_hook)" <<<"$out" && echo yes)"

# A FIFO as monitors.lua must not block uninstall.
rm -f -- "$(monitors_file)"
mkfifo "$(monitors_file)"
timeout 5 "$repo/scripts/displaylink-uninstall.sh" >/dev/null
check "uninstall does not block on a FIFO monitors.lua" 0 $?
rm -f -- "$(monitors_file)"

printf 'mine\n' >"$work/dotfile"
: >"$(monitors_file)"
out=$("$repo/scripts/displaylink-uninstall.sh")
check "nothing of ours in the user's files: nothing to delete there" 0 "$(grep -cE "^Delete the " <<<"$out")"

"$repo/scripts/displaylink-aquamarine-patch.sh" --remove-hook 2>/dev/null
check "the old hook's script removes nothing" "0 yes" "$? $([[ -e $(legacy_hook) ]] && echo yes)"

exit $((fails > 0))
