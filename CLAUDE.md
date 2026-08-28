# x6h-printer-driver

Swift CLI (`x6h`) that drives the X6h-4822 BLE thermal printer from macOS. Purpose: print
`ring-drill-template.svg` / `ring-gasket.dxf` at true 100 % scale (TinyPrint fit-to-width made a
100 mm bar come out 78 mm).

- `Sources/X6HCore` — protocol (`Packet`, `Commands`, `LineCodec`, `JobBuilder`), raster pipeline
  (`DocumentLoader` SVG/PDF/raster → `Document` in mm y-down; `DXFParser`; `Rasterizer` scale/crop/
  rotate/fit → 384-wide `Bitmap1`; `Ruler`), `Calibration` (JSON in ~/Library/Application Support/x6h),
  BLE transport.
- `Sources/x6h` — ArgumentParser CLI. `Sources/x6h-selftest` — unit checks (no XCTest on this Mac: CLT only, no Xcode).
- `Sources/x6h-gui` — SwiftUI app: `AppModel` (document, render options, debounced `Rasterizer.render`),
  `PrinterModel` (one `BLEPrinter`, same completion contract as the CLI's `sendJob`), views for page +
  crop overlay, minimap, paper preview, side panel, status bar, calibration sheet. `scripts/bundle.sh`
  makes `.build/x6h.app` (Info.plist in `Sources/x6h-gui/Resources`, ad-hoc signed → Bluetooth TCC
  re-prompts after every rebuild). Launch args `-rotate`/`-scale` exist for screenshots/automation.
- `x6h driver install|uninstall|status|serve|conf|job` — the system printer. macOS's stock `/usr/bin/ippeveprinter`
  (CUPS 2.3.4) runs from `~/Library/LaunchAgents/dev.sabaka.x6h.ipp.plist` as a child of `x6h driver serve`, with
  `-a x6h.conf` (`IPPDriver.conf`, generated) and `-c bin/ippcmd`, a 2-line shim that execs `bin/x6h driver job`.
  TCC (measured, not theory): the grant for the installed `bin/x6h` survives rebuilds; a separate helper binary
  (`x6h-ippcmd`, even with an embedded Info.plist) sat in "unknown" forever under launchd — hence everything that
  touches CoreBluetooth must run as `bin/x6h`. The CLI's Info.plist is linker-embedded (`__TEXT,__info_plist`). Facts: `-a` excludes `-f/-M/-m`, so formats are fixed to
  URF/PWG and macOS sends `image/urf` 8-bit gray at 203 dpi (48 mm page → 383 px); the command gets the spool
  file as argv[1]; stderr `STATE:/ERROR:/INFO:/ATTR:` feed the queue UI; never set `media-empty` (ippeveprinter
  blocks all jobs until it is cleared and nothing can) — use `media-needed`. `ipp2ppd` turns the conf's
  `rangeOfInteger` media size into `*CustomPageSize` 48 × 20…1000 mm. Queue uses `printer-error-policy=abort-job`.
  Pipeline: `RasterInput` (libcups reader) → `PageFit` (min-merge resample to calibration, dither, 384-dot fit,
  trailing trim: `PrintDefaults.trimTail`, per-job media-type `labels`/`continuous` overrides but cupsd never forwards
  media-type — only `media-col` size when non-default, `print-quality`, `print-color-mode`) → `JobBuilder` → `PrintSession` (shared by
  CLI/app/driver job). cupsd expands `-n` copies itself (multi-page URF); `IPPJob.sequence` covers direct IPP clients.
  A CUPS backend is impossible: backends run as `_lp` with no Bluetooth TCC path.
- Screenshots for docs: launch the app, find the window id via `CGWindowListCopyWindowInfo` (owner "x6h"),
  `screencapture -l <id>`. No webcam on this machine.
- Printer facts: 384 dots, nominal 8 dots/mm (203 dpi) — TinyPrint's profile says 200 dpi; head width 48 mm.
  Firmware reports "3.0.5D". `A3` status reply `00 12 29` = ok; busy bit never observed so far.
- Test patterns live in `examples/`; parzivail's protocol PDF is in `docs/` (git-ignored, 6.7 MB).
- Rotation is clockwise; crop/clip happen in document space before rotation, so "clip" always removes
  the document's bottom (rotated) or right (unrotated) edge. Captions in the SVG overflow its page.
- Calibration of this unit (2026-08-28): X 8.0000 dots/mm (384 dots = 48.00 mm exactly), Y 7.952 dots/mm
  (rulers 800→101 mm, 792→99.6 mm; SVG bar 100.2 → refined to 7.952). Feed axis is ~0.8 % slower than nominal.
  ⚠ calibration.json on disk (10:42Z) says X 8.0419 / Y 7.9302 — one of the two is stale; re-measure before trusting either.
- Completion: the printer answers a queued 0xA3 only after processing everything before it (~11 s for
  800 lines) — that reply is the completion signal; the busy bit was never seen.
- Preferred print settings (`PrintDefaults`, settings.json next to calibration.json) are shared by CLI and app;
  chosen 2026-08-28 from the test strips: energy 8000, Floyd–Steinberg, gamma 0.6.
- Status: v0.4 — CLI + app + calibration + quality patterns + system printer (driver phases A–C done).
  UI/UX design pass is Sable's: `docs/ui-brief-for-sable.md`.
- Tone: `Dithering` (threshold / FS / Bayer 4·8 + gamma) and `TestPatterns` (tone strip, energy detail block)
  are dot-space, not mm-space — deliberately independent of calibration.
- Out of scope so far: 4-bpp gray/LZO (`CF`), Classic-BT SPP, a CUPS backend (see above).
