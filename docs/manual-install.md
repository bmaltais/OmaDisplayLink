# Manual install (command line)

Most people should use the plugin: see **Install** in the [README](../README.md#install). Use this page if you do not want the plugin, are on a machine without the Omarchy shell, or want to script it. These are the same scripts the plugin runs, in the same order.

```bash
git clone https://github.com/bmaltais/OmaDisplayLink.git
cd OmaDisplayLink

./scripts/displaylink-detect.sh                   # what does this machine look like?
./scripts/displaylink-prereqs.sh                  # install anything the next steps need (--check only lists)
./scripts/displaylink-install.sh                  # evdi-dkms + displaylink driver
./scripts/displaylink-dryrun.sh --apply-monitors  # optional: preview what configure would change
./scripts/displaylink-configure.sh --apply-monitors  # the plugin's setup always passes --apply-monitors
```

**NVIDIA only:** Aquamarine must be 0.16.0 or newer. Check with `./scripts/displaylink-gpu.sh --stale` (exit 0 means too old: run `omarchy update`; if `./scripts/displaylink-gpu.sh --mirror-behind` also exits 0, the synced package database has no 0.16.0 yet, so try again later).

Then **log out and back in with the dock attached** (or reboot), and plug it into a USB 3 / SuperSpeed port when you can. Take a snapshot first if you want an easy way back: `omarchy snapshot create`.

## The same thing, guided

`bin/omadisplaylink` runs those scripts as numbered steps with a question before anything changes, and every command has `--preview`, which says what it would do and changes nothing:

```bash
bin/omadisplaylink status     # idle / ok / attention / pending / updating / unconfigured, with a reason
bin/omadisplaylink setup      # install + configure, step by step
bin/omadisplaylink reinstall  # rebuild all DKMS modules and restart the service
bin/omadisplaylink uninstall  # remove the Hyprland block; list what is left
bin/omadisplaylink repair     # fix what status says is wrong (asks first)
bin/omadisplaylink report     # copy a sanitized report to the clipboard
bin/omadisplaylink doctor     # print that report
```

## After a kernel or Omarchy update

```bash
./scripts/displaylink-rebuild.sh                     # dkms autoinstall: rebuilds all DKMS modules, evdi among them
./scripts/displaylink-gpu.sh --stale; echo $?        # NVIDIA: 0 means Aquamarine is older than 0.16.0
```

## Undo

Uninstall changes only your own files and prints the commands for the rest.

```bash
./scripts/displaylink-uninstall.sh --preview   # what it would do, nothing changed
./scripts/displaylink-uninstall.sh
```

Full explanation, verification steps, troubleshooting and the manual undo: [displaylink.md](displaylink.md).
