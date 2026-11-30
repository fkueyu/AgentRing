# Enclosure

[中文](README.zh.md) · [English](README.md)

A printable enclosure for the 64 mm, 24-LED WS2812B ring and its ESP32-C3
board. **V5 is the only version kept in the repository.**

## Photos

![Front and back of the 24-LED ring](photos/ring-front-back.webp)

The 24 × WS2812B ring, ESP32-C3 board and USB-C connector: LED side and back.
More: [vertical front/back](photos/ring-front-back-vertical.webp) ·
[PCB dimensions](photos/ring-dimensions.webp).

## V5

V5 is the final 0.60 mm squeeze of this design: one-piece body with a 1.80 mm
top plate and R1.50 rolled edge, snap-fit bottom plate and a USB-C overmold
pocket. The air gap in front of the LEDs is 2.00 mm; total height is 12.80 mm.
Below the LEDs there is no remaining clearance (0.50 mm connector clearance,
7.40 mm overmold mouth).

- Ring peak-to-peak brightness is 27.7 %: the LED dots read clearly through the
  plate.
- No easy-open recess: the plate's underside is a plain flat face, so the case is
  not meant to be opened (the snap still holds it without glue).
- About 20 cm³ / 24 g.
- Print the body upside down (top face on the bed, no bridges) and the bottom
  plate face-down; the carrier tube rises upwards. PETG is recommended for the
  snaps, PLA works for a few open/close cycles.
- Assembly: drop the board on the carrier tube, push the cartridge up into the
  body from below until the snaps click.

![V5 preview](enclosure/v5/AgentRing_Enclosure_V5_Preview.png)

## Files

`enclosure/v5/` contains the print-ready STLs (`01_Body_V5`, `02_BottomPlate_V5`),
the Blender source (`AgentRing_Enclosure_V5.blend`), preview renders, a zipped
bundle and print/assembly notes (`Printing and Assembly.txt` in English,
`打印与装配.txt` in Chinese). `build_enclosure.py` regenerates the model in
Blender; `optics/` holds the optical checks used for the V5 numbers.

STLs are in millimetres, already oriented for printing at 100 %. The enclosure
expects a 64 mm ring board, 1.6 mm thick, with 6.5 mm from the PCB to the top of
the USB-C shell.
