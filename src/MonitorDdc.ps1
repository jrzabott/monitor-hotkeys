<#
  🎯 BLUF: the shared library. It talks to the monitor through the video cable (DDC/CI).

  - DDC/CI = the channel a PC uses to read and change monitor settings (brightness, input...).
  - Each setting has a number, the VCP code (e.g. 0x10 = brightness, 0x60 = input).
  - Uses Windows' own dxva2.dll: nothing to install.
  - Runs in Windows PowerShell 5.1 and PowerShell 7.
  Use:  . "$PSScriptRoot\MonitorDdc.ps1"
#>

if (-not ('MonitorDdc.Native' -as [type])) {
Add-Type @'
using System; using System.Text; using System.Collections.Generic; using System.Runtime.InteropServices;
namespace MonitorDdc {
  public static class Native {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct PHYSICAL_MONITOR { public IntPtr Handle; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Description; }
    public delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdc, IntPtr rect, IntPtr data);
    [DllImport("user32.dll")] public static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr clip, MonitorEnumProc cb, IntPtr data);
    [DllImport("dxva2.dll")] public static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr hMonitor, out uint count);
    [DllImport("dxva2.dll")] public static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr hMonitor, uint count, [Out] PHYSICAL_MONITOR[] monitors);
    [DllImport("dxva2.dll")] public static extern bool DestroyPhysicalMonitor(IntPtr handle);
    [DllImport("dxva2.dll")] public static extern bool GetCapabilitiesStringLength(IntPtr handle, out uint length);
    [DllImport("dxva2.dll", CharSet = CharSet.Ansi)] public static extern bool CapabilitiesRequestAndCapabilitiesReply(IntPtr handle, StringBuilder caps, uint length);
    [DllImport("dxva2.dll")] public static extern bool GetVCPFeatureAndVCPFeatureReply(IntPtr handle, byte code, out uint type, out uint current, out uint maximum);
    [DllImport("dxva2.dll")] public static extern bool SetVCPFeature(IntPtr handle, byte code, uint value);

    public static List<IntPtr> PhysicalMonitors() {
      var list = new List<IntPtr>();
      EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (h, dc, r, d) => {
        uint n; if (!GetNumberOfPhysicalMonitorsFromHMONITOR(h, out n) || n == 0) return true;
        var arr = new PHYSICAL_MONITOR[n];
        if (GetPhysicalMonitorsFromHMONITOR(h, n, arr)) foreach (var p in arr) list.Add(p.Handle);
        return true; }, IntPtr.Zero);
      return list;
    }
    public static string Capabilities(IntPtr handle) {
      uint len; if (!GetCapabilitiesStringLength(handle, out len)) return null;
      var sb = new StringBuilder((int)len);
      return CapabilitiesRequestAndCapabilitiesReply(handle, sb, len) ? sb.ToString() : null;
    }
  }
}
'@
}

function ConvertTo-VcpCode([object]$Code) {
  # Accepts 16, "16", "0x10" or "10h" and returns the byte value.
  if ($Code -is [int]) { return $Code }
  $s = "$Code".Trim()
  if ($s -match '^0x([0-9a-f]+)$') { return [Convert]::ToInt32($Matches[1], 16) }
  if ($s -match '^([0-9a-f]+)h$')  { return [Convert]::ToInt32($Matches[1], 16) }
  return [int]$s
}

$script:DdcCheckedCount = 0   # displays seen when the match last passed (skips the ~1.5 s check next time)

function Get-DdcMonitor {
  <# Picks the monitor to control, and proves it is the right one.
     - Every display is checked: its capabilities text must contain $Match (e.g. "T27p").
       Why: a capture card, dock or other screen also shows up as "a display". Without the
       check, commands go to it blind.
     - No capabilities at all = the display does not answer DDC/CI: stop with a clear error.
     - The check costs ~1.5 s, so it is remembered until the number of displays changes,
       or until a command fails (Reset-DdcCheck). #>
  param([string]$Match)
  $all = [MonitorDdc.Native]::PhysicalMonitors()
  if ($all.Count -eq 0) { throw 'No display found.' }
  if ($script:DdcCheckedCount -eq $all.Count -and $script:DdcCheckedIndex -lt $all.Count) { return $all[$script:DdcCheckedIndex] }
  $anyReply = $false
  for ($i = 0; $i -lt $all.Count; $i++) {
    # The capabilities read is slow (~1.5 s) and the monitor skips it now and then when busy: 3 tries.
    $caps = $null
    for ($try = 1; $try -le 3 -and -not $caps; $try++) {
      $caps = [MonitorDdc.Native]::Capabilities($all[$i]); if (-not $caps) { Start-Sleep -Milliseconds 500 }
    }
    if (-not $caps) { continue }
    $anyReply = $true
    if (-not $Match -or $caps -match [regex]::Escape($Match)) {
      $script:DdcCheckedCount = $all.Count; $script:DdcCheckedIndex = $i
      return $all[$i]
    }
  }
  if (-not $anyReply) { throw 'No display answers DDC/CI. Check: DDC/CI on in the monitor menu; a direct cable (capture cards, KVMs, many docks and adapters block it).' }
  throw "No display matched '$Match'. Run: monitor.ps1 list"
}

function Reset-DdcCheck { $script:DdcCheckedCount = 0 }

function Get-Vcp {
  param([IntPtr]$Monitor, [object]$Code)
  # Reads fail now and then while the monitor is busy with the last command: retry 3 times.
  $c = ConvertTo-VcpCode $Code; $t = 0; $cur = 0; $max = 0
  for ($i = 1; $i -le 3; $i++) {
    if ([MonitorDdc.Native]::GetVCPFeatureAndVCPFeatureReply($Monitor, [byte]$c, [ref]$t, [ref]$cur, [ref]$max)) {
      return [pscustomobject]@{ Code = ('0x{0:X2}' -f $c); Value = [int]$cur; Max = [int]$max }
    }
    Start-Sleep -Milliseconds 150
  }
  [pscustomobject]@{ Code = ('0x{0:X2}' -f $c); Value = $null; Max = $null }
}

function Set-Vcp {
  <# Writes one value, then reads it back to prove it stuck.
     Why the dance: monitors **drop** a command sent right after another one.
     Steps: already set? skip. Else write, wait SettleMs, read, retry up to Retries.
     ReadBack: some firmware reports a preset with a **different number** than the one you
     write (Lenovo T27p-10: write 1 = sRGB, read 6). This map says what to expect.
     NoReadBack: for input select (0x60), whose read value lags and lies. #>
  param([IntPtr]$Monitor, [object]$Code, [int]$Value, [int]$SettleMs = 400, [int]$Retries = 4,
        [hashtable]$ReadBack, [switch]$NoReadBack)
  $c = ConvertTo-VcpCode $Code
  $want = if ($ReadBack -and $ReadBack.ContainsKey("$Value")) { [int]$ReadBack["$Value"] } else { $Value }
  if (-not $NoReadBack) { $now = Get-Vcp $Monitor $c; if ($now.Value -eq $want) { return $true } }
  for ($i = 1; $i -le $Retries; $i++) {
    [void][MonitorDdc.Native]::SetVCPFeature($Monitor, [byte]$c, [uint32]$Value)
    Start-Sleep -Milliseconds $SettleMs
    if ($NoReadBack) { return $true }
    if ((Get-Vcp $Monitor $c).Value -eq $want) { return $true }
  }
  Write-Warning ('0x{0:X2} = {1} not confirmed after {2} tries' -f $c, $Value, $Retries)
  return $false
}

function Get-MonitorConfig {
  param([string]$Path)
  if (-not (Test-Path $Path)) { throw "Config not found: $Path" }
  Get-Content $Path -Raw | ConvertFrom-Json
}

function Invoke-MonitorProfile {
  <# Applies a profile: every step, in order.
     Returns the list of codes that did NOT stick (empty list = success). Callers must check it:
     a silent "done" hid a total failure once. #>
  param($Config, [string]$Name)
  $p = $Config.profiles.$Name
  if (-not $p) { throw "Profile '$Name' not in config. Have: $(($Config.profiles.PSObject.Properties.Name) -join ', ')" }
  $mon = Get-DdcMonitor -Match $Config.monitor.match
  # Fail fast: if the monitor does not even answer a read, stop now (not after 20 s of retries).
  if ($null -eq (Get-Vcp $mon $p.steps[0].vcp).Value) { Reset-DdcCheck; throw 'The monitor did not answer a DDC/CI read.' }
  $failed = @()
  foreach ($step in $p.steps) {
    $rb = $null
    $ctl = $Config.controls.PSObject.Properties | Where-Object { (ConvertTo-VcpCode $_.Value.vcp) -eq (ConvertTo-VcpCode $step.vcp) } | Select-Object -First 1
    if ($ctl -and $ctl.Value.readBack) { $rb = @{}; $ctl.Value.readBack.PSObject.Properties | ForEach-Object { $rb[$_.Name] = $_.Value } }
    if (-not (Set-Vcp -Monitor $mon -Code $step.vcp -Value $step.value -SettleMs $Config.monitor.settleMs -Retries $Config.monitor.retries -ReadBack $rb -WarningAction SilentlyContinue)) {
      $failed += '{0}={1}' -f $step.vcp, $step.value
    }
  }
  if ($failed) { Reset-DdcCheck }
  return ,$failed
}

function Invoke-MonitorInput {
  param($Config, [string]$Name)
  $v = $Config.inputs.$Name
  if ($null -eq $v) { throw "Input '$Name' not in config. Have: $(($Config.inputs.PSObject.Properties.Name) -join ', ')" }
  $mon = Get-DdcMonitor -Match $Config.monitor.match
  Set-Vcp -Monitor $mon -Code 0x60 -Value ([int]$v) -SettleMs $Config.monitor.settleMs -NoReadBack
}
