<div align="center">

# Caelestia Clipboard

**A native-feeling clipboard picker for Caelestia Shell.**

Dynamic colours · Smooth animations · Persistent pins · Image previews

[![Release](https://img.shields.io/badge/release-v2.3-7c9b68?style=flat-square)](https://github.com/Zims-Xomis/caelestia-clipboard/releases/tag/v2.3)
[![License](https://img.shields.io/badge/license-GPL--3.0-blue?style=flat-square)](LICENSE)
[![Backend checks](https://github.com/Zims-Xomis/caelestia-clipboard/actions/workflows/checks.yml/badge.svg)](https://github.com/Zims-Xomis/caelestia-clipboard/actions/workflows/checks.yml)

[**Download release**](https://github.com/Zims-Xomis/caelestia-clipboard/releases/tag/v2.3) · [**Arch package**](https://github.com/Zims-Xomis/caelestia-clipboard/releases/download/v2.3/caelestia-clipboard-2.3-1-any.pkg.tar.zst) · [**Watch demo (MP4)**](https://github.com/Zims-Xomis/caelestia-clipboard/releases/download/v2.3/caelestia-clipboard-final.mp4)

</div>

An unofficial standalone replacement for the Fuzzel-based clipboard picker, built with Quickshell (QML) and Python. Designed to blend into Caelestia's visual style without adding another persistent clipboard daemon.

Tested on CachyOS / Hyprland with Caelestia Shell 2.6.0. See the [changelog](CHANGELOG.md) and [release checklist](RELEASE_CHECKLIST.md) for changes and verification details.


## Video demonstration

https://github.com/user-attachments/assets/2109bd73-3b75-42b3-b91e-f110965ecd2b

## Screenshots

> Screenshots show version 2.3 in a demonstration configuration. Permissions for third-party artwork visible in the screenshots and demonstration video have not been verified.

![Light theme with pinned text and image entries](screenshots/light-mode.webp)

| Text filter | Dark theme and image hover preview |
| --- | --- |
| ![Text filter](screenshots/text-filter.webp) | ![Dark theme and image preview](screenshots/image-preview.webp) |

Screenshots are from a temporary demonstration configuration; normal focus-loss and hover-dismiss behaviour remain enabled in the distributed code. Screenshots use Russian labels; the interface can also be configured in English. Wallpapers and thumbnail artwork are not part of the application.

## Features

- Dynamic Caelestia colours, light/dark themes and a bottom-aligned panel.
- Search by preview and text contents, text/image filters and smooth kinetic scrolling without edge bounce.
- Text previews wrap across up to three lines with an ellipsis for longer text; copying still restores the original payload.
- Optional English/Russian labels, panel dimensions, animation speed and scroll speed settings.
- Reversible open/close animations and animated pin, unpin, individual deletion and history clearing transitions.
- Persistent pins that survive clearing ordinary history.
- Image thumbnails and larger hover previews with bounded in-memory caching (32 entries / approximately 2 MiB of cached encoded thumbnail strings).
- Copy-only mode and best-effort automatic paste into the previously focused window.
- Single-instance toggling; the panel exits when closed. No additional persistent clipboard daemon.

## Requirements

An existing Caelestia + Hyprland installation with compatible Quickshell and Caelestia QML modules. Tested with Caelestia Shell 2.6.0 and quickshell-git 0.3.2.r11.g9b0f339-1. Other versions and compositors have not been verified. Rubik and Material Symbols Rounded fonts should be installed. Existing cliphist text/image watchers must be running; this project does not start them.

On Arch Linux / CachyOS:

```sh
sudo pacman -S --needed cliphist wl-clipboard python python-pillow wtype util-linux bash
```

## Installation

### Option 1 — Arch Linux / CachyOS package

For an existing compatible Caelestia installation, download the [v2.3-1 package](https://github.com/Zims-Xomis/caelestia-clipboard/releases/download/v2.3/caelestia-clipboard-2.3-1-any.pkg.tar.zst) from GitHub Releases. Close the existing clipboard panel and run from the download directory:

```sh
sudo pacman -U ./caelestia-clipboard-2.3-1-any.pkg.tar.zst
```

All dependencies must be available to Pacman or already installed. The package was built and launched successfully on the maintainer's CachyOS system. Broader runtime compatibility has not been verified. AUR publication is pending; the package is not yet available through `paru -S caelestia-clipboard`.

Replace the command in your existing Hyprland clipboard binding with `caelestia-clipboard`, then run `hyprctl reload`. The package installs under `/usr/share/caelestia-clipboard`, preserves user settings and pins, and does not edit your keybindings. See [Arch packaging](packaging/aur/README.md) for local builds.

### Option 2 — Install from source

Download the source archive from [v2.3](https://github.com/Zims-Xomis/caelestia-clipboard/releases/tag/v2.3). From the extracted archive or a local checkout, close the clipboard panel, then run:

```sh
sh install.sh
```

The installer checks dependencies, backs up an existing installation, and copies all required QML, JS and Python files into `$XDG_CONFIG_HOME/quickshell/clipboard` (default: `~/.config/quickshell/clipboard`). It preserves existing `settings.json`, pinned entries and history; it does not change Hyprland bindings. The installer refuses to overwrite an active panel in a normal Wayland session. Use a separate checkout when updating.

In your Hyprland keybindings, replace the existing `caelestia clipboard` command with `sh ~/.config/quickshell/clipboard/launch.sh`. For the Lua configuration on CachyOS, keep your existing binding syntax. Reload with `hyprctl reload`. Do not add a second binding for the same shortcut. Use the launch script for single-instance protection and toggling.

## Upgrade and rollback

For the system package, use Pacman with a newer or previous compatible package file. For a source installation, do not mix the two launchers.

To upgrade the source installation, close the panel and run `sh install.sh` again from the updated checkout. The installer prints the backup directory. To roll back, close the panel, move the current installation to a separate directory, and restore the printed backup to the original installation path. Do not overwrite or delete the separate pin database or Cliphist history. The installer does not change either database.

## Settings

For the system package, the example file is at `/usr/share/caelestia-clipboard/settings.example.json`; copy it into the user configuration directory only if you do not already have settings.

Edit `~/.config/quickshell/clipboard/settings.json` (or the equivalent XDG config path). Changes apply the next time the panel opens. Defaults are preserved from v2.2. Invalid or missing settings fall back to defaults. Each field is validated independently; numeric values are clamped to the supported ranges. The example file and runtime defaults are checked for consistency in CI. To reset preferences, close the panel and back up your settings file before copying the appropriate `settings.example.json` over it.

```json
{
  "language": "ru",
  "width": 630,
  "height": 440,
  "animationScale": 1,
  "scrollVelocity": 3000,
  "fullTextSearch": true
}
```

- `language`: `ru` or `en`.
- `width`: 360–1400; `height`: 240–1000 logical pixels, constrained by available screen space.
- `animationScale`: 0.25–2, with 1 preserving the original timings.
- `scrollVelocity`: 300–6000 logical pixels per second.
- `fullTextSearch`: set to `false` to use immediate preview-only search.

Text contents are searched asynchronously after a 250 ms pause. Results from outdated queries are discarded; previews remain searchable immediately. For a single-word query, complete ordinary previews do not require decoding. Truncated and pinned entries, and phrases needing original whitespace, can still be checked in their original content. The local worker examines up to 2 MiB per text entry with an 8-second search budget and reports partial results if limits or read errors are encountered. Queries travel via stdin, not command-line arguments. No full-text index is written to disk.

## Controls

| Action | Control |
| --- | --- |
| Open / close | SUPER + V (if configured) |
| Paste | Left click / Enter |
| Copy only | Right click / Shift + Enter |
| Navigate | Up / Down |
| Pin / unpin | Pin button |
| Delete an unpinned entry | Cross button |
| Image preview | Hover over thumbnail |
| Dismiss | Escape |

## Privacy and limitations

Pins are stored locally in `$XDG_STATE_HOME/caelestia-clipboard/pins.sqlite3` (default: `~/.local/state/caelestia-clipboard/pins.sqlite3`). The database is not encrypted. Avoid pinning secrets. Clearing history also clears the current clipboard, but preserves pinned entries. No actual clipboard database or personal configuration is distributed.

Image processing is local and sequential. Preview inputs are limited to 8 MiB and 32 million pixels; larger or unsupported images retain a placeholder. Automatic paste depends on the compositor and application accepting `wtype`; use copy-only when necessary. An informal RC measurement on one developer laptop is recorded in the [release checklist](RELEASE_CHECKLIST.md), with RSS/PSS and CPU sampling caveats. GPU usage is not measured; no general resource-use guarantees are made.

## Development and testing

```sh
python -m unittest discover -s tests -v
node tests/test_ui_helpers.js
sh -n launch.sh && sh -n install.sh
```

GitHub Actions runs backend tests and pure JavaScript helper tests without a live Wayland session. These checks cover bounded decoder output/timeouts, search, pins surviving a wipe, unpinning, focus-safe paste, settings and incremental row reconciliation. Regression tests also check that 750 complete short previews require no decoder launches for an absent single-word query and that a contiguous range of rows can be removed with one model operation. These are operation-count checks, not CPU/GPU or latency benchmarks. Image preview and isolated installer tests require Pillow. These checks do not prove QML runtime or compositor compatibility.

For subsequent releases, manually verify on CachyOS/Hyprland with Caelestia Shell 2.6.0 and compatible Quickshell: startup/IPC toggles, keyboard and mouse navigation, pin/unpin, single and bulk deletion, no-bounce scrolling, image hover previews, long-text search, both languages, different monitor scales and paste into terminals and ordinary apps. Check new upstream versions separately before claiming support.

## Upstream and attribution

This is an independent project, not an official Caelestia component. It uses [Caelestia Shell](https://github.com/caelestia-dots/shell) modules and [Quickshell](https://quickshell.org/). Related upstream work: [issue #1385](https://github.com/caelestia-dots/shell/issues/1385) and [PR #2359](https://github.com/caelestia-dots/shell/pull/2359).

Developed by Zims-Xomis through hands-on testing and iterative AI-assisted implementation.

The following portions of `shell.qml` adapt techniques from Caelestia Shell v2.6.0 (GPL-3.0). Credit belongs to the respective upstream contributors:

- [services/Colours.qml](https://github.com/caelestia-dots/shell/blob/v2.6.0/services/Colours.qml): luminance-based colour adjustment and transparency handling, adapted for this standalone panel.
- [components/containers/StyledListView.qml](https://github.com/caelestia-dots/shell/blob/v2.6.0/components/containers/StyledListView.qml): elastic rebound and corrective flick handling, adapted in the original v2.2 implementation; these effects were subsequently removed in favour of bounded scrolling.

See the [upstream repository](https://github.com/caelestia-dots/shell) for contributor history and its license. Further attribution review may be needed. Artwork permissions for the screenshots remain unverified.

## License

The project source code is licensed under the [GNU General Public License v3.0](LICENSE), subject to any applicable upstream license and attribution requirements. Third-party artwork visible in screenshots is not covered by this code license. The remaining attribution and artwork review is deferred and has not been represented as completed.
