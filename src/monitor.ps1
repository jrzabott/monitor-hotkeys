<#
.SYNOPSIS
  🎯 BLUF: the command line. Read or change monitor settings, apply a profile, switch input.

.DESCRIPTION
  Nothing to install. Profiles, inputs and hotkeys live in config.json.

  Commands:
    keys                      Print the hotkeys from config.json (also in the tray icon's menu)
    list                      Monitors that answer over DDC/CI, with their capabilities string
    get   [code ...]          Read codes (default: the controls named in config.json)
    set   <code> <value>      Write one code, confirmed by read-back (code: 0x10, 10h or 16)
    profile <name>            Apply a profile from config.json (e.g. dev, game)
    input <name>              Switch input (e.g. dp, hdmi, usbc)
    watch <code> [seconds]    Prints each change of a code while YOU press the monitor buttons.
                              That is how you learn a new monitor's numbers (docs/mapping-a-new-monitor.md).

.EXAMPLE
  .\monitor.ps1 profile game
.EXAMPLE
  .\monitor.ps1 watch 0x14 90
#>
param(
  [Parameter(Position = 0)] [string]$Command = 'get',
  [Parameter(Position = 1, ValueFromRemainingArguments = $true)] [string[]]$Args2,
  [string]$Config   # default: config.json next to this script
)
if (-not $Config) { $Config = Join-Path $PSScriptRoot 'config.json' }   # 5.1: $PSScriptRoot is empty in param defaults
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'MonitorDdc.ps1')

function Get-ConfigOrNull { if (Test-Path $Config) { Get-MonitorConfig $Config } }

switch ($Command) {
  'keys' {
    (Get-MonitorConfig $Config).hotkeys | ForEach-Object { [pscustomobject]@{ Keys = $_.keys; Action = $_.action; Target = $_.target } }
  }
  'list' {
    $i = 0
    foreach ($h in [MonitorDdc.Native]::PhysicalMonitors()) {
      # Empty capabilities = no DDC/CI reply: say so instead of printing a blank line.
      $caps = [MonitorDdc.Native]::Capabilities($h)
      if (-not $caps) { $caps = 'NO DDC/CI REPLY (DDC/CI off, or a capture card, KVM, dock or adapter in the cable path)' }
      [pscustomobject]@{ Index = $i++; Capabilities = $caps } | Format-List
    }
  }
  'get' {
    $cfg = Get-ConfigOrNull
    $mon = Get-DdcMonitor -Match $cfg.monitor.match
    if ($Args2) { $codes = $Args2 }
    elseif ($cfg) { $codes = $cfg.controls.PSObject.Properties | ForEach-Object { $_.Value.vcp } }
    else { $codes = '0x10', '0x12', '0x14', '0x60' }
    foreach ($c in $codes) {
      $r = Get-Vcp $mon $c
      $name = if ($cfg) { ($cfg.controls.PSObject.Properties | Where-Object { (ConvertTo-VcpCode $_.Value.vcp) -eq (ConvertTo-VcpCode $c) }).Name }
      $val = if ($null -eq $r.Value) { 'no reply' } else { $r.Value }
      [pscustomobject]@{ Code = $r.Code; Name = $name; Value = $val; Max = $r.Max }
    }
  }
  'set' {
    if ($Args2.Count -lt 2) { throw 'usage: monitor.ps1 set <code> <value>' }
    $cfg = Get-ConfigOrNull
    $mon = Get-DdcMonitor -Match $cfg.monitor.match
    $isInput = (ConvertTo-VcpCode $Args2[0]) -eq 0x60
    [void](Set-Vcp -Monitor $mon -Code $Args2[0] -Value ([int]$Args2[1]) -NoReadBack:$isInput)
    Get-Vcp $mon $Args2[0]
  }
  'profile' {
    $cfg = Get-MonitorConfig $Config
    # Returns the codes that did not stick: empty = all good.
    $failed = Invoke-MonitorProfile -Config $cfg -Name $Args2[0]
    if ($failed) { Write-Error "profile $($Args2[0]) NOT fully applied, not confirmed: $($failed -join ', ')" } else { "profile $($Args2[0]) applied" }
  }
  'input' {
    $cfg = Get-MonitorConfig $Config
    [void](Invoke-MonitorInput -Config $cfg -Name $Args2[0]); "input $($Args2[0]) sent"
  }
  'watch' {
    if (-not $Args2) { throw 'usage: monitor.ps1 watch <code> [seconds]' }
    $cfg = Get-ConfigOrNull
    $mon = Get-DdcMonitor -Match $cfg.monitor.match
    $secs = if ($Args2.Count -gt 1) { [int]$Args2[1] } else { 60 }
    $end = (Get-Date).AddSeconds($secs); $last = -1
    "Watching $($Args2[0]) for $secs s. Change the setting with the monitor buttons, pause ~3 s on each option."
    while ((Get-Date) -lt $end) {
      $v = (Get-Vcp $mon $Args2[0]).Value
      if ($null -ne $v -and $v -ne $last) { '{0}  {1}' -f (Get-Date -Format 'HH:mm:ss'), $v; $last = $v }
      Start-Sleep -Milliseconds 500
    }
  }
  default { Get-Help $PSCommandPath -Detailed }
}
