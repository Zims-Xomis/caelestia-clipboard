# Arch packaging draft — v2.3

Build on Arch/CachyOS with existing compatible Caelestia Shell and Quickshell.
Run these commands as a normal user in this directory:

```sh
sudo pacman -S --needed base-devel pacman-contrib
updpkgsums
makepkg --verifysource
makepkg -si
makepkg --printsrcinfo > .SRCINFO
```

The initial zero digest intentionally prevents installation without calculating
the source archive checksum. The source commit is the v2.3 merge commit.
Review the downloaded archive before accepting its checksum.

Close the old panel before testing `caelestia-clipboard` from the terminal.
The package does not change the existing Hyprland binding. Once tested, change
only the command in the existing binding to `caelestia-clipboard`.
Do not run the old and packaged launchers concurrently. Existing settings at
`$XDG_CONFIG_HOME/quickshell/clipboard/settings.json` (default
`~/.config/quickshell/clipboard/settings.json`) and pin database are preserved.
The package installs application files under /usr/share/caelestia-clipboard,
and never copies files into a user's home during installation. A sample config
is installed there; defaults work without a personal config.

Test runtime QML imports, pins, search, images, paste and open/close IPC before
submitting. Check dependency names/providers against current Arch/AUR packages.
The existing Caelestia installation must supply the required fonts and cliphist
watchers. No new compatibility claim is made.

AUR submission: create an AUR account, register an SSH public key, then clone
the package's AUR repository over SSH. Copy only the final PKGBUILD and .SRCINFO
into it, commit and push. Verify that the name is available first. Do not commit
source archives, compiled packages or personal files. Review upstream licensing
and AUR submission rules before publishing.
