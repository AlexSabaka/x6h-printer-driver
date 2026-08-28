# x6h-printer-driver

Swift CLI (`x6h`) that drives the X6h-4822 BLE thermal printer from macOS. Purpose: print
`ring-drill-template.svg` / `ring-gasket.dxf` at true 100 % scale (TinyPrint fit-to-width made a
100 mm bar come out 78 mm).

- `Sources/X6HCore` — protocol (`Packet`, `Commands`, `LineCodec`, `JobBuilder`), raster, BLE transport.
- `Sources/x6h` — ArgumentParser CLI. `Sources/x6h-selftest` — unit checks (no XCTest on this Mac: CLT only, no Xcode).
- Printer facts: 384 dots, nominal 8 dots/mm (203 dpi) — TinyPrint's profile says 200 dpi; head width 48 mm.
  Firmware reports "3.0.5D". `A3` status reply `00 12 29` = ok; busy bit never observed so far.
- Test patterns live in the repo root; protocol PDF is parzivail's blog post.
- Out of scope so far: 4-bpp gray/LZO (`CF`), Classic-BT SPP, CUPS/GUI.
