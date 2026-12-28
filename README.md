<div align="center"><img src="docs/icon.png" width="128" alt="Klil icon">

# Klil

See what is slowing your Mac down, and free memory without a restart.

[עברית](README.he.md) · [Download](../../releases) · [Changes](CHANGELOG.md)
</div>

<img src="docs/en-status.png" width="400" alt="Status tab: memory, swap, processor, disk and the list of heavy apps"> <img src="docs/en-health.png" width="400" alt="Health tab: heat, battery, growing apps, background services and folders">

*The screenshots use made-up data.*

Klil (Hebrew קליל, "light") is a small menu bar app. When memory fills up, macOS moves data to disk and everything stutters. Klil shows which apps are responsible and closes or restarts the ones you choose.

## What it does
- **Status at a glance:** memory, swap, processor, free disk space, and an hour of swap history.
- **Real memory per app,** including helper processes and compressed or swapped memory.
- **Suggestions:** heavy apps you have not used for 30 minutes. Klil learns from what you untick.
- **Modes:** save a set of apps, such as "Video editing", and close them together.
- **Health:** heat and fan speed, apps that keep growing, background services that keep failing, and largest folders.
- **Awake with the lid closed:** for 1 to 8 hours or until you turn it off. macOS asks for your password once. Normal sleep returns by itself when the time is up or the battery reaches 10%. Keep the Mac out of a bag meanwhile, since it can overheat.
- **Hebrew and English,** light and dark.

## What it never does
- It never closes anything without your confirmation, and never force-quits. An app with unsaved work can ask you to save.
- It never deletes your files.
- It does not control the fan. On recent Macs that means turning off macOS's own heat management, so the fan button opens [Macs Fan Control](https://crystalidea.com/macs-fan-control) instead.

## Requirements
Apple silicon and macOS 15 or later. Tested on a MacBook Pro M3 with macOS 26.2 only.

## Install
1. Download `Klil-2.1.0.dmg` from [Releases](../../releases) and open it.
2. Drag Klil to Applications, then open it.
3. macOS will say it cannot verify the app, because Klil is not notarized by Apple. To allow it, open **System Settings > Privacy & Security**, scroll down, and choose **Open Anyway**. You do this once.

To check the download, compare this with the `.sha256` file:

```bash
shasum -a 256 ~/Downloads/Klil-2.1.0.dmg
```

## Uninstall
Turn off **Open at login** in Klil's settings, quit Klil, and move it to the Trash. To remove its saved settings too:

```bash
defaults delete local.klil.app
```

## Privacy
Klil has no account and collects nothing. Settings and a seven-day summary (app names and rough memory use) stay on your Mac. The only network request is the update check, which contacts GitHub. It is off until you turn it on or click **Check for updates now**.

## Questions
**Why is there swap when memory looks fine?** Some swap is normal. Klil only calls your Mac overloaded when macOS reports critical pressure or data is moving to disk quickly.

**Why is Claude never suggested or selected by "Select all"?** Restarting it stops active chats. You can tick it yourself.

**Do I still need to restart?** Less often. Klil cannot free memory that macOS itself is holding.

**The icon is missing.** A full menu bar can hide icons behind the notch. Quit another menu bar app, or open Klil again from Applications to show its window.

## Build from source
You need Xcode or its command line tools. There are no other dependencies.

```bash
./build.sh test logic   # checks
./build.sh install      # build and copy to /Applications
./build.sh dmg          # disk image and checksum in build/
```

`./build.sh test quit` also checks closing and reopening. It uses TextEdit, so close TextEdit first.

## License
[MIT](LICENSE)
