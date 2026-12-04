# shellcheck shell=bash
# Shared helpers for OmaDisplayLink scripts.

set -euo pipefail

repo_root() {
  local src="${BASH_SOURCE[1]:-${BASH_SOURCE[0]}}"
  local here
  here="$(cd "$(dirname "$src")" && pwd)"
  git -C "$here" rev-parse --show-toplevel 2>/dev/null || realpath "$here/.."
}

# Setup writes the packages it added here, so uninstall removes only those (plus displaylink, the driver itself).
state_dir() { echo "${XDG_STATE_HOME:-$HOME/.local/state}/OmaDisplayLink"; }
installed_record() { echo "$(state_dir)/installed-packages"; }

# record_installed PKG...: add the packages to the record (kept across reinstalls).
record_installed() {
  local rec
  rec="$(installed_record)"
  mkdir -p "$(dirname "$rec")"
  { [[ -f $rec ]] && cat "$rec"; printf '%s\n' "$@"; } | sort -u >"$rec.tmp"
  mv "$rec.tmp" "$rec"
}

# The env block is what configure writes outside /etc, so it says an earlier setup ran here.
earlier_setup() {
  grep -qsE 'BEGIN (OmaDisplayLink|omarchy-setup displaylink)' "${XDG_CONFIG_HOME:-$HOME/.config}/uwsm/env-hyprland"
}

# record_setup EVDI_WAS_THERE: what setup is about to install, written before it installs (a failed AUR build
# can leave evdi-dkms installed; drop skips a recorded package that is not there). With an evdi already present
# and no record yet, an earlier setup means that setup (0.2.3 or older, no record) most likely
# installed evdi-dkms: leave the record unwritten so uninstall keeps dropping it, as those releases did.
record_setup() {
  if (($1 == 0)); then
    record_installed evdi-dkms displaylink
  elif [[ -f $(installed_record) ]] || ! earlier_setup; then
    record_installed displaylink
  fi
}

# packages_to_drop: displaylink, plus evdi-dkms only when setup installed it. Setup before 0.2.4 kept no
# record and installed evdi-dkms unless some evdi was there already, so without a record both go, as before.
packages_to_drop() {
  local rec
  rec="$(installed_record)"
  if [[ -f $rec ]]; then
    { echo displaylink; grep -x 'evdi-dkms' "$rec" || true; } | sort -u
  elif pacman -Q displaylink >/dev/null 2>&1; then
    printf '%s\n' displaylink evdi-dkms
  else
    # Without the driver there is nothing of an old setup to undo (uninstall run twice): evdi is not ours to drop.
    echo displaylink
  fi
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
# A file that was already there before setup is kept as DEST.omadl-orig and put back by uninstall.
# modprobe.d, modules-load.d, udev and systemd read only *.conf or *.rules, so the copies are inert.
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
install_file() {
  local src="$1" dest="$2" mode="${3:-0644}" tmp was keep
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
  # Anything else already there, except our unchanged file, is somebody's: keep it, with its access.
  if [[ -e $dest || -L $dest ]] && ! { [[ -n $was ]] && unchanged_since "$dest" "$was"; }; then
    # The first one found is what uninstall restores; later edits are kept beside it.
    keep="$dest.omadl-orig"
    # A rule an older setup generated is not "what was there before": restoring it would undo the uninstall.
    if [[ -n $was && $was != - || -e $keep || -L $keep ]] || { [[ ! -L $dest ]] && is_generated_rules "$dest"; }; then
      keep="$dest.bak.$(date +%s)"
    fi
    sudo cp -a "$dest" "$keep" || return 1
    echo "Kept the previous $dest as $keep" >&2
  fi
  sudo install -D -m "$mode" "$tmp" "$dest" || return 1
  record_ours "$dest"
  rm -f "$tmp"
}

# make_setup_dir DIR / remove_setup_dir DIR: a directory is removed only if setup created it (or, without a
# record, it looks as setup leaves one), its access is unchanged and it is empty.
make_setup_dir() {
  local dir="$1"
  if [[ ! -e $dir && ! -L $dir ]]; then
    sudo mkdir -p "$dir" || return 1
    record_file "$dir" "dir:$(access_sig "$dir")"
  elif [[ -z $(recorded_sum "$dir") ]] && ! earlier_setup; then
    record_file "$dir" -
  fi
}

remove_setup_dir() {
  local dir="$1" was
  # A symlinked directory is someone's own arrangement: leave it.
  [[ -d $dir && ! -L $dir ]] || return 0
  was="$(recorded_sum "$dir")"
  if { [[ -z $was ]] && default_access "$dir" 755; } || [[ $was == "dir:$(access_sig "$dir")" ]]; then
    sudo rmdir --ignore-fail-on-non-empty "$dir" || return 1
  fi
  record_file "$dir" -
}

# The udev rule 0.2.3 and older generated (no record): our header, then only the lines configure writes.
is_generated_rules() {
  [[ $(head -n1 "$1" 2>/dev/null) == "# Generated by OmaDisplayLink displaylink-configure.sh"* ]] || return 1
  ! grep -qvE '^KERNEL=="card\*", KERNELS=="(evdi\.[01]|[0-9a-f]{4}:[0-9a-f]{2}:[0-9a-f]{2}\.[0-9])", SUBSYSTEM=="drm", SUBSYSTEMS=="(platform|pci)", SYMLINK\+="dri/[A-Za-z0-9_-]+"$' <(tail -n +2 "$1")
}

# is_our_file DEST [TEMPLATE]: DEST is still what setup wrote. Without a record (setup 0.2.3 or older) it
# must have the default access and equal the shipped TEMPLATE, or be the generated udev rule without one.
is_our_file() {
  local dest="$1" template="${2:-}" was
  [[ -f $dest && ! -L $dest ]] || return 1
  was="$(recorded_sum "$dest")"
  if [[ -n $was ]]; then
    unchanged_since "$dest" "$was"
  elif ! default_access "$dest" 644; then
    return 1
  elif [[ -n $template ]]; then
    cmp -s "$template" "$dest"
  else
    is_generated_rules "$dest"
  fi
}

# remove_setup_file DEST [TEMPLATE]: remove our unmodified file and put back what setup replaced.
# Anything else stays where it is, and is named. Either way DEST is then marked "-" in the record, which
# outlives uninstall: a second run, or a later setup, must not take what is there for ours.
remove_setup_file() {
  local dest="$1" orig="$1.omadl-orig"
  if is_our_file "$@"; then
    sudo rm -f "$dest" || return 1
  elif [[ -e $dest || -L $dest ]]; then
    echo "  Kept $dest: it was changed after setup, or setup did not write it"
    if [[ -e $orig || -L $orig ]]; then
      echo "  The file from before setup is still at $orig"
    fi
    record_file "$dest" -
    return 0
  fi
  # Also reached when an earlier run removed ours and then failed to put this back.
  if [[ -e $orig || -L $orig ]]; then
    sudo mv "$orig" "$dest" || return 1
    echo "  Restored the $dest that was there before setup"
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
