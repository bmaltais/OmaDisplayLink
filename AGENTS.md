# Agent instructions for OmaDisplayLink

This repository makes DisplayLink USB docks work on [Omarchy](https://omarchy.org/) (Arch + Hyprland). It is **public**: treat every file as if a stranger will clone it.

Live files under `~/.config/` and `/etc/` are applied copies. Templates under `config/displaylink/` are generic, and scripts under `scripts/` bind them to the current machine.

## Layout

```
docs/displaylink.md        # the full guide (detect, install, configure, verify, undo)
docs/manual-install.md     # the command-line path, separate from the plugin install in the README
docs/development.md        # the plugin's test session and demo mode
screenshots/ + preview.png  # source captures and the marketplace preview (scripts/make-preview.sh)
docs/images/               # README screenshots, captured in the demo mode (no personal data: crop the bar clock and test labels out)
config/displaylink/        # generic templates
scripts/displaylink-*.sh   # detect / install / configure / gpu / rebuild / uninstall / benchmark
scripts/steps.sh           # numbered-step output shared by setup, reinstall and uninstall (PREVIEW=1 changes nothing)
scripts/lib.sh             # shared helpers
```

## Privacy: never commit personal data

No names, emails, usernames, hostnames, machine IDs, home paths (`/home/<user>/...`), MAC or IP addresses, Wi-Fi names, monitor serials or EDIDs, unsanitized `hyprctl` output, keys or tokens, or screenshots showing personal windows.

Safe: product names (for example "Plugable UD-3900PDZ"), device-class vendor IDs (`17e9` = DisplayLink), placeholders (`DVI-I-1`, `0000:XX:XX.X`), and scripts that detect machine-specific values and write them to the live system. Sanitize output with `scripts/displaylink-detect.sh --sanitize`.

## Rules for changes

- Prefer `omarchy pkg add` over raw `pacman`. Setup never builds or installs an AUR package and never starts the driver service: it prints the `yay` command for the user to run (`omarchy pkg aur add` passes `--noconfirm`, which skips the recipe review). Repair and Reinstall act only on an installed driver, after asking. Nothing in the plugin runs `omarchy update` (it updates AUR packages without asking): the card says to run it yourself.
- Hyprland variables needed before the compositor starts (`AQ_*`) go in `~/.config/uwsm/env-hyprland`, not only `hl.env()`.
- System files (`/etc/modprobe.d`, `/etc/udev/rules.d`, systemd drop-ins) are installed by scripts with `sudo` in a visible terminal. `~/StartFS`-style FUSE checkouts cannot be read by root, so scripts stage files through `/tmp` (see `put_new` in `scripts/lib.sh`). A system file is written only where nothing is there, and no script removes one.
- Never rewrite, truncate, restore or delete a file the plugin did not create as its own state, user files included. The env block is only appended where there is none, and only to a regular file or a link to one (anything else is left and listed); `monitors.lua` is never written. When checking Hyprland config by hand, use `hyprctl reload` and `hyprctl configerrors` (`Hyprland --verify-config` can crash even on a valid config).
- Do not rebuild or replace system libraries (Aquamarine, Hyprland): the plugin installs the DisplayLink driver and settings only. Anything the stock Arch packages lack is reported to the user, not patched.
- Update `docs/displaylink.md` and the README in the same change as any behavior change.
- Comments explain non-obvious constraints, not the author's machine.
