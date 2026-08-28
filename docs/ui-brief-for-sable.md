# x6h — UI/UX brief for Sable

**From:** Cheetah (executor) via Sabaka · **Repo:** https://github.com/AlexSabaka/x6h-printer-driver
**Ask:** design pass on a small macOS utility whose functional v1 already exists. Mockups + rationale;
Cheetah implements in SwiftUI.

## What it is

A one-window macOS app that prints to a cheap 48 mm BLE thermal printer (X6h) at **exact physical
scale**. Sabaka uses it for drill templates, gaskets, snippets of datasheets/PDFs, quick notes.
The printer is 384 dots wide (48.0 mm), unlimited length, 1-bit black/white, ~11 s per 10 cm.

Core promise: **what you see in the paper preview is byte-for-byte what prints.** Nothing else in the
design may compromise that.

## The workflow (in order of frequency)

1. Get a file in: drag-drop / ⌘O / Finder "Open With" — PDF (multi-page), SVG, DXF, PNG/JPG.
2. Pick the page (PDF) — a thumbnail minimap.
3. Choose the region: drag a rectangle on the page; default is "auto" = the ink bounding box.
4. Rotate 0/90/180/270 (a 100 mm ruler must run *along* the paper, so 90° is common).
5. Scale: 100 % (the whole point) or "fit width"; sometimes 50 %.
6. Glance at the paper preview (48 mm strip, warnings such as "clipped 1.7 mm"), press Print.
7. Rarely: margins, alignment, threshold/dither, printer energy; once: calibration.

## Current v1 layout (functional, not designed)

```
+--------------------------------------------------------------------------------------+
| [folder]  x6h            page 3 / 12   rotate [0 | 90 | 180 | 270]  scale [100 %] [100 %] [Fit width] |
+--------+---------------------------------------+-------------------------------------+
| page   |  Page view, unrotated                 |  Paper preview (48 mm strip, 1×/2×) |
| thumbs |  drag = crop rect · handles · 2-click |  "25.3 × 100.3 mm · 796 lines"      |
| (PDF)  |  = auto                               |  ⚠ clipped 1.75 mm …                |
|        |  [crop 100.3 × 25.2 mm @ x 0.9 y 0.9] |-------------------------------------|
|        |                            [fit|2×|4×]|  Form: Crop x/y/w/h · Layout        |
|        |                                       |  (margins, align) · Image           |
|        |                                       |  (threshold/dither/AA, DXF stroke)  |
|        |                                       |  · Printer (energy, blackening…)    |
+--------+---------------------------------------+-------------------------------------+
| ● X6h-4822 (fw 3.0.5D) · ok      cal X 8.000 · Y 7.952 dots/mm  [progress]  [ Print ] |
+--------------------------------------------------------------------------------------+
```

States that exist and need a look: empty (no document), rendering, "too wide — rotate/crop/clip"
error, printer disconnected / connecting / ready / printing (progress) / error (paper out, cover,
overheat, low battery), drop-target highlight, calibration sheet (print ruler → type two measured
numbers → save).

## Decisions already made (don't re-litigate)

- Single window, SwiftUI, macOS 13+, native controls, no custom chrome. Light + dark.
- Crop is edited in **document space (unrotated)**; the paper preview shows the rotated result.
- Rotation is clockwise. Overflow > 3 mm is refused unless the user opts in; ≤ 3 mm clips with a warning.
- Preview = truth. It is a 384-px-wide bitmap; it may be shown at 1× or 2× but never smoothed.
- Settings persist across launches; per-document state (crop, rotate, scale) does not.

## What we want from you

1. **Main window** at ~1000 × 640 and at a sane minimum (~820 × 520). Where do rotate / scale /
   fit live so they read as "output" controls, not document controls? Is the sidebar Form right, or
   should the rare stuff collapse? Does the paper strip deserve to be vertical (it *is* a strip)?
2. **Crop interaction**: discoverability of "drag to select", the auto/explicit distinction (dashed vs
   solid today), handle style, the size readout — and how "Fit width" relates visually to the crop.
3. **Minimap** for PDF pages: width, selected state, loading state, 1–100+ pages.
4. **Status bar / print affordance**: connection state, calibration summary, progress, errors.
   Should Print be a big bar-button, a toolbar item, or both?
5. **Calibration sheet**: 3 steps (print ruler, measure with calipers, enter X/Y). Make it obvious
   which number is which (X across the head = frame width; Y along the feed = frame length).
6. Empty state / drop target copy. Icon if you feel like it (thermal-printer-shaped, monochrome-friendly).

Deliver as annotated mockups (Figma or images) + a short notes list: spacing, type sizes, SF Symbol
names, colours for states. Cheetah maps it 1:1 to SwiftUI; anything that needs custom drawing is
fine if it's justified.

## Constraints Cheetah will hold you to

- No Xcode on the build machine: SwiftUI code only, no storyboards/xibs, assets embedded.
- Everything must remain operable with keyboard + one hand on the printer (big targets, ⌘P prints).
- The preview strip must show real pixels; no "pretty" anti-aliased rendering of the print.
