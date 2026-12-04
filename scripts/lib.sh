# shellcheck shell=bash
# Shared helpers for OmaDisplayLink scripts.

set -euo pipefail

repo_root() {
  local src="${BASH_SOURCE[1]:-${BASH_SOURCE[0]}}"
  local here
  here="$(cd "$(dirname "$src")" && pwd)"
  git -C "$here" rev-parse --show-toplevel 2>/dev/null || realpath "$here/.."
}

# Setup lists here the packages it is seen to have installed, so uninstall removes only those. Records of 0.2.7
# and older (added-packages, installed-packages) were written before the install, so they prove nothing.
state_dir() { echo "${XDG_STATE_HOME:-$HOME/.local/state}/OmaDisplayLink"; }
installed_record() { echo "$(state_dir)/confirmed-packages"; }

# package_stamp PKG: pacman's log line for the latest installation or removal of PKG (an upgrade is neither), or
# nothing. A record line is "PKG STAMP", and stands only while that is still the latest: a package removed and
# installed again since, by anyone, is no longer setup's.
package_stamp() {
  grep -E "\[ALPM\] (installed|removed) $1 \(" "${OMADL_PACMAN_LOG:-/var/log/pacman.log}" 2>/dev/null | tail -n1 || true
}

# update_record add|forget PKG: without a log line there is no evidence, so nothing is added.
update_record() {
  local op="$1" pkg="$2" rec stamp
  rec="$(installed_record)"
  mkdir -p "$(dirname "$rec")"
  touch "$rec"
  awk -v p="$pkg" '$1 != p' "$rec" >"$rec.tmp"
  if [[ $op == add ]]; then
    stamp="$(package_stamp "$pkg")"
    [[ $stamp != *" installed $pkg "* ]] || echo "$pkg $stamp" >>"$rec.tmp"
  fi
  mv "$rec.tmp" "$rec"
}

# install_recorded PKG...: install them, and record those that were missing before and are there afterwards,
# also when the install fails part way. An interrupted run records nothing. A package already present is not
# setup's; a missing one loses any older claim first. pacman -Q also answers for a providing package.
install_recorded() {
  local pkg missing=() rc=0
  for pkg in "$@"; do
    pacman -Q "$pkg" >/dev/null 2>&1 || missing+=("$pkg")
  done
  for pkg in ${missing[@]+"${missing[@]}"}; do
    update_record forget "$pkg"
  done
  omarchy pkg aur add "$@" || rc=$?
  for pkg in ${missing[@]+"${missing[@]}"}; do
    if pacman -Q "$pkg" >/dev/null 2>&1; then update_record add "$pkg"; fi
  done
  return "$rc"
}

# packages_to_drop: only what the record shows setup installed and nobody has removed or installed since.
# evdi-dkms stays while a driver that is not setup's still needs it.
packages_to_drop() {
  local rec pkg stamp ours=()
  rec="$(installed_record)"
  [[ -f $rec ]] || return 0
  while read -r pkg stamp; do
    [[ $pkg == evdi-dkms || $pkg == displaylink ]] || continue
    if [[ -n $stamp && $(package_stamp "$pkg") == "$stamp" ]]; then ours+=("$pkg"); fi
  done <"$rec"
  if [[ " ${ours[*]} " != *" displaylink "* ]] && pacman -Q displaylink >/dev/null 2>&1; then
    return 0
  fi
  ((${#ours[@]} == 0)) || printf '%s\n' "${ours[@]}" | sort -u
}

# The env block is what configure writes outside /etc, so it says an earlier setup ran here.
earlier_setup() {
  grep -qsE 'BEGIN (OmaDisplayLink|omarchy-setup displaylink)' "${XDG_CONFIG_HOME:-$HOME/.config}/uwsm/env-hyprland"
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

# Ownership of the setup files: setup records the contents and access (mode, owner, ACL) of each file it writes,
# so a later setup or an uninstall can tell its own unmodified file from one that is, or has since become, the
# administrator's.
# Setup writes over nothing but its own unmodified file, and neither setup nor uninstall touches anything
# through a symlinked folder. Setup 0.2.4 and 0.2.5 did replace files that were already there, and kept each as
# DEST.omadl-orig: uninstall still puts those back.
files_record() { echo "$(state_dir)/setup-files"; }

file_sum() { sha256sum 2>/dev/null <"$1" | cut -d' ' -f1; }

# The owner and group a privileged install gives (tests override this).
setup_owner() { echo "0 0"; }

# access_sig PATH: mode, owner, group and ACL.
access_sig() { { stat -c '%a %u %g' -- "$1"; getfacl -cnpE -- "$1" || true; } 2>/dev/null | sha256sum | cut -d' ' -f1; }

# default_access PATH MODE: as setup leaves a new path: MODE, root's, and no extended ACL.
default_access() {
  [[ $(stat -c '%a %u %g' -- "$1" 2>/dev/null) == "$2 $(setup_owner)" ]] && [[ -z $(getfacl -cnps -- "$1" 2>/dev/null) ]]
}

# recorded_sum DEST: what setup recorded for DEST: "CONTENT:ACCESS" ("CONTENT" alone from 0.2.4), "-" once it
# is not ours, or empty when there is no record.
recorded_sum() {
  local rec
  rec="$(files_record)"
  [[ -f $rec ]] || return 0
  awk -v f="$1" 'substr($0, index($0, " ") + 1) == f { print $1 }' "$rec"
}

# unchanged_since DEST WAS: DEST is a regular file with the recorded contents and access.
unchanged_since() {
  local dest="$1" was="$2"
  [[ -f $dest && ! -L $dest && $(file_sum "$dest") == "${was%%:*}" ]] || return 1
  if [[ $was == *:* ]]; then
    [[ $(access_sig "$dest") == "${was#*:}" ]]
  else
    default_access "$dest" 644
  fi
}

# through_symlink PATH: a folder above PATH is a symlink; where it leads is the administrator's arrangement.
through_symlink() {
  local dir
  dir="$(dirname -- "$1")"
  [[ $(realpath -ms -- "$dir") != "$(realpath -m -- "$dir")" ]]
}

# The files the last configure left alone, so setup can name them again when it ends.
kept_files() { echo "$(state_dir)/kept-files"; }
note_kept() { mkdir -p "$(state_dir)"; echo "$1" >>"$(kept_files)"; }

record_ours() { record_file "$1" "$(file_sum "$1"):$(access_sig "$1")"; }

record_file() {
  local rec
  rec="$(files_record)"
  mkdir -p "$(dirname "$rec")"
  { [[ -f $rec ]] && awk -v f="$1" 'substr($0, index($0, " ") + 1) != f' "$rec"; echo "$2 $1"; } >"$rec.tmp"
  mv "$rec.tmp" "$rec"
}

# Root cannot read some user-owned trees (FUSE mounts such as a home-directory filesystem),
# so stage the file in /tmp before the privileged copy.
# A check followed by a write or removal leaves a gap for someone else's change. So setup's file is first renamed
# aside and the file actually moved is checked, and nothing is ever put at DEST over something else.

# set_aside DEST: rename DEST to a new inert name beside it, and print that name.
set_aside() {
  local aside
  aside="$1.omadl-old.$(date +%s%N)"
  sudo mv -T -- "$1" "$aside" || return 1
  echo "$aside"
}

# put_if_absent SRC DEST: move SRC to DEST. ln fails, in the same operation, if something is at DEST: then
# SRC stays where it is. Returns 1 for that, 2 when the move itself failed.
put_if_absent() {
  if sudo ln -PT -- "$1" "$2" 2>/dev/null; then
    sudo rm -f -- "$1" || return 2
  elif [[ -e $2 || -L $2 ]]; then
    return 1
  else
    return 2
  fi
}

# put_back ASIDE DEST: what was moved aside turned out not to be ours.
put_back() {
  local rc=0
  put_if_absent "$1" "$2" || rc=$?
  ((rc != 1)) || echo "  $2 changed again meanwhile; the earlier version is at $1" >&2
  ((rc != 2))
}

# leave_alone DEST SRC: tell that DEST is not setup's, and what setup would have written.
leave_alone() {
  record_file "$1" -
  note_kept "$1"
  echo "Left $1 as it is: setup did not write it, or it was changed since. Setup would have written:" >&2
  sed 's/^/    /' "$2" >&2
}

install_file() {
  local src="$1" dest="$2" mode="${3:-0644}" tmp was new aside="" rc=0
  if through_symlink "$dest"; then
    record_file "$dest" -
    note_kept "$dest"
    echo "Left $dest alone: it is reached through a symlinked folder. Setup would have written:" >&2
    sed 's/^/    /' "$src" >&2
    return 0
  fi
  tmp="$(mktemp)"
  cp "$src" "$tmp"
  was="$(recorded_sum "$dest")"
  if [[ -f $dest && ! -L $dest ]] && cmp -s "$tmp" "$dest"; then
    # Nothing to write, so mode, owner and ACL stay as they are. It is ours only if it is as we left it, or
    # an earlier setup (which kept no record) ran here and its access is untouched.
    if { [[ -n $was ]] && unchanged_since "$dest" "$was"; } ||
      { [[ -z $was ]] && earlier_setup && default_access "$dest" 644; }; then
      record_ours "$dest"
    else
      record_file "$dest" -
    fi
    rm -f "$tmp"
    return 0
  fi
  if [[ -e $dest || -L $dest ]] && ! is_our_file "$dest"; then
    leave_alone "$dest" "$tmp"
    rm -f "$tmp"
    return 0
  fi
  # Written beside DEST first, so a failure here leaves DEST as it was.
  new="$dest.omadl-new"
  sudo install -D -m "$mode" "$tmp" "$new" || return 1
  if [[ -e $dest || -L $dest ]]; then
    aside="$(set_aside "$dest")" || return 1
    if ! is_our_file "$dest" "" "$aside"; then
      put_back "$aside" "$dest" || return 1
      aside=""
    fi
  fi
  put_if_absent "$new" "$dest" || rc=$?
  if ((rc == 2)); then
    [[ -z $aside ]] || put_back "$aside" "$dest"
    return 1
  elif ((rc == 1)); then
    sudo rm -f -- "$new" || return 1
    leave_alone "$dest" "$tmp"
    [[ -z $aside ]] || echo "  The version setup had written is at $aside" >&2
  else
    record_ours "$dest"
    if [[ -n $aside ]]; then
      # Without a record only the form of the generated rule says it was ours, so keep it.
      if [[ -z $was ]]; then
        sudo mv -T -- "$aside" "$dest.bak.$(date +%s)" || return 1
      else
        sudo rm -f -- "$aside" || return 1
      fi
    fi
  fi
  rm -f "$tmp"
}

# make_setup_dir DIR / remove_setup_dir DIR: a directory is removed only if setup created it (or, without a
# record, it looks as setup leaves one), its access is unchanged and it is empty.
make_setup_dir() {
  local dir="$1"
  if through_symlink "$dir"; then
    record_file "$dir" -
  elif [[ ! -e $dir && ! -L $dir ]]; then
    sudo mkdir -p "$dir" || return 1
    record_file "$dir" "dir:$(access_sig "$dir")"
  elif [[ -z $(recorded_sum "$dir") ]] && ! earlier_setup; then
    record_file "$dir" -
  fi
}

remove_setup_dir() {
  local dir="$1" was
  # A symlinked directory is someone's own arrangement: leave it.
  [[ -d $dir && ! -L $dir ]] && ! through_symlink "$dir" || return 0
  was="$(recorded_sum "$dir")"
  if { [[ -z $was ]] && earlier_setup && default_access "$dir" 755; } || [[ $was == "dir:$(access_sig "$dir")" ]]; then
    sudo rmdir --ignore-fail-on-non-empty "$dir" || return 1
  fi
  record_file "$dir" -
}

# The udev rule 0.2.3 and older generated (no record): our header, then only the lines configure writes.
is_generated_rules() {
  [[ $(head -n1 "$1" 2>/dev/null) == "# Generated by OmaDisplayLink displaylink-configure.sh"* ]] || return 1
  ! grep -qvE '^KERNEL=="card\*", KERNELS=="(evdi\.[01]|[0-9a-f]{4}:[0-9a-f]{2}:[0-9a-f]{2}\.[0-9])", SUBSYSTEM=="drm", SUBSYSTEMS=="(platform|pci)", SYMLINK\+="dri/[A-Za-z0-9_-]+"$' <(tail -n +2 "$1")
}

# is_our_file DEST [TEMPLATE] [AT]: the file AT (DEST unless it was moved aside) is what setup wrote at DEST. Without a record (setup 0.2.3 or older) an
# earlier setup must have run here, and it must have the default access and equal the shipped TEMPLATE, or be the generated udev rule without one.
is_our_file() {
  local dest="$1" template="${2:-}" at="${3:-$1}" was
  [[ -f $at && ! -L $at ]] || return 1
  was="$(recorded_sum "$dest")"
  if [[ -n $was ]]; then
    unchanged_since "$at" "$was"
  elif ! earlier_setup || ! default_access "$at" 644; then
    return 1
  elif [[ -n $template ]]; then
    cmp -s "$template" "$at"
  else
    is_generated_rules "$at"
  fi
}

# remove_setup_file DEST [TEMPLATE]: remove our unmodified file and put back what setup replaced.
# Anything else stays where it is, and is named. Either way DEST is then marked "-" in the record, which
# outlives uninstall: a second run, or a later setup, must not take what is there for ours.
remove_setup_file() {
  local dest="$1" orig="$1.omadl-orig" aside rc=0
  if through_symlink "$dest"; then
    if [[ -e $dest || -L $dest ]]; then
      echo "  Kept $dest: it is reached through a symlinked folder"
    fi
    record_file "$dest" -
    return 0
  fi
  if is_our_file "$@"; then
    aside="$(set_aside "$dest")" || return 1
    if is_our_file "$dest" "${2:-}" "$aside"; then
      sudo rm -f -- "$aside" || return 1
    else
      put_back "$aside" "$dest" || return 1
    fi
  fi
  if [[ -e $dest || -L $dest ]]; then
    # Ours is gone, so whatever is here now is somebody's.
    echo "  Kept $dest: it was changed after setup, or setup did not write it"
    if [[ -e $orig || -L $orig ]]; then
      echo "  The file from before setup is still at $orig"
    fi
  elif [[ -e $orig || -L $orig ]]; then
    # Also reached when an earlier run removed ours and then failed to put this back.
    put_if_absent "$orig" "$dest" || rc=$?
    ((rc != 2)) || return 1
    if ((rc == 0)); then
      echo "  Restored the $dest that was there before setup"
    else
      echo "  Kept the new $dest; the file from before setup is still at $orig"
    fi
  fi
  record_file "$dest" -
}

# The update hook releases before 0.2.0 installed. It names the scripts directory of the checkout that wrote it.
legacy_hook() { echo "$HOME/.config/omarchy/hooks/post-update.d/displaylink-aquamarine.hook"; }

# Unmodified: byte for byte what a release wrote from this checkout or the plugin's install directory, and still
# executable as the release left it. Any other path may be the user's edit.
legacy_hook_unmodified() {
  local hook here dir
  hook="$(legacy_hook)"
  [[ -f $hook && ! -L $hook && -O $hook ]] || return 1
  [[ $(stat -c %a -- "$hook") =~ ^7[057][05]$ && -z $(getfacl -cnps -- "$hook" 2>/dev/null) ]] || return 1
  here="$(dirname "${BASH_SOURCE[0]}")"
  for dir in "$(cd "$here" && pwd)" "$(cd "$here" && pwd -P)" "$HOME/.config/omarchy/plugins/io.github.bmaltais.omadisplaylink/scripts"; do
    cmp -s "$hook" - <<HOOK && return 0
#!/usr/bin/env bash
# Installed by OmaDisplayLink (displaylink-aquamarine-patch.sh --install-hook). Remove with --remove-hook.
script='$dir/displaylink-aquamarine-patch.sh'
if [[ -x \$script ]]; then
  exec "\$script" --ensure
fi
omarchy-notification-send -u critical "DisplayLink patch hook" "\$script is missing; run --remove-hook or restore the repo." 2>/dev/null || true
HOOK
  done
  return 1
}

# A hook the user edited is theirs and stays.
remove_legacy_hook() {
  if legacy_hook_unmodified; then
    rm -f "$(legacy_hook)"
  fi
}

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
