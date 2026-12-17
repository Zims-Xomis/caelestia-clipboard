# Caelestia Clipboard

An unofficial, standalone clipboard picker for Caelestia Shell, built with Quickshell (QML) and Python. It replaces the Fuzzel-based clipboard picker while keeping the shell's visual style.

**Version 2.2** · Tested on CachyOS with Hyprland and Caelestia Shell 2.6.0.

## Screenshots

![Light theme with pinned text and image entries](screenshots/light-mode.webp)

| Dark theme | Image hover preview |
| --- | --- |
| ![Dark theme](screenshots/dark-mode.webp) | ![Image preview](screenshots/image-preview.webp) |

Screenshots are from a temporary demonstration configuration; normal focus-loss and hover-dismiss behaviour remain enabled in the distributed code. Interface labels are currently in Russian. Wallpapers and thumbnail artwork are not part of the application.

## Features

- Dynamic Caelestia colours, light/dark themes and a bottom-aligned panel.
- Search, text/image filters and smooth kinetic scrolling without edge bounce.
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

## Install

From the extracted archive or a local checkout, back up any existing custom clipboard configuration, then run:

```sh
mkdir -p ~/.config/quickshell/clipboard
cp shell.qml clipboard_helper.py launch.sh ~/.config/quickshell/clipboard/
sh ~/.config/quickshell/clipboard/launch.sh
```

In your Hyprland keybindings, replace the existing `caelestia clipboard` command with `sh ~/.config/quickshell/clipboard/launch.sh`. For the Lua configuration on CachyOS, keep your existing binding syntax. Reload with `hyprctl reload`. Do not add a second binding for the same shortcut. Use the launch script for single-instance protection and toggling.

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

Image processing is local and sequential. Preview inputs are limited to 8 MiB and 32 million pixels; larger or unsupported images retain a placeholder. Automatic paste depends on the compositor and application accepting `wtype`; use copy-only when necessary. No measured total RAM or GPU usage is claimed.

## Upstream and attribution

This is an independent prototype, not an official Caelestia component. It uses [Caelestia Shell](https://github.com/caelestia-dots/shell) modules and [Quickshell](https://quickshell.org/). Related upstream work: [issue #1385](https://github.com/caelestia-dots/shell/issues/1385) and [PR #2359](https://github.com/caelestia-dots/shell/pull/2359).

Developed by Zims-Xomis through hands-on testing and iterative AI-assisted implementation.

The following portions of `shell.qml` adapt techniques from Caelestia Shell v2.6.0 (GPL-3.0). Credit belongs to the respective upstream contributors:

- [services/Colours.qml](https://github.com/caelestia-dots/shell/blob/v2.6.0/services/Colours.qml): luminance-based colour adjustment and transparency handling, adapted for this standalone panel.
- [components/containers/StyledListView.qml](https://github.com/caelestia-dots/shell/blob/v2.6.0/components/containers/StyledListView.qml): elastic rebound and corrective flick handling, adapted in the original v2.2 implementation; these effects were subsequently removed in favour of bounded scrolling.

See the [upstream repository](https://github.com/caelestia-dots/shell) for contributor history and its license. Further attribution review may be needed. Artwork permissions for the screenshots remain unverified.

## License

The project source code is licensed under the [GNU General Public License v3.0](LICENSE), subject to any applicable upstream license and attribution requirements. Third-party artwork visible in screenshots is not covered by this code license. Public distribution is pending review of any remaining attribution and artwork permissions.
