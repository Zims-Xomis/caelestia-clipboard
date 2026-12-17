# Release checklist — v2.3

## Automated checks
- [x] Python syntax, backend regression tests, image processing and installer tests.
- [x] JavaScript settings and list reconciliation tests.
- [x] Shell syntax checks.
- [ ] Recheck CI against the exact release commit.

## Desktop acceptance
The developer confirmed all 12 interactive acceptance checks on the installed RC, including copy and paste of text/images, filtering, search, pins, deletion, scrolling, hover previews and focus-loss dismissal. This is a manual user-reported result, not an automated compositor test.

Use an existing Caelestia Shell 2.6.0 installation. Use disposable sample entries, not a valuable clipboard history, for destructive tests.
- [ ] Install/update with existing settings and pins; verify backup.
- [x] Open, close, reverse animation and focus-loss dismissal.
- [x] Test short and long text, image thumbnails and hover previews (including rapid switching).
- [x] Scroll using mouse wheel/touchpad; check end boundaries.
- [x] Pin/unpin; test single removal and clear history while preserving pins.
- [x] Search beyond displayed preview; test all filters and keyboard navigation.
- [x] Verify copy and paste of text and images.
- [ ] Separately verify copy-only and terminal-specific paste shortcuts.
- [ ] Verify both languages, custom dimensions and different monitor scales.
- [ ] Verify no clipboard panel/helper processes remain after closing.

## Observed performance (developer laptop, informal test)
Intel Core i5-12600H / RTX 4050 Laptop GPU, CachyOS + Hyprland. The user reported the following measurements during RC development, not a controlled benchmark:

- Open panel, Quickshell process: RSS 212504 KiB, PSS 96095 KiB, private clean + dirty 63608 KiB, swap 0 KiB.
- Interactive scrolling and image hover: average sampled CPU 8.50% of one logical CPU; RSS average 201.7 MiB, peak 256.1 MiB across detected project processes.
- Initial closed interval: no detected project processes.
- The closing interval included time before the panel was dismissed and is not a steady-state measurement.

RSS includes shared mappings. PSS apportions shared pages. Short-lived helpers may be missed; GPU use and startup latency have not been independently measured. These results are not promises for other machines.

## Publication
- [ ] Further upstream attribution review (existing notices retained; not verified complete).
- [ ] Artwork-permission review (deferred by maintainer; new media not uploaded as part of this source release).
- [ ] Merge the accepted code into main (maintainer requested publication with remaining checks recorded as unverified).
- [ ] Publish tag and release notes for v2.3 from the accepted commit.
- [ ] Verify a clean installation from the release source archive.
