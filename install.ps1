<#
.SYNOPSIS
  🎯 BLUF: installs the hotkeys for the current user and starts them. Run again to update.

.DESCRIPTION
  1. Copies src\ to %LOCALAPPDATA%\MonitorHotkeys. Your config.json there is kept if it exists.
  2. Adds "Monitor Hotkeys" to your Startup folder, so the listener starts at every logon.
  3. Stops any old listener and starts the new one now.
  No admin rights. Nothing outside your user profile is touched.
  Undo: .\uninstall.ps1

.PARAMETER Config
  A config file to use instead of the bundled one (e.g. one you mapped for another monitor).
#>
param([string]$Config)
$ErrorActionPreference = 'Stop'

$dest    = Join-Path $env:LOCALAPPDATA 'MonitorHotkeys'
$startup = Join-Path ([Environment]::GetFolderPath('Startup')) 'Monitor Hotkeys.lnk'
$ps      = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'   # always present

# Stop a running listener first, so its files can be replaced.
$pidFile = Join-Path $dest 'monitor-hotkeys.pid'
if (Test-Path -LiteralPath $pidFile) {
  # Windows reuses process ids: stop the process only if its command line runs OUR listener.
  $old = Get-CimInstance Win32_Process -Filter "ProcessId = $([int](Get-Content -LiteralPath $pidFile))" -ErrorAction SilentlyContinue
  if ($old -and $old.CommandLine -like '*monitor-hotkeys.ps1*') { Stop-Process -Id $old.ProcessId -Force; Start-Sleep -Milliseconds 500 }
}

# Copy the scripts. Keep the user's own config unless -Config says otherwise.
New-Item -ItemType Directory -Force $dest | Out-Null
$keepConfig = (Test-Path (Join-Path $dest 'config.json')) -and -not $Config
Get-ChildItem (Join-Path $PSScriptRoot 'src') -File | Where-Object { -not ($keepConfig -and $_.Name -eq 'config.json') } |
  Copy-Item -Destination $dest -Force
if ($Config) { Copy-Item $Config (Join-Path $dest 'config.json') -Force }

# Autostart at logon: a shortcut in the user's Startup folder, hidden window.
$listener = Join-Path $dest 'monitor-hotkeys.ps1'
$shell = New-Object -ComObject WScript.Shell
$lnk = $shell.CreateShortcut($startup)
$lnk.TargetPath  = $ps
$lnk.Arguments   = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$listener`""
$lnk.WindowStyle = 7          # minimized: no flash at logon
$lnk.Description = 'Monitor hotkeys listener (MonitorHotkeys)'
$lnk.Save()

# Start it now, the same way logon will.
Start-Process $ps -ArgumentList '-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', "`"$listener`"" -WindowStyle Hidden
Start-Sleep -Seconds 3

$log = Join-Path $dest 'monitor-hotkeys.log'
"Installed to $dest"
"Autostart: $startup"
if (Test-Path $log) { 'Listener log (last lines):'; Get-Content $log -Tail 7 }
