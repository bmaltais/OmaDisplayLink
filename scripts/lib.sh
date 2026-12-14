# shellcheck shell=bash
# Shared helpers for OmaDisplayLink scripts.

set -euo pipefail

repo_root() {
  local src="${BASH_SOURCE[1]:-${BASH_SOURCE[0]}}"
  local here
  here="$(cd "$(dirname "$src")" && pwd)"
  git -C "$here" rev-parse --show-toplevel 2>/dev/null || realpath "$here/.."
}

state_dir() { echo "${XDG_STATE_HOME:-$HOME/.local/state}/OmaDisplayLink"; }

# The env block is what configure writes outside /etc, so it says an earlier setup ran here.
env_file() { echo "${XDG_CONFIG_HOME:-$HOME/.config}/uwsm/env-hyprland"; }
monitors_file() { echo "${XDG_CONFIG_HOME:-$HOME/.config}/hypr/monitors.lua"; }
# Something is at PATH that is not a regular file or a link to one (a dangling link, a folder, a FIFO).
# A user file in that state is neither read nor written: a FIFO would block the reader.
odd_target() { [[ -e $1 || -L $1 ]] && [[ ! -f $1 ]]; }
# write_state FILE: stdin becomes the plugin's own state FILE, in place (the bar watches the file). Refuses a link
# or anything that is not a plain file, so a stray link is not followed and a FIFO does not block the write.
write_state() {
  if [[ -L $1 ]] || [[ -e $1 && ! -f $1 ]]; then
    echo "Not writing $1: it is a link or not a regular file." >&2
    return 1
  fi
  # An absent file is created with O_EXCL, which follows no link that appeared since the check.
  if [[ -e $1 ]]; then cat >"$1"; else (set -o noclobber && cat >"$1"); fi
}
earlier_setup() {
  local file
  file="$(env_file)"
  [[ -f $file ]] && grep -qsE '^# BEGIN (OmaDisplayLink|omarchy-setup displaylink)' "$file"
}

need_cmd() {
  local c
  for c in "$@"; do
    command -v "$c" >/dev/null 2>&1 || {
      echo "Missing command: $c" >&2
      return 1
    }
  done
}

need_sudo() {
  if ! sudo -n true 2>/dev/null; then
    echo "This step needs sudo in a visible terminal." >&2
  fi
}

# put_new SRC DEST: write DEST (root's, 644) only if nothing is there. A file that is there is never
# replaced or removed. Appends DEST to CREATED when written, or to KEPT when something else is in the way.
CREATED=()
KEPT=()
# What is left for the user to merge by hand; configure saves it for setup's last step to show again.
MERGE=""

# leave_alone DEST WHY FILE: DEST stays as it is; print what setup would have written (FILE's contents).
leave_alone() {
  local text
  text="Left $1 alone: $2. Setup would have written:"$'\n'"$(sed 's/^/    /' "$3")"
  KEPT+=("$1")
  MERGE+="$text"$'\n'
  echo "$text" >&2
}

put_new() {
  local src="$1" dest="$2" dir stage tmp why="" rc=0
  dir="$(dirname -- "$dest")"
  # Root cannot read some user-owned trees (FUSE mounts), so the source is staged in /tmp.
  stage="$(mktemp)" && cp -- "$src" "$stage" || return 1
  if [[ $(realpath -ms -- "$dir") != "$(realpath -m -- "$dir")" ]]; then
    why="it is reached through a symlinked folder"
  elif [[ -e $dest || -L $dest ]]; then
    if [[ ! -f $dest || -L $dest ]] || ! cmp -s "$stage" "$dest"; then
      why="something else is already there"
    fi
  else
    # The umask is set as root, so new folders are 755 whatever the caller's is. The temporary name must
    # not end in .conf or .rules, which would make it live.
    sudo sh -c 'umask 022; exec mkdir -p -- "$1"' sh "$dir" &&
      tmp="$(sudo mktemp -p "$dir" ".${dest##*/}.XXXXXX")" || { rm -f -- "${stage:?}"; return 1; }
    # ln fails if anything is at DEST, and follows nothing there.
    if sudo cp -- "$stage" "$tmp" && sudo chmod 644 "$tmp" && sudo ln -T -- "$tmp" "$dest"; then
      CREATED+=("$dest")
    elif [[ -e $dest || -L $dest ]]; then
      why="something appeared there meanwhile"
    else
      rc=1
    fi
    sudo rm -f -- "${tmp:?}" || rc=1
  fi
  [[ -z $why ]] || leave_alone "$dest" "$why" "$stage"
  rm -f -- "${stage:?}"
  return "$rc"
}

# append_env_block FILE BLOCK: append the contents of BLOCK to FILE, creating it if absent, unless FILE
# already has a marked block. Appending keeps the file's inode, ACL and any symlink. FILE is never
# rewritten: a block that differs is left for the user to merge. Anything that is not a regular file
# or a link to one, or is not writable, is left alone and listed.
append_env_block() {
  local file="$1" block current sep=""
  block="$(cat -- "$2")" || return 1
  if odd_target "$file"; then
    leave_alone "$file" "it is not a regular file, or a link to one" "$2"
    return 0
  fi
  if [[ -e $file && ! -w $file ]]; then
    leave_alone "$file" "it is not writable" "$2"
    return 0
  fi
  if grep -qsE '^# BEGIN (OmaDisplayLink|omarchy-setup displaylink)' "$file"; then
    current="$(sed -nE '/^# BEGIN (OmaDisplayLink|omarchy-setup displaylink)/,/^# END (OmaDisplayLink|omarchy-setup displaylink)/p' "$file")"
    [[ $current == "$block" ]] || leave_alone "$file" "it already has a block that differs" "$2"
    return 0
  fi
  if [[ -s $file ]]; then
    sep=$'\n'
    # The last line may have no newline; the block must not be glued to it.
    [[ -z $(tail -c1 -- "$file") ]] || sep=$'\n\n'
  fi
  # noclobber creates with O_EXCL, which follows no link that appeared since the check above.
  mkdir -p -- "$(dirname -- "$file")" || return 1
  [[ -e $file ]] || (set -o noclobber && : >"$file") || return 1
  printf '%s%s\n' "$sep" "$block" >>"$file" || return 1
  echo "Added the OmaDisplayLink block to $file"
}

# The update hook releases before 0.2.0 installed. Nothing removes it: uninstall and the docs name it.
legacy_hook() { echo "$HOME/.config/omarchy/hooks/post-update.d/displaylink-aquamarine.hook"; }

# Vendor of the PCI GPU that currently owns a connected connector, else first VGA.
primary_gpu_pci() {
  local conn pci
  for conn in /sys/class/drm/card*-*; do
    [[ -f "$conn/status" ]] || continue
    [[ "$(cat "$conn/status")" == connected ]] || continue
    pci="$(readlink -f "$conn" | grep -oE '[0-9a-f]{4}:[0-9a-f]{2}:[0-9a-f]{2}\.[0-9]' | tail -1 || true)"
    if [[ -n "${pci:-}" ]]; then
      echo "$pci"
      return 0
    fi
  done
  lspci -Dnnd ::03xx 2>/dev/null | awk '{print $1; exit}'
}

gpu_vendor_from_pci() {
  local pci="$1" vendor
  vendor="$(cat /sys/bus/pci/devices/$pci/vendor 2>/dev/null || true)"
  case "$vendor" in
    0x10de) echo nvidia ;;
    0x1002) echo amd ;;
    0x8086) echo intel ;;
    *) echo gpu ;;
  esac
}

sanitize_text() {
  local host user
  host="$(hostname 2>/dev/null || true)"
  user="${USER:-}"
  sed -E \
    -e "s/${host:-__nohost__}/<hostname>/g" \
    -e "s/${user:-__nouser__}/<user>/g" \
    -e 's#/home/[^/]+#/home/<user>#g' \
    -e 's/\b([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}\b/<mac>/g' \
    -e 's/\bserial: .*/serial: <redacted>/' \
    -e 's/\bSerialNumber: .*/SerialNumber: <redacted>/'
}
