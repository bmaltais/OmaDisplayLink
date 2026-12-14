# DisplayLink on Omarchy: full guide

Use a DisplayLink USB hub or dock as extra monitors on Omarchy. A DisplayLink device is **not** a normal USB-C / DP-alt-mode dock: it needs the **evdi** kernel module plus the **displaylink** userspace driver. Support on Linux is experimental. Expect more lag and CPU use than a native HDMI, DisplayPort, or Thunderbolt connection.

Prefer native GPU ports when you can. Use this project when the extra screens only exist on a DisplayLink hub.

**Status:** works on NVIDIA with stock Aquamarine 0.16.0 or newer (see [NVIDIA + evdi](#nvidia--evdi)); verified with a Plugable UD-3900PDZ on an RTX 3090, Hyprland 0.56, evdi 1.15.1, `displaylink` 6.4. Earlier releases worked on Aquamarine 0.15.1 by carrying a patch. AMD and Intel are expected to work but are untested here; see [Non-NVIDIA machines](#non-nvidia-machines).

## Assumptions

- Omarchy (Arch + Hyprland / Wayland)
- Matching kernel headers for the running kernel (DKMS)
- Hub vendor ID `17e9` (DisplayLink / Synaptics)
- USB **3 SuperSpeed** for usable video (1080p@60 is a reasonable target)

## Live paths this project changes

| Path | Role |
|------|------|
| `~/.config/hypr/monitors.lua` | Never written. Configure prints the lines for evdi outputs it does not mention yet, for you to add if the screens do not appear |
| `~/.config/uwsm/env-hyprland` | A marked block that resolves `AQ_DRM_DEVICES` at login, plus NVIDIA multi-GPU workarounds (must exist before Hyprland starts). Appended only if the file has no block; the rest of the file, its permissions and a symlink stay |
| `/etc/modprobe.d/evdi.conf` | `initial_device_count` so evdi cards exist at login |
| `/etc/modules-load.d/evdi.conf` | Load `evdi` at boot |
| `/etc/udev/rules.d/99-drm-stable-names.rules` | Stable `/dev/dri/nvidia-gpu`, `/dev/dri/evdi0`, … (generated; not committed) |
| `/etc/systemd/system/displaylink.service.d/early.conf` | Start DisplayLink after modules load |
| `displaylink.service` | Started once; not enabled (the package's udev rule starts it when a dock appears) |

Setup writes an `/etc` file only if nothing is at its path. It never replaces, edits or removes one, and writes nothing through a symlinked folder. A file that already holds what setup would write is left without a word; for anything else that is there, setup prints what it would have written and lists the path at the end, so you can merge it yourself. This also means a later release's changes to these files do not reach a machine that has them: remove a file you want rewritten, then run setup again. udev and systemd are reloaded only when a file was written.

The same goes for the environment block: if `env-hyprland` already has a `BEGIN` line, configure writes nothing there, and if the block differs from the current one it prints it and lists the file.

Templates for the generic files are in [`config/displaylink/`](../config/displaylink/).

## 1. Detect

Confirm it is DisplayLink, not a driverless USB-C dock:

```bash
./scripts/displaylink-detect.sh
```

You want:

1. `lsusb` shows vendor `17e9`
2. `uname -r` matches an installed `*-headers` package
3. After install: `evdi` loaded and `displaylink.service` active
4. Extra DRM nodes `platform-evdi.*` under `/dev/dri/by-path/`
5. `hyprctl monitors` lists extra outputs (`DVI-I-1`, `DVI-I-2`, or extra `DP-*` / `HDMI-*`)

USB speed matters for *smoothness*, not for whether a picture can exist at all. DisplayLink compresses frames. One 1080p@60 screen can run on USB 2 (`480M`); two screens will feel laggy. Plug the hub into a USB 3 / USB-C SuperSpeed port with a SuperSpeed cable when you can:

```bash
lsusb -t | grep -A2 -i displaylink
```

You want `5000M` or `10000M`. Keyboard and Ethernet on the hub can work on USB 2 while the SuperSpeed video function never enumerates.

If `hyprctl monitors` lists DisplayLink outputs at `0x0` with `enabled=disabled` in sysfs, that is a **modeset / buffer-import failure**, not a bandwidth failure. USB 2 is not why the screen stays black.

To paste detect output into a public issue, run `./scripts/displaylink-detect.sh --sanitize`.

## 2. Install

```bash
./scripts/displaylink-install.sh
```

Before it, `./scripts/displaylink-prereqs.sh` installs anything missing that the scripts lean on (`base-devel`, `git`, `python`, `dkms`, `usbutils`, `jq`, `gum`, `wl-clipboard`, plus `clang` and `lld` when the running kernel was built with clang, as on Apple Silicon; on stock Omarchy that is usually just `usbutils`). `--check` lists what is missing without installing, and the plugin's setup runs it as a step.

What the install script does:

- Installs `dkms`, `usbutils`, and headers for the **running** kernel from the Arch repos
- Checks for `evdi-dkms` and `displaylink` (`pacman -T`, so `evdi-dkms-git` counts for `evdi-dkms`). It builds nothing from the AUR: if either is missing, it prints `yay --diffmenu -S` for the missing ones, to run in another terminal, and waits. Press Enter to check again. If there is no terminal to answer, it stops with an error; run it again later and it carries on
- Starts no service. For a dock that is already plugged in, the command it prints includes `sudo systemctl start displaylink.service`; otherwise the `displaylink` package's udev rule (`/usr/lib/udev/rules.d/99-displaylink.rules`) starts it when a dock appears

The two packages are AUR recipes that this plugin does not check. `--diffmenu` makes `yay` ask which diffs to show: choose All to read both before they build ([evdi-dkms](https://aur.archlinux.org/packages/evdi-dkms), [displaylink](https://aur.archlinux.org/packages/displaylink)). The plugin does not use `omarchy pkg aur add`, which passes `--noconfirm` and so skips that review.

On a very new kernel, `evdi-dkms` may fail to compile. Then try `evdi-dkms-git` (check that it is actually newer than `evdi-dkms` first; it is not always).

Xorg snippets from the Arch wiki are **not** required on Wayland. Hyprland talks to evdi DRM nodes directly.

## 3. Configure

```bash
./scripts/displaylink-configure.sh
```

The `/etc` files are written only where nothing is there, and the environment block only where there is none (see [Live paths](#live-paths-this-project-changes)).

Option: `--no-modifiers` also exports `AQ_NO_MODIFIERS=1`. Off by default and not needed with Aquamarine 0.16.0; kept only for experiments.

Configure never writes `monitors.lua`. It prints `hl.monitor` lines for the evdi outputs that file does not mention yet, placed to the right of the existing layout at `1920x1080@60`, scale 1; add them if the dock screens do not appear. Setup shows them again in its last step and saves them, with anything left to merge, in `~/.local/state/OmaDisplayLink/to-merge`. It can only list outputs Hyprland already knows about: if it printed `(none)` and the screens are still missing after the login, run configure again.

### Hyprland layout

List names:

```bash
hyprctl monitors
```

DisplayLink outputs are often `DVI-I-1` / `DVI-I-2`. Native GPU outputs keep their usual `DP-*` / `HDMI-*` / `eDP-*` names.

Positions use **scaled** resolution. Keep DisplayLink at **1080p or 1440p @ 60 Hz**. evdi frequently rejects high pixel clocks (120 Hz 1080p, 4K@60 on two screens).

Example (one native panel + two DisplayLink screens), also in [`config/displaylink/monitors.lua.example`](../config/displaylink/monitors.lua.example):

```lua
hl.monitor({ output = "DP-3", mode = "1920x1080@60", position = "0x0", scale = 1 })
hl.monitor({ output = "DVI-I-1", mode = "1920x1080@60", position = "1920x0", scale = 1 })
hl.monitor({ output = "DVI-I-2", mode = "1920x1080@60", position = "3840x0", scale = 1 })
```

Replace output names with whatever `hyprctl monitors` shows. After saving:

```bash
hyprctl reload
hyprctl configerrors
```

`AQ_*` changes in `~/.config/uwsm/env-hyprland` and the evdi udev symlinks need a **new Hyprland session** (log out / reboot), not only `hyprctl reload`. The plugin's setup skips the logout prompt, and clears its "log out to finish" marker, when a dock screen is already enabled (`/sys/class/drm` connectors on an evdi card), since nothing is left to wait for; the settings still load at the next login.

Lid-closed + externals-only on a laptop is already an Omarchy feature (`Super + Ctrl + Delete`, or close the lid with externals connected). This project does not replace that.

### Multi-GPU: `AQ_DRM_DEVICES`

Hyprland must render on the real GPU and scan out on evdi. If `AQ_DRM_DEVICES` is unset on a machine with a PCI GPU, an evdi card can become primary after reboot (`/dev/dri/card0` is not stable). Machines with no PCI GPU (Apple Silicon) have no such card to pick, so the variable stays unset there.

The configure script:

- Writes udev rules so the discrete GPU is `/dev/dri/nvidia-gpu` (or `amd-gpu` / `intel-gpu`) and evdi cards are `/dev/dri/evdi0`, `/dev/dri/evdi1`. If no GPU can be detected it skips the GPU rule instead of guessing. With no PCI GPU (Apple Silicon) the env block leaves `AQ_DRM_DEVICES` unset and Aquamarine picks the devices; guessing a card broke the built-in panel on a MacBook, whose Touch Bar is its own DRM card.
- Installs the block from [`config/displaylink/env-hyprland.example`](../config/displaylink/env-hyprland.example). It picks the GPU **at login**: the udev symlink if present, else the first PCI card whose driver is not `evdi` (platform cards never count). It lists `evdi0`/`evdi1` only if they exist, and leaves `AQ_DRM_DEVICES` unset if no GPU is found. A fixed list pointing at devices that are not there (hub unplugged, module not loaded) must never be what Hyprland starts with.
- On NVIDIA also sets `AQ_FORCE_LINEAR_BLIT=0` and `AQ_MGPU_NO_EXPLICIT=1`.

### Non-NVIDIA machines

On AMD and Intel, Aquamarine can hand the primary GPU's buffers to evdi directly (per the description of hyprwm/aquamarine#279). Detect, install and configure are the same; the env block picks the AMD or Intel card and only sets the NVIDIA workarounds when the GPU Hyprland renders on is NVIDIA, which also holds on hybrid laptops. This path has not been run on real hardware: run `scripts/displaylink-detect.sh` first, and report what you see.

### NVIDIA + evdi

On NVIDIA, stock Aquamarine cannot drive evdi outputs. Symptoms: the output is listed by `hyprctl monitors` with the mode you asked for, `/sys/class/drm/card*-DVI-I-*/enabled` stays `disabled`, the screen shows no signal, and the log has:

```text
ERR from aquamarine ]: drm: drmPrimeFDToHandle failed
ERR from aquamarine ]: drm: Buffer failed to import to KMS
```

**Cause.** evdi has no render device, and NVIDIA's dmabuf exporter refuses `dma_buf_attach` from foreign drivers, so the primary GPU's buffer cannot be imported into evdi. `AQ_NO_MODIFIERS=1` does not fix this and can grey out the native outputs, so it is **not** set by default.

**Fix.** [hyprwm/aquamarine#279](https://github.com/hyprwm/aquamarine/pull/279) adds a last-resort CPU-copy path (the same approach KWin and Mutter use): when the direct import fails on evdi, the frame is read back and written into a dumb buffer. It was merged on 2026-10-30 and ships in **Aquamarine 0.16.0**, which Arch carries. Nothing needs patching or building: run `omarchy update`, then log out and back in. A working session logs `EGL (blit): destination not renderable, using CPU copy`.

Things to know:

- **Older Aquamarine.** `./scripts/displaylink-gpu.sh --stale` exits 0 when DisplayLink is installed, Hyprland renders on NVIDIA and Aquamarine is older than 0.16.0. The plugin's card then says to run `omarchy update` yourself and log out and back in (it never runs it), unless the synced package database (`pacman -Si aquamarine`, as of the last `pacman -Sy`; no network) still lists an older Aquamarine: `--mirror-behind` exits 0 then, and the card says the Arch mirror has no 0.16.0 yet and to try again later.
- **Earlier releases patched Aquamarine themselves** (`<ver>-1.N` rebuilt locally, plus an update hook). Nothing removes that hook: `scripts/displaylink-aquamarine-patch.sh`, which it calls, is now a stub that does nothing. If you do not want the hook, remove it with `rm ~/.config/omarchy/hooks/post-update.d/displaylink-aquamarine.hook`. `--stale` accepts a build that carries the fix, and the patched library is replaced by Arch's package at the next `omarchy update`.
- **Do not `IgnorePkg` Aquamarine.** Hyprland and Aquamarine are versioned together; holding it back breaks Hyprland updates.
- **It costs CPU.** Every frame for the evdi screen is read back and copied. A tester measured about 16–20% of one core while content changes, on a small panel; a 1080p screen costs more. Measure it on your hardware.
- `Cannot commit when a page-flip is awaiting` lines in the Hyprland log are common and have not caused visible problems.

Do **not** put PCI `by-path` names in `AQ_DRM_DEVICES` (they contain colons, and Aquamarine splits the variable on `:`). Use the udev symlinks instead.

## 4. Verify

Reboot with the hub already plugged in, then:

```bash
./scripts/displaylink-detect.sh
hyprctl monitors
```

Success looks like:

- `displaylink.service` is `active`
- `lsmod` contains `evdi`
- Extra outputs are **not** `0x0` — they show a real mode such as `1920x1080@60`
- `/sys/class/drm/card*-DVI-I-*/enabled` is `enabled` for connected DisplayLink connectors

If an output looks healthy (real mode in `hyprctl monitors`, `enabled` in `/sys/class/drm/card*-*/enabled`, a `Modesetting … with 1920x1080@60` line in the Hyprland log) but the screen says "no signal", **check the monitor's input source and the cabling first**. A monitor that is also wired to another machine or GPU, or daisy-chained from another monitor, stays on its other input. This looks identical to a driver failure. Pressing the monitor's input button, or unplugging one cable at a time while watching `/sys/class/drm/card*-*/status`, tells you which dock port feeds which output.

Docks like the Plugable UD-3900PDZ have three HDMI ports: the first is USB-C DisplayPort alt mode (needs a USB-C port that carries DisplayPort; it never works behind a USB-A link), the other two are DisplayLink and appear as `DVI-I-1` / `DVI-I-2`. Two outputs with byte-identical EDIDs usually mean two identical monitors, not a fault.

If `hyprctl monitors` still only shows the internal / native panel:

- Unplug/replug the hub
- `sudo systemctl restart displaylink.service`
- Reboot **with the hub connected**
- `sudo dmesg | grep -iE 'evdi|displaylink|17e9'`

Without the udev symlinks (the configure step) `AQ_DRM_DEVICES` lists only the GPU (or is unset with no PCI GPU) and Aquamarine ignores evdi entirely, so run configure and start a new session. Some sessions only pick up evdi outputs when the compositor starts with the dock already attached. Hyprland/aquamarine evdi support is unofficial.

## Test it safely

Before running configure for real, on any machine:

1. **Preview.** `bin/omadisplaylink setup --preview` says what each step would do and changes nothing.

2. **Check that evdi builds for your kernel**, without installing it. Download the release the AUR package points at, then:

   ```bash
   make -C /usr/lib/modules/$(uname -r)/build M=$PWD/module modules
   ```

3. **Snapshot first.** `omarchy snapshot create` (snapper) before the real run.
4. **Test without the hub.** `initial_device_count=2` creates virtual evdi cards even with nothing plugged in, so after the real install you can check the udev symlinks, the `AQ_DRM_DEVICES` value (`echo $AQ_DRM_DEVICES` in a new session) and that Hyprland still starts, from a second TTY with the snapshot ready.
5. Only real hardware proves the buffer import. A VM with a virtual GPU can test everything except that.

`Hyprland --verify-config` is not a reliable check here (it can crash even on a valid config); use `hyprctl reload` and `hyprctl configerrors` instead.

## Measure the cost

On NVIDIA Aquamarine copies every DisplayLink frame through the CPU, so it is worth measuring before and after any change:

```bash
scripts/displaylink-benchmark.sh --seconds 30 --label "idle"
scripts/displaylink-benchmark.sh --seconds 20 --label "moving window"   # keep content changing on the dock screens meanwhile
```

It prints Hyprland and DisplayLinkManager CPU, Hyprland log lines and KiB per second, monitor count and the USB link speed. The output contains no hostnames or monitor names, so it can be pasted into an issue.

Baseline, idle desktop (3 monitors, 2 through the dock, USB 2 at 480M, RTX 3090, 12 cores): Hyprland about 2% of one core, DisplayLinkManager about 0.2%, no log output. Rendering is damage-driven, so the cost appears only when screen content changes. Worst case, a 900x600 terminal printing continuously and jumping across the screens about seven times a second:

| | Hyprland | DisplayLinkManager | Hyprland log |
|---|---|---|---|
| First patch (0.15.1, carried here before 0.16.0) | about 99% of one core | about 136% | about 650 lines/s (60 KiB/s) |
| Tuned patch (same) | about 73-82% | about 56-87% | none |

Idle is unchanged (about 1.5% and 0.2%). The tuned patch skips the failed GL import of the evdi buffer after the first frame, stops re-checking for a secondary renderer and logging it every frame, reuses the read-back buffer and swaps red and blue a word at a time. Run-to-run variation is large, so compare several runs.

## After kernel or Omarchy updates

evdi is DKMS. A new kernel often needs a rebuild:

```bash
./scripts/displaylink-rebuild.sh
```

That runs `dkms autoinstall`, which rebuilds all DKMS modules (not only evdi), and restarts `displaylink.service`. If the module fails to build, wait for a newer `evdi-dkms` or switch to `evdi-dkms-git` if it tracks a newer tree.

## Undo

Uninstall removes the plugin's own state files and edits nothing else, after a summary and a confirmation (`--preview` says what it would do without changing anything). It needs no password:

```bash
./scripts/displaylink-uninstall.sh --preview
./scripts/displaylink-uninstall.sh
```

The same thing is **Uninstall** in the bar card of the Omarchy plugin. It edits no file of yours, deletes nothing in `/etc`, removes no package, and leaves the service and the old update hook alone. The environment block stays until you delete it, so while it is there the card goes on treating the machine as set up.

It then lists what to delete and what is still there. The same by hand follows; check each file first, and keep one you wrote or setup did not:

```bash
sudo rm /etc/modprobe.d/evdi.conf
sudo rm /etc/modules-load.d/evdi.conf
sudo rm /etc/udev/rules.d/99-drm-stable-names.rules
sudo rm /etc/systemd/system/displaylink.service.d/early.conf
sudo udevadm control --reload && sudo udevadm trigger --subsystem-match=drm && sudo systemctl daemon-reload
```

Earlier releases may have left copies beside these files: `<name>.omadl-orig` is the file from before setup and can be restored with `sudo mv -i <name>.omadl-orig <name>`; `<name>.omadl-old.*`, `<name>.bak.*` and `<name>.omadl-new` are other copies or unfinished writes, to inspect and remove if unwanted. An old update hook, if you do not want it:

```bash
rm ~/.config/omarchy/hooks/post-update.d/displaylink-aquamarine.hook
```

In your own files: delete the `# BEGIN OmaDisplayLink` (or the older `# BEGIN omarchy-setup displaylink`) … `# END` block from `~/.config/uwsm/env-hyprland` if present, and the `hl.monitor` lines you added for the dock to `~/.config/hypr/monitors.lua` (earlier releases marked theirs with `-- Added by ...`). Earlier releases may have left `env-hyprland.bak.*` and `monitors.lua.bak.*` copies beside them.

The driver, last (after the files above, otherwise loading evdi fails at boot; leave out whatever you had before setup or something else needs):

```bash
sudo systemctl disable --now displaylink.service
omarchy pkg drop displaylink evdi-dkms
omarchy update   # if an earlier release installed a patched Aquamarine, this replaces it with the stock one
```

## Why the same hub can work on Windows and fail on Omarchy

This is expected. It is not proof that the cable is fine on Linux, and it is not proof that Linux “should just work.”

- Plugable and Synaptics ship a **first-party Windows driver**. Linux uses the community `evdi` kernel module plus a userspace binary. Many docks (including the Plugable UD-3900PDZ) list Windows / macOS / ChromeOS and **not Linux**.
- Windows does not go through Hyprland, Aquamarine, or NVIDIA GBM buffer import. On NVIDIA + Wayland the usual Linux failure is `drmPrimeFDToHandle failed` / outputs stuck at `0x0`, even when `displaylink.service` is healthy.
- DisplayLink **can** draw a picture over USB 2. Windows will do that. USB 2 only makes the desktop laggy; it does not by itself keep the screen black.
- Hybrid USB-C docks often have **one native DP-alt-mode** HDMI and **two DisplayLink** HDMIs. Alt-mode needs a USB-C port that carries DisplayPort. A USB-A desktop port never provides that, on any OS. Those extra screens are DisplayLink-only.

`AQ_*` workarounds in `~/.config/uwsm/env-hyprland` apply only after a new Hyprland session (log out or reboot), not after `hyprctl reload`.

## Practical limits

- DisplayLink compresses frames over USB. Two 4K@60 screens will tax the CPU and often feel laggy.
- Start at 1080p or 1440p @ 60 Hz. USB 2 (`480M`) can still show one 1080p screen; prefer SuperSpeed.
- Hybrid GPU laptops: keep `AQ_DRM_DEVICES` pointed at the GPU Hyprland should render on, and still include the evdi cards so those outputs exist.
- A catch-all `hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" })` can pick a useless last EDID mode (for example `720x400`) on evdi. Prefer explicit names and modes.

## References

- [ArchWiki: DisplayLink](https://wiki.archlinux.org/title/DisplayLink)
- [Hyprland: Multi-GPU / `AQ_DRM_DEVICES`](https://wiki.hypr.land/Configuring/Advanced-and-Cool/Multi-GPU/)
- [Hyprland: monitors](https://wiki.hypr.land/Configuring/Basics/Monitors/)
- AUR: [evdi-dkms](https://aur.archlinux.org/packages/evdi-dkms), [displaylink](https://aur.archlinux.org/packages/displaylink)
