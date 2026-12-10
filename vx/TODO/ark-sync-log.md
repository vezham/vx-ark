# Ark upstream sync log

## Browsa

Last full review marker: `a39e03e`. Latest incremental review: `7679770e` (all three commits after `3d0bb684`).

- Plain HTTP links (`924810e`): enabled WebKit's web-content ATS exception on Mac and iOS. Both navigation delegates already use Ark's HTTPS-first preference and local-host rules.
- Save to Photos (`368e5d9`): added the iOS add-only Photos usage description for WebKit's image menu.
- Same-day releases (`7679770e`): Ark's What's New sheet, internal page and docs already use the same newest-first Markdown source. Ark has no date-based website generator to port.

- Ported edge-hover sidebar dismissal (`ec6ee4c`), Downloads file drags (`b8b6240`) and the YouTube Mix navigation fix (`900779a`).
- Adapted the Capture editor (`198204f`) to Ark’s existing area, visible-page and full-page capture paths. Little Ark (`4241dd1`) gained window-local navigation shortcuts and bounded cascading. Shared tabs (`a23c20a`) retain Ark’s per-window mirroring and support moving an ordinary Today tab to another existing window when mirroring is off.
- Hosted account sync and its production service configuration are deferred. This selective port does not advance the full review marker.

## Search

Current upstream marker: `ac1ecd3`.
