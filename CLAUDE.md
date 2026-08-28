# x6h-printer-driver

Swift CLI (`x6h`) that drives the X6h-4822 BLE thermal printer from macOS. Purpose: print
`ring-drill-template.svg` / `ring-gasket.dxf` at true 100 % scale (TinyPrint fit-to-width made a
100 mm bar come out 78 mm).

- `Sources/X6HCore` — protocol (`Packet`, `Commands`, `LineCodec`, `JobBuilder`), raster pipeline
  (`DocumentLoader` SVG/PDF/raster → `Document` in mm y-down; `DXFParser`; `Rasterizer` scale/crop/
  rotate/fit → 384-wide `Bitmap1`; `Ruler`), `Calibration` (JSON in ~/Library/Application Support/x6h),
  BLE transport.
- `Sources/x6h` — ArgumentParser CLI. `Sources/x6h-selftest` — unit checks (no XCTest on this Mac: CLT only, no Xcode).
- Printer facts: 384 dots, nominal 8 dots/mm (203 dpi) — TinyPrint's profile says 200 dpi; head width 48 mm.
  Firmware reports "3.0.5D". `A3` status reply `00 12 29` = ok; busy bit never observed so far.
- Test patterns live in the repo root; protocol PDF is parzivail's blog post (git-ignored, 6.7 MB).
- Rotation is clockwise; crop/clip happen in document space before rotation, so "clip" always removes
  the document's bottom (rotated) or right (unrotated) edge. Captions in the SVG overflow its page.
- Calibration of this unit (2026-08-28): X 8.0000 dots/mm (384 dots = 48.00 mm exactly), Y 7.952 dots/mm
  (rulers 800→101 mm, 792→99.6 mm; SVG bar 100.2 → refined to 7.952). Feed axis is ~0.8 % slower than nominal.
- Completion: the printer answers a queued 0xA3 only after processing everything before it (~11 s for
  800 lines) — that reply is the completion signal; the busy bit was never seen.
- Status: Phases A–C done; both patterns printed at true scale with `--rotate 90`.
- Out of scope so far: 4-bpp gray/LZO (`CF`), Classic-BT SPP, CUPS/GUI.
