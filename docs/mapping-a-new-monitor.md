# Mapping a new monitor (about 10 minutes)

🎯 **BLUF:** every monitor numbers its settings its own way. You press the monitor's buttons, the script records the numbers, and you copy them into `config.json`.

You need: the monitor in front of you, its menu, and PowerShell in the repo's `src` folder.

## 1. Does it talk?

```powershell
.\monitor.ps1 list
```

You get a **capabilities string** like `vcp(10 12 14(01 05 06 08 0B) 60(0F 11 13) E0(00 01 02) ...)`.
- `vcp(...)` lists the codes it accepts. Numbers in brackets are the allowed values.
- Nothing printed? Turn **DDC/CI on** in the monitor menu, use a direct cable (no KVM), try again.

Standard codes (MCCS standard, most monitors follow it):

| Code | Setting |
|---|---|
| `0x10` | brightness (0-100) |
| `0x12` | contrast (0-100) |
| `0x14` | color preset |
| `0x60` | input source |
| `0xE0`-`0xFF` | maker-specific: often response time, dynamic contrast, low blue light |

## 2. Map one setting at a time

For each setting you care about (color mode, inputs, the maker-specific ones):

```powershell
.\monitor.ps1 watch 0x14 90
```

Then, on the monitor, go through each option of that setting, **3 seconds on each**, in an order you write down. The script prints every new value with a time. Match them to your list.

Unknown `0xE0`-`0xFF` codes: watch each one while you flip a menu option (Over Drive, Dynamic Contrast...). The code whose value changes is that option.

## 3. Check the write side

Some monitors report a value differently from the one you write. Test each value:

```powershell
.\monitor.ps1 set 0x14 1      # then look at the monitor menu: which mode is on?
```

Write down **write value → mode shown → value read back**. If read differs from write, add a `readBack` map (see the T27p-10 config).

Inputs: switch with `set 0x60 <value>` and note which computer appears. If the screen goes dark, press the monitor's input button to come back. Never trust the read value of `0x60`.

## 4. Watch for locks

Some modes block other settings. On the T27p-10:
- sRGB locks brightness.
- Dynamic Contrast On blocks color mode changes.

So in a profile, put the **unlocking step first** (e.g. Dynamic Contrast Off, then color mode, then brightness).

## 5. Install with your config

```powershell
copy .\config.json .\my-monitor.json   # edit it
..\install.ps1 -Config .\my-monitor.json
```

Set `monitor.match` to a piece of the `model(...)` text from step 1 if more than one monitor is connected.
