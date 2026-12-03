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

# record_setup EVDI_WAS_THERE: what setup is about to install, written before it installs (a failed AUR build
# can leave evdi-dkms installed; drop skips a recorded package that is not there). With an evdi already present
# and no record yet, a file from an earlier setup means that setup (0.2.3 or older, no record) most likely
# installed evdi-dkms: leave the record unwritten so uninstall keeps dropping it, as those releases did.
record_setup() {
  if (($1 == 0)); then
    record_installed evdi-dkms displaylink
  elif [[ -f $(installed_record) || ! -e ${OMADL_ETC:-/etc}/modprobe.d/evdi.conf ]]; then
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
  else
    printf '%s\n' displaylink evdi-dkms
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

# Root cannot read some user-owned trees (FUSE mounts such as a home-directory filesystem),
# so stage the file in /tmp before the privileged copy.
# A different file already at DEST (the administrator's, or an older setup's) is kept as DEST.bak.<time> first:
# modprobe.d, modules-load.d, udev and systemd read only *.conf or *.rules, so the copy is inert.
install_file() {
  local src="$1" dest="$2" mode="${3:-0644}" tmp bak
  tmp="$(mktemp)"
  cp "$src" "$tmp"
  if [[ -e $dest ]] && ! cmp -s "$tmp" "$dest"; then
    bak="$dest.bak.$(date +%s)"
    sudo cp -a "$dest" "$bak"
    echo "Kept the previous $dest as $bak" >&2
  fi
  sudo install -D -m "$mode" "$tmp" "$dest"
  rm -f "$tmp"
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
