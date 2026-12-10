# Lenovo ThinkVision T27p-10: what was tested

🎯 **BLUF:** all six controls used by the profiles were mapped and checked on the real monitor (firmware LB1.1). A person read the menu after each write.

## The monitor (Lenovo spec sheet)

- 27" IPS, 3840x2160, **60 Hz** on every input. **No FreeSync / Adaptive Sync, no HDR** (also absent from its EDID).
- 99% sRGB, 350 cd/m² at brightness 100, contrast 1000:1.
- Response time: **6 ms** in Over Drive Normal, **4 ms** in Extreme. Lenovo: Extreme "may result in reduced display quality" in fast motion.
- Inputs: USB-C (DP 1.2 Alt Mode), DisplayPort 1.2, HDMI 2.0.
- User guide: on USB-C, *USB Source Selection = USB 3.0* gives 4K at **30 Hz**, USB 2.0 gives 60 Hz.

So for games, the monitor can only offer: faster pixels (Over Drive), brightness, contrast. Refresh rate and sync are fixed.

## Codes

| Setting | Code | Write | Read back |
|---|---|---|---|
| Brightness | `0x10` | 0-100 | same |
| Contrast | `0x12` | 0-100 | same |
| Color mode | `0x14` | 1 sRGB, 5 Reddish, 6 Neutral, 8 Bluish, 11 Custom | sRGB **6**, Reddish 5, Neutral **1**, Bluish 8, Custom **2**, Low Blue Light 11 |
| Input | `0x60` | 15 DisplayPort, 17 HDMI, 19 USB-C | lags: **do not use** |
| Over Drive | `0xE0` | 0 Off, 1 Normal, 2 Extreme | same |
| Dynamic Contrast | `0xEA` | 0 Off, 1 On | same |

- **Low Blue Light** can only be set from the monitor menu.
- "Reddish" is the **6500K** preset (the standard white for sRGB content), despite the name.

## Quirks found

| Quirk | Effect | Handled by |
|---|---|---|
| Back-to-back commands are dropped | brightness stayed at 85 | write, wait 400 ms, read back, retry ×4 |
| sRGB mode locks brightness at 85 | brightness writes ignored | profiles use Reddish (same 6500K white) |
| Dynamic Contrast On blocks color writes | color mode ignored | profiles turn it off first |
| Reads fail now and then while busy | empty values | reads retry ×3 |
| Input read lags | reported the previous input | input is write-only |
| Switching works from an inactive input | a PC can call the monitor back to itself | nothing needed |

## Values: measured vs chosen

- **Measured:** every code and quirk above.
- **Chosen, not measured:** brightness 35 (dev) and 70 (game). No light meter was used. Tune by eye: match the screen's white to a sheet of paper under your room light.
- **Over Drive Extreme** is the game profile's choice. Check for halos on [testufo.com/ghosting](https://www.testufo.com/ghosting); drop to Normal (1) if you see them.
