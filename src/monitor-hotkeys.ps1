<#
.SYNOPSIS
  🎯 BLUF: the hotkey listener. Always on, started at logon, one key press = one profile or input.

.DESCRIPTION
  - Claims the keys in config.json with Win32 RegisterHotKey, then sleeps until one is pressed.
  - **Tray icon** so nobody has to remember the keys: hover = summary, right-click = every
    hotkey (click one to run it), open config, open log, exit. A short notice at start lists the keys.
  - Failures pop a tray notice too, so a key press never fails in silence.
  - One listener per user. Log: monitor-hotkeys.log, next to the config.
  - Changed a profile? Applies on the next press. Changed a hotkey? Run install.ps1 again.
#>
param([string]$Config)   # default: config.json next to this script

if (-not $Config) { $Config = Join-Path $PSScriptRoot 'config.json' }   # 5.1: $PSScriptRoot is empty in param defaults
$log = Join-Path $PSScriptRoot 'monitor-hotkeys.log'
function Write-Log([string]$Message) {
  Add-Content $log ('{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message)
}

# One listener per user session.
$mutex = New-Object Threading.Mutex($false, 'Local\MonitorHotkeysListener')
if (-not $mutex.WaitOne(0)) { Write-Log 'another listener is running, exiting'; exit }
Set-Content (Join-Path $PSScriptRoot 'monitor-hotkeys.pid') $PID

. (Join-Path $PSScriptRoot 'MonitorDdc.ps1')
$cfg = Get-MonitorConfig $Config

if (-not ('MonitorDdc.Hotkeys' -as [type])) {
Add-Type @'
using System; using System.Runtime.InteropServices;
namespace MonitorDdc {
  public static class Hotkeys {
    [StructLayout(LayoutKind.Sequential)] struct MSG { public IntPtr hwnd; public uint message; public UIntPtr wParam; public IntPtr lParam; public uint time; public int x; public int y; }
    [DllImport("user32.dll", SetLastError = true)] static extern bool RegisterHotKey(IntPtr hWnd, int id, uint modifiers, uint vk);
    [DllImport("user32.dll")] static extern int GetMessage(out MSG msg, IntPtr hWnd, uint min, uint max);
    [DllImport("user32.dll")] static extern bool TranslateMessage(ref MSG msg);
    [DllImport("user32.dll")] static extern IntPtr DispatchMessage(ref MSG msg);
    [DllImport("user32.dll")] static extern void PostQuitMessage(int code);
    public static void Quit() { PostQuitMessage(0); }
    [DllImport("user32.dll")] static extern UIntPtr SetTimer(IntPtr hWnd, UIntPtr id, uint ms, IntPtr proc);
    // A thread timer: WM_TIMER lands in the same queue, so Wait() can wake up to retry taken keys.
    public static void StartTimer(uint ms) { SetTimer(IntPtr.Zero, UIntPtr.Zero, ms, IntPtr.Zero); }
    // hWnd = NULL posts WM_HOTKEY to this thread's queue. 0x4000 = MOD_NOREPEAT (holding the keys fires once).
    public static int Register(int id, uint modifiers, uint vk) { return RegisterHotKey(IntPtr.Zero, id, modifiers | 0x4000, vk) ? 0 : Marshal.GetLastWin32Error(); }
    // Blocks until a hotkey is pressed (returns its id) or the timer ticks (returns 0). -1 = quit.
    // Every other message (tray icon clicks, menu) is dispatched as usual, so the tray stays alive.
    public static int Wait() {
      MSG m;
      while (GetMessage(out m, IntPtr.Zero, 0, 0) > 0) {
        if (m.hwnd == IntPtr.Zero && m.message == 0x0312) return (int)(m.wParam.ToUInt64() & 0xFFFF);   // WM_HOTKEY (mask: a forged huge value cannot crash the loop)
        if (m.hwnd == IntPtr.Zero && m.message == 0x0113) return 0;                          // WM_TIMER (thread timer)
        TranslateMessage(ref m); DispatchMessage(ref m);
      }
      return -1;
    }
  }
}
'@
}

function ConvertTo-Hotkey([string]$Text) {
  # "Ctrl+Alt+F9" -> modifiers and virtual-key code. Keys: A-Z, 0-9, F1-F24.
  $mods = 0; $vk = 0
  foreach ($part in $Text -split '\+') {
    switch -regex ($part.Trim()) {
      '^(ctrl|control)$' { $mods = $mods -bor 0x2; continue }
      '^alt$'            { $mods = $mods -bor 0x1; continue }
      '^shift$'          { $mods = $mods -bor 0x4; continue }
      '^win$'            { $mods = $mods -bor 0x8; continue }
      '^f([1-9]|1[0-9]|2[0-4])$' { $vk = 0x6F + [int]$Matches[1]; continue }
      '^[a-z0-9]$'       { $vk = [int][char]$part.Trim().ToUpper(); continue }
      default            { throw "Unknown key '$part' in hotkey '$Text'" }
    }
  }
  if ($vk -eq 0) { throw "No key in hotkey '$Text'" }
  @{ Mods = $mods; Vk = $vk }
}

# Register every hotkey; ids start at 1. Keys are plain [int] in a Hashtable (an ordered
# dictionary would treat an int key as a position).
$actions = @{}
$pending = @{}   # keys another app holds right now: retried every 30 s
function Register-Key([int]$Id, $Hk) {
  $k = ConvertTo-Hotkey $Hk.keys
  $err = [MonitorDdc.Hotkeys]::Register($Id, $k.Mods, $k.Vk)
  if ($err -eq 0) { $pending.Remove($Id); Write-Log ('register {0} -> {1} {2}: ok' -f $Hk.keys, $Hk.action, $Hk.target) }
  elseif (-not $pending.ContainsKey($Id)) {
    $pending[$Id] = $Hk
    Write-Log ('register {0}: TAKEN by another app (Win32 error {1}). Retrying every 30 s.' -f $Hk.keys, $err)
  }
}
$id = 0
foreach ($hk in $cfg.hotkeys) { $id++; $actions[$id] = $hk; Register-Key $id $hk }
[MonitorDdc.Hotkeys]::StartTimer(30000)

# ---- Tray icon: the always-visible cheat sheet ------------------------------------------
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

function New-TrayIcon {
  # A tiny monitor drawn in code: no icon file to ship.
  $bmp = New-Object Drawing.Bitmap 32, 32
  $g = [Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = 'AntiAlias'
  $g.FillRectangle([Drawing.Brushes]::DodgerBlue, 2, 4, 28, 19)      # screen
  $g.FillRectangle([Drawing.Brushes]::White, 5, 7, 22, 13)           # glass
  $g.FillRectangle([Drawing.Brushes]::DodgerBlue, 13, 23, 6, 4)      # neck
  $g.FillRectangle([Drawing.Brushes]::DodgerBlue, 8, 27, 16, 3)      # foot
  $g.Dispose()
  [Drawing.Icon]::FromHandle($bmp.GetHicon())
}

function Format-HotkeyLine($Hk) { '{0}   {1} {2}' -f $Hk.keys, $Hk.action, $Hk.target }

$tray = New-Object Windows.Forms.NotifyIcon
$tray.Icon = New-TrayIcon
$tray.Text = 'Monitor hotkeys: right-click for the keys'   # Windows caps this at 63 characters
$menu = New-Object Windows.Forms.ContextMenuStrip
$title = $menu.Items.Add('Monitor hotkeys'); $title.Enabled = $false
[void]$menu.Items.Add('-')
foreach ($i in 1..$actions.Count) {
  # Each line shows a hotkey; clicking it runs the same action (handy from the mouse too).
  $item = $menu.Items.Add((Format-HotkeyLine $actions[$i]))
  $item.Tag = $i
  $item.add_Click({ param($s, $e) Invoke-Hotkey $actions[[int]$s.Tag] })
}
[void]$menu.Items.Add('-')
$menu.Items.Add('Open config').add_Click({ Start-Process notepad.exe "`"$Config`"" })
$menu.Items.Add('Open log').add_Click({ Start-Process notepad.exe "`"$log`"" })
$menu.Items.Add('Exit (until next logon)').add_Click({ Write-Log 'exit from tray menu'; [MonitorDdc.Hotkeys]::Quit() })
$tray.ContextMenuStrip = $menu
$tray.Visible = $true

function Show-TrayNotice([string]$Title, [string]$Text, [string]$Kind = 'Info') {
  $tray.ShowBalloonTip(5000, $Title, $Text, [Windows.Forms.ToolTipIcon]::$Kind)
}

# Startup notice: the keys, once, at logon (turn off with "ui": { "startupHint": false }).
if (-not ($cfg.ui -and $cfg.ui.startupHint -eq $false)) {
  Show-TrayNotice 'Monitor hotkeys ready' ((1..$actions.Count | ForEach-Object { Format-HotkeyLine $actions[$_] }) -join "`n")
}

function Invoke-Hotkey($Hk) {
  # Runs one hotkey's action and logs the real outcome. Failures also show a tray notice.
  $sw = [Diagnostics.Stopwatch]::StartNew()
  try {
    # Re-read the config so edits apply without a restart (hotkey changes still need one).
    $cfg = Get-MonitorConfig $Config
    # Log the real outcome: "done" only when every step stuck, else which codes failed.
    $failed = @()
    switch ($Hk.action) {
      'profile' { $failed = Invoke-MonitorProfile -Config $cfg -Name $Hk.target }
      'input'   { [void](Invoke-MonitorInput -Config $cfg -Name $Hk.target) }   # input has no trustworthy read-back
      default   { throw "unknown action '$($Hk.action)'" }
    }
    if ($failed) {
      Write-Log ('{0} {1} {2} FAILED in {3} ms, not confirmed: {4}' -f $Hk.keys, $Hk.action, $Hk.target, $sw.ElapsedMilliseconds, ($failed -join ', '))
      Show-TrayNotice "$($Hk.action) $($Hk.target) not fully applied" "Not confirmed: $($failed -join ', '). See the log." 'Warning'
    }
    else { Write-Log ('{0} {1} {2} done in {3} ms' -f $Hk.keys, $Hk.action, $Hk.target, $sw.ElapsedMilliseconds) }
  } catch {
    Write-Log ('{0} ERROR {1}' -f $Hk.keys, $_)
    Show-TrayNotice "$($Hk.action) $($Hk.target) failed" "$_" 'Error'
  }
}

Write-Log "listening (pid $PID)"
while (($id = [MonitorDdc.Hotkeys]::Wait()) -ge 0) {
  if ($id -eq 0) { foreach ($p in @($pending.Keys)) { Register-Key $p $pending[$p] }; continue }   # timer tick
  if ($actions[$id]) { Invoke-Hotkey $actions[$id] }
}
$tray.Visible = $false; $tray.Dispose()   # quit from the tray menu: remove the icon cleanly
