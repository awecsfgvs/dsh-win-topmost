param(
  [string]$ExeName = 'DSH NEXT.exe',
  [int]$IntervalSec = 15,
  [int]$ForceRaise = 0,
  [string]$LogPath = ''
)

# ASCII-only on purpose: Windows PowerShell 5.1 reads a BOM-less .ps1 as ANSI,
# so any non-ASCII literal here would arrive mangled.

Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;
public class Topmost {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll", SetLastError = true)] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int index);
  [DllImport("kernel32.dll")] public static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
  [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] public static extern bool QueryFullProcessImageName(IntPtr h, int flags, StringBuilder name, ref int size);
  [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr h);
  public struct RECT { public int Left, Top, Right, Bottom; }
}
"@

[void][Topmost]::SetProcessDPIAware()

$HWND_TOPMOST = [IntPtr](-1)
$SWP_NOSIZE = 0x0001
$SWP_NOMOVE = 0x0002
$SWP_NOACTIVATE = 0x0010
$SWP_NOSENDCHANGING = 0x0400
$WS_EX_TOPMOST = 0x8
$MIN_AREA = 100000
$MAX_MISSES = 20

function Write-GuardLog([string]$message) {
  if ([string]::IsNullOrWhiteSpace($LogPath)) { return }
  try {
    $line = '[' + (Get-Date).ToString('yyyy-MM-ddTHH:mm:ss') + '] ' + $message
    Add-Content -LiteralPath $LogPath -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
  }
  catch { }
}

function Get-ImagePath([int]$procId) {
  $handle = [Topmost]::OpenProcess(0x1000, $false, $procId)
  if ($handle -eq [IntPtr]::Zero) { return '' }
  try {
    $sb = New-Object System.Text.StringBuilder 1024
    $size = 1024
    if ([Topmost]::QueryFullProcessImageName($handle, 0, $sb, [ref]$size)) { return $sb.ToString() }
    return ''
  }
  finally { [void][Topmost]::CloseHandle($handle) }
}

# Preferred route: the process' own MainWindowHandle. This survives
# minimisation (an iconic window reports a bogus rect, which the area floor
# below would otherwise reject) and needs no window-title text.
function Find-TargetByProcess {
  $procName = [System.IO.Path]::GetFileNameWithoutExtension($ExeName)
  $procs = @()
  try { $procs = @(Get-Process -Name $procName -ErrorAction SilentlyContinue) } catch { $procs = @() }
  $best = $null
  foreach ($p in $procs) {
    $h = [long]$p.MainWindowHandle
    if ($h -eq 0) { continue }
    $hwnd = [IntPtr]$h
    $r = New-Object Topmost+RECT
    [void][Topmost]::GetWindowRect($hwnd, [ref]$r)
    $area = [Math]::Abs(($r.Right - $r.Left) * ($r.Bottom - $r.Top))
    $candidate = [pscustomobject]@{
      hwnd = $hwnd
      pid = [int]$p.Id
      area = $area
      iconic = [Topmost]::IsIconic($hwnd)
      matched = 'process'
    }
    if ($null -eq $best -or $candidate.area -gt $best.area) { $best = $candidate }
  }
  return $best
}

# Fallback: largest visible window owned by the DSH executable. The hidden
# helper surfaces Electron keeps around are filtered out by the area floor.
function Find-TargetByScan {
  $script:collected = @()
  $cb = [Topmost+EnumProc] {
    param($h, $l)
    $r = New-Object Topmost+RECT
    [void][Topmost]::GetWindowRect($h, [ref]$r)
    $area = ($r.Right - $r.Left) * ($r.Bottom - $r.Top)
    if ($area -lt $MIN_AREA) { return $true }
    if (-not [Topmost]::IsWindowVisible($h)) { return $true }
    $owner = 0
    [void][Topmost]::GetWindowThreadProcessId($h, [ref]$owner)
    $script:collected += [pscustomobject]@{
      hwnd = $h
      pid = [int]$owner
      area = $area
      iconic = [Topmost]::IsIconic($h)
    }
    return $true
  }
  [void][Topmost]::EnumWindows($cb, [IntPtr]::Zero)

  $best = $null
  foreach ($c in $script:collected) {
    $image = Get-ImagePath $c.pid
    if (-not $image) { continue }
    if (-not ($image -like "*$ExeName")) { continue }
    if ($null -eq $best -or $c.area -gt $best.area) { $best = $c }
  }
  if ($null -ne $best) { $best | Add-Member -NotePropertyName matched -NotePropertyValue 'scan' -Force }
  return $best
}

function Find-Target {
  $byProcess = Find-TargetByProcess
  if ($null -ne $byProcess) { return $byProcess }
  return Find-TargetByScan
}

Write-GuardLog "guard start interval=${IntervalSec}s forceRaise=$ForceRaise exe=$ExeName"

# One guard per machine. A plugin reload (HMR) can apply the host half again
# before the previous child exits; without this, guards would accumulate.
$guardMutex = New-Object System.Threading.Mutex($false, 'Global\dsh-win-topmost-guard')
if (-not $guardMutex.WaitOne(0)) {
  Write-GuardLog 'another guard already holds the lock, exiting'
  return
}

$misses = 0
$lastPin = [long]0
$lastHwnd = [long]0

while ($true) {
  try {
    $target = Find-Target
    if ($null -eq $target) {
      $misses++
      if ($misses -eq 1) { Write-GuardLog 'target window not found (waiting)' }
      if ($misses -ge $MAX_MISSES) {
        Write-GuardLog 'target window gone for too long, exiting'
        break
      }
    }
    else {
      $misses = 0
      $hwnd = $target.hwnd
      $ex = [Topmost]::GetWindowLong($hwnd, -20)
      $isTopmost = [bool]($ex -band $WS_EX_TOPMOST)

      if (-not $isTopmost -or $ForceRaise -eq 1) {
        $flags = $SWP_NOMOVE -bor $SWP_NOSIZE -bor $SWP_NOACTIVATE -bor $SWP_NOSENDCHANGING
        $ok = [Topmost]::SetWindowPos($hwnd, $HWND_TOPMOST, 0, 0, 0, 0, $flags)
        $now = [Topmost]::GetWindowLong($hwnd, -20)
        $pinned = [bool]($now -band $WS_EX_TOPMOST)
        $lastPin = $hwnd.ToInt64()
        $lastHwnd = $hwnd.ToInt64()
        if ($isTopmost -and $ForceRaise -eq 1) {
          # Already pinned: only log when the handle changed, to keep the file quiet.
        }
        else {
          Write-GuardLog ("pin hwnd=" + $hwnd.ToInt64() + " via=" + $target.matched + " iconic=" + $target.iconic + " ok=" + $ok + " topmost=" + $pinned)
        }
      }
    }
  }
  catch {
    Write-GuardLog ('error: ' + $_.Exception.Message)
  }

  Start-Sleep -Seconds $IntervalSec
}

Write-GuardLog 'guard end'