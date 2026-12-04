# Ark upstream sync log

## Browsa

Last full review marker: `a39e03e`. Selected Mac changes reviewed through Browsa 1.4.2 (`3d0bb684`).

- Ported edge-hover sidebar dismissal (`ec6ee4c`), Downloads file drags (`b8b6240`) and the YouTube Mix navigation fix (`900779a`).
- Adapted the Capture editor (`198204f`) to Ark’s existing area, visible-page and full-page capture paths. Little Ark (`4241dd1`) gained window-local navigation shortcuts and bounded cascading. Shared tabs (`a23c20a`) retain Ark’s per-window mirroring and support moving an ordinary Today tab to another existing window when mirroring is off.
- Hosted account sync and its production service configuration are deferred. This selective port does not advance the full review marker.

## Search

Current upstream marker: `ac1ecd3`.
