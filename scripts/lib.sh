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
earlier_setup() {
  grep -qsE '^# BEGIN (OmaDisplayLink|omarchy-setup displaylink)' "$(env_file)"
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
  if [[ -n $why ]]; then
    KEPT+=("$dest")
    echo "Left $dest alone: $why. Setup would have written:" >&2
    sed 's/^/    /' "$stage" >&2
  fi
  rm -f -- "${stage:?}"
  return "$rc"
}

# edit_env_block FILE [BLOCK]: replace FILE's marked block with the contents of BLOCK (appending it if
# there is none), or remove it when BLOCK is not given. FILE is backed up first and written atomically
# through any symlink. A BEGIN without its END fails and changes nothing.
edit_env_block() {
  local file="$1" block="${2:-}" backup=""
  if [[ -s $file ]]; then
    backup="$(mktemp "$file.bak.XXXXXX")" && cp -p -- "$file" "$backup" || return 1
  fi
  if ! python3 - "$file" "$block" <<'PY'; then
import os, re, stat, sys, tempfile

path, block_file = os.path.realpath(sys.argv[1]), sys.argv[2]

def read(name):
    with open(name, newline="", errors="surrogateescape") as f:
        return f.read()

block = read(block_file).rstrip("\n") + "\n" if block_file else ""
out, inside, placed = [], None, False
for line in read(path).splitlines(keepends=True):
    m = re.match(r"# (BEGIN|END) (OmaDisplayLink|omarchy-setup displaylink)\b", line)
    if m and m[1] == "BEGIN":
        if inside:
            break
        inside = m[2]
        if block and not placed:
            out.append(block)
            placed = True
        elif not block and out and not out[-1].strip():
            out.pop()  # the blank line setup put before the block
    elif m and m[2] == inside:
        inside = None
    elif not inside:
        out.append(line)
if inside:
    sys.exit(f"{sys.argv[1]}: BEGIN {inside} has no END; fix the block by hand. Nothing was changed.")
text = "".join(out)
if block and not placed:
    if text and not text.endswith("\n"):
        text += "\n"
    text += "\n" + block

fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix="." + os.path.basename(path) + ".")
try:
    with os.fdopen(fd, "w", newline="", errors="surrogateescape") as f:
        f.write(text)
    os.chmod(tmp, stat.S_IMODE(os.stat(path).st_mode))
    os.replace(tmp, path)
except BaseException:
    os.unlink(tmp)
    raise
PY
    [[ -z $backup ]] || rm -f -- "${backup:?}"
    return 1
  fi
  [[ -z $backup ]] || echo "Backed up $file to $backup"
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
