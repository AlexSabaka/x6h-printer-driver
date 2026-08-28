# x6h

Native macOS (arm64) command-line driver for the **X6h** family of BLE "cat" thermal printers
(384-dot Seiko-clone head, Jieli AC6956C, `51 78` packet protocol, TinyPrint app on the phone).

Built to print drill/gasket templates at **exactly 100 % scale** — no phone, no fit-to-page.

![x6h.app](docs/screenshot.png)

Three front ends on one core: the **`x6h` CLI** (automation, scripts, a future MCP), **`x6h.app`**
(open a PDF/SVG/DXF/image, pick the page, drag the region, rotate, scale, print), and a **system printer**
(`x6h driver install` → ⌘P from any app, AirPrint from a phone).

## Build

```sh
swift build -c release          # → .build/release/x6h  (CLI)
scripts/bundle.sh --open        # → .build/x6h.app       (GUI; no Xcode needed)
swift run x6h-selftest          # protocol/raster unit checks (no XCTest needed)
```

Requires macOS 13+, Apple Silicon or Intel. Bluetooth permission: the CLI inherits the terminal's;
the app asks once (ad-hoc signed; if a rebuild re-asks, sign with a stable identity).
Prebuilt binaries are attached to the [releases](https://github.com/AlexSabaka/x6h-printer-driver/releases).

## The app

- Drop a file on the window, ⌘O, or Finder → Open With. Multi-page PDFs get a thumbnail minimap.
- The page is shown unrotated; **drag** a rectangle to choose what prints (double-click = auto ink
  bounds, handles resize, numbers in the side panel). Rotate ⌘] / ⌘[, actual size ⌘0, fit width ⌘1.
- The **paper preview** is the exact 384-dot bitmap that will be sent — never smoothed, never guessed.
  Warnings (clipping, too wide) show there.
- Side panel: margins, alignment, threshold/dither/anti-alias, DXF stroke width, raster width, printer
  energy/blackening/speed/tail feed. Settings persist; per-document crop/rotate/scale do not.
- Status bar: connection, calibration summary (click → calibration sheet, ⌘⇧C), progress, **Print** (⌘P).
- Printer menu: connect, feed 1 / 5 cm (⌘⇧F), calibrate.
- Launch arguments for automation: `open -a x6h.app file.svg --args -rotate 90 -scale 0.5`.

## The CLI

```sh
x6h scan [--all] [--seconds 5]                 # list printers (X6h-XXXX)
x6h status                                     # state / firmware string
x6h feed 48                                    # feed 48 dot-lines (≈ 6 mm); negative retracts
x6h print file.{svg,pdf,dxf,png,jpg} [--rotate 90] [--crop auto|none|x,y,w,h] [--preview out.png] [--dry-run]
x6h calibrate                                  # print the ruler; then measure and store:
x6h calibrate --measured-x 47.9 --measured-y 152.3
x6h raw --cmd A8 --payload 00                  # send any command, dump replies
```

### Printing at true scale

`print` renders vector input (SVG via CoreSVG, PDF via CoreGraphics, DXF via a built-in reader for
LINE/CIRCLE/ARC/POLYLINE) straight to printer dots using the stored dots-per-mm for each axis —
no fit-to-page, ever. Defaults: `--crop auto` trims to the ink bounding box, `--rotate 0`,
`--align center`. If the printed area is wider than the 48 mm head it is clipped by up to 3 mm
(with a warning) from the document's far edge; larger overflow is refused unless `--clip`.
Useful flags: `--threshold 160` (anti-aliased hairlines survive), `--no-antialias`, `--dither`
(photos), `--stroke-mm 0.2` (DXF line width), `--width-mm` (physical size for raster input),
`--dpmm-x/--dpmm-y` or `--dpi-x/--dpi-y` (one-off scale override), `--preview out.png --preview-scale 2`.

Print-side knobs: `--energy` (0xAF, default 5000), `--speed` (0xBD, 10), `--blackening` (0xA4, 3),
`--feed` (tail feed lines, 144), `--raw-lines`, `--dry-run [--hex]`.

### Quality tests

Geometry is one calibration; tone is another. Two dot-exact patterns (no geometry dependence):

```sh
x6h test tone [--gammas 1.0,0.7,0.5] [--modes none,fs,bayer4,bayer8]   # gradient + patches per dither mode
x6h test energy [--energies 3000,4500,6000,8000,10000] [--blackenings 3] # one detail block per combination
```

Read the tone strip to choose `--dither` and `--gamma` (thermal dot gain makes midtones print dark;
`--gamma 0.7`-ish usually linearises them). Read the energy sweep to choose `--energy`/`--blackening`:
solid block fully black, 1-dot lines still separate, 1-px checker not smeared, 8 px text legible.
The app has both under Printer → Print Tone Test / Print Detail Block and exposes dither mode + gamma.

### Preferred settings

```sh
x6h defaults                                   # show
x6h defaults --energy 8000 --dither fs --gamma 0.6 [--trim off]
```

Stored in `~/Library/Application Support/x6h/settings.json` next to the calibration; the CLI uses
them as flag defaults and the app loads/saves the same file from its Printer / Image sections.

### Calibration

The head has 384 dots on nominally 8 dots/mm; the feed axis is whatever the stepper does
(measured ~1.5× nominal on this unit). `x6h calibrate` prints a frame 384 dots × 100 mm-nominal.
Measure the frame's **outer** width and length with calipers and feed the numbers back with
`--measured-x/--measured-y`; the tool stores dots/mm per axis in
`~/Library/Application Support/x6h/calibration.json` (`--show`, `--reset`, `--set-x/--set-y`).
Every later `print` uses those factors.

Test patterns in `examples/`: `ring-drill-template.svg` (100 mm bar, 4 × Ø12 hubs, 48 × Ø1.5 holes)
and `ring-gasket.dxf` (100 × 25 mm outline) — print with `--rotate 90`.

## System printer (⌘P from any app)

`x6h driver install` registers **X6h** as a regular macOS printer — IPP Everywhere / AirPrint class,
so phones on the LAN see it too. macOS's own `/usr/bin/ippeveprinter` runs from a per-user LaunchAgent
(`~/Library/LaunchAgents/dev.sabaka.x6h.ipp.plist`, program `x6h driver serve`) with the attributes in
`x6h.conf`, and runs `x6h driver job` (through a two-line `ippcmd` shim) for every job: cupsd renders
the page to 8-bit gray at 203 dpi (Apple raster), the command resamples it to the calibrated head/feed
pitch, dithers with the preferred settings, trims the blank tail and prints over BLE. Nothing is scaled
to fit. Copies and multi-page documents print as consecutive blocks on one connection.

```sh
swift build -c release
.build/release/x6h driver install [--port 8631] [--local] [--debug]   # binaries → App Support, agent, lpadmin -m everywhere
.build/release/x6h driver status
.build/release/x6h driver uninstall [--purge]
```

- Paper sizes: 48 × 50 / 100 / 150 / 200 / 297 mm and *Custom* (48 × 20…1000 mm via "Manage Custom Sizes…").
- The strip normally ends 2 mm after the last ink row; `x6h defaults --trim off` prints the full page length
  (labels, tear-off consistency). The dialog's *Media Type: Labels* does the same per job, but only for clients
  that forward it (AirPrint from a phone, `ipptool`) — macOS's cupsd drops `media-type` on its way out.
- Log: `~/Library/Logs/x6h/ipp.log`. Failures (printer off, no paper, cover open, page wider than the head)
  show as the job's message in the printer queue window; the queue is not paused.
- Bluetooth: everything that touches the radio runs as the installed `x6h` binary (the agent and, via the
  shim, each job) — allow it when macOS asks (System Settings › Privacy & Security › Bluetooth). That grant
  has survived rebuild + reinstall cycles; a second helper binary did not, which is why there is none.
- Keep the dialog at Scale 100 % and pick an X6h paper size. Raster images are scaled by the dialog and by
  cupsd's image filter; for a true-size PNG use `x6h print --width-mm` or the app.
- `x6h driver serve` runs the same thing in the foreground (add the queue once with `lpadmin -p X6h -E -v
  ipp://localhost:8631/ipp/print -m everywhere`); `x6h driver conf` prints the attribute file.
- Conformance: `ipptool … ipp-everywhere.test` passes except `image/jpeg` (formats are fixed by `-a`) and
  `overrides-supported` (deliberately not advertised: page overrides are not implemented).
- Why not a CUPS backend: cupsd runs backends as `_lp` outside the login session, where CoreBluetooth
  cannot ask for permission (Apple's own Bluetooth backend relies on a private entitlement), and macOS 26
  has dropped PPD-based drivers.

## Layout

```
Sources/X6HCore     protocol · raster pipeline (SVG/PDF/DXF/raster → 384-dot bitmap) · BLE transport · calibration
Sources/x6h         the CLI, incl. `x6h driver …` (system-printer installer/agent) and `driver job` (URF/PWG → BLE)
Sources/x6h-gui     the SwiftUI app (scripts/bundle.sh wraps it into x6h.app)
Sources/x6h-selftest  unit checks as a plain executable
examples/           the two test patterns this was built for
docs/               screenshot, UI brief for the design pass, parzivail's protocol write-up (not committed)
```

## Protocol notes (X6h-4822, firmware "3.0.5D")

- BLE service `AE30`, write `AE01` (write-without-response, MTU 182), notify `AE02`.
- Packet `51 78 | cmd | dir | len u16le | payload | crc8(payload, poly 0x07) | FF`.
- Flow control from printer: `AE 10` pause, `AE 00` resume.
- Print job (mirrors TinyPrint): `A4 quality` → `AF energy` → `BE mode` → `BD speed` →
  one packet per scanline (`BF` RLE if ≤ 48 B else `A2` raw, LSB = leftmost pixel, 1 = black),
  `BD` again every 200 lines → `A1 feed + 11` → `A3 status`.
- USB-C on the printer is charge-only.
- Measured on this unit: head exactly 8.000 dots/mm; feed axis 7.952 dots/mm (0.6 % slow) — hence per-axis calibration.

Sources: [parzivail's write-up](https://parzivail.github.io/ble-thermal-printer/),
[nazarovmi/tinyprint-x6h](https://github.com/nazarovmi/tinyprint-x6h),
[Dejniel/TiMini-Print](https://github.com/Dejniel/TiMini-Print).

## License

MIT.
