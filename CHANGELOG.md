# Changelog

## 2.3

### Interface
- Use the individual row removal transition when clearing ordinary history.
- Keep kinetic scrolling smooth and stop at list boundaries without elastic bounce or corrective flicks.
- Wrap text previews across up to three lines, with an ellipsis for longer text; copying still restores the original content.
- Keep image previews visible during the asynchronous quality upgrade and closing fade; discard obsolete hover requests.

### Reliability and performance
- Bound clipboard decoder reads and enforce subprocess deadlines.
- Search text contents asynchronously, with bounded input, time and memory; keep immediate preview matching.
- Avoid redundant history reads for complete previews and unnecessary decoder processes for single-word searches.
- Reconcile list models incrementally, batch contiguous removals and share filtered results across pages.
- Close SQLite connections explicitly; preserve existing pins and their identities.

### Configuration and installation
- Add optional English/Russian labels and validated settings for dimensions, animation speed, scrolling velocity and full-text search.
- Extract shared UI helpers and the scrollbar component.
- Add a dependency-checking installer with backups, settings preservation and protection against updating an active panel.
- Add backend, image, model, configuration and installer regression tests in GitHub Actions.

### Compatibility
- Target: CachyOS / Hyprland with Caelestia Shell 2.6.0 and compatible Quickshell.
- The developer confirmed the interactive acceptance checks on the target setup. Additional configuration and installation checks and artwork review remain unverified. No new compositor or upstream version compatibility is claimed.

## 2.2

- Initial standalone clipboard picker with Caelestia styling, persistent pins, filters, image previews, copy-only and automatic paste modes.
- GPL-3.0 licensing and upstream attribution documented.
