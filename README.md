# x6h

Native macOS (arm64) command-line driver for the **X6h** family of BLE "cat" thermal printers
(384-dot Seiko-clone head, Jieli AC6956C, `51 78` packet protocol, TinyPrint app on the phone).

Built to print drill/gasket templates at **exactly 100 % scale** — no phone, no fit-to-page.

## Build

```sh
swift build -c release          # → .build/release/x6h
swift run x6h-selftest          # protocol unit checks (no XCTest needed)
```

Requires macOS 13+. Bluetooth permission is granted to the terminal you run it from.

## Use

```sh
x6h scan [--all] [--seconds 5]                 # list printers (X6h-XXXX)
x6h status                                     # state / firmware string
x6h feed 48                                    # feed 48 dot-lines (≈ 6 mm); negative retracts
x6h print image.png [--energy 5000] [--speed 10] [--blackening 3] [--feed 144] [--dry-run --hex]
x6h raw --cmd A8 --payload 00                  # send any command, dump replies
```

## Protocol notes (X6h-4822, firmware "3.0.5D")

- BLE service `AE30`, write `AE01` (write-without-response, MTU 182), notify `AE02`.
- Packet `51 78 | cmd | dir | len u16le | payload | crc8(payload, poly 0x07) | FF`.
- Flow control from printer: `AE 10` pause, `AE 00` resume.
- Print job (mirrors TinyPrint): `A4 quality` → `AF energy` → `BE mode` → `BD speed` →
  one packet per scanline (`BF` RLE if ≤ 48 B else `A2` raw, LSB = leftmost pixel, 1 = black),
  `BD` again every 200 lines → `A1 feed + 11` → `A3 status`.
- USB-C on the printer is charge-only.

Sources: [parzivail's write-up](https://parzivail.github.io/ble-thermal-printer/),
[nazarovmi/tinyprint-x6h](https://github.com/nazarovmi/tinyprint-x6h),
[Dejniel/TiMini-Print](https://github.com/Dejniel/TiMini-Print).
