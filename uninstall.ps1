<#
.SYNOPSIS
  🎯 BLUF: removes the hotkeys for the current user. Monitor settings stay as they are.

.DESCRIPTION
  Stops the listener, removes the Startup shortcut and %LOCALAPPDATA%\MonitorHotkeys.
  -KeepConfig keeps your config.json (handy before a reinstall).
#>
param([switch]$KeepConfig)
$ErrorActionPreference = 'Stop'

$dest    = Join-Path $env:LOCALAPPDATA 'MonitorHotkeys'
$startup = Join-Path ([Environment]::GetFolderPath('Startup')) 'Monitor Hotkeys.lnk'

$pidFile = Join-Path $dest 'monitor-hotkeys.pid'
if (Test-Path -LiteralPath $pidFile) {
  # Windows reuses process ids: stop the process only if its command line runs OUR listener.
  $p = Get-CimInstance Win32_Process -Filter "ProcessId = $([int](Get-Content -LiteralPath $pidFile))" -ErrorAction SilentlyContinue
  if ($p -and $p.CommandLine -like '*monitor-hotkeys.ps1*') { Stop-Process -Id $p.ProcessId -Force; "Stopped listener (pid $($p.ProcessId))" }
}
# -LiteralPath: a [ or * in a profile path is a name, not a wildcard.
if (Test-Path -LiteralPath $startup) { Remove-Item -LiteralPath $startup -Force; 'Removed autostart shortcut' }
if (Test-Path -LiteralPath $dest) {
  if ($KeepConfig) { Get-ChildItem -LiteralPath $dest | Where-Object Name -ne 'config.json' | Remove-Item -Force; "Removed $dest (kept config.json)" }
  else { Remove-Item -LiteralPath $dest -Recurse -Force; "Removed $dest" }
}
