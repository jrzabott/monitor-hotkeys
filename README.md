# monitor-hotkeys

🎯 **BLUF:** one key press switches your monitor's **input** or **picture profile** on Windows.
No app, no driver, **no admin**. Plain PowerShell talks to the monitor through the video cable.

```
Ctrl+Alt+F9     ->  dev profile   (dimmer, steady)
Ctrl+Alt+F10    ->  game profile  (brighter, fastest pixels)
Ctrl+Alt+1/2/3  ->  input DisplayPort / HDMI / USB-C
```

> ⚠️ **Does not work through a capture device.** A capture card (or a KVM, many docks, VGA/DVI adapters) between the PC and the monitor drops DDC/CI, the channel this tool uses. That PC then cannot switch anything. Connect it **directly** to the monitor.

Built and tested on a **Lenovo ThinkVision T27p-10** (Windows PowerShell 5.1 and PowerShell 7). Other monitors work after a 10-minute mapping: [guide](docs/mapping-a-new-monitor.md).

**Jump to:** [Run](#run) · [Install on another computer](#install-on-another-computer) · [Troubleshoot](#troubleshoot) · [Remove completely](#remove-completely)

---

## Run

```powershell
git clone https://github.com/jrzabott/monitor-hotkeys.git
cd monitor-hotkeys
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

**What `install.ps1` does** (run it again any time to update):
1. Copies `src\` to `%LOCALAPPDATA%\MonitorHotkeys`. Your own `config.json` there is **kept**.
2. Adds **Monitor Hotkeys** to your Startup folder: the listener starts **hidden at every logon**.
3. Starts the listener now and prints its log. You want lines ending in `ok`.

**The hotkeys** live in `config.json` (`hotkeys` section). The listener claims them, then sleeps until one is pressed (**0% CPU**).

**Forgot the keys?** Look at the **tray icon** (a small blue monitor, near the clock):
- **at logon** a short notice lists every hotkey;
- **right-click** it: every hotkey (click one to run it), *Open config*, *Open log*, *Exit*;
- a key press that **fails** pops a notice instead of failing in silence.

Or type `.\monitor.ps1 keys`. Hide the logon notice with `"ui": { "startupHint": false }` in `config.json`.

**Command line**, for everything else:

```powershell
cd $env:LOCALAPPDATA\MonitorHotkeys
.\monitor.ps1 keys                 # the hotkeys in use
.\monitor.ps1 get                  # current values
.\monitor.ps1 set 0x10 40          # one setting: brightness = 40
.\monitor.ps1 profile dev          # apply a profile
.\monitor.ps1 input hdmi           # switch input
.\monitor.ps1 list                 # what the monitor says it supports
.\monitor.ps1 watch 0x14 90        # print changes while you press monitor buttons (for mapping)
```

**Tune a profile:** edit `%LOCALAPPDATA%\MonitorHotkeys\config.json`. It applies on the **next key press**, no restart.

| Setting | dev | game | Why |
|---|---|---|---|
| Dynamic Contrast | Off | Off | when On it changes brightness by itself **and blocks color changes** |
| Color mode | Reddish (6500K) | Reddish (6500K) | standard white. `sRGB` **locks brightness at 85** |
| Over Drive | Normal | **Extreme** | pixel response 6 ms vs 4 ms (Lenovo spec). Extreme can show halos |
| Brightness | 35 | 70 | starting points, tune by eye |
| Contrast | 85 | 85 | unchanged |

Full test log: [docs/lenovo-t27p-10.md](docs/lenovo-t27p-10.md).

---

## Install on another computer

Each computer that should switch the monitor needs **its own install** (its own keyboard sends the keys).

**Requirements**

| Need | Why |
|---|---|
| Windows 10 or 11 | `dxva2.dll` and Windows PowerShell 5.1 are built in |
| **DDC/CI On** in the monitor menu | DDC/CI (Display Data Channel / Command Interface) is the channel the commands travel on |
| A **direct** DisplayPort, HDMI or USB-C cable | VGA/DVI adapters drop DDC/CI. So do **capture cards**, even in passthrough |
| **No KVM** in between | many KVM switches and some docks do not pass DDC/CI |
| A normal user account | no admin: everything lives in your profile |

**Steps**
1. `git clone` and `.\install.ps1`, exactly as in [Run](#run).
2. **1-minute test:**
   - `.\monitor.ps1 list` shows your monitor.
   - `Ctrl+Alt+F9` then `Ctrl+Alt+F10`: brightness changes.
   - `Ctrl+Alt+1` goes to DisplayPort, `Ctrl+Alt+2` back to HDMI (use your own inputs).
3. **Same monitor:** keep the bundled config.
   **Different monitor:** map it first with [docs/mapping-a-new-monitor.md](docs/mapping-a-new-monitor.md), then `.\install.ps1 -Config .\my-monitor.json`.

> A computer can switch the monitor **away** from itself and, on most monitors, **back** again: the monitor keeps listening on every connected input. Verified on the T27p-10.

---

## Troubleshoot

Start with the log: `%LOCALAPPDATA%\MonitorHotkeys\monitor-hotkeys.log`.
The newest lines must show `register ... ok` for each key, then `listening`.

| Symptom | Cause | Fix |
|---|---|---|
| Log says `TAKEN by another app (Win32 error 1409)` | another app claimed that key first | wait: it **retries every 30 s**. Or change the key in `config.json` and run `install.ps1` again |
| `list` says **NO DDC/CI REPLY**, or a key gives *No display answers DDC/CI* | DDC/CI is off, or something in the cable path drops it: **capture card**, KVM, dock, adapter | turn DDC/CI On in the monitor menu; connect the PC **directly** to the monitor |
| *No display matched 'T27p'* | the display Windows sees is not the monitor in `config.json` (e.g. a capture card's own name) | same as above, or set `monitor.match` for your monitor |
| Notice *not fully applied* | the monitor ignored a step (log lists which code) | check the locks below; press again |
| Nothing after a reboot, no new log lines | autostart is disabled | Task Manager > **Startup apps** > *Windows PowerShell* (Monitor Hotkeys) must be **Enabled** |
| Brightness will not change | `sRGB` color mode **locks brightness** | use Reddish (6500K) |
| Color mode will not change | **Dynamic Contrast On** blocks it | set Dynamic Contrast Off |
| Input reads the wrong value | the input reading (`0x60`) **lags** | **never trust it**; the tool only writes it |
| Keys do nothing in one app only | games in exclusive full screen and remote-desktop windows grab the keyboard first | switch out of that window, then press |

**Why your keys stay yours:** Windows gives a key combination to the **first** program that claims it and refuses it to all others. Once the listener holds a key, no other app can take it.

---

## Remove completely

```powershell
.\uninstall.ps1              # add -KeepConfig to keep your config.json
```

It **stops the listener**, deletes `Startup\Monitor Hotkeys.lnk` and deletes `%LOCALAPPDATA%\MonitorHotkeys`. The hotkeys are gone at once.

**Check it is all gone:**

```powershell
Get-ChildItem ([Environment]::GetFolderPath('Startup')) | Where-Object Name -like '*Monitor Hotkeys*'   # expect nothing
Get-CimInstance Win32_Process -Filter "Name like 'powershell%' or Name like 'pwsh%'" |
  Where-Object CommandLine -like '*monitor-hotkeys.ps1*'                                               # expect nothing
Test-Path "$env:LOCALAPPDATA\MonitorHotkeys"                                                           # expect False
```

Then press `Ctrl+Alt+F9`: **nothing should happen**.

**Monitor settings stay as they were** after removal. Restore them from the monitor menu, or with `.\monitor.ps1 set <code> <value>` before you uninstall.

---

## Files

```
install.ps1 / uninstall.ps1    per-user install, autostart, removal
src/MonitorDdc.ps1             library: DDC/CI calls, write-and-verify, profiles
src/monitor.ps1                command line
src/monitor-hotkeys.ps1        always-on hotkey listener
src/config.json                monitor, controls, profiles, inputs, hotkeys
docs/                          T27p-10 test log, mapping guide
```

## Lessons from building it

- Monitors **drop** a command sent right after another. Every write is read back and retried.
- Some firmware **numbers presets differently** on read and write (T27p-10: write `1` = sRGB, read `6`). The config has a `readBack` map for that.
- A display is not always the monitor: a capture device can show up as a display and answer nothing. The tool checks the model before writing, and logs a failure as a failure.
- Shortcut-file hotkeys (`.lnk` "Shortcut key") wait for an Explorer restart. A small listener with `RegisterHotKey` is instant and reliable.

## License

MIT
